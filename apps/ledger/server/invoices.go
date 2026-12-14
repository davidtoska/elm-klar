package main

import (
	"database/sql"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

// Well-known account codes the invoicing postings use.
const (
	codeBank       = "1920"
	codeReceivable = "1500"
	codeOutputVat  = "2700"
	codeRevenue    = "3100"
)

func accountIDByCode(db DB, code string) (int64, error) {
	var id int64
	err := db.QueryRow(`SELECT id FROM accounts WHERE code=?`, code).Scan(&id)
	if err == sql.ErrNoRows {
		return 0, fail(500, "chartIncomplete", "The chart of accounts lacks account "+code+".")
	}
	return id, err
}

// InvoiceRow is one row of the invoice list.
type InvoiceRow struct {
	ID           int64  `json:"id"`
	Number       string `json:"number"`
	Kind         string `json:"kind"`
	CustomerID   int64  `json:"customerId"`
	CustomerName string `json:"customerName"`
	IssueDate    string `json:"issueDate"`
	DueDate      string `json:"dueDate"`
	Currency     string `json:"currency"`
	Status       string `json:"status"`
	Net          int64  `json:"net"`
	Vat          int64  `json:"vat"`
	Gross        int64  `json:"gross"`
	Paid         int64  `json:"paid"`
	Outstanding  int64  `json:"outstanding"`
	Overdue      bool   `json:"overdue"`
}

const invoiceColumns = `i.id,COALESCE(i.number,''),i.kind,i.customer_id,c.name,i.issue_date,i.due_date,i.currency,i.status,i.net,i.vat,i.gross,i.paid_amount`
const invoiceFrom = `invoices i JOIN customers c ON c.id=i.customer_id`

func scanInvoiceRow(r interface{ Scan(...any) error }, today string) (InvoiceRow, error) {
	var x InvoiceRow
	err := r.Scan(&x.ID, &x.Number, &x.Kind, &x.CustomerID, &x.CustomerName, &x.IssueDate, &x.DueDate, &x.Currency, &x.Status, &x.Net, &x.Vat, &x.Gross, &x.Paid)
	if x.Kind == "invoice" && x.Status == "issued" {
		x.Outstanding = x.Gross - x.Paid
		x.Overdue = x.DueDate < today
	}
	return x, err
}

func listInvoices(c *Ctx) (any, error) {
	l := &listSpec{
		columns: invoiceColumns,
		from:    invoiceFrom,
		sorts: map[string]string{"number": "COALESCE(i.number,'~')", "issueDate": "i.issue_date", "dueDate": "i.due_date",
			"gross": "i.gross*i.rate_ppm", "customer": "c.name COLLATE NOCASE", "status": "i.status"},
		defaultSort: "issueDate", defaultDir: "desc",
	}
	l.like(c.str("q"), "i.number", "c.name", "i.note")
	c.dateFilter(l, "i.issue_date")
	for param, col := range map[string]string{"status": "i.status", "kind": "i.kind", "currency": "i.currency"} {
		if v := c.str(param); v != "" {
			l.and(col+" = ?", v)
		}
	}
	if id, err := strconv.ParseInt(c.str("customerId"), 10, 64); err == nil {
		l.and("i.customer_id = ?", id)
	}
	if c.str("overdue") == "true" {
		l.and("i.kind='invoice' AND i.status='issued' AND i.due_date < ?", c.today)
	}
	return c.paged(l, func(r *sql.Rows) (any, error) { return scanInvoiceRow(r, c.today) })
}

// InvoiceLine is one priced line.
type InvoiceLine struct {
	Description string `json:"description"`
	Quantity    int64  `json:"quantity"`
	UnitPrice   int64  `json:"unitPrice"`
	VatBp       int    `json:"vatBp"`
	Net         int64  `json:"net"`
	Vat         int64  `json:"vat"`
}

// Payment is money received against an invoice.
type Payment struct {
	ID      int64  `json:"id"`
	Date    string `json:"date"`
	Amount  int64  `json:"amount"`
	By      string `json:"by"`
	BankTxn *int64 `json:"bankTxnId"`
}

// Invoice is the detail view.
type Invoice struct {
	InvoiceRow
	RatePpm    int64         `json:"ratePpm"`
	CreditOf   *int64        `json:"creditOf"`
	CreditedBy *int64        `json:"creditedBy"`
	EntryID    *int64        `json:"entryId"`
	Note       string        `json:"note"`
	Revision   int           `json:"version"`
	CreatedBy  string        `json:"createdBy"`
	CreatedAt  string        `json:"createdAt"`
	Lines      []InvoiceLine `json:"lines"`
	Payments   []Payment     `json:"payments"`
	Trail      []AuditRow    `json:"trail"`
}

func loadInvoice(db DB, id int64, today string) (*Invoice, error) {
	var inv Invoice
	row := db.QueryRow(`SELECT `+invoiceColumns+`,i.rate_ppm,i.credit_of,(SELECT k.id FROM invoices k WHERE k.credit_of=i.id),i.entry_id,i.note,i.version,u.name,i.created_at
FROM `+invoiceFrom+` JOIN users u ON u.id=i.created_by WHERE i.id=?`, id)
	x := &inv.InvoiceRow
	err := row.Scan(&x.ID, &x.Number, &x.Kind, &x.CustomerID, &x.CustomerName, &x.IssueDate, &x.DueDate, &x.Currency, &x.Status, &x.Net, &x.Vat, &x.Gross, &x.Paid,
		&inv.RatePpm, &inv.CreditOf, &inv.CreditedBy, &inv.EntryID, &inv.Note, &inv.Revision, &inv.CreatedBy, &inv.CreatedAt)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That invoice does not exist.")
	}
	if err != nil {
		return nil, err
	}
	if x.Kind == "invoice" && x.Status == "issued" {
		x.Outstanding = x.Gross - x.Paid
		x.Overdue = x.DueDate < today
	}
	rows, err := db.Query(`SELECT description,quantity,unit_price,vat_bp,net,vat FROM invoice_lines WHERE invoice_id=? ORDER BY line_no`, id)
	if err != nil {
		return nil, err
	}
	inv.Lines = []InvoiceLine{}
	for rows.Next() {
		var l InvoiceLine
		if err := rows.Scan(&l.Description, &l.Quantity, &l.UnitPrice, &l.VatBp, &l.Net, &l.Vat); err != nil {
			rows.Close()
			return nil, err
		}
		inv.Lines = append(inv.Lines, l)
	}
	rows.Close()
	prows, err := db.Query(`SELECT p.id,p.pay_date,p.amount,u.name,p.bank_txn_id FROM payments p JOIN users u ON u.id=p.created_by WHERE p.invoice_id=? ORDER BY p.id`, id)
	if err != nil {
		return nil, err
	}
	inv.Payments = []Payment{}
	for prows.Next() {
		var p Payment
		if err := prows.Scan(&p.ID, &p.Date, &p.Amount, &p.By, &p.BankTxn); err != nil {
			prows.Close()
			return nil, err
		}
		inv.Payments = append(inv.Payments, p)
	}
	prows.Close()
	inv.Trail, err = trailOf(db, "invoice", id)
	return &inv, err
}

func getInvoice(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return loadInvoice(c.db, id, c.today)
}

type invoiceLineInput struct {
	Description string `json:"description"`
	Quantity    int64  `json:"quantity"`
	UnitPrice   int64  `json:"unitPrice"`
	VatBp       int    `json:"vatBp"`
}

type invoiceInput struct {
	CustomerID int64              `json:"customerId"`
	IssueDate  string             `json:"issueDate"`
	DueDate    string             `json:"dueDate"`
	Currency   string             `json:"currency"`
	RatePpm    int64              `json:"ratePpm"`
	Note       string             `json:"note"`
	Lines      []invoiceLineInput `json:"lines"`
	Revision   int                `json:"version"`
}

func validVatBp(bp int) bool {
	for _, r := range vatRatesBp {
		if r == bp {
			return true
		}
	}
	return false
}

// priced computes line and invoice totals; VAT is rounded half up per line.
func priced(lines []invoiceLineInput) ([]InvoiceLine, int64, int64) {
	out := make([]InvoiceLine, len(lines))
	var net, vat int64
	for i, l := range lines {
		n := l.Quantity * l.UnitPrice
		v := (n*int64(l.VatBp) + 5000) / 10000
		out[i] = InvoiceLine{Description: strings.TrimSpace(l.Description), Quantity: l.Quantity, UnitPrice: l.UnitPrice, VatBp: l.VatBp, Net: n, Vat: v}
		net += n
		vat += v
	}
	return out, net, vat
}

func (in *invoiceInput) validate(db DB) (fieldErrors, *Customer, error) {
	v := fieldErrors{}
	in.Note = strings.TrimSpace(in.Note)
	var cust *Customer
	if in.CustomerID == 0 {
		v.add("customerId", "Choose a customer.")
	} else {
		var err error
		cust, err = loadCustomer(db, in.CustomerID)
		if p, ok := err.(*Problem); ok && p.Status == 404 {
			v.add("customerId", "That customer does not exist.")
			cust = nil
		} else if err != nil {
			return nil, nil, err
		} else if !cust.Active {
			v.add("customerId", "This customer is inactive.")
		}
	}
	if !validDate(in.IssueDate) {
		v.add("issueDate", "Enter a date as YYYY-MM-DD.")
	}
	if in.DueDate == "" && validDate(in.IssueDate) && cust != nil {
		t, _ := time.Parse("2006-01-02", in.IssueDate)
		in.DueDate = t.AddDate(0, 0, cust.PaymentDays).Format("2006-01-02")
	}
	if !validDate(in.DueDate) {
		v.add("dueDate", "Enter a date as YYYY-MM-DD.")
	} else if validDate(in.IssueDate) && in.DueDate < in.IssueDate {
		v.add("dueDate", "The due date cannot be before the issue date.")
	}
	if !validCurrency(in.Currency) {
		v.add("currency", "Choose a supported currency.")
	}
	if in.Currency == "NOK" {
		in.RatePpm = ppm
	} else if in.RatePpm <= 0 || in.RatePpm > maxRate {
		v.add("ratePpm", "Enter a positive exchange rate to NOK.")
	}
	if utf8.RuneCountInString(in.Note) > 500 {
		v.add("note", "Use at most 500 characters.")
	}
	if len(in.Lines) == 0 {
		v.add("lines", "Add at least one line.")
	}
	if len(in.Lines) > 100 {
		v.add("lines", "An invoice may have at most 100 lines.")
	}
	for i, l := range in.Lines {
		key := func(f string) string { return "lines." + strconv.Itoa(i) + "." + f }
		if strings.TrimSpace(l.Description) == "" {
			v.add(key("description"), "Describe the line.")
		}
		if l.Quantity <= 0 || l.Quantity > 1_000_000 {
			v.add(key("quantity"), "Use a whole quantity from 1 to 1000000.")
		}
		if l.UnitPrice < 0 || l.UnitPrice > maxAmount {
			v.add(key("unitPrice"), "Enter a price that is not negative.")
		}
		if !validVatBp(l.VatBp) {
			v.add(key("vatBp"), "Use 0, 12, 15 or 25 percent.")
		}
	}
	return v, cust, nil
}

func saveLines(db DB, id int64, lines []InvoiceLine) error {
	if _, err := db.Exec(`DELETE FROM invoice_lines WHERE invoice_id=?`, id); err != nil {
		return err
	}
	for i, l := range lines {
		if _, err := db.Exec(`INSERT INTO invoice_lines(invoice_id,line_no,description,quantity,unit_price,vat_bp,net,vat) VALUES(?,?,?,?,?,?,?,?)`,
			id, i+1, l.Description, l.Quantity, l.UnitPrice, l.VatBp, l.Net, l.Vat); err != nil {
			return err
		}
	}
	return nil
}

func createInvoice(c *Ctx) (any, error) {
	var in invoiceInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	v, _, err := in.validate(c.db)
	if err != nil {
		return nil, err
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	lines, net, vat := priced(in.Lines)
	res, err := c.db.Exec(`INSERT INTO invoices(kind,customer_id,issue_date,due_date,currency,rate_ppm,status,net,vat,gross,note,created_by,created_at,updated_at)
VALUES('invoice',?,?,?,?,?,'draft',?,?,?,?,?,?,?)`, in.CustomerID, in.IssueDate, in.DueDate, in.Currency, in.RatePpm, net, vat, net+vat, in.Note, c.user.ID, c.stamp(), c.stamp())
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := saveLines(c.db, id, lines); err != nil {
		return nil, err
	}
	if err := c.audit("invoice.draft", "invoice", id, "draft for customer "+strconv.FormatInt(in.CustomerID, 10)); err != nil {
		return nil, err
	}
	c.status = 201
	return loadInvoice(c.db, id, c.today)
}

func updateInvoice(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in invoiceInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := loadInvoice(c.db, id, c.today)
	if err != nil {
		return nil, err
	}
	if cur.Status != "draft" {
		return nil, fail(409, "notDraft", "Only a draft invoice can be edited.")
	}
	if in.Revision != cur.Revision {
		p := fail(409, "conflict", "Someone else changed this draft. Review their version before saving.").(*Problem)
		p.Current = cur
		return nil, p
	}
	v, _, err := in.validate(c.db)
	if err != nil {
		return nil, err
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	lines, net, vat := priced(in.Lines)
	if _, err := c.db.Exec(`UPDATE invoices SET customer_id=?,issue_date=?,due_date=?,currency=?,rate_ppm=?,net=?,vat=?,gross=?,note=?,version=version+1,updated_at=? WHERE id=?`,
		in.CustomerID, in.IssueDate, in.DueDate, in.Currency, in.RatePpm, net, vat, net+vat, in.Note, c.stamp(), id); err != nil {
		return nil, err
	}
	if err := saveLines(c.db, id, lines); err != nil {
		return nil, err
	}
	if err := c.audit("invoice.update", "invoice", id, "draft edited"); err != nil {
		return nil, err
	}
	return loadInvoice(c.db, id, c.today)
}

func deleteInvoice(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	cur, err := loadInvoice(c.db, id, c.today)
	if err != nil {
		return nil, err
	}
	if cur.Status != "draft" {
		return nil, fail(409, "notDraft", "Only a draft invoice can be deleted. Issued invoices are credited instead.")
	}
	if _, err := c.db.Exec(`DELETE FROM invoice_lines WHERE invoice_id=?`, id); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`DELETE FROM invoices WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.audit("invoice.delete", "invoice", id, "draft deleted"); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true}, nil
}

// issueInvoice numbers a draft and posts its receivable, revenue and VAT.
func issueInvoice(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	inv, err := loadInvoice(c.db, id, c.today)
	if err != nil {
		return nil, err
	}
	if inv.Status != "draft" {
		return nil, fail(409, "notDraft", "This invoice is already issued.")
	}
	v := fieldErrors{}
	tmp := fieldErrors{}
	period, err := checkPostingDate(c.db, inv.IssueDate, tmp)
	if err != nil {
		return nil, err
	}
	if m, bad := tmp["date"]; bad {
		v.add("issueDate", m)
	}
	if len(inv.Lines) == 0 {
		v.add("lines", "Add at least one line before issuing.")
	}
	if inv.Gross <= 0 {
		v.add("lines", "An invoice to issue must have a positive total.")
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	number, err := nextNumber(c.db, "invoice", "INV", 6)
	if err != nil {
		return nil, err
	}
	ar, err := accountIDByCode(c.db, codeReceivable)
	if err != nil {
		return nil, err
	}
	rev, err := accountIDByCode(c.db, codeRevenue)
	if err != nil {
		return nil, err
	}
	lines := []lineInput{{AccountID: ar, Debit: inv.Gross}, {AccountID: rev, Credit: inv.Net}}
	if inv.Vat > 0 {
		vatAcc, err := accountIDByCode(c.db, codeOutputVat)
		if err != nil {
			return nil, err
		}
		lines = append(lines, lineInput{AccountID: vatAcc, Credit: inv.Vat})
	}
	entryID, _, err := postEntry(c.db, entryHeader{At: c.stamp(), Date: inv.IssueDate, PeriodID: period, Memo: "Invoice " + number + " " + inv.CustomerName,
		Currency: inv.Currency, RatePpm: inv.RatePpm, Source: "invoice", SourceID: &id, UserID: c.user.ID}, baseLines(lines, inv.RatePpm))
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE invoices SET number=?,status='issued',entry_id=?,version=version+1,updated_at=? WHERE id=?`, number, entryID, c.stamp(), id); err != nil {
		return nil, err
	}
	if err := c.audit("invoice.issue", "invoice", id, number); err != nil {
		return nil, err
	}
	return loadInvoice(c.db, id, c.today)
}

// creditInvoice issues a full credit note against an unpaid issued invoice.
func creditInvoice(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		Date   string `json:"date"`
		Reason string `json:"reason"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	inv, err := loadInvoice(c.db, id, c.today)
	if err != nil {
		return nil, err
	}
	if inv.Kind != "invoice" || inv.Status != "issued" || inv.Paid != 0 {
		return nil, fail(409, "notCreditable", "Only an issued invoice without payments can be credited in full.")
	}
	if in.Date == "" {
		in.Date = c.today
	}
	v := fieldErrors{}
	period, err := checkPostingDate(c.db, in.Date, v)
	if err != nil {
		return nil, err
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Reason == "" {
		v.add("reason", "Give a reason for the credit note.")
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	number, err := nextNumber(c.db, "credit", "CN", 6)
	if err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`INSERT INTO invoices(number,kind,customer_id,issue_date,due_date,currency,rate_ppm,status,net,vat,gross,credit_of,note,created_by,created_at,updated_at)
VALUES(?,'credit_note',?,?,?,?,?,'issued',?,?,?,?,?,?,?,?)`, number, inv.CustomerID, in.Date, in.Date, inv.Currency, inv.RatePpm, -inv.Net, -inv.Vat, -inv.Gross, id, in.Reason, c.user.ID, c.stamp(), c.stamp())
	if err != nil {
		return nil, err
	}
	cid, _ := res.LastInsertId()
	neg := make([]InvoiceLine, len(inv.Lines))
	for i, l := range inv.Lines {
		neg[i] = InvoiceLine{Description: l.Description, Quantity: -l.Quantity, UnitPrice: l.UnitPrice, VatBp: l.VatBp, Net: -l.Net, Vat: -l.Vat}
	}
	if err := saveLines(c.db, cid, neg); err != nil {
		return nil, err
	}
	orig, err := loadEntry(c.db, *inv.EntryID)
	if err != nil {
		return nil, err
	}
	mirror := make([]postLine, len(orig.Rows))
	for i, l := range orig.Rows {
		mirror[i] = postLine{Account: l.AccountID, Debit: l.Credit, Credit: l.Debit, BaseDebit: l.BaseCredit, BaseCredit: l.BaseDebit}
	}
	entryID, _, err := postEntry(c.db, entryHeader{At: c.stamp(), Date: in.Date, PeriodID: period, Memo: "Credit note " + number + " for " + inv.Number,
		Currency: inv.Currency, RatePpm: inv.RatePpm, Source: "credit_note", SourceID: &cid, UserID: c.user.ID}, mirror)
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE invoices SET entry_id=? WHERE id=?`, entryID, cid); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE invoices SET status='credited',version=version+1,updated_at=? WHERE id=?`, c.stamp(), id); err != nil {
		return nil, err
	}
	if err := c.audit("invoice.credit", "invoice", id, inv.Number+" credited by "+number+": "+in.Reason); err != nil {
		return nil, err
	}
	if err := c.audit("invoice.issue", "invoice", cid, number); err != nil {
		return nil, err
	}
	c.status = 201
	return loadInvoice(c.db, cid, c.today)
}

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
	bank, err := accountIDByCode(c.db, codeBank)
	if err != nil {
		return 0, err
	}
	ar, err := accountIDByCode(c.db, codeReceivable)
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
		Currency: inv.Currency, RatePpm: inv.RatePpm, Source: "payment", SourceID: &pid, UserID: c.user.ID},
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

// BankRow is one imported bank transaction.
type BankRow struct {
	ID          int64  `json:"id"`
	Date        string `json:"date"`
	Description string `json:"description"`
	Reference   string `json:"reference"`
	Amount      int64  `json:"amount"`
	Currency    string `json:"currency"`
	PaymentID   *int64 `json:"paymentId"`
	Suggested   *int64 `json:"suggestedInvoiceId"`
}

func listBank(c *Ctx) (any, error) {
	l := &listSpec{
		columns: `b.id,b.txn_date,b.description,b.reference,b.amount,b.currency,b.payment_id,
 (SELECT i.id FROM invoices i WHERE b.payment_id IS NULL AND i.status='issued' AND i.kind='invoice' AND b.reference LIKE '%' || i.number || '%' LIMIT 1)`,
		from:        `bank_transactions b`,
		sorts:       map[string]string{"date": "b.txn_date", "amount": "b.amount", "description": "b.description COLLATE NOCASE"},
		defaultSort: "date", defaultDir: "desc",
	}
	l.like(c.str("q"), "b.description", "b.reference")
	c.dateFilter(l, "b.txn_date")
	switch c.str("reconciled") {
	case "true":
		l.and("b.payment_id IS NOT NULL")
	case "false":
		l.and("b.payment_id IS NULL")
	}
	return c.paged(l, func(r *sql.Rows) (any, error) {
		var b BankRow
		err := r.Scan(&b.ID, &b.Date, &b.Description, &b.Reference, &b.Amount, &b.Currency, &b.PaymentID, &b.Suggested)
		return b, err
	})
}

// reconcileBank matches a bank transaction to an invoice and registers the payment.
func reconcileBank(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		InvoiceID int64 `json:"invoiceId"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var b BankRow
	err = c.db.QueryRow(`SELECT id,txn_date,description,reference,amount,currency,payment_id FROM bank_transactions WHERE id=?`, id).
		Scan(&b.ID, &b.Date, &b.Description, &b.Reference, &b.Amount, &b.Currency, &b.PaymentID)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That bank transaction does not exist.")
	}
	if err != nil {
		return nil, err
	}
	if b.PaymentID != nil {
		return nil, fail(409, "alreadyReconciled", "This bank transaction is already matched.")
	}
	v := fieldErrors{}
	var inv *Invoice
	if in.InvoiceID == 0 {
		v.add("invoiceId", "Choose an invoice to match.")
	} else if inv, err = loadInvoice(c.db, in.InvoiceID, c.today); err != nil {
		if p, ok := err.(*Problem); ok && p.Status == 404 {
			v.add("invoiceId", "That invoice does not exist.")
		} else {
			return nil, err
		}
	} else if inv.Currency != b.Currency {
		v.add("invoiceId", "The invoice currency ("+inv.Currency+") differs from the bank transaction ("+b.Currency+").")
	} else if b.Amount <= 0 {
		v.add("invoiceId", "Only incoming money can be matched to an invoice.")
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	if _, err := registerPayment(c, inv, b.Date, b.Amount, &id, "invoiceId"); err != nil {
		if p, ok := err.(*Problem); ok && p.Code == "validation" {
			if m, has := p.Fields["amount"]; has {
				p.Fields = map[string]string{"invoiceId": "The bank amount does not fit: " + m}
			}
		}
		return nil, err
	}
	c.status = 201
	return map[string]any{"bankTxnId": id, "invoice": mustInvoice(c, in.InvoiceID)}, nil
}

func mustInvoice(c *Ctx, id int64) *Invoice {
	inv, _ := loadInvoice(c.db, id, c.today)
	return inv
}
