package main

import (
	"database/sql"
	"fmt"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

const (
	maxAmount = int64(10_000_000_000) // 100 million major units
	maxRate   = int64(100_000_000)    // 100 NOK per unit, in parts per million
	ppm       = int64(1_000_000)
)

type lineInput struct {
	AccountID int64  `json:"accountId"`
	Debit     int64  `json:"debit"`
	Credit    int64  `json:"credit"`
	Memo      string `json:"memo"`
}

type entryInput struct {
	Date     string      `json:"date"`
	Memo     string      `json:"memo"`
	Currency string      `json:"currency"`
	RatePpm  int64       `json:"ratePpm"`
	Lines    []lineInput `json:"lines"`
}

// postLine is a validated line with its base-currency amounts.
type postLine struct {
	Account    int64
	Debit      int64
	Credit     int64
	BaseDebit  int64
	BaseCredit int64
	Memo       string
}

type entryHeader struct {
	Date       string
	PeriodID   int64
	Memo       string
	Currency   string
	RatePpm    int64
	Source     string
	SourceID   *int64
	ReversesID *int64
	UserID     int64
	CustomerID int64  // the customer behind a document entry; stored on lines of the receivables account
	At         string // creation time as stored text; handlers pass c.stamp(), the seed leaves it empty
}

// toBase converts to NOK, rounding half away from zero (refunds and reversals are negative).
func toBase(amount, rate int64) int64 {
	if amount < 0 {
		return -((-amount*rate + ppm/2) / ppm)
	}
	return (amount*rate + ppm/2) / ppm
}

// ensurePeriod returns the period that holds the date and creates the month when it is
// missing.
func ensurePeriod(db DB, date string) (int64, error) {
	id, _, err := periodFor(db, date)
	if err != nil || id != 0 {
		return id, err
	}
	d, err := time.Parse("2006-01-02", date)
	if err != nil {
		return 0, err
	}
	start := time.Date(d.Year(), d.Month(), 1, 0, 0, 0, 0, time.UTC)
	end := start.AddDate(0, 1, -1)
	res, err := db.Exec(`INSERT INTO periods(label,start_date,end_date,fiscal_year) VALUES(?,?,?,?)`,
		start.Format("2006-01"), start.Format("2006-01-02"), end.Format("2006-01-02"), start.Year())
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

// baseLines converts each line to the base currency. A rounding difference between the
// base debits and credits goes onto the last line so that the base entry balances too.
func baseLines(lines []lineInput, rate int64) []postLine {
	out := make([]postLine, len(lines))
	var d, k int64
	for i, l := range lines {
		out[i] = postLine{Account: l.AccountID, Debit: l.Debit, Credit: l.Credit, Memo: strings.TrimSpace(l.Memo),
			BaseDebit: toBase(l.Debit, rate), BaseCredit: toBase(l.Credit, rate)}
		d += out[i].BaseDebit
		k += out[i].BaseCredit
	}
	if diff := d - k; diff != 0 && len(out) > 0 {
		last := &out[len(out)-1]
		if last.Credit > 0 {
			last.BaseCredit += diff
		} else {
			last.BaseDebit -= diff
		}
	}
	return out
}

// periodFor finds the period that holds a date, and its status.
func periodFor(db DB, date string) (int64, string, error) {
	var id int64
	var status string
	err := db.QueryRow(`SELECT id,status FROM periods WHERE start_date<=? AND end_date>=?`, date, date).Scan(&id, &status)
	if err == sql.ErrNoRows {
		return 0, "", nil
	}
	return id, status, err
}

// checkPostingDate adds a "date" error when no open period holds the date.
func checkPostingDate(db DB, date string, v fieldErrors) (int64, error) {
	if !validDate(date) {
		v.add("date", "Enter a date as YYYY-MM-DD.")
		return 0, nil
	}
	id, status, err := periodFor(db, date)
	if err != nil {
		return 0, err
	}
	switch {
	case id == 0:
		v.add("date", "No accounting period covers this date.")
	case status == "closed":
		v.add("date", "The period of this date is closed.")
	case status == "closing":
		v.add("date", "The period of this date is waiting for close approval.")
	}
	return id, nil
}

// validateEntry checks an entry and returns the period and the lines with base amounts.
func validateEntry(db DB, in *entryInput) (int64, []postLine, fieldErrors, error) {
	v := fieldErrors{}
	in.Memo = strings.TrimSpace(in.Memo)
	period, err := checkPostingDate(db, in.Date, v)
	if err != nil {
		return 0, nil, nil, err
	}
	if in.Memo == "" {
		v.add("memo", "Describe the entry.")
	} else if utf8.RuneCountInString(in.Memo) > 200 {
		v.add("memo", "Use at most 200 characters.")
	}
	if !validCurrency(in.Currency) {
		v.add("currency", "Choose a supported currency.")
	}
	if in.Currency == "NOK" {
		in.RatePpm = ppm
	} else if in.RatePpm <= 0 || in.RatePpm > maxRate {
		v.add("ratePpm", "Enter a positive exchange rate to NOK.")
	}
	if len(in.Lines) < 2 {
		v.add("lines", "An entry needs at least two lines.")
	}
	if len(in.Lines) > 100 {
		v.add("lines", "An entry may have at most 100 lines.")
	}
	var debit, credit int64
	for i, l := range in.Lines {
		key := func(f string) string { return "lines." + strconv.Itoa(i) + "." + f }
		var postable, active int
		err := db.QueryRow(`SELECT postable,active FROM accounts WHERE id=?`, l.AccountID).Scan(&postable, &active)
		switch {
		case err == sql.ErrNoRows:
			v.add(key("accountId"), "Choose an account.")
		case err != nil:
			return 0, nil, nil, err
		case postable == 0:
			v.add(key("accountId"), "This is a header account; choose an account that can be posted to.")
		case active == 0:
			v.add(key("accountId"), "This account is inactive.")
		}
		switch {
		case l.Debit < 0 || l.Credit < 0:
			v.add(key("debit"), "Amounts cannot be negative.")
		case l.Debit > maxAmount || l.Credit > maxAmount:
			v.add(key("debit"), "The amount is too large.")
		case l.Debit > 0 && l.Credit > 0:
			v.add(key("debit"), "Use either debit or credit on one line, not both.")
		case l.Debit == 0 && l.Credit == 0:
			v.add(key("debit"), "Enter a debit or a credit amount.")
		}
		debit += l.Debit
		credit += l.Credit
	}
	if len(in.Lines) >= 2 && debit != credit {
		v.add("lines", fmt.Sprintf("Debits (%s) and credits (%s) must be equal.", minor(debit), minor(credit)))
	}
	if len(v) > 0 {
		return 0, nil, v, nil
	}
	return period, baseLines(in.Lines, in.RatePpm), v, nil
}

func minor(n int64) string { return fmt.Sprintf("%d.%02d", n/100, n%100) }

// postEntry inserts an entry with its lines. The lines must already be validated and balanced.
func postEntry(db DB, h entryHeader, lines []postLine) (int64, string, error) {
	if h.PeriodID == 0 {
		p, err := ensurePeriod(db, h.Date)
		if err != nil {
			return 0, "", err
		}
		h.PeriodID = p
	}
	number, err := nextNumber(db, "journal", "JE", 6)
	if err != nil {
		return 0, "", err
	}
	if h.At == "" {
		h.At = now()
	}
	var total, baseTotal int64
	for _, l := range lines {
		total += l.Debit
		baseTotal += l.BaseDebit
	}
	res, err := db.Exec(`INSERT INTO journal_entries(number,entry_date,period_id,memo,currency,rate_ppm,total,base_total,line_count,source,source_id,reverses_id,created_by,created_at)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)`, number, h.Date, h.PeriodID, h.Memo, h.Currency, h.RatePpm, total, baseTotal, len(lines), h.Source, h.SourceID, h.ReversesID, h.UserID, h.At)
	if err != nil {
		return 0, "", err
	}
	id, _ := res.LastInsertId()
	for i, l := range lines {
		var customer any
		if h.CustomerID != 0 {
			customer = h.CustomerID
		}
		if _, err := db.Exec(`INSERT INTO journal_lines(entry_id,line_no,account_id,debit,credit,base_debit,base_credit,memo,entry_date,customer_id)
VALUES(?,?,?,?,?,?,?,?,?,(SELECT ? FROM accounts WHERE id=? AND system_key='ar'))`,
			id, i+1, l.Account, l.Debit, l.Credit, l.BaseDebit, l.BaseCredit, l.Memo, h.Date, customer, l.Account); err != nil {
			return 0, "", err
		}
		if _, err := db.Exec(`INSERT INTO period_balances(account_id,period_id,debit,credit) VALUES(?,?,?,?)
ON CONFLICT(account_id,period_id) DO UPDATE SET debit=debit+excluded.debit, credit=credit+excluded.credit`,
			l.Account, h.PeriodID, l.BaseDebit, l.BaseCredit); err != nil {
			return 0, "", err
		}
	}
	return id, number, nil
}

func createJournal(c *Ctx) (any, error) {
	var in entryInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	period, lines, v, err := validateEntry(c.db, &in)
	if err != nil {
		return nil, err
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	id, number, err := postEntry(c.db, entryHeader{At: c.stamp(), Date: in.Date, PeriodID: period, Memo: in.Memo, Currency: in.Currency,
		RatePpm: in.RatePpm, Source: "manual", UserID: c.user.ID}, lines)
	if err != nil {
		return nil, err
	}
	if err := c.audit("journal.post", "journal", id, number+" "+in.Memo); err != nil {
		return nil, err
	}
	c.status = 201
	return loadEntry(c.db, id)
}

// EntryRow is one row of the journal list.
type EntryRow struct {
	ID        int64  `json:"id"`
	Number    string `json:"number"`
	Date      string `json:"date"`
	Memo      string `json:"memo"`
	Currency  string `json:"currency"`
	Total     int64  `json:"total"`
	BaseTotal int64  `json:"baseTotal"`
	Lines     int    `json:"lines"`
	Status    string `json:"status"`
	Source    string `json:"source"`
	CreatedBy string `json:"createdBy"`
}

func listJournal(c *Ctx) (any, error) {
	l := &listSpec{
		columns: `e.id,e.number,e.entry_date,e.memo,e.currency,e.total,e.base_total,e.line_count,e.status,e.source,u.name`,
		from:    `journal_entries e JOIN users u ON u.id=e.created_by`,
		sorts: map[string]string{"date": "e.entry_date", "number": "e.number", "total": "e.base_total",
			"memo": "e.memo COLLATE NOCASE", "lines": "e.line_count"},
		defaultSort: "date", defaultDir: "desc",
	}
	l.like(c.str("q"), "e.number", "e.memo")
	c.dateFilter(l, "e.entry_date")
	if c.oneOf("status", "posted", "reversed") {
		l.and("e.status = ?", c.str("status"))
	}
	if c.oneOf("currency", currencies...) {
		l.and("e.currency = ?", c.str("currency"))
	}
	if c.oneOf("source", "manual", "payment", "credit_note", "invoice") {
		l.and("e.source = ?", c.str("source"))
	}
	if a, err := strconv.ParseInt(c.str("accountId"), 10, 64); err == nil {
		l.and("EXISTS (SELECT 1 FROM journal_lines x WHERE x.entry_id=e.id AND x.account_id=?)", a)
	}
	return c.paged(l, func(r *sql.Rows) (any, error) {
		var e EntryRow
		err := r.Scan(&e.ID, &e.Number, &e.Date, &e.Memo, &e.Currency, &e.Total, &e.BaseTotal, &e.Lines, &e.Status, &e.Source, &e.CreatedBy)
		return e, err
	})
}

// EntryLine is a line in an entry detail.
type EntryLine struct {
	ID          int64  `json:"id"`
	AccountID   int64  `json:"accountId"`
	AccountCode string `json:"accountCode"`
	AccountName string `json:"accountName"`
	Debit       int64  `json:"debit"`
	Credit      int64  `json:"credit"`
	BaseDebit   int64  `json:"baseDebit"`
	BaseCredit  int64  `json:"baseCredit"`
	Memo        string `json:"memo"`
}

// Entry is the detail view of a journal entry.
type Entry struct {
	EntryRow
	Period       string      `json:"period"`
	RatePpm      int64       `json:"ratePpm"`
	SourceID     *int64      `json:"sourceId"`
	ReversesID   *int64      `json:"reversesId"`
	ReversesNo   string      `json:"reversesNumber"`
	ReversedByID *int64      `json:"reversedById"`
	ReversedByNo string      `json:"reversedByNumber"`
	CreatedAt    string      `json:"createdAt"`
	Rows         []EntryLine `json:"lineItems"`
	Trail        []AuditRow  `json:"trail"`
}

func loadEntry(db DB, id int64) (*Entry, error) {
	var e Entry
	err := db.QueryRow(`SELECT e.id,e.number,e.entry_date,e.memo,e.currency,e.total,e.base_total,e.line_count,e.status,e.source,u.name,
 p.label,e.rate_ppm,e.source_id,e.reverses_id,COALESCE(o.number,''),e.created_at,
 (SELECT r.id FROM journal_entries r WHERE r.reverses_id=e.id),COALESCE((SELECT r.number FROM journal_entries r WHERE r.reverses_id=e.id),'')
FROM journal_entries e JOIN users u ON u.id=e.created_by JOIN periods p ON p.id=e.period_id
LEFT JOIN journal_entries o ON o.id=e.reverses_id WHERE e.id=?`, id).
		Scan(&e.ID, &e.Number, &e.Date, &e.Memo, &e.Currency, &e.Total, &e.BaseTotal, &e.EntryRow.Lines, &e.Status, &e.Source, &e.CreatedBy,
			&e.Period, &e.RatePpm, &e.SourceID, &e.ReversesID, &e.ReversesNo, &e.CreatedAt, &e.ReversedByID, &e.ReversedByNo)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That journal entry does not exist.")
	}
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT l.id,l.account_id,a.code,a.name,l.debit,l.credit,l.base_debit,l.base_credit,l.memo
FROM journal_lines l JOIN accounts a ON a.id=l.account_id WHERE l.entry_id=? ORDER BY l.line_no`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	e.Rows = []EntryLine{}
	for rows.Next() {
		var l EntryLine
		if err := rows.Scan(&l.ID, &l.AccountID, &l.AccountCode, &l.AccountName, &l.Debit, &l.Credit, &l.BaseDebit, &l.BaseCredit, &l.Memo); err != nil {
			return nil, err
		}
		e.Rows = append(e.Rows, l)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	e.Trail, err = trailOf(db, "journal", id)
	return &e, err
}

func getJournal(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return loadEntry(c.db, id)
}

// reverseJournal posts the mirror image of a posted entry and marks the original reversed.
func reverseJournal(c *Ctx) (any, error) {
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
	orig, err := loadEntry(c.db, id)
	if err != nil {
		return nil, err
	}
	if orig.Status != "posted" || orig.ReversesID != nil {
		return nil, fail(409, "notReversible", "Only a posted entry that is not itself a reversal can be reversed.")
	}
	if orig.Source != "manual" {
		return nil, fail(409, "sourceLocked", "This entry came from an invoice or payment. Use a credit note instead.")
	}
	v := fieldErrors{}
	if in.Date == "" {
		in.Date = c.today
	}
	period, err := checkPostingDate(c.db, in.Date, v)
	if err != nil {
		return nil, err
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Reason == "" {
		v.add("reason", "Give a reason for the reversal.")
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	lines := make([]postLine, len(orig.Rows))
	for i, l := range orig.Rows {
		lines[i] = postLine{Account: l.AccountID, Debit: l.Credit, Credit: l.Debit, BaseDebit: l.BaseCredit, BaseCredit: l.BaseDebit, Memo: l.Memo}
	}
	rid, number, err := postEntry(c.db, entryHeader{At: c.stamp(), Date: in.Date, PeriodID: period, Memo: "Reversal of " + orig.Number + ": " + in.Reason,
		Currency: orig.Currency, RatePpm: orig.RatePpm, Source: "manual", ReversesID: &id, UserID: c.user.ID}, lines)
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE journal_entries SET status='reversed' WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.audit("journal.reverse", "journal", id, orig.Number+" reversed by "+number+": "+in.Reason); err != nil {
		return nil, err
	}
	if err := c.audit("journal.post", "journal", rid, number+" reversal"); err != nil {
		return nil, err
	}
	c.status = 201
	return loadEntry(c.db, rid)
}
