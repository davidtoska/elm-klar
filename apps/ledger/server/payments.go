package main

import "strings"

// registerPayment records money against an issued invoice and posts bank against receivables.
// Problems come back as validation errors on the field named by errField.
func registerPayment(c *Ctx, inv *Invoice, date string, amount int64, bankTxn *int64, errField string) (int64, error) {
	return registerPaymentTo(c, inv, date, amount, bankTxn, errField, 0)
}

// registerPaymentTo is registerPayment with the account the money arrives on (0: the system
// bank account).
func registerPaymentTo(c *Ctx, inv *Invoice, date string, amount int64, bankTxn *int64, errField string, bankAccount int64) (int64, error) {
	pid, err := payCore(c.db, c.user.ID, c.stamp(), inv, date, amount, bankTxn, errField, bankAccount)
	if err != nil {
		return 0, err
	}
	return pid, c.audit("invoice.payment", "invoice", inv.ID, inv.Number+" "+minor(amount)+" "+inv.Currency)
}

// payCore is the payment rule, shared by the handler, the seed and the ticker: it checks the
// amount and the date, posts bank against receivables and keeps invariant 4b. The receivable
// leaves by toBase(settled after) - toBase(settled before), and the payment that settles the
// invoice releases exactly what is left of base_claim, so the balance of the receivables
// account equals the sum of base_claim - base_settled to the ore, also for a foreign invoice
// paid in parts. The bank arrives at the payment's rate; the difference is a base-only line on
// fx_gain or fx_loss.
func payCore(db DB, userID int64, at string, inv *Invoice, date string, amount int64, bankTxn *int64, errField string, bankAccount int64) (int64, error) {
	return payCoreFx(db, userID, at, inv, date, amount, bankTxn, errField, bankAccount, 0)
}

// payCoreFx is payCore for money that arrived in NOK against a foreign-currency invoice: the bank
// side is bankBase (NOK) instead of the amount at the invoice rate, and the difference to what
// leaves the receivables is the exchange gain or loss. bankBase 0 means the invoice rate.
func payCoreFx(db DB, userID int64, at string, inv *Invoice, date string, amount int64, bankTxn *int64, errField string, bankAccount, bankBaseOverride int64) (int64, error) {
	v := fieldErrors{}
	if inv.Kind != "invoice" || inv.Status != "issued" {
		return 0, fail(409, "notPayable", "Only an issued, unpaid invoice can take a payment.")
	}
	if amount <= 0 {
		v.add("amount", "Enter an amount above zero.")
	} else if amount > inv.Outstanding {
		v.add("amount", "The payment exceeds the outstanding "+minor(inv.Outstanding)+" "+inv.Currency+".")
	}
	tmp := fieldErrors{}
	period, err := checkPostingDate(db, date, tmp)
	if err != nil {
		return 0, err
	}
	if m, bad := tmp["date"]; bad {
		v.add(errField, m)
	} else if date < inv.IssueDate {
		v.add(errField, "The payment cannot be dated before the invoice.")
	}
	bank, err := bankAccountFor(db, bankAccount, v)
	if err != nil {
		return 0, err
	}
	if e := v.err(); e != nil {
		return 0, e
	}
	bankBase := toBase(amount, inv.RatePpm)
	if bankBaseOverride != 0 {
		bankBase = bankBaseOverride
	}
	pid, err := settleCore(db, userID, at, inv, date, period, amount, bank, bankBase, bankTxn, "payment")
	if err != nil {
		return 0, err
	}
	if bankTxn != nil {
		if _, err := db.Exec(`UPDATE bank_transactions SET payment_id=?,status='matched',matched_at=?,matched_by=?,version=version+1 WHERE id=?`, pid, at, userID, *bankTxn); err != nil {
			return 0, err
		}
	}
	return pid, nil
}

// bankAccountFor checks the bank account money is paid to or from; 0 is the operating account.
func bankAccountFor(db DB, id int64, v fieldErrors) (int64, error) {
	if id == 0 {
		return accountIDByKey(db, "bank")
	}
	var kind, code string
	var postable, active int
	err := db.QueryRow(`SELECT kind,code,postable,active FROM accounts WHERE id=?`, id).Scan(&kind, &code, &postable, &active)
	if err != nil || kind != "asset" || postable != 1 || active != 1 || !strings.HasPrefix(code, "19") {
		v.add("bankAccountId", "Choose an active bank account (19xx).")
	}
	return id, nil
}

// releaseFor is the NOK value that leaves the receivables when amount more of the invoice is
// settled: the exact rest when that settles it.
func releaseFor(inv *Invoice, amount int64) int64 {
	before := inv.Paid + inv.Credited
	if before+amount == inv.Gross+inv.Fees {
		return inv.BaseClaim - inv.BaseSettle
	}
	return toBase(before+amount, inv.RatePpm) - toBase(before, inv.RatePpm)
}

// settleCore posts amount against the receivable of an invoice and stores it as a payment of the
// given kind: money from the bank, money paid back (a negative amount), or the customer's advance.
// account is where the other side goes and accountBase its NOK value.
func settleCore(db DB, userID int64, at string, inv *Invoice, date string, period, amount, account, accountBase int64, bankTxn *int64, kind string) (int64, error) {
	ar, err := accountIDByKey(db, "ar")
	if err != nil {
		return 0, err
	}
	release := releaseFor(inv, amount)
	lines := []postLine{
		{Account: account, Debit: amount, BaseDebit: accountBase},
		{Account: ar, Credit: amount, BaseCredit: release},
	}
	if amount < 0 {
		lines = []postLine{
			{Account: ar, Debit: -amount, BaseDebit: -release},
			{Account: account, Credit: -amount, BaseCredit: -accountBase},
		}
	}
	if diff := accountBase - release; diff > 0 {
		gain, err := accountIDByKey(db, "fx_gain")
		if err != nil {
			return 0, err
		}
		lines = append(lines, postLine{Account: gain, BaseCredit: diff})
	} else if diff < 0 {
		loss, err := accountIDByKey(db, "fx_loss")
		if err != nil {
			return 0, err
		}
		lines = append(lines, postLine{Account: loss, BaseDebit: -diff})
	}
	memo := map[string]string{"payment": "Payment of ", "refund": "Refund of ", "advance": "Advance used on "}[kind] + inv.Number + " " + inv.CustomerName
	res, err := db.Exec(`INSERT INTO payments(invoice_id,pay_date,amount,currency,rate_ppm,bank_txn_id,kind,created_by,created_at) VALUES(?,?,?,?,?,?,?,?,?)`,
		inv.ID, date, amount, inv.Currency, inv.RatePpm, bankTxn, kind, userID, at)
	if err != nil {
		return 0, err
	}
	pid, _ := res.LastInsertId()
	entryID, _, err := postEntry(db, entryHeader{At: at, Date: date, PeriodID: period, Memo: memo,
		Currency: inv.Currency, RatePpm: inv.RatePpm, Source: "payment", SourceID: &pid, UserID: userID, CustomerID: inv.CustomerID}, lines)
	if err != nil {
		return 0, err
	}
	if _, err := db.Exec(`UPDATE payments SET entry_id=? WHERE id=?`, entryID, pid); err != nil {
		return 0, err
	}
	status := invoiceStatus(inv.Gross, inv.Fees, inv.Credited, inv.Paid+amount)
	if _, err := db.Exec(`UPDATE invoices SET paid_amount=paid_amount+?,base_settled=base_settled+?,status=?,version=version+1,updated_at=? WHERE id=?`,
		amount, release, status, at, inv.ID); err != nil {
		return 0, err
	}
	return pid, nil
}

func payInvoice(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		Date          string `json:"date"`
		Amount        int64  `json:"amount"`
		BankAccountID int64  `json:"bankAccountId"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	inv, err := loadInvoice(c.db, id, c.today)
	if err != nil {
		return nil, err
	}
	if _, err := registerPaymentTo(c, inv, in.Date, in.Amount, nil, "date", in.BankAccountID); err != nil {
		return nil, err
	}
	c.status = 201
	return loadInvoice(c.db, id, c.today)
}
