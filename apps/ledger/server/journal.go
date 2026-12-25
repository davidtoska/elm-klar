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
	// VatCode marks the amount as gross: the server posts the net on the account and the tax on
	// the VAT account of the code, as a generated line.
	VatCode   string `json:"vatCode"`
	vatBase   int64  // on a generated tax line: the net amount the tax was computed on
	generated bool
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
	VatCode    string
	VatBase    int64 // base-currency amount the tax of a generated VAT line was computed on
	Generated  bool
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
	SupplierID int64  // the supplier behind a bill or its payment; stored on lines of the payables account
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
			BaseDebit: toBase(l.Debit, rate), BaseCredit: toBase(l.Credit, rate),
			VatCode: l.VatCode, VatBase: toBase(l.vatBase, rate), Generated: l.generated}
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
	type found struct {
		id     int64
		status string
	}
	p, err := remember(db, "period "+date, func() (p found, err error) {
		err = db.QueryRow(`SELECT id,status FROM periods WHERE start_date<=? AND end_date>=?`, date, date).Scan(&p.id, &p.status)
		if err == sql.ErrNoRows {
			return found{}, nil
		}
		return p, err
	})
	return p.id, p.status, err
}

// accountRules is what decides whether a line may be posted to an account.
type accountRules struct {
	code, kind, systemKey string
	postable, active      bool
}

// postingAccount reads the rules of an account; an unknown one gives sql.ErrNoRows.
func postingAccount(db DB, id int64) (accountRules, error) {
	return remember(db, "rules "+strconv.FormatInt(id, 10), func() (a accountRules, err error) {
		err = db.QueryRow(`SELECT code,kind,system_key,postable,active FROM accounts WHERE id=?`, id).Scan(&a.code, &a.kind, &a.systemKey, &a.postable, &a.active)
		return a, err
	})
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
	case status == "closed" || status == "closing":
		var label string
		if err := db.QueryRow(`SELECT label FROM periods WHERE id=?`, id).Scan(&label); err != nil {
			return 0, err
		}
		if status == "closed" {
			v.add("date", "The period "+label+" is closed.")
		} else {
			v.add("date", "The period "+label+" is waiting for close approval.")
		}
	}
	return id, nil
}

// validateEntry checks an entry and returns the period and the lines with base amounts.
func validateEntry(db DB, in *entryInput) (int64, []postLine, fieldErrors, error) {
	v := fieldErrors{}
	in.Memo = strings.TrimSpace(in.Memo)
	if validDate(in.Date) {
		for _, l := range in.Lines {
			if l.VatCode != "" {
				if err := vatTermFiledOn(db, in.Date); err != nil {
					return 0, nil, nil, err
				}
				break
			}
		}
	}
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
		a, err := postingAccount(db, l.AccountID)
		switch {
		case err == sql.ErrNoRows:
			v.add(key("accountId"), "Choose an account.")
		case err != nil:
			return 0, nil, nil, err
		case !a.postable:
			v.add(key("accountId"), "This is a header account; choose an account that can be posted to.")
		case !a.active:
			v.add(key("accountId"), "This account is inactive.")
		case a.systemKey == "ar" || a.systemKey == "ap":
			v.add(key("accountId"), "Receivables and payables are posted by invoices and bills, not by hand.")
		}
		if l.VatCode != "" && err == nil {
			info, found, verr := loadVat(db, l.VatCode)
			switch {
			case verr != nil:
				return 0, nil, nil, verr
			case !found:
				v.add(key("vatCode"), "Choose a VAT code from the list.")
			case !info.fitsAccount(a.kind):
				v.add(key("vatCode"), "This VAT code does not fit this kind of account.")
			}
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
		v.add("lines", fmt.Sprintf("Debits (%s) and credits (%s) must be equal.", moneyText(debit, in.Currency), moneyText(credit, in.Currency)))
	}
	if len(v) > 0 {
		return 0, nil, v, nil
	}
	expanded, err := expandVat(db, in.Lines)
	if err != nil {
		return 0, nil, nil, err
	}
	return period, baseLines(expanded, in.RatePpm), v, nil
}

// expandVat turns a line entered gross with a VAT code into the net line and a generated line
// for the tax, on the same side. A reverse-charge code keeps the line and adds the pair of
// generated lines (input VAT and output VAT) that cancel each other in the entry total.
func expandVat(db DB, lines []lineInput) ([]lineInput, error) {
	out := make([]lineInput, 0, len(lines)+2)
	for _, l := range lines {
		if l.VatCode == "" {
			out = append(out, l)
			continue
		}
		info, found, err := loadVat(db, l.VatCode)
		if err != nil {
			return nil, err
		}
		if !found || info.RateBp == 0 || info.Account == 0 {
			out = append(out, l) // a code without tax keeps its amount and its code
			continue
		}
		debit := l.Debit > 0
		amount := l.Credit
		if debit {
			amount = l.Debit
		}
		side := func(account, n int64) lineInput {
			if debit {
				return lineInput{AccountID: account, Debit: n}
			}
			return lineInput{AccountID: account, Credit: n}
		}
		opposite := func(account, n int64) lineInput {
			if debit {
				return lineInput{AccountID: account, Credit: n}
			}
			return lineInput{AccountID: account, Debit: n}
		}
		generated := func(x lineInput, base int64) lineInput {
			x.VatCode, x.vatBase, x.generated = l.VatCode, base, true
			x.Memo = l.Memo
			return x
		}
		if info.Direction == "reverse" {
			tax := taxOnNet(amount, info.RateBp)
			out = append(out, l)
			if tax != 0 && info.Reverse != 0 {
				out = append(out, generated(side(info.Account, tax), amount), generated(opposite(info.Reverse, tax), amount))
			}
			continue
		}
		net, tax := splitGross(amount, info.RateBp)
		if debit {
			l.Debit = net
		} else {
			l.Credit = net
		}
		out = append(out, l)
		if tax != 0 {
			out = append(out, generated(side(info.Account, tax), net))
		}
	}
	return out, nil
}

func minor(n int64) string { return fmt.Sprintf("%d.%02d", n/100, n%100) }

// postEntry inserts an entry with its lines. The lines must already be validated and balanced.
func postEntry(db DB, h entryHeader, lines []postLine) (int64, string, error) {
	for _, l := range lines {
		if l.VatCode != "" {
			if err := vatTermFiledOn(db, h.Date); err != nil {
				return 0, "", err
			}
			break
		}
	}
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
	return id, number, insertLines(db, id, h, lines)
}

// insertLines writes the lines of an entry and adds them to the balances of the period, up to 40
// lines in a statement. The receivables and advance lines name the customer, the payables lines the supplier.
func insertLines(db DB, id int64, h entryHeader, lines []postLine) error {
	if s, ok := db.(*stmtTx); ok && s.facts != nil {
		return s.addLines(id, h, lines)
	}
	const most = 40
	for from := 0; from < len(lines); from += most {
		part := lines[from:min(from+most, len(lines))]
		row := "(?,?,?,?,?,?,?,?,?,NULL,NULL,?,?,?),"
		party := h.CustomerID != 0 || h.SupplierID != 0
		if party {
			row = "(?,?,?,?,?,?,?,?,?,(SELECT NULLIF(?,0) FROM accounts WHERE id=? AND system_key IN ('ar','customer_advance')),(SELECT NULLIF(?,0) FROM accounts WHERE id=? AND system_key='ap'),?,?,?),"
		}
		args := make([]any, 0, len(part)*16)
		sums := make([]any, 0, len(part)*4)
		for i, l := range part {
			args = append(args, id, from+i+1, l.Account, l.Debit, l.Credit, l.BaseDebit, l.BaseCredit, l.Memo, h.Date)
			if party {
				args = append(args, h.CustomerID, l.Account, h.SupplierID, l.Account)
			}
			args = append(args, l.VatCode, l.VatBase, boolInt(l.Generated))
			sums = append(sums, l.Account, h.PeriodID, l.BaseDebit, l.BaseCredit)
		}
		if _, err := db.Exec(`INSERT INTO journal_lines(entry_id,line_no,account_id,debit,credit,base_debit,base_credit,memo,entry_date,customer_id,supplier_id,vat_code,vat_base,generated)
VALUES`+strings.TrimSuffix(strings.Repeat(row, len(part)), ","), args...); err != nil {
			return err
		}
		if _, err := db.Exec(`INSERT INTO period_balances(account_id,period_id,debit,credit) VALUES`+strings.TrimSuffix(strings.Repeat("(?,?,?,?),", len(part)), ",")+`
ON CONFLICT(account_id,period_id) DO UPDATE SET debit=debit+excluded.debit, credit=credit+excluded.credit`, sums...); err != nil {
			return err
		}
	}
	return nil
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

// EntryLine is a line in an entry detail.
type EntryLine struct {
	ID          int64  `json:"id"`
	AccountID   int64  `json:"accountId"`
	AccountCode string `json:"accountCode"`
	AccountName string `json:"accountName"`
	AccountNb   string `json:"accountNameNb"`
	Debit       int64  `json:"debit"`
	Credit      int64  `json:"credit"`
	BaseDebit   int64  `json:"baseDebit"`
	BaseCredit  int64  `json:"baseCredit"`
	Memo        string `json:"memo"`
	MemoNb      string `json:"memoNb,omitempty"`
	VatCode     string `json:"vatCode"`
	Generated   bool   `json:"generated"`
}

// Entry is the detail view of a journal entry.
type Entry struct {
	EntryRow
	Period       string      `json:"period"`
	PeriodID     int64       `json:"periodId"`
	PeriodStatus string      `json:"periodStatus"`
	RatePpm      int64       `json:"ratePpm"`
	SourceID     *int64      `json:"sourceId"`
	ReversesID   *int64      `json:"reversesId"`
	ReversesNo   string      `json:"reversesNumber"`
	ReversedByID *int64      `json:"reversedById"`
	ReversedByNo string      `json:"reversedByNumber"`
	CreatedAt    string      `json:"createdAt"`
	CreatedByID  int64       `json:"createdById"`
	Rows         []EntryLine `json:"lineItems"`
	Trail        []AuditRow  `json:"trail"`
	// The bank line a reconciliation matched this entry to, when one did (plan S16).
	BankAccountID int64  `json:"bankAccountId"`
	BankLine      string `json:"bankLine"`
}

func loadEntry(db DB, id int64) (*Entry, error) {
	var e Entry
	err := db.QueryRow(`SELECT e.id,e.number,e.entry_date,e.memo,e.currency,e.total,e.base_total,e.line_count,e.status,e.source,u.name,
 p.label,p.id,p.status,e.rate_ppm,e.source_id,e.reverses_id,COALESCE(o.number,''),e.created_at,
 e.reversed_by_id,COALESCE(rb.number,''),e.created_by
FROM journal_entries e JOIN users u ON u.id=e.created_by JOIN periods p ON p.id=e.period_id
LEFT JOIN journal_entries o ON o.id=e.reverses_id LEFT JOIN journal_entries rb ON rb.id=e.reversed_by_id WHERE e.id=+?`, id).
		Scan(&e.ID, &e.Number, &e.Date, &e.Memo, &e.Currency, &e.Total, &e.BaseTotal, &e.EntryRow.Lines, &e.Status, &e.Source, &e.CreatedBy,
			&e.Period, &e.PeriodID, &e.PeriodStatus, &e.RatePpm, &e.SourceID, &e.ReversesID, &e.ReversesNo, &e.CreatedAt, &e.ReversedByID, &e.ReversedByNo, &e.CreatedByID)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That journal entry does not exist.")
	}
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT l.id,l.account_id,a.code,a.name,a.name_nb,l.debit,l.credit,l.base_debit,l.base_credit,l.memo,l.vat_code,l.generated
FROM journal_lines l JOIN accounts a ON a.id=l.account_id WHERE l.entry_id=+? ORDER BY l.line_no`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	e.Rows = []EntryLine{}
	for rows.Next() {
		var l EntryLine
		if err := rows.Scan(&l.ID, &l.AccountID, &l.AccountCode, &l.AccountName, &l.AccountNb, &l.Debit, &l.Credit, &l.BaseDebit, &l.BaseCredit, &l.Memo, &l.VatCode, &l.Generated); err != nil {
			return nil, err
		}
		l.MemoNb = memoNb(l.Memo)
		e.Rows = append(e.Rows, l)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	err = db.QueryRow(`SELECT b.bank_account_id,b.description FROM bank_matches m JOIN bank_transactions b ON b.id=m.bank_txn_id WHERE m.entry_id=+? ORDER BY m.id LIMIT 1`, id).Scan(&e.BankAccountID, &e.BankLine)
	if err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	e.MemoNb = memoNb(e.Memo)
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
	if orig.CreatedByID == c.user.ID && c.user.Role != "admin" {
		return nil, fail(403, "sameUser", "An entry is reversed by someone other than its author, unless the user is an administrator.")
	}
	v := fieldErrors{}
	if in.Date == "" {
		in.Date = c.today
		if in.Date < orig.Date {
			in.Date = orig.Date
		}
	}
	period, err := checkPostingDate(c.db, in.Date, v)
	if err != nil {
		return nil, err
	}
	if validDate(in.Date) && in.Date < orig.Date {
		v.add("date", "The reversal cannot be dated before the entry.")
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
		lines[i] = postLine{Account: l.AccountID, Debit: l.Credit, Credit: l.Debit, BaseDebit: l.BaseCredit, BaseCredit: l.BaseDebit, Memo: l.Memo,
			VatCode: l.VatCode, Generated: l.Generated}
	}
	rid, number, err := postEntry(c.db, entryHeader{At: c.stamp(), Date: in.Date, PeriodID: period, Memo: "Reversal of " + orig.Number + ": " + in.Reason,
		Currency: orig.Currency, RatePpm: orig.RatePpm, Source: "manual", ReversesID: &id, UserID: c.user.ID}, lines)
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE journal_entries SET status='reversed', reversed_by_id=? WHERE id=?`, rid, id); err != nil {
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
