package main

import (
	"database/sql"
	"strings"
)

// Paying bills (plan S27): from a bank line (match kind bill_payment, scores 90 and 60) or by hand.
// A payment debits accounts payable with the supplier and credits the bank account.

// billPaymentsSQL is migration 22. bank_matches is copied to a new table because its CHECK names
// the kinds and SQLite cannot change a CHECK; nothing refers to that table.
const billPaymentsSQL = `
ALTER TABLE company ADD COLUMN bill_approval_threshold INTEGER NOT NULL DEFAULT 10000000;
ALTER TABLE bills ADD COLUMN kid TEXT NOT NULL DEFAULT '';
ALTER TABLE bills ADD COLUMN paid_amount INTEGER NOT NULL DEFAULT 0;
ALTER TABLE bill_approvals ADD COLUMN round INTEGER NOT NULL DEFAULT 1;
CREATE INDEX bills_date ON bills(bill_date, id);
CREATE INDEX bills_gross ON bills(gross);
CREATE TABLE bill_payments(
  id INTEGER PRIMARY KEY, bill_id INTEGER NOT NULL REFERENCES bills(id), pay_date TEXT NOT NULL, amount INTEGER NOT NULL CHECK(amount>0),
  entry_id INTEGER REFERENCES journal_entries(id), reversed_entry_id INTEGER REFERENCES journal_entries(id),
  created_by INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL);
CREATE INDEX bill_payments_bill ON bill_payments(bill_id);
CREATE TABLE bank_matches_22(
  id INTEGER PRIMARY KEY, bank_txn_id INTEGER NOT NULL REFERENCES bank_transactions(id),
  batch_id INTEGER, kind TEXT NOT NULL CHECK(kind IN ('payment','existing','entry','transfer','bill_payment')),
  payment_id INTEGER REFERENCES payments(id), entry_id INTEGER REFERENCES journal_entries(id),
  amount INTEGER NOT NULL, created_by INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL,
  bill_payment_id INTEGER REFERENCES bill_payments(id));
INSERT INTO bank_matches_22(id,bank_txn_id,batch_id,kind,payment_id,entry_id,amount,created_by,created_at)
  SELECT id,bank_txn_id,batch_id,kind,payment_id,entry_id,amount,created_by,created_at FROM bank_matches;
DROP TABLE bank_matches;
ALTER TABLE bank_matches_22 RENAME TO bank_matches;
CREATE INDEX bank_matches_txn ON bank_matches(bank_txn_id);
CREATE INDEX bank_matches_batch ON bank_matches(batch_id) WHERE batch_id IS NOT NULL;
CREATE INDEX bank_matches_entry ON bank_matches(entry_id) WHERE entry_id IS NOT NULL;
`

// BillPayment is one payment of a bill; an undone one keeps its row and names the reversal.
type BillPayment struct {
	ID       int64  `json:"id"`
	Date     string `json:"date"`
	Amount   int64  `json:"amount"`
	EntryID  int64  `json:"entryId"`
	EntryNo  string `json:"entryNumber"`
	Reversed bool   `json:"reversed"`
	By       string `json:"createdBy"`
	FromBank bool   `json:"fromBank"`
}

// BillDetail is a bill with its approval steps, its payments, its history and what the caller may
// decide: block is empty when they may approve, else the reason's code.
type BillDetail struct {
	*Bill
	EnteredByName string        `json:"enteredByName"`
	EntryNumber   string        `json:"entryNumber"`
	Steps         []BillStep    `json:"steps"`
	Block         string        `json:"block"`
	Payments      []BillPayment `json:"payments"`
	Run           *BillRun      `json:"run"`
	Trail         []AuditRow    `json:"trail"`
}

func billDetail(c *Ctx, id int64) (*BillDetail, error) {
	b, err := loadBill(c.db, id, c.today)
	if err != nil {
		return nil, err
	}
	d := &BillDetail{Bill: b, Payments: []BillPayment{}}
	if err := c.db.QueryRow(`SELECT u.name,COALESCE(e.number,'') FROM bills b JOIN users u ON u.id=b.entered_by LEFT JOIN journal_entries e ON e.id=b.entry_id WHERE b.id=?`, id).
		Scan(&d.EnteredByName, &d.EntryNumber); err != nil {
		return nil, err
	}
	if d.Steps, err = billSteps(c.db, b); err != nil {
		return nil, err
	}
	if d.Block, err = billBlock(c.db, c.user, b); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT p.id,p.pay_date,p.amount,p.entry_id,e.number,p.reversed_entry_id IS NOT NULL,u.name,EXISTS(SELECT 1 FROM bank_matches m WHERE m.entry_id=p.entry_id)
 FROM bill_payments p JOIN journal_entries e ON e.id=p.entry_id JOIN users u ON u.id=p.created_by WHERE p.bill_id=? ORDER BY p.id`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var p BillPayment
		if err := rows.Scan(&p.ID, &p.Date, &p.Amount, &p.EntryID, &p.EntryNo, &p.Reversed, &p.By, &p.FromBank); err != nil {
			rows.Close()
			return nil, err
		}
		d.Payments = append(d.Payments, p)
	}
	rows.Close()
	if d.Run, err = scheduledFor(c.db, id); err != nil {
		return nil, err
	}
	d.Trail, err = trailOf(c.db, "bill", id)
	return d, err
}

// payBillCore pays an approved bill in part or in full. Problems name the field: amount, or
// errField for the date. bank is the ledger account the money leaves.
func payBillCore(db DB, userID int64, at string, b *Bill, date string, amount int64, errField string, bank int64) (payment, entry int64, err error) {
	if b.Status != "approved" {
		return 0, 0, fail(409, "notPayable", "Only an approved, unpaid bill can take a payment.")
	}
	v := fieldErrors{}
	if amount <= 0 {
		v.add("amount", "Enter an amount above zero.")
	} else if amount > b.Outstanding {
		v.add("amount", "The payment exceeds the outstanding "+moneyText(b.Outstanding, "NOK")+".")
	}
	tmp := fieldErrors{}
	period, err := checkPostingDate(db, date, tmp)
	if err != nil {
		return 0, 0, err
	}
	if m, bad := tmp["date"]; bad {
		v.add(errField, m)
	} else if date < b.BillDate {
		v.add(errField, "The payment cannot be dated before the bill.")
	}
	if bank == 0 {
		if bank, err = accountIDByKey(db, "bank"); err != nil {
			return 0, 0, err
		}
	} else {
		var ok int
		if err := db.QueryRow(`SELECT COUNT(*) FROM accounts WHERE id=? AND kind='asset' AND postable=1 AND active=1 AND code LIKE '19%'`, bank).Scan(&ok); err != nil {
			return 0, 0, err
		}
		if ok == 0 {
			v.add("bankAccountId", "Choose an active bank account (19xx).")
		}
	}
	if e := v.err(); e != nil {
		return 0, 0, e
	}
	ap, err := accountIDByKey(db, "ap")
	if err != nil {
		return 0, 0, err
	}
	res, err := db.Exec(`INSERT INTO bill_payments(bill_id,pay_date,amount,created_by,created_at) VALUES(?,?,?,?,?)`, b.ID, date, amount, userID, at)
	if err != nil {
		return 0, 0, err
	}
	payment, _ = res.LastInsertId()
	entry, _, err = postEntry(db, entryHeader{At: at, Date: date, PeriodID: period, Memo: "Payment of bill " + b.Number + " " + b.SupplierName,
		Currency: "NOK", RatePpm: ppm, Source: "bill_payment", SourceID: &payment, UserID: userID, SupplierID: b.SupplierID},
		[]postLine{{Account: ap, Debit: amount, BaseDebit: amount}, {Account: bank, Credit: amount, BaseCredit: amount}})
	if err != nil {
		return 0, 0, err
	}
	if _, err := db.Exec(`UPDATE bill_payments SET entry_id=? WHERE id=?`, entry, payment); err != nil {
		return 0, 0, err
	}
	_, err = db.Exec(`UPDATE bills SET paid_amount=paid_amount+?,version=version+1,updated_at=? WHERE id=?`, amount, at, b.ID)
	return payment, entry, err
}

func payBill(c *Ctx) (any, error) {
	b, err := pathBill(c)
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
	if _, _, err := payBillCore(c.db, c.user.ID, c.stamp(), b, in.Date, in.Amount, "date", in.BankAccountID); err != nil {
		return nil, err
	}
	if err := c.audit("bill.payment", "bill", b.ID, b.Number+" "+minor(in.Amount)+" NOK"); err != nil {
		return nil, err
	}
	c.status = 201
	return billDetail(c, b.ID)
}

// matchBill pays a bill with an outgoing bank line, as one part of a match.
func matchBill(db DB, userID int64, at string, ln *lineCtx, i int, p matchPart, batchID any) error {
	if p.Amount >= 0 || ln.Currency != "NOK" {
		return partFail(i, "Only outgoing kroner pay a bill.")
	}
	b, err := loadBill(db, p.BillID, "")
	if err != nil {
		if pr, ok := err.(*Problem); ok && pr.Status == 404 {
			return partFail(i, "That bill does not exist.")
		}
		return err
	}
	payment, entry, err := payBillCore(db, userID, at, b, ln.Date, -p.Amount, "date", ln.LedgerAccountID)
	if err != nil {
		if pr, ok := err.(*Problem); ok && len(pr.Fields) > 0 {
			return partFail(i, firstMessage(pr.Fields))
		}
		return err
	}
	_, err = db.Exec(`INSERT INTO bank_matches(bank_txn_id,batch_id,kind,entry_id,bill_payment_id,amount,created_by,created_at) VALUES(?,?,?,?,?,?,?,?)`,
		ln.ID, batchID, "bill_payment", entry, payment, p.Amount, userID, at)
	return err
}

// unpayBill undoes a bill payment: a mirror entry on the same date, and the bill is owed again.
func unpayBill(db DB, userID int64, at string, paymentID int64) error {
	var bill, entry, amount, supplier int64
	var date string
	var reversed sql.NullInt64
	if err := db.QueryRow(`SELECT p.bill_id,p.entry_id,p.amount,p.pay_date,p.reversed_entry_id,b.supplier_id FROM bill_payments p JOIN bills b ON b.id=p.bill_id WHERE p.id=?`, paymentID).
		Scan(&bill, &entry, &amount, &date, &reversed, &supplier); err != nil {
		return err
	}
	if reversed.Valid {
		return nil
	}
	rid, err := mirrorEntry(db, userID, at, entry, date, "Reversal of a bill payment: bank match undone", "bill_payment", supplier)
	if err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE bill_payments SET reversed_entry_id=? WHERE id=?`, rid, paymentID); err != nil {
		return err
	}
	_, err = db.Exec(`UPDATE bills SET paid_amount=paid_amount-?,version=version+1,updated_at=? WHERE id=?`, amount, at, bill)
	return err
}

// mirrorEntry posts the reverse of an entry of a bill on a date and links the two.
func mirrorEntry(db DB, userID int64, at string, entryID int64, date, memo, source string, supplier int64) (int64, error) {
	v := fieldErrors{}
	period, err := checkPostingDate(db, date, v)
	if err != nil {
		return 0, err
	}
	if m, bad := v["date"]; bad {
		return 0, fail(409, "periodClosed", m)
	}
	var currency string
	var rate int64
	if err := db.QueryRow(`SELECT currency,rate_ppm FROM journal_entries WHERE id=?`, entryID).Scan(&currency, &rate); err != nil {
		return 0, err
	}
	rows, err := db.Query(`SELECT account_id,debit,credit,base_debit,base_credit,memo,vat_code,vat_base,generated FROM journal_lines WHERE entry_id=? ORDER BY line_no`, entryID)
	if err != nil {
		return 0, err
	}
	var lines []postLine
	for rows.Next() {
		var l postLine
		var gen int
		if err := rows.Scan(&l.Account, &l.Credit, &l.Debit, &l.BaseCredit, &l.BaseDebit, &l.Memo, &l.VatCode, &l.VatBase, &gen); err != nil {
			rows.Close()
			return 0, err
		}
		l.Generated = gen != 0
		lines = append(lines, l)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return 0, err
	}
	var customer int64
	if err := db.QueryRow(`SELECT COALESCE(MAX(customer_id),0) FROM journal_lines WHERE entry_id=?`, entryID).Scan(&customer); err != nil {
		return 0, err
	}
	rid, _, err := postEntry(db, entryHeader{At: at, Date: date, PeriodID: period, Memo: memo, Currency: currency, RatePpm: rate, Source: source, ReversesID: &entryID, UserID: userID,
		SupplierID: supplier, CustomerID: customer}, lines)
	if err != nil {
		return 0, err
	}
	_, err = db.Exec(`UPDATE journal_entries SET status='reversed',reversed_by_id=? WHERE id=?`, rid, entryID)
	return rid, err
}

// suggestBills finds the approved bills an outgoing line pays in full: 90 when the line carries the
// bill's KID, 60 when it names the supplier, and 95 for both when the bill is in a payment run.
func suggestBills(db DB, ln *lineCtx) ([]Suggestion, error) {
	if ln.Amount >= 0 || ln.Currency != "NOK" {
		return nil, nil
	}
	rows, err := db.Query(`SELECT b.id,b.number,s.name,b.supplier_ref,b.due_date,b.kid,`+scheduledRun+` FROM bills b JOIN suppliers s ON s.id=b.supplier_id
 WHERE b.status='approved' AND b.gross>=? AND b.gross-b.paid_amount=? AND b.bill_date<=? ORDER BY b.due_date,b.id LIMIT 200`, -ln.Amount, -ln.Amount, ln.Date)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	who := fold(ln.Counterparty + " " + ln.Description)
	var out []Suggestion
	for rows.Next() {
		s := Suggestion{Kind: "bill", Badge: "bill", Acceptable: true}
		var kid, run string
		if err := rows.Scan(&s.BillID, &s.BillNumber, &s.SupplierName, &s.SupplierRef, &s.BillDue, &kid, &run); err != nil {
			return nil, err
		}
		switch name, cp := fold(s.SupplierName), fold(ln.Counterparty); {
		case kid != "" && kid == ln.KID:
			s.Score = 90
		case strings.Contains(who, name) || (len(cp) >= 4 && strings.Contains(name, cp)):
			s.Score = 60
		default:
			continue
		}
		if run != "" {
			s.Score = 95
		}
		out = append(out, s)
	}
	return out, rows.Err()
}

// validKid checks a customer identification number: 2 to 25 digits ending in a MOD10 or MOD11 digit.
func validKid(kid string) bool {
	if len(kid) < 2 || len(kid) > 25 {
		return false
	}
	for i, r := range kid {
		if (r < '0' || r > '9') && !(r == '-' && i == len(kid)-1) {
			return false
		}
	}
	body, check := kid[:len(kid)-1], kid[len(kid)-1:]
	if check != "-" && mod10(body) == check {
		return true
	}
	sum, w := 0, 2
	for i := len(body) - 1; i >= 0; i-- {
		sum += int(body[i]-'0') * w
		if w++; w > 7 {
			w = 2
		}
	}
	switch r := 11 - sum%11; r {
	case 11:
		return check == "0"
	case 10:
		return check == "-"
	default:
		return check == string(rune('0'+r))
	}
}

// Payables is what the company owes its suppliers.
type Payables struct {
	Count        int64 `json:"count"`
	Total        int64 `json:"total"`
	OverdueCount int64 `json:"overdueCount"`
	Overdue      int64 `json:"overdue"`
	WeekCount    int64 `json:"weekCount"` // due within seven days, the overdue ones included
	Week         int64 `json:"week"`
}

func payables(db DB, today string) (*Payables, error) {
	var p Payables
	week := parseDay(today).AddDate(0, 0, 7).Format("2006-01-02")
	err := db.QueryRow(`SELECT COUNT(*),COALESCE(SUM(gross-paid_amount),0),
 COALESCE(SUM(due_date<?),0),COALESCE(SUM(CASE WHEN due_date<? THEN gross-paid_amount ELSE 0 END),0),
 COALESCE(SUM(due_date<=?),0),COALESCE(SUM(CASE WHEN due_date<=? THEN gross-paid_amount ELSE 0 END),0)
 FROM bills WHERE status='approved' AND paid_amount<gross`, today, today, week, week).
		Scan(&p.Count, &p.Total, &p.OverdueCount, &p.Overdue, &p.WeekCount, &p.Week)
	return &p, err
}

func dashPayables(c *Ctx) (any, error) { return payables(c.db, c.today) }
