package main

import (
	"database/sql"
	"math/big"
	"sort"
	"strconv"
	"strings"
	"unicode/utf8"
)

// Credit notes by line, money paid back, advances used and write-offs (plan S30).

// creditsSQL is migration 26. The status column is swapped for one that allows written_off: the
// table is not rebuilt, so nothing that points at it is touched.
const creditsSQL = `
ALTER TABLE invoice_lines ADD COLUMN credits_line_id INTEGER REFERENCES invoice_lines(id);
CREATE INDEX invoice_lines_credits ON invoice_lines(credits_line_id) WHERE credits_line_id IS NOT NULL;
UPDATE invoice_lines SET credits_line_id=(SELECT o.id FROM invoices k JOIN invoice_lines o ON o.invoice_id=k.credit_of AND o.line_no=invoice_lines.line_no WHERE k.id=invoice_lines.invoice_id)
 WHERE invoice_id IN (SELECT id FROM invoices WHERE kind='credit_note');
ALTER TABLE payments ADD COLUMN kind TEXT NOT NULL DEFAULT 'payment' CHECK(kind IN ('payment','refund','advance'));
DROP INDEX invoices_status;
DROP INDEX invoices_customer_status;
ALTER TABLE invoices RENAME COLUMN status TO old_status;
ALTER TABLE invoices ADD COLUMN status TEXT NOT NULL DEFAULT 'draft' CHECK(status IN ('draft','issued','paid','credited','written_off'));
UPDATE invoices SET status=old_status;
ALTER TABLE invoices DROP COLUMN old_status;
CREATE INDEX invoices_status ON invoices(status, due_date);
CREATE INDEX invoices_customer_status ON invoices(customer_id, status, due_date);
`

// remainsText says how much of a line can still be credited.
func remainsText(n int64) string {
	if n == 1 {
		return "At most 1 remains on this line."
	}
	return "At most " + strconv.FormatInt(max(n, 0), 10) + " remain on this line."
}

// CreditNoteRef is a credit note as its invoice lists it.
type CreditNoteRef struct {
	ID     int64  `json:"id"`
	Number string `json:"number"`
	Date   string `json:"date"`
	Gross  int64  `json:"gross"`
}

func creditNotesOf(db DB, invoice int64) ([]CreditNoteRef, error) {
	rows, err := db.Query(`SELECT id,number,issue_date,gross FROM invoices WHERE credit_of=? ORDER BY id`, invoice)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []CreditNoteRef{}
	for rows.Next() {
		var n CreditNoteRef
		if err := rows.Scan(&n.ID, &n.Number, &n.Date, &n.Gross); err != nil {
			return nil, err
		}
		out = append(out, n)
	}
	return out, rows.Err()
}

// advanceOf is what a customer has paid in advance and not used, in NOK.
func advanceOf(db DB, customer int64) (int64, error) {
	account, err := accountIDByKey(db, "customer_advance")
	if err != nil {
		return 0, err
	}
	var n int64
	err = db.QueryRow(`SELECT COALESCE(SUM(base_credit-base_debit),0) FROM journal_lines WHERE account_id=? AND customer_id=?`, account, customer).Scan(&n)
	return n, err
}

// share is amount*part/whole, rounded half away from zero, without overflow.
func share(amount, part, whole int64) int64 {
	if whole == 0 {
		return 0
	}
	x := new(big.Int).Mul(big.NewInt(amount), big.NewInt(part))
	x.Mul(x, big.NewInt(2))
	half := big.NewInt(whole)
	if (x.Sign() < 0) != (whole < 0) {
		half = big.NewInt(-whole)
	}
	return x.Add(x, half).Quo(x, big.NewInt(2*whole)).Int64()
}

type creditPick struct {
	LineID   int64 `json:"lineId"`
	Quantity int64 `json:"quantity"`
}

// remainingLine is what the credit notes have left of an invoice line.
type remainingLine struct {
	InvoiceLine
	quantity, net, vat int64
}

func remainingLines(db DB, inv *Invoice) (map[int64]*remainingLine, error) {
	out := map[int64]*remainingLine{}
	for _, l := range inv.Lines {
		out[l.ID] = &remainingLine{InvoiceLine: l, quantity: l.Quantity, net: l.Net, vat: l.Vat}
	}
	rows, err := db.Query(`SELECT k.credits_line_id,SUM(k.quantity),SUM(k.net),SUM(k.vat) FROM invoices n JOIN invoice_lines k ON k.invoice_id=n.id
 WHERE n.credit_of=? AND k.credits_line_id IS NOT NULL GROUP BY 1`, inv.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var id, q, net, vat int64
		if err := rows.Scan(&id, &q, &net, &vat); err != nil {
			return nil, err
		}
		if l := out[id]; l != nil {
			l.quantity, l.net, l.vat = l.quantity+q, l.net+net, l.vat+vat
		}
	}
	return out, rows.Err()
}

// creditCore issues a credit note for the lines picked, or for all that remains (picks nil), and
// takes it off the receivable. The last units of a line take the exact rest of its amounts. The
// caller has checked the date and passes the period.
func creditCore(db DB, userID int64, at string, inv *Invoice, date string, period int64, reason string, picks []creditPick) (int64, string, error) {
	left, err := remainingLines(db, inv)
	if err != nil {
		return 0, "", err
	}
	v := fieldErrors{}
	if picks == nil {
		for _, l := range inv.Lines {
			if r := left[l.ID]; r.quantity != 0 || r.net != 0 || r.vat != 0 {
				picks = append(picks, creditPick{l.ID, r.quantity})
			}
		}
	} else {
		taken := map[int64]int64{}
		for i, p := range picks {
			field := "lines." + strconv.Itoa(i) + ".quantity"
			switch l := left[p.LineID]; {
			case l == nil:
				v.add(field, "This line is not on the invoice.")
			case p.Quantity < 0:
				v.add(field, "Enter 0 or more.")
			case p.Quantity > l.quantity-taken[p.LineID]:
				v.add(field, remainsText(l.quantity-taken[p.LineID]))
			}
			taken[p.LineID] += p.Quantity
		}
		none := true
		for _, n := range taken {
			none = none && n == 0
		}
		if none && len(v) == 0 {
			v.add("lines", "Choose at least one line to credit.")
		}
	}
	if e := v.err(); e != nil {
		return 0, "", e
	}
	var lines []InvoiceLine
	var net, vat int64
	for _, p := range picks {
		l := left[p.LineID]
		if p.Quantity == 0 && l.quantity != 0 {
			continue // a line that is left out
		}
		n, t := l.net, l.vat
		if p.Quantity != l.quantity {
			n, t = share(l.Net, p.Quantity, l.Quantity), share(l.Vat, p.Quantity, l.Quantity)
		}
		l.quantity, l.net, l.vat = l.quantity-p.Quantity, l.net-n, l.vat-t
		net, vat = net+n, vat+t
		lines = append(lines, InvoiceLine{Description: l.Description, Quantity: -p.Quantity, UnitPrice: l.UnitPrice, VatBp: l.VatBp, Net: -n, Vat: -t, VatCode: l.VatCode,
			Unit: l.Unit, DiscountBp: l.DiscountBp, ProductID: l.ProductID, AccountID: l.AccountID, creditsLine: l.ID})
	}
	gross := net + vat
	if gross <= 0 {
		return 0, "", fail(409, "notCreditable", "There is nothing left to credit on this invoice.")
	}
	number, err := nextNumber(db, "credit", "CN", 6)
	if err != nil {
		return 0, "", err
	}
	stamp := at
	if stamp == "" {
		stamp = date + "T09:00:00Z"
	}
	res, err := db.Exec(`INSERT INTO invoices(number,kind,customer_id,issue_date,due_date,currency,rate_ppm,status,net,vat,gross,credit_of,note,created_by,created_at,updated_at)
VALUES(?,'credit_note',?,?,?,?,?,'issued',?,?,?,?,?,?,?,?)`, number, inv.CustomerID, date, date, inv.Currency, inv.RatePpm, -net, -vat, -gross, inv.ID, reason, userID, stamp, stamp)
	if err != nil {
		return 0, "", err
	}
	id, _ := res.LastInsertId()
	if err := saveLines(db, id, lines); err != nil {
		return 0, "", err
	}
	entry, release, err := creditEntry(db, userID, at, inv, id, number, date, period, gross)
	if err != nil {
		return 0, "", err
	}
	if _, err := db.Exec(`UPDATE invoices SET entry_id=? WHERE id=?`, entry, id); err != nil {
		return 0, "", err
	}
	_, err = db.Exec(`UPDATE invoices SET status=?,credited_amount=credited_amount+?,base_settled=base_settled+?,version=version+1,updated_at=? WHERE id=?`,
		invoiceStatus(inv.Gross, inv.Fees, inv.Credited+gross, inv.Paid), gross, release, stamp, inv.ID)
	return id, number, err
}

// creditEntry posts a credit note: its sales lines the other way, against the receivable. A rounding
// difference in NOK lands on the last line, as when the invoice was issued.
func creditEntry(db DB, userID int64, at string, inv *Invoice, id int64, number, date string, period, gross int64) (int64, int64, error) {
	ar, err := accountIDByKey(db, "ar")
	if err != nil {
		return 0, 0, err
	}
	sold, err := salesLines(db, id)
	if err != nil {
		return 0, 0, err
	}
	release := releaseFor(inv, gross)
	lines := []postLine{{Account: ar, Credit: gross, BaseCredit: release}}
	rest := release
	for _, l := range sold {
		base := toBase(-l.Credit, inv.RatePpm)
		rest -= base
		lines = append(lines, postLine{Account: l.AccountID, Debit: -l.Credit, BaseDebit: base, VatCode: l.VatCode, VatBase: toBase(-l.vatBase, inv.RatePpm), Generated: l.generated})
	}
	lines[len(lines)-1].BaseDebit += rest
	entry, _, err := postEntry(db, entryHeader{At: at, Date: date, PeriodID: period, Memo: "Credit note " + number + " for " + inv.Number,
		Currency: inv.Currency, RatePpm: inv.RatePpm, Source: "credit_note", SourceID: &id, UserID: userID, CustomerID: inv.CustomerID}, lines)
	return entry, release, err
}

// actionDate checks the date of an action on an invoice; early is the message for a date before it.
func (c *Ctx) actionDate(inv *Invoice, date *string, early string, v fieldErrors) (int64, error) {
	if *date == "" {
		*date = c.today
	}
	period, err := checkPostingDate(c.db, *date, v)
	if err == nil && v["date"] == "" && *date < inv.IssueDate {
		v.add("date", early)
	}
	return period, err
}

func (c *Ctx) pathInvoice() (*Invoice, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return loadInvoice(c.db, id, c.today)
}

func reasonField(v fieldErrors, reason *string, missing string) {
	*reason = strings.TrimSpace(*reason)
	if *reason == "" {
		v.add("reason", missing)
	} else if utf8.RuneCountInString(*reason) > 200 {
		v.add("reason", "Use at most 200 characters.")
	}
}

// creditInvoice issues a credit note for the lines of the body, or for all that remains without
// `lines`. A paid invoice can be credited too: what the customer then has to good is paid back
// with a refund.
func creditInvoice(c *Ctx) (any, error) {
	var in struct {
		Date   string        `json:"date"`
		Reason string        `json:"reason"`
		Lines  *[]creditPick `json:"lines"`
	}
	inv, err := c.pathInvoice()
	if err != nil {
		return nil, err
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if inv.Kind != "invoice" || inv.EntryID == nil || inv.Status == "written_off" || inv.Status == "credited" {
		return nil, fail(409, "notCreditable", "There is nothing left to credit on this invoice.")
	}
	v := fieldErrors{}
	period, err := c.actionDate(inv, &in.Date, "The credit note cannot be dated before the invoice.", v)
	if err != nil {
		return nil, err
	}
	reasonField(v, &in.Reason, "Give a reason for the credit note.")
	if e := v.err(); e != nil {
		return nil, e
	}
	var picks []creditPick
	if in.Lines != nil {
		picks = append([]creditPick{}, *in.Lines...)
	}
	id, number, err := creditCore(c.db, c.user.ID, c.stamp(), inv, in.Date, period, in.Reason, picks)
	if err != nil {
		return nil, err
	}
	if err := c.audit("invoice.credit", "invoice", inv.ID, inv.Number+" credited by "+number+": "+in.Reason); err != nil {
		return nil, err
	}
	if err := c.audit("invoice.issue", "invoice", id, number); err != nil {
		return nil, err
	}
	c.status = 201
	return loadInvoice(c.db, id, c.today)
}

// refundInvoice pays back what the customer has to good on an invoice.
func refundInvoice(c *Ctx) (any, error) {
	var in struct {
		Date          string `json:"date"`
		Amount        int64  `json:"amount"`
		BankAccountID int64  `json:"bankAccountId"`
	}
	inv, err := c.pathInvoice()
	if err != nil {
		return nil, err
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if inv.Kind != "invoice" || inv.Outstanding >= 0 {
		return nil, fail(409, "nothingToRefund", "There is nothing to pay back on this invoice.")
	}
	v := fieldErrors{}
	period, err := c.actionDate(inv, &in.Date, "The refund cannot be dated before the invoice.", v)
	if err != nil {
		return nil, err
	}
	if in.Amount <= 0 {
		v.add("amount", "Enter an amount above zero.")
	} else if in.Amount > -inv.Outstanding {
		v.add("amount", "At most "+moneyText(-inv.Outstanding, inv.Currency)+" can be paid back.")
	}
	bank, err := bankAccountFor(c.db, in.BankAccountID, v)
	if err != nil {
		return nil, err
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	if _, err := settleCore(c.db, c.user.ID, c.stamp(), inv, in.Date, period, -in.Amount, bank, -toBase(in.Amount, inv.RatePpm), nil, "refund"); err != nil {
		return nil, err
	}
	if err := c.audit("invoice.refund", "invoice", inv.ID, inv.Number+": "+minor(in.Amount)+" "+inv.Currency); err != nil {
		return nil, err
	}
	c.status = 201
	return loadInvoice(c.db, inv.ID, c.today)
}

// applyAdvance pays an invoice with money the customer sent before it.
func applyAdvance(c *Ctx) (any, error) {
	var in struct {
		Date   string `json:"date"`
		Amount int64  `json:"amount"`
	}
	inv, err := c.pathInvoice()
	if err != nil {
		return nil, err
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	switch {
	case inv.Kind != "invoice" || inv.Status != "issued":
		return nil, fail(409, "notPayable", "Only an issued, unpaid invoice can take a payment.")
	case inv.Currency != "NOK":
		return nil, fail(409, "notInNok", "Only an invoice in NOK can use an advance.")
	case inv.Advance <= 0:
		return nil, fail(409, "noAdvance", "This customer has no advance.")
	}
	v := fieldErrors{}
	period, err := c.actionDate(inv, &in.Date, "The payment cannot be dated before the invoice.", v)
	if err != nil {
		return nil, err
	}
	if most := min(inv.Advance, inv.Outstanding); in.Amount <= 0 {
		v.add("amount", "Enter an amount above zero.")
	} else if in.Amount > most {
		v.add("amount", "At most "+moneyText(most, "NOK")+" can be used.")
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	account, err := accountIDByKey(c.db, "customer_advance")
	if err != nil {
		return nil, err
	}
	if _, err := settleCore(c.db, c.user.ID, c.stamp(), inv, in.Date, period, in.Amount, account, in.Amount, nil, "advance"); err != nil {
		return nil, err
	}
	if err := c.audit("invoice.advance", "invoice", inv.ID, inv.Number+": "+minor(in.Amount)+" NOK"); err != nil {
		return nil, err
	}
	c.status = 201
	return loadInvoice(c.db, inv.ID, c.today)
}

// writeOffInvoice gives an invoice up: what is owed goes to bad debts, and the VAT in it back
// from the output VAT account under the same code. The status is final.
func writeOffInvoice(c *Ctx) (any, error) {
	var in struct {
		Date   string `json:"date"`
		Reason string `json:"reason"`
	}
	inv, err := c.pathInvoice()
	if err != nil {
		return nil, err
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if inv.Kind != "invoice" || inv.Status != "issued" || inv.Outstanding <= 0 {
		return nil, fail(409, "notOpen", "Only an open invoice can be written off.")
	}
	v := fieldErrors{}
	period, err := c.actionDate(inv, &in.Date, "The write-off cannot be dated before the invoice.", v)
	if err != nil {
		return nil, err
	}
	reasonField(v, &in.Reason, "Give a reason for the write-off.")
	if e := v.err(); e != nil {
		return nil, e
	}
	lines, err := writeOffLines(c.db, inv)
	if err != nil {
		return nil, err
	}
	if _, _, err := postEntry(c.db, entryHeader{At: c.stamp(), Date: in.Date, PeriodID: period, Memo: "Bad debt " + inv.Number + " " + inv.CustomerName + ": " + in.Reason,
		Currency: inv.Currency, RatePpm: inv.RatePpm, Source: "writeoff", SourceID: &inv.ID, UserID: c.user.ID, CustomerID: inv.CustomerID}, lines); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE invoices SET status='written_off',base_settled=base_claim,hold_until='',hold_reason='',version=version+1,updated_at=? WHERE id=?`, c.stamp(), inv.ID); err != nil {
		return nil, err
	}
	if err := c.audit("invoice.writeoff", "invoice", inv.ID, inv.Number+": "+in.Reason); err != nil {
		return nil, err
	}
	return loadInvoice(c.db, inv.ID, c.today)
}

func writeOffLines(db DB, inv *Invoice) ([]postLine, error) {
	ar, err := accountIDByKey(db, "ar")
	if err != nil {
		return nil, err
	}
	loss, err := accountIDByKey(db, "bad_debt")
	if err != nil {
		return nil, err
	}
	left, err := remainingLines(db, inv)
	if err != nil {
		return nil, err
	}
	// Payments cover the invoice before its fees; a fee has no VAT to take back.
	sold := inv.Gross - inv.Credited
	open := max(0, sold-inv.Paid)
	type sum struct{ net, vat int64 }
	byCode := map[string]*sum{}
	var codes []string
	for _, l := range left {
		if byCode[l.VatCode] == nil {
			byCode[l.VatCode] = &sum{}
			codes = append(codes, l.VatCode)
		}
		byCode[l.VatCode].net += l.net
		byCode[l.VatCode].vat += l.vat
	}
	sort.Strings(codes)
	release := inv.BaseClaim - inv.BaseSettle
	bad := postLine{Account: loss, Debit: inv.Outstanding, BaseDebit: release}
	var back []postLine
	for _, code := range codes {
		vat := share(byCode[code].vat, open, sold)
		if vat <= 0 {
			continue
		}
		var account sql.NullInt64
		if err := db.QueryRow(`SELECT account_id FROM vat_codes WHERE code=?`, code).Scan(&account); err != nil || !account.Valid {
			return nil, fail(500, "chartIncomplete", "The VAT code "+code+" has no VAT account.")
		}
		base := toBase(vat, inv.RatePpm)
		bad.Debit, bad.BaseDebit = bad.Debit-vat, bad.BaseDebit-base
		back = append(back, postLine{Account: account.Int64, Debit: vat, BaseDebit: base, VatCode: code, VatBase: toBase(share(byCode[code].net, open, sold), inv.RatePpm), Generated: true})
	}
	return append([]postLine{bad}, append(back, postLine{Account: ar, Credit: inv.Outstanding, BaseCredit: release})...), nil
}
