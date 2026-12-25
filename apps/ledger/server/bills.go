package main

import (
	"database/sql"
	"strconv"
	"strings"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Bills (plan S26 and S27): a supplier's invoice entered by staff, submitted to its approvers
// (bill_approval.go), posted when the last step approves, and paid from the bank or by hand
// (bill_payments.go). Bills are in kroner: a foreign supplier's bill is entered at its NOK amount,
// with a reverse-charge VAT code when it needs one.

const billsSQL = `
CREATE TABLE bills(
  id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE, supplier_id INTEGER NOT NULL REFERENCES suppliers(id),
  supplier_ref TEXT NOT NULL, bill_date TEXT NOT NULL, due_date TEXT NOT NULL, memo TEXT NOT NULL DEFAULT '',
  net INTEGER NOT NULL, vat INTEGER NOT NULL, gross INTEGER NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('draft','submitted','approved','rejected','void')),
  entered_by INTEGER NOT NULL REFERENCES users(id), entry_id INTEGER REFERENCES journal_entries(id),
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
  UNIQUE(supplier_id, supplier_ref));
CREATE INDEX bills_status ON bills(status, due_date);
CREATE TABLE bill_lines(
  id INTEGER PRIMARY KEY, bill_id INTEGER NOT NULL REFERENCES bills(id) ON DELETE CASCADE, line_no INTEGER NOT NULL,
  description TEXT NOT NULL DEFAULT '', account_id INTEGER NOT NULL REFERENCES accounts(id), vat_code TEXT NOT NULL DEFAULT '',
  net INTEGER NOT NULL, vat INTEGER NOT NULL);
CREATE INDEX bill_lines_bill ON bill_lines(bill_id);
CREATE TABLE bill_approvals(
  id INTEGER PRIMARY KEY, bill_id INTEGER NOT NULL REFERENCES bills(id) ON DELETE CASCADE, step INTEGER NOT NULL DEFAULT 1,
  approver_id INTEGER REFERENCES users(id), status TEXT NOT NULL CHECK(status IN ('pending','approved','rejected')),
  comment TEXT NOT NULL DEFAULT '', decided_at TEXT NOT NULL DEFAULT '');
CREATE INDEX bill_approvals_bill ON bill_approvals(bill_id);
`

// BillLine is one expense line of a bill; amounts are minor units of kroner.
type BillLine struct {
	Description string `json:"description"`
	AccountID   int64  `json:"accountId"`
	AccountCode string `json:"accountCode"`
	VatCode     string `json:"vatCode"`
	Net         int64  `json:"net"`
	Vat         int64  `json:"vat"`
}

// Bill is a supplier invoice on its way to the ledger.
type Bill struct {
	ID           int64      `json:"id"`
	Number       string     `json:"number"`
	SupplierID   int64      `json:"supplierId"`
	SupplierName string     `json:"supplierName"`
	SupplierRef  string     `json:"supplierRef"`
	BillDate     string     `json:"billDate"`
	DueDate      string     `json:"dueDate"`
	Memo         string     `json:"memo"`
	Net          int64      `json:"net"`
	Vat          int64      `json:"vat"`
	Gross        int64      `json:"gross"`
	Status       string     `json:"status"` // draft, submitted, approved, paid, rejected, void
	MemoNb       string     `json:"memoNb,omitempty"`
	Kid          string     `json:"kid"`
	Paid         int64      `json:"paid"`
	Outstanding  int64      `json:"outstanding"` // what is owed: 0 until approved
	Overdue      bool       `json:"overdue"`
	PendingStep  int        `json:"pendingStep"` // the approval step that waits, 0 when none does
	EnteredBy    int64      `json:"enteredBy"`
	EntryID      *int64     `json:"entryId"`
	Revision     int        `json:"version"`
	Lines        []BillLine `json:"lines,omitempty"`
}

// billStatus is the status a person sees: an approved bill whose payments cover it is paid. That is
// derived, never stored, so undoing a payment cannot leave a wrong status behind.
const billStatus = `CASE WHEN b.status='approved' AND b.paid_amount>=b.gross THEN 'paid' ELSE b.status END`

const billColumns = `b.id,b.number,b.supplier_id,s.name,b.supplier_ref,b.bill_date,b.due_date,b.memo,b.net,b.vat,b.gross,` + billStatus + `,b.entered_by,b.entry_id,b.version,
 b.kid,b.paid_amount,COALESCE((SELECT MIN(a.step) FROM bill_approvals a WHERE a.bill_id=b.id AND a.status='pending'),0)`

const billFrom = `bills b JOIN suppliers s ON s.id=b.supplier_id`

var billStatuses = []string{"draft", "submitted", "approved", "paid", "rejected", "void"}

func scanBill(r interface{ Scan(...any) error }, today string) (*Bill, error) {
	var b Bill
	err := r.Scan(&b.ID, &b.Number, &b.SupplierID, &b.SupplierName, &b.SupplierRef, &b.BillDate, &b.DueDate, &b.Memo, &b.Net, &b.Vat, &b.Gross, &b.Status, &b.EnteredBy, &b.EntryID, &b.Revision, &b.Kid, &b.Paid, &b.PendingStep)
	if b.Status == "approved" {
		b.Outstanding = b.Gross - b.Paid
		b.Overdue = today != "" && b.DueDate < today
	}
	if reason, ok := strings.CutPrefix(b.Memo, "Reversed: "); ok && b.Status == "void" {
		b.MemoNb = "Tilbakeført: " + reason // the note reverseBill writes
	}
	return &b, err
}

func loadBill(db DB, id int64, today string) (*Bill, error) {
	b, err := scanBill(db.QueryRow(`SELECT `+billColumns+` FROM `+billFrom+` WHERE b.id=+?`, id), today)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That bill does not exist.")
	}
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT l.description,l.account_id,a.code,l.vat_code,l.net,l.vat FROM bill_lines l JOIN accounts a ON a.id=l.account_id WHERE l.bill_id=+? ORDER BY l.line_no`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var l BillLine
		if err := rows.Scan(&l.Description, &l.AccountID, &l.AccountCode, &l.VatCode, &l.Net, &l.Vat); err != nil {
			return nil, err
		}
		b.Lines = append(b.Lines, l)
	}
	return b, rows.Err()
}

// billList is the list of the bills page and its export: search, supplier, status, due range, and
// approver=me for the bills whose waiting step the caller may decide.
func billList(c *Ctx) *klar.List {
	l := &klar.List{
		Columns: billColumns,
		From:    billFrom,
		Sorts: map[string]string{"number": "b.number", "supplier": "s.name COLLATE NOCASE", "supplierRef": "b.supplier_ref COLLATE NOCASE", "billDate": "b.bill_date",
			"dueDate": "b.due_date", "gross": "b.gross", "status": billStatus},
		Sort: "dueDate", Key: "b.id",
	}
	searchWithAmount(l, c.str("q"), "b.gross", "b.number", "s.name", "b.supplier_ref", "b.memo")
	if v := c.str("supplierId"); v != "" {
		if n, err := strconv.ParseInt(v, 10, 64); err == nil {
			l.Where("b.supplier_id = ?", n)
		} else {
			c.badParam("supplierId", "Unknown value.", "Ukjent verdi.")
		}
	}
	if c.oneOf("status", billStatuses...) {
		switch c.str("status") {
		case "approved":
			l.Where("b.status='approved' AND b.paid_amount<b.gross")
		case "paid":
			l.Where("b.status='approved' AND b.paid_amount>=b.gross")
		default:
			l.Where("b.status = ?", c.str("status"))
		}
	}
	if c.oneOf("approver", "me") {
		cond, args := awaitingMe(c.user)
		l.Where(cond, args...)
	}
	if c.oneOf("due", "overdue", "week") {
		until := parseDay(c.today).AddDate(0, 0, 7).Format("2006-01-02")
		if c.str("due") == "overdue" {
			until = parseDay(c.today).AddDate(0, 0, -1).Format("2006-01-02")
		}
		l.Where("b.status='approved' AND b.paid_amount<b.gross AND b.due_date<=?", until)
	}
	return l
}

func listBills(c *Ctx) (any, error) {
	return c.paged(billList(c), func(r *sql.Rows) (any, error) { return scanBill(r, c.today) })
}

// billsSummary counts the bills by status with their gross, and what waits for the caller, is owed
// and is due, for the tiles of the bills page.
func billsSummary(c *Ctx) (any, error) {
	type row struct {
		Status string `json:"status"`
		Count  int64  `json:"count"`
		Gross  int64  `json:"gross"`
	}
	rows, err := c.db.Query(`SELECT ` + billStatus + `,COUNT(*),COALESCE(SUM(b.gross),0) FROM bills b GROUP BY 1 ORDER BY 1`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []row{}
	for rows.Next() {
		var r row
		if err := rows.Scan(&r.Status, &r.Count, &r.Gross); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	rows.Close()
	mine, mineGross, err := countAwaiting(c.db, c.user)
	if err != nil {
		return nil, err
	}
	owed, err := payables(c.db, c.today)
	if err != nil {
		return nil, err
	}
	return map[string]any{"statuses": out, "mine": mine, "mineGross": mineGross, "payables": owed}, nil
}

func exportBills(c *Ctx) (any, error) {
	header := []string{c.say("Number", "Nummer"), c.say("Supplier", "Leverandør"), c.say("Supplier invoice no.", "Leverandørens fakturanr."), c.say("Bill date", "Fakturadato"),
		c.say("Due date", "Forfallsdato"), c.say("Net", "Netto"), c.say("VAT", "Mva"), c.say("Gross", "Brutto"), c.say("Outstanding", "Utestående"), c.say("Status", "Status")}
	return c.writeCSV("bills", header, billList(c), func(r *sql.Rows) ([]string, error) {
		b, err := scanBill(r, c.today)
		if err != nil {
			return nil, err
		}
		return []string{b.Number, b.SupplierName, b.SupplierRef, b.BillDate, b.DueDate, minor(b.Net), minor(b.Vat), minor(b.Gross), minor(b.Outstanding), b.Status}, nil
	})
}

func getBill(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return billDetail(c, id)
}

type billLineIn struct {
	Description string `json:"description"`
	AccountID   int64  `json:"accountId"`
	VatCode     string `json:"vatCode"`
	Net         int64  `json:"net"`
}

type billInput struct {
	SupplierID  int64        `json:"supplierId"`
	SupplierRef string       `json:"supplierRef"`
	BillDate    string       `json:"billDate"`
	DueDate     string       `json:"dueDate"`
	Memo        string       `json:"memo"`
	Kid         string       `json:"kid"`
	Lines       []billLineIn `json:"lines"`
	Revision    int          `json:"version"`
}

// billLines validates the input and returns the lines with their VAT; the bill's totals follow.
func (in *billInput) check(c *Ctx, exceptID int64) ([]BillLine, fieldErrors, error) {
	v := fieldErrors{}
	in.SupplierRef, in.Memo = strings.TrimSpace(in.SupplierRef), strings.TrimSpace(in.Memo)
	in.Kid = strings.ReplaceAll(strings.TrimSpace(in.Kid), " ", "")
	if in.Kid != "" && !validKid(in.Kid) {
		v.add("kid", "Enter the KID as printed: 2 to 25 digits with a valid check digit.")
	}
	var active int
	if err := c.db.QueryRow(`SELECT active FROM suppliers WHERE id=?`, in.SupplierID).Scan(&active); err != nil || active != 1 {
		v.add("supplierId", "Choose an active supplier.")
	}
	if in.SupplierRef == "" {
		v.add("supplierRef", "Enter the supplier's invoice number.")
	} else if utf8.RuneCountInString(in.SupplierRef) > 40 {
		v.add("supplierRef", "Use at most 40 characters.")
	} else if v["supplierId"] == "" {
		var other int64
		err := c.db.QueryRow(`SELECT id FROM bills WHERE supplier_id=? AND supplier_ref=? AND id<>?`, in.SupplierID, in.SupplierRef, exceptID).Scan(&other)
		if err == nil {
			v.add("supplierRef", "This supplier invoice number is already entered.")
		} else if err != sql.ErrNoRows {
			return nil, nil, err
		}
	}
	if !validDate(in.BillDate) {
		v.add("billDate", "Enter a date as YYYY-MM-DD.")
	}
	if !validDate(in.DueDate) {
		v.add("dueDate", "Enter a date as YYYY-MM-DD.")
	} else if validDate(in.BillDate) && in.DueDate < in.BillDate {
		v.add("dueDate", "The due date cannot be before the bill date.")
	}
	if len(in.Lines) == 0 {
		v.add("lines", "Add at least one line.")
	} else if len(in.Lines) > 100 {
		v.add("lines", "A bill may have at most 100 lines.")
	}
	var lines []BillLine
	for i, l := range in.Lines {
		key := "lines." + strconv.Itoa(i)
		if l.Net <= 0 {
			v.add(key+".net", "Enter an amount above zero.")
		} else if l.Net > maxAmount {
			v.add(key+".net", "The amount is too large.")
		}
		var kind string
		var postable, accActive int
		var code string
		if err := c.db.QueryRow(`SELECT code,kind,postable,active FROM accounts WHERE id=?`, l.AccountID).Scan(&code, &kind, &postable, &accActive); err != nil || postable != 1 || accActive != 1 || (kind != "expense" && kind != "asset") {
			v.add(key+".account", "Choose an active expense or asset account that can be posted to.")
		}
		var tax int64
		if l.VatCode != "" {
			info, found, err := loadVat(c.db, l.VatCode)
			if err != nil {
				return nil, nil, err
			}
			switch {
			case !found || info.Account == 0 || (info.Direction != "input" && info.Direction != "reverse"):
				v.add(key+".vatCode", "Choose an input or reverse-charge VAT code.")
			case info.Direction == "input":
				tax = taxOnNet(l.Net, info.RateBp)
			}
		}
		lines = append(lines, BillLine{Description: strings.TrimSpace(l.Description), AccountID: l.AccountID, AccountCode: code, VatCode: l.VatCode, Net: l.Net, Vat: tax})
	}
	return lines, v, nil
}

func saveBillLines(db DB, id int64, lines []BillLine) (net, vat int64, err error) {
	if _, err = db.Exec(`DELETE FROM bill_lines WHERE bill_id=?`, id); err != nil {
		return
	}
	for i, l := range lines {
		if _, err = db.Exec(`INSERT INTO bill_lines(bill_id,line_no,description,account_id,vat_code,net,vat) VALUES(?,?,?,?,?,?,?)`, id, i+1, l.Description, l.AccountID, l.VatCode, l.Net, l.Vat); err != nil {
			return
		}
		net += l.Net
		vat += l.Vat
	}
	return
}

func createBill(c *Ctx) (any, error) {
	var in billInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	lines, v, err := in.check(c, 0)
	if err != nil {
		return nil, err
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	number, err := nextNumber(c.db, "bill", "BL", 6)
	if err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`INSERT INTO bills(number,supplier_id,supplier_ref,bill_date,due_date,memo,kid,net,vat,gross,status,entered_by,created_at,updated_at)
 VALUES(?,?,?,?,?,?,?,0,0,0,'draft',?,?,?)`, number, in.SupplierID, in.SupplierRef, in.BillDate, in.DueDate, in.Memo, in.Kid, c.user.ID, c.stamp(), c.stamp())
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	net, vat, err := saveBillLines(c.db, id, lines)
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE bills SET net=?,vat=?,gross=? WHERE id=?`, net, vat, net+vat, id); err != nil {
		return nil, err
	}
	if err := c.audit("bill.create", "bill", id, number); err != nil {
		return nil, err
	}
	c.status = 201
	return billDetail(c, id)
}

func updateBill(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in billInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := loadBill(c.db, id, c.today)
	if err != nil {
		return nil, err
	}
	if in.Revision != cur.Revision {
		p := fail(409, "conflict", "Someone else changed this bill. Review their version before saving.").(*Problem)
		p.Current = cur
		return nil, p
	}
	if cur.Status != "draft" && cur.Status != "rejected" {
		return nil, fail(409, "notDraft", "Only a draft or a rejected bill can be edited.")
	}
	lines, v, err := in.check(c, id)
	if err != nil {
		return nil, err
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	net, vat, err := saveBillLines(c.db, id, lines)
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE bills SET supplier_id=?,supplier_ref=?,bill_date=?,due_date=?,memo=?,kid=?,net=?,vat=?,gross=?,status='draft',version=version+1,updated_at=? WHERE id=?`,
		in.SupplierID, in.SupplierRef, in.BillDate, in.DueDate, in.Memo, in.Kid, net, vat, net+vat, c.stamp(), id); err != nil {
		return nil, err
	}
	if err := c.audit("bill.update", "bill", id, cur.Number); err != nil {
		return nil, err
	}
	return billDetail(c, id)
}
