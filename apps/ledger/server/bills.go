package main

import (
	"database/sql"
	"strconv"
	"strings"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Bills (plan S26, server part): a supplier's invoice entered by staff, submitted to a pool of
// approvers (everyone who holds bill.approve except its author), and posted when one approves:
// expense (and input VAT) debited, accounts payable (system key ap) credited with the gross, the
// supplier on the payable line. Bills are in kroner for now.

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
	Status       string     `json:"status"`
	EnteredBy    int64      `json:"enteredBy"`
	EntryID      *int64     `json:"entryId"`
	Revision     int        `json:"version"`
	Lines        []BillLine `json:"lines,omitempty"`
}

const billColumns = `b.id,b.number,b.supplier_id,s.name,b.supplier_ref,b.bill_date,b.due_date,b.memo,b.net,b.vat,b.gross,b.status,b.entered_by,b.entry_id,b.version`

func scanBill(r interface{ Scan(...any) error }) (*Bill, error) {
	var b Bill
	err := r.Scan(&b.ID, &b.Number, &b.SupplierID, &b.SupplierName, &b.SupplierRef, &b.BillDate, &b.DueDate, &b.Memo, &b.Net, &b.Vat, &b.Gross, &b.Status, &b.EnteredBy, &b.EntryID, &b.Revision)
	return &b, err
}

func loadBill(db DB, id int64) (*Bill, error) {
	b, err := scanBill(db.QueryRow(`SELECT `+billColumns+` FROM bills b JOIN suppliers s ON s.id=b.supplier_id WHERE b.id=?`, id))
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That bill does not exist.")
	}
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT l.description,l.account_id,a.code,l.vat_code,l.net,l.vat FROM bill_lines l JOIN accounts a ON a.id=l.account_id WHERE l.bill_id=? ORDER BY l.line_no`, id)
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

func listBills(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: billColumns,
		From:    `bills b JOIN suppliers s ON s.id=b.supplier_id`,
		Sorts:   map[string]string{"number": "b.number", "supplier": "s.name COLLATE NOCASE", "billDate": "b.bill_date", "dueDate": "b.due_date", "gross": "b.gross", "status": "b.status"},
		Sort:    "dueDate", Key: "b.id",
	}
	l.Search(c.str("q"), "b.number", "s.name", "b.supplier_ref", "b.memo")
	if v := c.str("supplierId"); v != "" {
		if n, err := strconv.ParseInt(v, 10, 64); err == nil {
			l.Where("b.supplier_id = ?", n)
		} else {
			c.badParam("supplierId", "Unknown value.", "Ukjent verdi.")
		}
	}
	if c.oneOf("status", "draft", "submitted", "approved", "rejected", "void") {
		l.Where("b.status = ?", c.str("status"))
	}
	return c.paged(l, func(r *sql.Rows) (any, error) { return scanBill(r) })
}

// billsSummary counts the bills by status with their gross, for the tiles of the bills page.
func billsSummary(c *Ctx) (any, error) {
	type row struct {
		Status string `json:"status"`
		Count  int64  `json:"count"`
		Gross  int64  `json:"gross"`
	}
	rows, err := c.db.Query(`SELECT status,COUNT(*),COALESCE(SUM(gross),0) FROM bills GROUP BY status ORDER BY status`)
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
	return map[string]any{"statuses": out}, rows.Err()
}

func exportBills(c *Ctx) (any, error) {
	header := []string{c.say("Number", "Nummer"), c.say("Supplier", "Leverandør"), c.say("Supplier invoice no.", "Leverandørens fakturanr."), c.say("Bill date", "Fakturadato"),
		c.say("Due date", "Forfallsdato"), c.say("Net", "Netto"), c.say("VAT", "Mva"), c.say("Gross", "Brutto"), c.say("Status", "Status")}
	l := &klar.List{Columns: billColumns, From: `bills b JOIN suppliers s ON s.id=b.supplier_id`, Sorts: map[string]string{"number": "b.number", "dueDate": "b.due_date"}, Sort: "number", Key: "b.id"}
	l.Search(c.str("q"), "b.number", "s.name", "b.supplier_ref", "b.memo")
	if c.oneOf("status", "draft", "submitted", "approved", "rejected", "void") {
		l.Where("b.status = ?", c.str("status"))
	}
	return c.writeCSV("bills", header, l, func(r *sql.Rows) ([]string, error) {
		b, err := scanBill(r)
		if err != nil {
			return nil, err
		}
		return []string{b.Number, b.SupplierName, b.SupplierRef, b.BillDate, b.DueDate, minor(b.Net), minor(b.Vat), minor(b.Gross), b.Status}, nil
	})
}

func getBill(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return loadBill(c.db, id)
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
	Lines       []billLineIn `json:"lines"`
	Revision    int          `json:"version"`
}

// billLines validates the input and returns the lines with their VAT; the bill's totals follow.
func (in *billInput) check(c *Ctx, exceptID int64) ([]BillLine, fieldErrors, error) {
	v := fieldErrors{}
	in.SupplierRef, in.Memo = strings.TrimSpace(in.SupplierRef), strings.TrimSpace(in.Memo)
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
		err := c.db.QueryRow(`SELECT id FROM bills WHERE supplier_id=? AND supplier_ref=? AND id<>? AND status<>'void'`, in.SupplierID, in.SupplierRef, exceptID).Scan(&other)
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
	}
	var lines []BillLine
	for i, l := range in.Lines {
		key := "lines." + strconv.Itoa(i)
		if l.Net <= 0 {
			v.add(key+".net", "Enter an amount above zero.")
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
			if !found || info.Direction != "input" || info.Account == 0 {
				v.add(key+".vatCode", "Choose an input VAT code.")
			} else {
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
	res, err := c.db.Exec(`INSERT INTO bills(number,supplier_id,supplier_ref,bill_date,due_date,memo,net,vat,gross,status,entered_by,created_at,updated_at)
 VALUES(?,?,?,?,?,?,0,0,0,'draft',?,?,?)`, number, in.SupplierID, in.SupplierRef, in.BillDate, in.DueDate, in.Memo, c.user.ID, c.stamp(), c.stamp())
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
	return loadBill(c.db, id)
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
	cur, err := loadBill(c.db, id)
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
	if _, err := c.db.Exec(`UPDATE bills SET supplier_id=?,supplier_ref=?,bill_date=?,due_date=?,memo=?,net=?,vat=?,gross=?,status='draft',version=version+1,updated_at=? WHERE id=?`,
		in.SupplierID, in.SupplierRef, in.BillDate, in.DueDate, in.Memo, net, vat, net+vat, c.stamp(), id); err != nil {
		return nil, err
	}
	if err := c.audit("bill.update", "bill", id, cur.Number); err != nil {
		return nil, err
	}
	return loadBill(c.db, id)
}

// approvers are the active users, other than the author, whose role holds bill.approve.
func approvers(db DB, author int64) ([]int64, error) {
	rows, err := db.Query(`SELECT id,role FROM users WHERE active=1 AND id<>?`, author)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		var role string
		if err := rows.Scan(&id, &role); err != nil {
			return nil, err
		}
		if roleHas(role, "bill.approve") {
			out = append(out, id)
		}
	}
	return out, rows.Err()
}

func submitBill(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	b, err := loadBill(c.db, id)
	if err != nil {
		return nil, err
	}
	if b.Status != "draft" {
		return nil, fail(409, "notDraft", "Only a draft can be submitted.")
	}
	pool, err := approvers(c.db, b.EnteredBy)
	if err != nil {
		return nil, err
	}
	if len(pool) == 0 {
		return nil, fail(409, "noApprover", "No one else can approve this bill.")
	}
	if _, err := c.db.Exec(`INSERT INTO bill_approvals(bill_id,step,status) VALUES(?,1,'pending')`, id); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE bills SET status='submitted',version=version+1,updated_at=? WHERE id=?`, c.stamp(), id); err != nil {
		return nil, err
	}
	if err := c.audit("bill.submit", "bill", id, b.Number); err != nil {
		return nil, err
	}
	return loadBill(c.db, id)
}

// decideBill closes the pending approval of a submitted bill: the author may not decide it.
func decideBill(c *Ctx, b *Bill, status string) error {
	if b.Status != "submitted" {
		return fail(409, "notSubmitted", "Only a submitted bill can be decided.")
	}
	if b.EnteredBy == c.user.ID {
		return fail(403, "sameUser", "A bill is approved by someone other than the one who entered it.")
	}
	var comment struct {
		Comment string `json:"comment"`
	}
	_ = c.decode(&comment)
	_, err := c.db.Exec(`UPDATE bill_approvals SET status=?,approver_id=?,comment=?,decided_at=? WHERE bill_id=? AND status='pending'`,
		status, c.user.ID, strings.TrimSpace(comment.Comment), c.stamp(), b.ID)
	return err
}

func approveBill(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	b, err := loadBill(c.db, id)
	if err != nil {
		return nil, err
	}
	if err := decideBill(c, b, "approved"); err != nil {
		return nil, err
	}
	if err := approveBillCore(c.db, c.user.ID, c.stamp(), b); err != nil {
		return nil, err
	}
	if err := c.audit("bill.approve", "bill", id, b.Number); err != nil {
		return nil, err
	}
	return loadBill(c.db, id)
}

// approveBillCore posts an approved bill: debit each expense account with its net and the input
// VAT account of each code with its tax, credit accounts payable with the gross.
func approveBillCore(db DB, userID int64, at string, b *Bill) error {
	ap, err := accountIDByKey(db, "ap")
	if err != nil {
		return err
	}
	v := fieldErrors{}
	period, err := checkPostingDate(db, b.BillDate, v)
	if err != nil {
		return err
	}
	if len(v) > 0 {
		return &Problem{Status: 422, Code: "invalid", Message: v["date"], Fields: map[string]string{"billDate": v["date"]}}
	}
	var lines []lineInput
	vat := map[string]int64{}
	base := map[string]int64{}
	for _, l := range b.Lines {
		lines = append(lines, lineInput{AccountID: l.AccountID, Debit: l.Net, VatCode: l.VatCode, Memo: l.Description})
		if l.VatCode != "" && l.Vat != 0 {
			vat[l.VatCode] += l.Vat
			base[l.VatCode] += l.Net
		}
	}
	for _, code := range sortedKeys(vat) {
		info, _, err := loadVat(db, code)
		if err != nil {
			return err
		}
		lines = append(lines, lineInput{AccountID: info.Account, Debit: vat[code], VatCode: code, vatBase: base[code], generated: true})
	}
	lines = append(lines, lineInput{AccountID: ap, Credit: b.Gross})
	pl := baseLines(lines, 1000000)
	id := b.ID
	entry, _, err := postEntry(db, entryHeader{At: at, Date: b.BillDate, PeriodID: period, Memo: "Bill " + b.Number + " " + b.SupplierName,
		Currency: "NOK", RatePpm: 1000000, Source: "bill", SourceID: &id, UserID: userID}, pl)
	if err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE journal_lines SET supplier_id=? WHERE entry_id=? AND account_id=?`, b.SupplierID, entry, ap); err != nil {
		return err
	}
	_, err = db.Exec(`UPDATE bills SET status='approved',entry_id=?,version=version+1,updated_at=? WHERE id=?`, entry, at, b.ID)
	return err
}

func sortedKeys(m map[string]int64) []string {
	var out []string
	for k := range m {
		out = append(out, k)
	}
	for i := 1; i < len(out); i++ {
		for j := i; j > 0 && out[j] < out[j-1]; j-- {
			out[j], out[j-1] = out[j-1], out[j]
		}
	}
	return out
}

func rejectBill(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	b, err := loadBill(c.db, id)
	if err != nil {
		return nil, err
	}
	if err := decideBill(c, b, "rejected"); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE bills SET status='rejected',version=version+1,updated_at=? WHERE id=?`, c.stamp(), id); err != nil {
		return nil, err
	}
	if err := c.audit("bill.reject", "bill", id, b.Number); err != nil {
		return nil, err
	}
	return loadBill(c.db, id)
}

func voidBill(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	b, err := loadBill(c.db, id)
	if err != nil {
		return nil, err
	}
	if b.Status == "approved" || b.Status == "void" {
		return nil, fail(409, "notVoidable", "An approved bill is reversed in the journal, not voided.")
	}
	if _, err := c.db.Exec(`UPDATE bills SET status='void',version=version+1,updated_at=? WHERE id=?`, c.stamp(), id); err != nil {
		return nil, err
	}
	if err := c.audit("bill.void", "bill", id, b.Number); err != nil {
		return nil, err
	}
	return loadBill(c.db, id)
}
