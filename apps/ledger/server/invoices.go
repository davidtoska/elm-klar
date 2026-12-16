package main

import (
	"database/sql"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Well-known account codes the invoicing postings use.
const (
	codeBank      = "1920"
	codeOutputVat = "2700"
	codeRevenue   = "3100"
)

// accountIDByKey finds a system account by its system_key (plan section 3.1): handlers never
// look the accounts they post to up by code.
func accountIDByKey(db DB, key string) (int64, error) {
	var id int64
	err := db.QueryRow(`SELECT id FROM accounts WHERE system_key=?`, key).Scan(&id)
	if err == sql.ErrNoRows {
		return 0, fail(500, "chartIncomplete", "The chart of accounts lacks the system account "+key+".")
	}
	return id, err
}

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
	return c.paged(invoiceList(c), func(r *sql.Rows) (any, error) { return scanInvoiceRow(r, c.today) })
}

// invoiceList is the list's builder; the list, the export and "all matching" in bulk issue use it.
func invoiceList(c *Ctx) *klar.List {
	l := &klar.List{
		Columns: invoiceColumns,
		From:    invoiceFrom,
		Sorts: map[string]string{"number": "COALESCE(i.number,'~')", "issueDate": "i.issue_date", "dueDate": "i.due_date",
			"gross": "i.gross*i.rate_ppm", "customer": "c.name COLLATE NOCASE", "status": "i.status"},
		Sort: "issueDate", Desc: true, Key: "i.id",
	}
	searchWithAmount(l, c.str("q"), "i.gross", "i.number", "c.name", "i.note")
	c.dateFilter(l, "i.issue_date")
	if c.oneOf("status", "draft", "issued", "paid", "credited") {
		l.Where("i.status = ?", c.str("status"))
	}
	if c.oneOf("kind", "invoice", "credit_note") {
		l.Where("i.kind = ?", c.str("kind"))
	}
	if c.oneOf("currency", currencies...) {
		l.Where("i.currency = ?", c.str("currency"))
	}
	if id, err := strconv.ParseInt(c.str("customerId"), 10, 64); err == nil {
		l.Where("i.customer_id = ?", id)
	}
	if c.oneOf("overdue", "true", "false") && c.str("overdue") == "true" {
		l.Where("i.kind='invoice' AND i.status='issued' AND i.due_date < ?", c.today)
	}
	// dueFrom and dueTo: the open invoices due in that range (a bar of the dashboard's aged chart).
	if validDate(c.str("dueFrom")) || validDate(c.str("dueTo")) {
		l.Where("i.kind='invoice' AND i.status='issued'")
		if validDate(c.str("dueFrom")) {
			l.Where("i.due_date >= ?", c.str("dueFrom"))
		}
		if validDate(c.str("dueTo")) {
			l.Where("i.due_date <= ?", c.str("dueTo"))
		}
	}
	if c.oneOf("author", "me") {
		l.Where("i.created_by = ?", c.user.ID)
	}
	return l
}

// InvoiceLine is one priced line.
type InvoiceLine struct {
	Description string `json:"description"`
	Quantity    int64  `json:"quantity"`
	UnitPrice   int64  `json:"unitPrice"`
	VatBp       int    `json:"vatBp"`
	Net         int64  `json:"net"`
	Vat         int64  `json:"vat"`
	VatCode     string `json:"vatCode"`
	Unit        string `json:"unit"`
	DiscountBp  int    `json:"discountBp"`
	ProductID   *int64 `json:"productId"`
	AccountID   *int64 `json:"accountId"`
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
	Kid        string        `json:"kid"`
	BaseClaim  int64         `json:"baseClaim"`
	BaseSettle int64         `json:"baseSettled"`
	Reference  string        `json:"customerNumber"`
	CreditOfNo string        `json:"creditOfNumber"`
	Lines      []InvoiceLine `json:"lines"`
	Payments   []Payment     `json:"payments"`
	Trail      []AuditRow    `json:"trail"`
	Warnings   []string      `json:"warnings,omitempty"`
}

func loadInvoice(db DB, id int64, today string) (*Invoice, error) {
	var inv Invoice
	row := db.QueryRow(`SELECT `+invoiceColumns+`,i.rate_ppm,i.credit_of,(SELECT k.id FROM invoices k WHERE k.credit_of=i.id),i.entry_id,i.note,i.version,u.name,i.created_at,i.kid,i.base_claim,i.base_settled,c.number,COALESCE((SELECT o.number FROM invoices o WHERE o.id=i.credit_of),'')
FROM `+invoiceFrom+` JOIN users u ON u.id=i.created_by WHERE i.id=?`, id)
	x := &inv.InvoiceRow
	err := row.Scan(&x.ID, &x.Number, &x.Kind, &x.CustomerID, &x.CustomerName, &x.IssueDate, &x.DueDate, &x.Currency, &x.Status, &x.Net, &x.Vat, &x.Gross, &x.Paid,
		&inv.RatePpm, &inv.CreditOf, &inv.CreditedBy, &inv.EntryID, &inv.Note, &inv.Revision, &inv.CreatedBy, &inv.CreatedAt,
		&inv.Kid, &inv.BaseClaim, &inv.BaseSettle, &inv.Reference, &inv.CreditOfNo)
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
	if inv.Kid == "" && x.Kind == "invoice" && x.Number != "" {
		inv.Kid = kidFor(inv.Reference, x.Number)
	}
	rows, err := db.Query(`SELECT description,quantity,unit_price,vat_bp,net,vat,vat_code,unit,discount_bp,product_id,account_id FROM invoice_lines WHERE invoice_id=? ORDER BY line_no`, id)
	if err != nil {
		return nil, err
	}
	inv.Lines = []InvoiceLine{}
	for rows.Next() {
		var l InvoiceLine
		if err := rows.Scan(&l.Description, &l.Quantity, &l.UnitPrice, &l.VatBp, &l.Net, &l.Vat, &l.VatCode, &l.Unit, &l.DiscountBp, &l.ProductID, &l.AccountID); err != nil {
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
	CustomerID int64    `json:"customerId"`
	IssueDate  string   `json:"issueDate"`
	DueDate    string   `json:"dueDate"`
	Currency   string   `json:"currency"`
	RatePpm    int64    `json:"ratePpm"`
	Note       string   `json:"note"`
	Lines      []lineIn `json:"lines"`
	Revision   int      `json:"version"`
}

func validVatBp(bp int) bool {
	for _, r := range vatRatesBp {
		if r == bp {
			return true
		}
	}
	return false
}

// vatCodeForBp is the VAT code a line without a product carries: the plan's backfill of
// vat_bp (2500 to 3, 1500 to 31, 1200 to 33, else 5).
func vatCodeForBp(bp int) string {
	switch bp {
	case 2500:
		return "3"
	case 1500:
		return "31"
	case 1200:
		return "33"
	}
	return "5"
}

// priced computes the totals of lines that only carry a rate in basis points (the seed and
// the tests): no product, no discount.
func priced(lines []invoiceLineInput) ([]InvoiceLine, int64, int64) {
	rs := make([]resolvedLine, len(lines))
	for i, l := range lines {
		rs[i] = resolvedLine{Description: l.Description, Quantity: l.Quantity, UnitPrice: l.UnitPrice, VatBp: l.VatBp, VatCode: vatCodeForBp(l.VatBp)}
	}
	return priceLines(rs)
}

// priceLines computes line and invoice totals. A line's net is quantity times price less the
// discount, rounded half up. VAT is computed per rate group on the sum of the line nets and
// spread over the lines of the group by largest remainder (plan 3.4), so the invoice total is
// what the customer recomputes.
func priceLines(lines []resolvedLine) ([]InvoiceLine, int64, int64) {
	out := make([]InvoiceLine, len(lines))
	var net, vat int64
	groupNet := map[int]int64{}
	for i, l := range lines {
		n := (l.Quantity*l.UnitPrice*int64(10000-l.DiscountBp) + 5000) / 10000
		out[i] = InvoiceLine{Description: strings.TrimSpace(l.Description), Quantity: l.Quantity, UnitPrice: l.UnitPrice, VatBp: l.VatBp, Net: n, VatCode: l.VatCode,
			Unit: l.Unit, DiscountBp: l.DiscountBp, ProductID: l.ProductID}
		if l.AccountID != 0 {
			acc := l.AccountID
			out[i].AccountID = &acc
		}
		net += n
		groupNet[l.VatBp] += n
	}
	for bp, sum := range groupNet {
		total := (sum*int64(bp) + 5000) / 10000
		var idx []int
		var floors int64
		rem := map[int]int64{}
		for i := range out {
			if out[i].VatBp != bp {
				continue
			}
			x := out[i].Net * int64(bp)
			out[i].Vat = x / 10000
			rem[i] = x % 10000
			floors += out[i].Vat
			idx = append(idx, i)
		}
		sort.SliceStable(idx, func(a, b int) bool { return rem[idx[a]] > rem[idx[b]] })
		for k := int64(0); k < total-floors && int(k) < len(idx); k++ {
			out[idx[k]].Vat++
		}
		vat += total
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
		cust, err = loadCustomer(db, "0000-00-00", in.CustomerID)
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
	return v, cust, nil
}

func saveLines(db DB, id int64, lines []InvoiceLine) error {
	if _, err := db.Exec(`DELETE FROM invoice_lines WHERE invoice_id=?`, id); err != nil {
		return err
	}
	for i, l := range lines {
		code := l.VatCode
		if code == "" {
			code = vatCodeForBp(l.VatBp)
		}
		if _, err := db.Exec(`INSERT INTO invoice_lines(invoice_id,line_no,description,quantity,unit_price,vat_bp,net,vat,vat_code,unit,discount_bp,product_id,account_id)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,COALESCE(?,(SELECT id FROM accounts WHERE code=?)))`,
			id, i+1, l.Description, l.Quantity, l.UnitPrice, l.VatBp, l.Net, l.Vat, code, l.Unit, l.DiscountBp, l.ProductID, l.AccountID, codeRevenue); err != nil {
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
	v, cust, err := in.validate(c.db)
	if err != nil {
		return nil, err
	}
	resolved, warnings, err := resolveLines(c, in.Lines, cust, v)
	if err != nil {
		return nil, err
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	lines, net, vat := priceLines(resolved)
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
	return withWarnings(loadInvoice(c.db, id, c.today))(warnings)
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
	if c.user.Role == "sales" && !ownDraft(c.db, id, c.user.ID) {
		return nil, fail(403, "notYours", "A sales user edits only their own drafts.")
	}
	if in.Revision != cur.Revision {
		p := fail(409, "conflict", "Someone else changed this draft. Review their version before saving.").(*Problem)
		p.Current = cur
		return nil, p
	}
	v, cust, err := in.validate(c.db)
	if err != nil {
		return nil, err
	}
	resolved, warnings, err := resolveLines(c, in.Lines, cust, v)
	if err != nil {
		return nil, err
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	lines, net, vat := priceLines(resolved)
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
	return withWarnings(loadInvoice(c.db, id, c.today))(warnings)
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
	if c.user.Role == "sales" && !ownDraft(c.db, id, c.user.ID) {
		return nil, fail(403, "notYours", "A sales user deletes only their own drafts.")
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
	number, err := issueCore(c.db, c.user.ID, c.stamp(), inv, period)
	if err != nil {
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
		neg[i] = InvoiceLine{Description: l.Description, Quantity: -l.Quantity, UnitPrice: l.UnitPrice, VatBp: l.VatBp, Net: -l.Net, Vat: -l.Vat, VatCode: l.VatCode,
			Unit: l.Unit, DiscountBp: l.DiscountBp, ProductID: l.ProductID, AccountID: l.AccountID}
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
		Currency: inv.Currency, RatePpm: inv.RatePpm, Source: "credit_note", SourceID: &cid, UserID: c.user.ID, CustomerID: inv.CustomerID}, mirror)
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE invoices SET entry_id=? WHERE id=?`, entryID, cid); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE invoices SET status='credited',base_settled=base_claim,version=version+1,updated_at=? WHERE id=?`, c.stamp(), id); err != nil {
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

func mustInvoice(c *Ctx, id int64) *Invoice {
	inv, _ := loadInvoice(c.db, id, c.today)
	return inv
}
