package main

import (
	"database/sql"
	"fmt"
	"strings"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Reminders (plan S29): an invoice that is 14 days late is reminded, at most every 14 days, up to
// a third and last notice. Each reminder may add a fee, posted to receivables. The invoice keeps
// its due date, so its age stays true; the date the letter asks for is the reminder's own.

// remindersSQL is migration 25. outstanding is what is owed on an invoice, in one place for every
// query (plan 3.2, invariant 6); credited_amount is filled by the credit notes.
const remindersSQL = `
ALTER TABLE invoices ADD COLUMN fees INTEGER NOT NULL DEFAULT 0;
ALTER TABLE invoices ADD COLUMN credited_amount INTEGER NOT NULL DEFAULT 0;
ALTER TABLE invoices ADD COLUMN reminder_level INTEGER NOT NULL DEFAULT 0;
ALTER TABLE invoices ADD COLUMN last_reminder_at TEXT NOT NULL DEFAULT '';
ALTER TABLE invoices ADD COLUMN hold_until TEXT NOT NULL DEFAULT '';
ALTER TABLE invoices ADD COLUMN hold_reason TEXT NOT NULL DEFAULT '';
UPDATE invoices SET credited_amount=gross WHERE kind='invoice' AND status='credited';
ALTER TABLE invoices ADD COLUMN outstanding INTEGER GENERATED ALWAYS AS (gross+fees-credited_amount-paid_amount) VIRTUAL;
ALTER TABLE company ADD COLUMN reminder_fee INTEGER NOT NULL DEFAULT 3500;
ALTER TABLE company ADD COLUMN reminder_fee_max INTEGER NOT NULL DEFAULT 7000;
CREATE TABLE reminder_runs(
  id INTEGER PRIMARY KEY, created_by INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL,
  count INTEGER NOT NULL, total_fee INTEGER NOT NULL);
CREATE TABLE reminders(
  id INTEGER PRIMARY KEY, invoice_id INTEGER NOT NULL REFERENCES invoices(id), run_id INTEGER NOT NULL REFERENCES reminder_runs(id),
  level INTEGER NOT NULL CHECK(level BETWEEN 1 AND 3), sent_at TEXT NOT NULL, sent_by INTEGER NOT NULL REFERENCES users(id),
  fee INTEGER NOT NULL, base_fee INTEGER NOT NULL, new_due_date TEXT NOT NULL,
  entry_id INTEGER REFERENCES journal_entries(id), cancelled_entry_id INTEGER REFERENCES journal_entries(id), cancelled_at TEXT NOT NULL DEFAULT '');
CREATE INDEX reminders_invoice ON reminders(invoice_id);
CREATE INDEX reminders_run ON reminders(run_id);
`

const (
	reminderDays   = 14 // days late before the first reminder, and between two of them
	reminderLevels = 3  // the last is the notice before collection
)

// Reminder is one letter. Amounts are in the invoice currency; the letter shows what was owed
// when it was written.
type Reminder struct {
	ID            int64  `json:"id"`
	RunID         int64  `json:"runId"`
	InvoiceID     int64  `json:"invoiceId"`
	InvoiceNumber string `json:"invoiceNumber"`
	CustomerID    int64  `json:"customerId"`
	CustomerName  string `json:"customerName"`
	Level         int    `json:"level"`
	SentAt        string `json:"sentAt"`
	SentBy        string `json:"sentBy"`
	Fee           int64  `json:"fee"`
	Currency      string `json:"currency"`
	NewDueDate    string `json:"newDueDate"`
	Cancelled     bool   `json:"cancelled"`
	Outstanding   int64  `json:"outstanding"`
}

const reminderSelect = `SELECT r.id,r.run_id,r.invoice_id,i.number,i.customer_id,c.name,r.level,r.sent_at,u.name,r.fee,i.currency,r.new_due_date,r.cancelled_at<>'',i.outstanding
 FROM reminders r JOIN invoices i ON i.id=r.invoice_id JOIN customers c ON c.id=i.customer_id JOIN users u ON u.id=r.sent_by `

func loadReminders(db DB, where string, args ...any) ([]Reminder, error) {
	rows, err := db.Query(reminderSelect+where, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Reminder{}
	for rows.Next() {
		var r Reminder
		if err := rows.Scan(&r.ID, &r.RunID, &r.InvoiceID, &r.InvoiceNumber, &r.CustomerID, &r.CustomerName, &r.Level, &r.SentAt, &r.SentBy, &r.Fee, &r.Currency,
			&r.NewDueDate, &r.Cancelled, &r.Outstanding); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

// candidate is an invoice a run may remind now.
type candidate struct {
	ID             int64  `json:"id"`
	Number         string `json:"number"`
	CustomerID     int64  `json:"customerId"`
	CustomerName   string `json:"customerName"`
	DueDate        string `json:"dueDate"`
	DaysLate       int    `json:"daysLate"`
	Currency       string `json:"currency"`
	Outstanding    int64  `json:"outstanding"`
	Base           int64  `json:"base"`
	Level          int    `json:"level"` // the level the next reminder has
	LastReminderAt string `json:"lastReminderAt"`
}

func daysBefore(day string, n int) string { return parseDay(day).AddDate(0, 0, -n).Format(dayFormat) }

// candidateList is the one rule of who is reminded; the list, the run and the seed use it.
func candidateList(c *Ctx) *klar.List {
	l := &klar.List{
		Columns: `i.id,i.number,i.customer_id,c.name,i.due_date,i.currency,i.outstanding,i.base_claim-i.base_settled,i.reminder_level+1,i.last_reminder_at`,
		From:    invoiceFrom,
		Sorts: map[string]string{"number": "i.number", "customer": "c.name COLLATE NOCASE", "dueDate": "i.due_date",
			"outstanding": "i.base_claim-i.base_settled", "level": "i.reminder_level", "lastReminderAt": "i.last_reminder_at"},
		Sort: "dueDate", Key: "i.id",
	}
	late := daysBefore(c.today, reminderDays)
	l.Where(`i.kind='invoice' AND i.status='issued' AND i.outstanding>0 AND i.due_date<=? AND i.reminder_level<?
 AND (i.last_reminder_at='' OR substr(i.last_reminder_at,1,10)<=?) AND (i.hold_until='' OR i.hold_until<?)`, late, reminderLevels, late, c.today)
	l.Search(c.str("q"), "i.number", "c.name")
	if c.oneOf("level", "1", "2", "3") {
		l.Where("i.reminder_level+1=CAST(? AS INTEGER)", c.str("level"))
	}
	if id, ok := parseID(c.str("customerId")); ok {
		l.Where("i.customer_id=?", id)
	}
	if ids := c.str("ids"); ids != "" {
		marks, args := []string{}, []any{}
		for _, part := range strings.Split(ids, ",") {
			if id, ok := parseID(part); ok && len(args) < 500 {
				marks, args = append(marks, "?"), append(args, id)
			}
		}
		if len(args) == 0 {
			c.badParam("ids", "Unknown value.", "Ukjent verdi.")
			return l
		}
		l.Where("i.id IN ("+strings.Join(marks, ",")+")", args...)
	}
	return l
}

func scanCandidate(r *sql.Rows, today string) (*candidate, error) {
	var x candidate
	err := r.Scan(&x.ID, &x.Number, &x.CustomerID, &x.CustomerName, &x.DueDate, &x.Currency, &x.Outstanding, &x.Base, &x.Level, &x.LastReminderAt)
	x.DaysLate = int(parseDay(today).Sub(parseDay(x.DueDate)) / (24 * time.Hour))
	return &x, err
}

func listCandidates(c *Ctx) (any, error) {
	return c.paged(candidateList(c), func(r *sql.Rows) (any, error) { return scanCandidate(r, c.today) })
}

// remindCore writes one reminder: the fee (in NOK minor units, turned into the invoice currency) is
// posted to receivables and the invoice moves one level up. The caller has checked the date.
func remindCore(db DB, userID int64, at, day string, period, run int64, x *candidate, feeNok int64) (int64, error) {
	var rate int64
	if err := db.QueryRow(`SELECT rate_ppm FROM invoices WHERE id=?`, x.ID).Scan(&rate); err != nil {
		return 0, err
	}
	fee := (feeNok*ppm + rate/2) / rate
	base := toBase(fee, rate)
	var entry any
	if fee > 0 {
		ar, err := accountIDByKey(db, "ar")
		if err != nil {
			return 0, err
		}
		income, err := accountIDByKey(db, "reminder_income")
		if err != nil {
			return 0, err
		}
		id := x.ID
		posted, _, err := postEntry(db, entryHeader{At: at, Date: day, PeriodID: period, Memo: "Reminder fee " + x.Number + " " + x.CustomerName, Currency: x.Currency, RatePpm: rate,
			Source: "reminder", SourceID: &id, UserID: userID, CustomerID: x.CustomerID},
			[]postLine{{Account: ar, Debit: fee, BaseDebit: base}, {Account: income, Credit: fee, BaseCredit: base}})
		if err != nil {
			return 0, err
		}
		entry = posted
	}
	sent := at
	if sent == "" {
		sent = day + "T08:00:00Z"
	}
	res, err := db.Exec(`INSERT INTO reminders(invoice_id,run_id,level,sent_at,sent_by,fee,base_fee,new_due_date,entry_id) VALUES(?,?,?,?,?,?,?,?,?)`,
		x.ID, run, x.Level, sent, userID, fee, base, parseDay(day).AddDate(0, 0, reminderDays).Format(dayFormat), entry)
	if err != nil {
		return 0, err
	}
	if _, err := db.Exec(`UPDATE invoices SET fees=fees+?,base_claim=base_claim+?,reminder_level=?,last_reminder_at=?,version=version+1,updated_at=? WHERE id=?`,
		fee, base, x.Level, day, sent, x.ID); err != nil {
		return 0, err
	}
	id, _ := res.LastInsertId()
	return id, nil
}

// createRun is POST /api/reminders/runs: the picked invoices, or every candidate of a list query
// except some. An invoice that is no longer a candidate is left out and named.
func createRun(c *Ctx) (any, error) {
	var in struct {
		IDs    []int64 `json:"ids"`
		Query  *string `json:"query"`
		Except []int64 `json:"except"`
		Fee    int64   `json:"fee"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	company, err := loadCompany(c.db)
	if err != nil {
		return nil, err
	}
	v := fieldErrors{}
	if in.Fee < 0 || in.Fee > company.ReminderFeeMax {
		v.add("fee", "The fee can be at most "+moneyText(company.ReminderFeeMax, "NOK")+".")
	}
	if (in.Query == nil) == (len(in.IDs) == 0) {
		v.add("ids", "Choose at least one invoice.")
	}
	if len(in.IDs) > 500 {
		v.add("ids", "Remind at most 500 invoices at a time.")
	}
	period, err := checkPostingDate(c.db, c.today, v)
	if err != nil {
		return nil, err
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	skip, wanted := map[int64]bool{}, map[int64]bool{}
	for _, id := range in.Except {
		skip[id] = true
	}
	c.r.URL.RawQuery = ""
	if in.Query != nil {
		c.r.URL.RawQuery = *in.Query
	}
	for _, id := range in.IDs {
		wanted[id] = true
	}
	l := candidateList(c)
	if err := c.refused(); err != nil {
		return nil, err
	}
	var picked []*candidate
	if _, err := c.All(l, 20000, func(r *sql.Rows) error {
		x, err := scanCandidate(r, c.today)
		if err == nil && !skip[x.ID] && (in.Query != nil || wanted[x.ID]) {
			picked = append(picked, x)
			delete(wanted, x.ID)
		}
		return err
	}); err != nil {
		return nil, err
	}
	if len(picked) == 0 {
		return nil, fail(409, "nothingToRemind", "None of these invoices can be reminded now.")
	}
	if len(picked) > 500 {
		return nil, fieldErrors{"ids": "Remind at most 500 invoices at a time."}.err()
	}
	res, err := c.db.Exec(`INSERT INTO reminder_runs(created_by,created_at,count,total_fee) VALUES(?,?,0,0)`, c.user.ID, c.stamp())
	if err != nil {
		return nil, err
	}
	run, _ := res.LastInsertId()
	for _, x := range picked {
		if _, err := remindCore(c.db, c.user.ID, c.stamp(), c.today, period, run, x, in.Fee); err != nil {
			return nil, err
		}
		if err := c.audit("invoice.remind", "invoice", x.ID, fmt.Sprintf("%s level %d", x.Number, x.Level)); err != nil {
			return nil, err
		}
	}
	if err := closeRun(c.db, run); err != nil {
		return nil, err
	}
	if err := c.audit("reminder.run", "reminder_run", run, fmt.Sprintf("%d invoices", len(picked))); err != nil {
		return nil, err
	}
	c.status = 201
	return runBody(c.db, run, len(wanted))
}

// closeRun writes the figures of a run: how many letters, and their fees in NOK.
func closeRun(db DB, run int64) error {
	_, err := db.Exec(`UPDATE reminder_runs SET count=(SELECT COUNT(*) FROM reminders WHERE run_id=?1),total_fee=(SELECT COALESCE(SUM(base_fee),0) FROM reminders WHERE run_id=?1) WHERE id=?1`, run)
	return err
}

func runBody(db DB, id int64, skipped int) (any, error) {
	var at, by string
	var count, fee int64
	err := db.QueryRow(`SELECT r.created_at,u.name,r.count,r.total_fee FROM reminder_runs r JOIN users u ON u.id=r.created_by WHERE r.id=?`, id).Scan(&at, &by, &count, &fee)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That reminder run does not exist.")
	}
	if err != nil {
		return nil, err
	}
	items, err := loadReminders(db, `WHERE r.run_id=? ORDER BY c.name COLLATE NOCASE,i.number`, id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "createdAt": at, "createdBy": by, "count": count, "totalFee": fee, "skipped": skipped, "items": items}, nil
}

func getRun(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return runBody(c.db, id, 0)
}

func loadReminder(db DB, id int64) (*Reminder, error) {
	all, err := loadReminders(db, `WHERE r.id=?`, id)
	if err != nil {
		return nil, err
	}
	if len(all) == 0 {
		return nil, fail(404, "notFound", "That reminder does not exist.")
	}
	return &all[0], nil
}

// getReminder is what the letter prints: the reminder, its invoice, the customer and the seller.
func getReminder(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	r, err := loadReminder(c.db, id)
	if err != nil {
		return nil, err
	}
	inv, err := loadInvoice(c.db, r.InvoiceID, c.today)
	if err != nil {
		return nil, err
	}
	customer, err := loadCustomer(c.db, c.today, r.CustomerID)
	if err != nil {
		return nil, err
	}
	company, err := loadCompany(c.db)
	if err != nil {
		return nil, err
	}
	return map[string]any{"reminder": r, "invoice": inv, "customer": customer, "company": company}, nil
}

// cancelReminder takes back the latest reminder of an invoice that is not settled: the fee is
// reversed today and the invoice goes one level down.
func cancelReminder(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	r, err := loadReminder(c.db, id)
	if err != nil {
		return nil, err
	}
	inv, err := loadInvoiceHead(c.db, r.InvoiceID, c.today)
	if err != nil {
		return nil, err
	}
	var newer int64
	var entry sql.NullInt64
	var base int64
	if err := c.db.QueryRow(`SELECT entry_id,base_fee,(SELECT COUNT(*) FROM reminders n WHERE n.invoice_id=r.invoice_id AND n.id>r.id AND n.cancelled_at='') FROM reminders r WHERE r.id=?`, id).Scan(&entry, &base, &newer); err != nil {
		return nil, err
	}
	switch {
	case r.Cancelled:
		return nil, fail(409, "alreadyCancelled", "This reminder is cancelled already.")
	case newer > 0:
		return nil, fail(409, "notLatest", "Cancel the latest reminder first.")
	case inv.Status != "issued" || inv.Outstanding < r.Fee:
		return nil, fail(409, "feePaid", "The fee is paid, so the reminder cannot be cancelled.")
	}
	var reversal any
	if entry.Valid {
		if reversal, err = mirrorEntry(c.db, c.user.ID, c.stamp(), entry.Int64, c.today, "Reminder fee cancelled "+r.InvoiceNumber, "reminder", 0); err != nil {
			return nil, err
		}
	}
	if _, err := c.db.Exec(`UPDATE reminders SET cancelled_at=?,cancelled_entry_id=? WHERE id=?`, c.stamp(), reversal, id); err != nil {
		return nil, err
	}
	fees := inv.Fees - r.Fee
	if _, err := c.db.Exec(`UPDATE invoices SET fees=?,base_claim=base_claim-?,reminder_level=?,status=?,
 last_reminder_at=COALESCE((SELECT substr(sent_at,1,10) FROM reminders WHERE invoice_id=?5 AND cancelled_at='' ORDER BY id DESC LIMIT 1),''),version=version+1,updated_at=? WHERE id=?5`,
		fees, base, r.Level-1, invoiceStatus(inv.Gross, fees, inv.Credited, inv.Paid), inv.ID, c.stamp()); err != nil {
		return nil, err
	}
	if err := c.audit("invoice.remindCancel", "invoice", inv.ID, fmt.Sprintf("%s level %d", inv.Number, r.Level)); err != nil {
		return nil, err
	}
	return loadReminder(c.db, id)
}

// invoiceStatus is the status an issued invoice has by its amounts (plan 3.2, invariant 6).
func invoiceStatus(gross, fees, credited, paid int64) string {
	switch {
	case gross+fees-credited-paid > 0:
		return "issued"
	case credited >= gross:
		return "credited"
	}
	return "paid"
}

// holdInvoice keeps an invoice out of the reminders until a date, for a reason.
func holdInvoice(c *Ctx) (any, error) {
	var in struct {
		Until  string `json:"until"`
		Reason string `json:"reason"`
	}
	return c.setHold("invoice.hold", &in, func() (string, string, error) {
		in.Reason = strings.TrimSpace(in.Reason)
		v := fieldErrors{}
		if !validDate(in.Until) || in.Until <= c.today {
			v.add("until", "Choose a date after today.")
		}
		if in.Reason == "" {
			v.add("reason", "Give a reason.")
		} else if utf8.RuneCountInString(in.Reason) > 200 {
			v.add("reason", "Use at most 200 characters.")
		}
		return in.Until, in.Reason, v.err()
	})
}

func releaseInvoice(c *Ctx) (any, error) {
	var in struct{}
	return c.setHold("invoice.release", &in, func() (string, string, error) { return "", "", nil })
}

func (c *Ctx) setHold(action string, in any, read func() (string, string, error)) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	if err := c.decode(in); err != nil {
		return nil, err
	}
	until, reason, err := read()
	if err != nil {
		return nil, err
	}
	inv, err := loadInvoiceHead(c.db, id, c.today)
	if err != nil {
		return nil, err
	}
	if inv.Kind != "invoice" || inv.Status != "issued" {
		return nil, fail(409, "notOpen", "Only an open invoice can be held.")
	}
	if inv.HoldUntil == until && inv.HoldReason == reason {
		return c.asItIs(loadInvoice(c.db, id, c.today))
	}
	if _, err := c.db.Exec(`UPDATE invoices SET hold_until=?,hold_reason=?,version=version+1,updated_at=? WHERE id=?`, until, reason, c.stamp(), id); err != nil {
		return nil, err
	}
	if err := c.audit(action, "invoice", id, strings.TrimSpace(inv.Number+" "+until+" "+reason)); err != nil {
		return nil, err
	}
	return loadInvoice(c.db, id, c.today)
}
