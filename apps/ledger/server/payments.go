package main

// registerPayment records money against an issued invoice and posts bank against receivables.
// Problems come back as validation errors on the field named by errField.
func registerPayment(c *Ctx, inv *Invoice, date string, amount int64, bankTxn *int64, errField string) (int64, error) {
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
	period, err := checkPostingDate(c.db, date, tmp)
	if err != nil {
		return 0, err
	}
	if m, bad := tmp["date"]; bad {
		v.add(errField, m)
	} else if date < inv.IssueDate {
		v.add(errField, "The payment cannot be dated before the invoice.")
	}
	if e := v.err(); e != nil {
		return 0, e
	}
	bank, err := accountIDByKey(c.db, "bank")
	if err != nil {
		return 0, err
	}
	ar, err := accountIDByKey(c.db, "ar")
	if err != nil {
		return 0, err
	}
	res, err := c.db.Exec(`INSERT INTO payments(invoice_id,pay_date,amount,currency,bank_txn_id,created_by,created_at) VALUES(?,?,?,?,?,?,?)`,
		inv.ID, date, amount, inv.Currency, bankTxn, c.user.ID, c.stamp())
	if err != nil {
		return 0, err
	}
	pid, _ := res.LastInsertId()
	entryID, _, err := postEntry(c.db, entryHeader{At: c.stamp(), Date: date, PeriodID: period, Memo: "Payment of " + inv.Number + " " + inv.CustomerName,
		Currency: inv.Currency, RatePpm: inv.RatePpm, Source: "payment", SourceID: &pid, UserID: c.user.ID, CustomerID: inv.CustomerID},
		baseLines([]lineInput{{AccountID: bank, Debit: amount}, {AccountID: ar, Credit: amount}}, inv.RatePpm))
	if err != nil {
		return 0, err
	}
	if _, err := c.db.Exec(`UPDATE payments SET entry_id=? WHERE id=?`, entryID, pid); err != nil {
		return 0, err
	}
	status := "issued"
	if inv.Paid+amount == inv.Gross {
		status = "paid"
	}
	if _, err := c.db.Exec(`UPDATE invoices SET paid_amount=paid_amount+?,status=?,version=version+1,updated_at=? WHERE id=?`, amount, status, c.stamp(), inv.ID); err != nil {
		return 0, err
	}
	if bankTxn != nil {
		if _, err := c.db.Exec(`UPDATE bank_transactions SET payment_id=? WHERE id=?`, pid, *bankTxn); err != nil {
			return 0, err
		}
	}
	return pid, c.audit("invoice.payment", "invoice", inv.ID, inv.Number+" "+minor(amount)+" "+inv.Currency)
}

func payInvoice(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		Date   string `json:"date"`
		Amount int64  `json:"amount"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	inv, err := loadInvoice(c.db, id, c.today)
	if err != nil {
		return nil, err
	}
	if _, err := registerPayment(c, inv, in.Date, in.Amount, nil, "date"); err != nil {
		return nil, err
	}
	c.status = 201
	return loadInvoice(c.db, id, c.today)
}
