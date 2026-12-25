package main

// Fees (S30): the invoice as it is read. An invoice has one currency, every amount is a whole number of
// its minor unit, and amounts of two currencies are never added. The status after issue is derived
// from the payments (3.2), "overdue" from the due date.

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"errors"
	"fmt"
	"strconv"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

var invoiceStatuses = []string{"draft", "issued", "partly_paid", "paid", "credited", "void"}
var feeCurrencies = []string{"NOK", "EUR"}

// openSQL is what remains to be paid: nothing on a draft, a paid, a credited or a void invoice.
const openSQL = `CASE WHEN i.status IN ('issued','partly_paid') THEN i.total_minor-i.credited_minor-i.paid_minor ELSE 0 END`

const invoiceFrom = `invoices i JOIN students s ON s.id=i.student_id JOIN guardians g ON g.id=i.guardian_id LEFT JOIN terms t ON t.id=i.term_id`

const invoiceColumns = `i.id,i.version,COALESCE(i.number,''),COALESCE(i.kid,''),i.student_id,s.first_name||' '||s.last_name,s.number,
	i.guardian_id,g.first_name||' '||g.last_name,i.term_id,COALESCE(t.name,''),i.kind,i.status,i.issued_on,i.due_on,i.currency,
	i.total_minor,i.paid_minor,i.credited_minor,` + openSQL + `,i.note,i.void_reason,
	i.reminder_level,i.last_reminded_on,i.credits_invoice_id,COALESCE((SELECT o.number FROM invoices o WHERE o.id=i.credits_invoice_id),'')`

type invoice struct {
	ID             int64   `json:"id"`
	Version        int64   `json:"version"`
	Number         string  `json:"number"`
	KID            string  `json:"kid"`
	StudentID      int64   `json:"studentId"`
	Student        string  `json:"student"`
	StudentNumber  string  `json:"studentNumber"`
	GuardianID     int64   `json:"guardianId"`
	Guardian       string  `json:"guardian"`
	TermID         *int64  `json:"termId"`
	Term           string  `json:"term"`
	Kind           string  `json:"kind"`
	Status         string  `json:"status"`
	IssuedOn       *string `json:"issuedOn"`
	DueOn          *string `json:"dueOn"`
	Currency       string  `json:"currency"`
	Total          int64   `json:"totalMinor"`
	Paid           int64   `json:"paidMinor"`
	Credited       int64   `json:"creditedMinor"`
	Balance        int64   `json:"balanceMinor"`
	Note           string  `json:"note"`
	VoidReason     string  `json:"voidReason"`
	Overdue        bool    `json:"overdue"`
	ReminderLevel  int64   `json:"reminderLevel"`
	LastRemindedOn *string `json:"lastRemindedOn"`
	CreditsID      *int64  `json:"creditsId"`
	CreditsNumber  string  `json:"creditsNumber"`
}

func scanInvoice(row interface{ Scan(...any) error }, today string) (v invoice, err error) {
	err = row.Scan(&v.ID, &v.Version, &v.Number, &v.KID, &v.StudentID, &v.Student, &v.StudentNumber, &v.GuardianID, &v.Guardian, &v.TermID,
		&v.Term, &v.Kind, &v.Status, &v.IssuedOn, &v.DueOn, &v.Currency, &v.Total, &v.Paid, &v.Credited, &v.Balance, &v.Note, &v.VoidReason,
		&v.ReminderLevel, &v.LastRemindedOn, &v.CreditsID, &v.CreditsNumber)
	v.Overdue = v.Balance > 0 && v.DueOn != nil && *v.DueOn < today
	return v, err
}

func (c *Ctx) loadInvoice(id int64) (invoice, error) {
	v, err := scanInvoice(c.DB.QueryRow(`SELECT `+invoiceColumns+` FROM `+invoiceFrom+` WHERE i.id=?`, id), schoolDate(c.Now()))
	if errors.Is(err, sql.ErrNoRows) {
		return v, c.NotFound()
	}
	return v, err
}

// kidOf is the payment reference of an invoice number: its digits and a MOD10 (Luhn) check digit.
func kidOf(number string) string {
	digits := ""
	for _, r := range number {
		if r >= '0' && r <= '9' {
			digits += string(r)
		}
	}
	sum := 0
	for i := range digits {
		d := int(digits[len(digits)-1-i] - '0')
		if i%2 == 0 {
			if d *= 2; d > 9 {
				d -= 9
			}
		}
		sum += d
	}
	return digits + strconv.Itoa((10-sum%10)%10)
}

// invoiceStatus derives the status of an issued invoice (3.2).
func invoiceStatus(total, credited, paid int64) string {
	open := total - credited
	switch {
	case credited > 0 && credited == total && paid == 0:
		return "credited"
	case paid >= open:
		return "paid"
	case paid == 0:
		return "issued"
	default:
		return "partly_paid"
	}
}

func (c *Ctx) invoicesSpec() (*klar.List, error) {
	l := &klar.List{
		Columns: invoiceColumns, From: invoiceFrom,
		Sorts: map[string]string{"number": "COALESCE(i.number,'')", "student": "s.sort_name", "dueOn": "COALESCE(i.due_on,'')",
			"total": "i.total_minor", "balance": openSQL, "status": "i.status"},
		Sort: "number", Desc: true, Key: "i.id",
	}
	statuses, err := c.Values("status", invoiceStatuses...)
	if err != nil {
		return nil, err
	}
	klar.In(l, "i.status", statuses)
	currencies, err := c.Values("currency", feeCurrencies...)
	if err != nil {
		return nil, err
	}
	klar.In(l, "i.currency", currencies)
	for param, column := range map[string]string{"term": "i.term_id", "yearLevel": "s.year_level", "student": "i.student_id", "guardian": "i.guardian_id"} {
		ids, err := c.Ints(param)
		if err != nil {
			return nil, err
		}
		klar.In(l, column, ids)
	}
	overdue, err := c.Bool("overdue")
	if err != nil {
		return nil, err
	}
	if overdue != nil {
		is := "0"
		if *overdue {
			is = "1"
		}
		l.Where(`(`+openSQL+`>0 AND i.due_on<?)=`+is, schoolDate(c.Now()))
	}
	c.searchPeople(l, "i.number", "i.kid", "s.first_name", "s.last_name", "g.first_name", "g.last_name")
	return l, nil
}

// invoicesList answers a page and the totals per currency of every match, not of the page. A void
// invoice asks for nothing, so its amount is in no total.
func (s *Server) invoicesList(c *Ctx) (any, error) {
	l, err := c.invoicesSpec()
	if err != nil {
		return nil, err
	}
	today := schoolDate(c.Now())
	page, err := c.Page(l, func(rows *sql.Rows) (any, error) { return scanInvoice(rows, today) })
	if err != nil {
		return nil, err
	}
	totals := map[string][2]int64{}
	if _, err = c.All(l, maxExportRows, func(rows *sql.Rows) error {
		v, err := scanInvoice(rows, today)
		if t := totals[v.Currency]; v.Status != "void" {
			totals[v.Currency] = [2]int64{t[0] + v.Total, t[1] + v.Balance}
		}
		return err
	}); err != nil {
		return nil, err
	}
	list := []map[string]any{}
	for _, currency := range feeCurrencies {
		if t, ok := totals[currency]; ok {
			list = append(list, map[string]any{"currency": currency, "totalMinor": t[0], "balanceMinor": t[1]})
		}
	}
	return map[string]any{"items": page.Items, "total": page.Total, "page": page.Page, "pageSize": page.PageSize, "totals": list}, nil
}

// minor writes an amount for a file: whole digits, a dot and two decimals.
func minor(v int64) string {
	sign := ""
	if v < 0 {
		sign, v = "-", -v
	}
	return fmt.Sprintf("%s%d.%02d", sign, v/100, v%100)
}

// sum is an amount in both languages, English first.
func sum(v int64, currency string) (en, nb string) {
	text := minor(v) + " " + currency
	return sumText(0, text), sumText(1, text)
}

// onlyOpen is the message for an amount above what an invoice has open.
func onlyOpen(v invoice) (en, nb string) {
	en, nb = sum(v.Balance, v.Currency)
	return "Only " + en + " is open on this invoice.", "Bare " + nb + " står åpent på fakturaen."
}

func (s *Server) invoicesCSV(c *Ctx) (any, error) {
	l, err := c.invoicesSpec()
	if err != nil {
		return nil, err
	}
	today := schoolDate(c.Now())
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	_ = w.Write([]string{c.Say("Number", "Nummer"), "KID", c.Say("Student", "Elev"), c.Say("Payer", "Betaler"), c.Say("Status", "Status"),
		c.Say("Issued", "Utstedt"), c.Say("Due", "Forfall"), c.Say("Currency", "Valuta"), c.Say("Total", "Beløp"), c.Say("Paid", "Betalt"), c.Say("Balance", "Rest")})
	n, err := c.All(l, maxExportRows, func(rows *sql.Rows) error {
		v, err := scanInvoice(rows, today)
		if err != nil {
			return err
		}
		return w.Write([]string{v.Number, v.KID, formulaGuard(v.Student), formulaGuard(v.Guardian), v.Status, deref(v.IssuedOn), deref(v.DueOn), v.Currency, minor(v.Total), minor(v.Paid), minor(v.Balance)})
	})
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "invoice", 0, "Exported "+plural(n, "invoice", "invoices")+" as CSV", nil); err != nil {
		return nil, err
	}
	w.Flush()
	return klar.File{Name: "campus-invoices-" + today + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}

type invoiceParts struct {
	invoice
	Lines    any       `json:"lines"`
	Payments []payment `json:"payments"`
	Credits  any       `json:"credits"`
	Trail    any       `json:"trail"`
}

// invoiceView is the invoice with its lines, its payments, its credit notes and its trail.
func (c *Ctx) invoiceView(id int64) (any, error) {
	v, err := c.loadInvoice(id)
	if err != nil {
		return nil, err
	}
	return c.invoiceParts(v)
}

func (c *Ctx) invoiceParts(v invoice) (*invoiceParts, error) {
	id := v.ID
	lines, err := rowsToList(c.DB, `SELECT id,fee_item_id,description,quantity,unit_minor,amount_minor FROM invoice_lines WHERE invoice_id=? ORDER BY position,id`,
		[]string{"id", "feeItemId", "description", "quantity", "unitMinor", "amountMinor"}, id)
	if err != nil {
		return nil, err
	}
	payments, err := c.paymentsOf(`p.invoice_id=?`, id)
	if err != nil {
		return nil, err
	}
	credits, err := rowsToList(c.DB, `SELECT id,number,issued_on,-total_minor,note FROM invoices WHERE credits_invoice_id=? ORDER BY id`, []string{"id", "number", "issuedOn", "amountMinor", "reason"}, id)
	if err != nil {
		return nil, err
	}
	trail, err := c.trailOf("invoice", id)
	if err != nil {
		return nil, err
	}
	return &invoiceParts{v, lines, payments, credits, trail}, nil
}

func (s *Server) invoiceGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	return c.invoiceView(id)
}

const paymentColumns = `p.id,p.invoice_id,i.number,s.first_name||' '||s.last_name,p.received_on,p.amount_minor,p.currency,p.method,p.reference,
	COALESCE(u.name,''),p.reversed_at IS NOT NULL,p.reverse_reason`
const paymentFrom = `payments p JOIN invoices i ON i.id=p.invoice_id JOIN students s ON s.id=i.student_id LEFT JOIN users u ON u.id=p.recorded_by`

type payment struct {
	ID            int64  `json:"id"`
	InvoiceID     int64  `json:"invoiceId"`
	Number        string `json:"number"`
	Student       string `json:"student"`
	ReceivedOn    string `json:"receivedOn"`
	Amount        int64  `json:"amountMinor"`
	Currency      string `json:"currency"`
	Method        string `json:"method"`
	Reference     string `json:"reference"`
	RecordedBy    string `json:"recordedBy"`
	Reversed      bool   `json:"reversed"`
	ReverseReason string `json:"reverseReason"`
}

func scanPayment(row interface{ Scan(...any) error }) (p payment, err error) {
	err = row.Scan(&p.ID, &p.InvoiceID, &p.Number, &p.Student, &p.ReceivedOn, &p.Amount, &p.Currency, &p.Method, &p.Reference, &p.RecordedBy, &p.Reversed, &p.ReverseReason)
	return p, err
}

func (c *Ctx) paymentsOf(where string, args ...any) ([]payment, error) {
	list := []payment{}
	rows, err := c.DB.Query(`SELECT `+paymentColumns+` FROM `+paymentFrom+` WHERE `+where+` ORDER BY p.received_on DESC, p.id DESC`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		p, err := scanPayment(rows)
		if err != nil {
			return nil, err
		}
		list = append(list, p)
	}
	return list, rows.Err()
}

func (s *Server) paymentsList(c *Ctx) (any, error) {
	l := &klar.List{Columns: paymentColumns, From: paymentFrom,
		Sorts: map[string]string{"receivedOn": "p.received_on", "amount": "p.amount_minor", "number": "i.number", "student": "s.sort_name"},
		Sort:  "receivedOn", Desc: true, Key: "p.id"}
	methods, err := c.Values("method", "bank", "card", "cash")
	if err != nil {
		return nil, err
	}
	klar.In(l, "p.method", methods)
	c.searchPeople(l, "i.number", "i.kid", "s.first_name", "s.last_name", "p.reference")
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanPayment(rows) })
}

// invoicesOf lists the invoices of one student or guardian, newest first, and the open amount per currency.
func (c *Ctx) invoicesOf(where string, id int64) ([]invoice, []map[string]any, error) {
	list, today, open := []invoice{}, schoolDate(c.Now()), map[string]int64{}
	rows, err := c.DB.Query(`SELECT `+invoiceColumns+` FROM `+invoiceFrom+` WHERE `+where+`=? ORDER BY COALESCE(i.issued_on,'9999') DESC, i.id DESC`, id)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	for rows.Next() {
		v, err := scanInvoice(rows, today)
		if err != nil {
			return nil, nil, err
		}
		list = append(list, v)
		open[v.Currency] += v.Balance
	}
	return list, balancesOf(open), rows.Err()
}

func balancesOf(open map[string]int64) []map[string]any {
	balances := []map[string]any{}
	for _, currency := range feeCurrencies {
		if amount, ok := open[currency]; ok {
			balances = append(balances, map[string]any{"currency": currency, "balanceMinor": amount})
		}
	}
	return balances
}

func (s *Server) studentInvoices(c *Ctx) (any, error) {
	id, err := c.existing("students")
	if err != nil {
		return nil, err
	}
	list, balances, err := c.invoicesOf("i.student_id", id)
	if err != nil {
		return nil, err
	}
	// who can be billed, and in which currency: what a new invoice starts from
	payers, err := rowsToList(c.DB, `SELECT g.id,g.first_name||' '||g.last_name,sg.is_billing FROM student_guardians sg JOIN guardians g ON g.id=sg.guardian_id
		WHERE sg.student_id=? ORDER BY sg.is_billing DESC,g.sort_name`, []string{"id", "name", "billing"}, id)
	if err != nil {
		return nil, err
	}
	for _, p := range payers {
		p["billing"] = p["billing"] == int64(1)
	}
	var currency string
	if err = c.DB.QueryRow(`SELECT billing_currency FROM students WHERE id=?`, id).Scan(&currency); err != nil {
		return nil, err
	}
	return map[string]any{"items": list, "balances": balances, "payers": payers, "currency": currency}, nil
}

func (s *Server) guardianStatement(c *Ctx) (any, error) {
	id, err := c.existing("guardians")
	if err != nil {
		return nil, err
	}
	return c.statementOf(id)
}

func (c *Ctx) statementOf(id int64) (any, error) {
	list, balances, err := c.invoicesOf("i.guardian_id", id)
	if err != nil {
		return nil, err
	}
	payments, err := c.paymentsOf(`i.guardian_id=?`, id)
	if err != nil {
		return nil, err
	}
	head, err := c.letterhead(id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": list, "balances": balances, "payments": payments, "head": head}, nil
}

// existing reads the id of the path and answers 404 when the table has no such row.
func (c *Ctx) existing(table string) (int64, error) {
	id, err := c.PathID("id")
	if err != nil {
		return 0, err
	}
	var n int
	if err = c.DB.QueryRow(`SELECT count(*) FROM `+table+` WHERE id=?`, id).Scan(&n); err == nil && n == 0 {
		err = c.NotFound()
	}
	return id, err
}

// feeTiles counts for the bursar's start page: past the due date, and drafts to issue.
func feeTiles(db DB, tile, today string) (n int, err error) {
	if tile == "invoicesOverdue" {
		err = db.QueryRow(`SELECT count(*) FROM invoices i WHERE i.status IN ('issued','partly_paid') AND i.due_on<? AND `+openSQL+`>0`, today).Scan(&n)
		return n, err
	}
	err = db.QueryRow(`SELECT count(*) FROM invoices WHERE status='draft'`).Scan(&n)
	return n, err
}
