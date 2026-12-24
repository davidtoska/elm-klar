package main

import (
	"database/sql"
	"fmt"
	"strconv"
	"strings"
	"time"
)

// vatSQL is migration 14 (plan S20): a row exists only once a term is filed. The snapshot is the
// return as it was filed; the settlement entry moved the term's VAT to the settlement account.
const vatSQL = `
CREATE TABLE vat_returns(
  id INTEGER PRIMARY KEY, term TEXT NOT NULL UNIQUE, from_date TEXT NOT NULL, to_date TEXT NOT NULL,
  due_date TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'filed' CHECK(status IN ('open','filed')),
  filed_by INTEGER REFERENCES users(id), filed_at TEXT, entry_id INTEGER REFERENCES journal_entries(id),
  payable INTEGER NOT NULL DEFAULT 0, paid_entry_id INTEGER REFERENCES journal_entries(id),
  snapshot_json TEXT NOT NULL DEFAULT '', version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX vat_returns_from ON vat_returns(from_date);
`

// vatTerm is one two-month term. Terms are computed from dates; only a filed term has a row.
type vatTerm struct {
	Label string `json:"term"`
	From  string `json:"from"`
	To    string `json:"to"`
	Due   string `json:"dueDate"`
}

// vatTermDue lists the due dates by term number: 10 April, 10 June, 31 August, 10 October,
// 10 December and 10 February of the next year.
func vatTermOf(year, n int) vatTerm {
	first := time.Month((n-1)*2 + 1)
	start := time.Date(year, first, 1, 0, 0, 0, 0, time.UTC)
	end := start.AddDate(0, 2, -1)
	due := [6]time.Time{
		time.Date(year, 4, 10, 0, 0, 0, 0, time.UTC), time.Date(year, 6, 10, 0, 0, 0, 0, time.UTC),
		time.Date(year, 8, 31, 0, 0, 0, 0, time.UTC), time.Date(year, 10, 10, 0, 0, 0, 0, time.UTC),
		time.Date(year, 12, 10, 0, 0, 0, 0, time.UTC), time.Date(year+1, 2, 10, 0, 0, 0, 0, time.UTC)}[n-1]
	return vatTerm{Label: fmt.Sprintf("%d-T%d", year, n), From: start.Format(dayFormat), To: end.Format(dayFormat), Due: due.Format(dayFormat)}
}

// termContaining is the term that holds a day.
func termContaining(day time.Time) vatTerm {
	return vatTermOf(day.Year(), (int(day.Month())-1)/2+1)
}

// parseTerm reads a label such as 2026-T5.
func parseTerm(label string) (vatTerm, bool) {
	year, rest, ok := strings.Cut(label, "-T")
	y, err1 := strconv.Atoi(year)
	n, err2 := strconv.Atoi(rest)
	if !ok || err1 != nil || err2 != nil || n < 1 || n > 6 || y < 2000 || y > 2100 {
		return vatTerm{}, false
	}
	return vatTermOf(y, n), true
}

// previousTerm is the term before t.
func previousTerm(t vatTerm) vatTerm {
	d := parseDay(t.From).AddDate(0, 0, -1)
	return termContaining(d)
}

// vatRow is the return of one VAT code: basis and tax in the base currency. Tax is what the
// code adds to the amount payable: output tax is positive, input tax negative.
type vatRow struct {
	Code    string `json:"code"`
	Name    string `json:"name"`
	NameNb  string `json:"nameNb"`
	Group   string `json:"group"`
	RateBp  int64  `json:"rateBp"`
	Basis   int64  `json:"basis"`
	Tax     int64  `json:"tax"`
	Lines   int64  `json:"lines"`
	Account string `json:"account"`
}

// vatReturn is the return of one term, computed from journal lines (plan 5.4). Entries with
// source `vat` (the settlements) are left out on both sides of the reconciliation.
type vatReturn struct {
	vatTerm
	Status     string   `json:"status"`
	Rows       []vatRow `json:"rows"`
	Payable    int64    `json:"payable"`
	Movement   int64    `json:"movement"`
	Difference int64    `json:"difference"`
	Uncoded    int64    `json:"uncodedLines"`
	FiledAt    int64    `json:"filedAt,omitempty"`
	FiledBy    string   `json:"filedBy,omitempty"`
	EntryID    int64    `json:"entryId,omitempty"`
	PaidEntry  int64    `json:"paidEntryId,omitempty"`
	Ended      bool     `json:"ended"`
	CanFile    bool     `json:"canFile"`
	Revision   int      `json:"revision"` // the last filed one, 0 before the first
	Reason     string   `json:"reason"`   // why a filed term is open again
	Blocked    string   `json:"blocked,omitempty"`
}

func computeVatReturn(db DB, t vatTerm) (*vatReturn, error) {
	ret := &vatReturn{vatTerm: t, Status: "open", Rows: []vatRow{}}
	rows, err := db.Query(`SELECT v.code,v.name,v.name_nb,v.return_group,v.rate_bp,v.direction,COALESCE(a.code,''),
  COUNT(*),
  COALESCE(SUM(CASE WHEN l.generated=1 THEN l.base_credit-l.base_debit ELSE 0 END),0),
  COALESCE(SUM(CASE WHEN l.generated=1 AND l.account_id=v.account_id THEN
      CASE WHEN v.direction='output' THEN (CASE WHEN l.base_credit>l.base_debit THEN l.vat_base ELSE -l.vat_base END)
           ELSE (CASE WHEN l.base_debit>l.base_credit THEN l.vat_base ELSE -l.vat_base END) END ELSE 0 END),0),
  COALESCE(SUM(CASE WHEN l.generated=0 THEN l.base_credit-l.base_debit ELSE 0 END),0)
FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id JOIN vat_codes v ON v.code=l.vat_code
LEFT JOIN accounts a ON a.id=v.account_id
WHERE l.vat_code<>'' AND e.source<>'vat' AND l.entry_date>=? AND l.entry_date<=?
GROUP BY v.code ORDER BY CAST(v.code AS INTEGER)`, t.From, t.To)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var r vatRow
		var direction string
		var taxCredit, taxBasis, netCredit int64
		if err := rows.Scan(&r.Code, &r.Name, &r.NameNb, &r.Group, &r.RateBp, &direction, &r.Account, &r.Lines, &taxCredit, &taxBasis, &netCredit); err != nil {
			return nil, err
		}
		r.Tax = taxCredit
		r.Basis = taxBasis
		if r.RateBp == 0 || direction == "none" {
			// Zero-rated and outside the act: the basis is the amount on the coded lines.
			r.Basis = netCredit
			if direction == "input" {
				r.Basis = -netCredit
			}
		}
		ret.Rows = append(ret.Rows, r)
		ret.Payable += r.Tax
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	rows.Close()
	// What the VAT accounts moved in the term, and the lines there that carry no code.
	if err := db.QueryRow(`SELECT COALESCE(SUM(l.base_credit-l.base_debit),0) FROM journal_lines l
JOIN journal_entries e ON e.id=l.entry_id
WHERE e.source<>'vat' AND l.entry_date>=? AND l.entry_date<=?
  AND l.account_id IN (SELECT account_id FROM vat_codes WHERE account_id IS NOT NULL UNION SELECT reverse_account_id FROM vat_codes WHERE reverse_account_id IS NOT NULL)`,
		t.From, t.To).Scan(&ret.Movement); err != nil {
		return nil, err
	}
	if err := db.QueryRow(`SELECT COUNT(*) FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id
WHERE e.source<>'vat' AND l.vat_code='' AND l.entry_date>=? AND l.entry_date<=?
  AND l.account_id IN (SELECT account_id FROM vat_codes WHERE account_id IS NOT NULL UNION SELECT reverse_account_id FROM vat_codes WHERE reverse_account_id IS NOT NULL)`,
		t.From, t.To).Scan(&ret.Uncoded); err != nil {
		return nil, err
	}
	ret.Difference = ret.Payable - ret.Movement
	return ret, nil
}

// termState adds the filing facts: the stored row for a filed term, and for an open one whether
// it may be filed now.
func termState(db DB, t vatTerm, today string) (*vatReturn, error) {
	ret, err := computeVatReturn(db, t)
	if err != nil {
		return nil, err
	}
	ret.Ended = t.To < today
	var filedAt sql.NullString
	var filedBy sql.NullString
	var entry, paid sql.NullInt64
	var payable int64
	var status string
	err = db.QueryRow(`SELECT r.status,r.revision,r.reopen_reason,r.filed_at,COALESCE(u.name,''),r.entry_id,r.paid_entry_id,r.payable FROM vat_returns r
LEFT JOIN users u ON u.id=r.filed_by WHERE r.term=?`, t.Label).Scan(&status, &ret.Revision, &ret.Reason, &filedAt, &filedBy, &entry, &paid, &payable)
	switch {
	case err == nil && status == "filed":
		ret.Status = "filed"
		if ts, e := time.Parse(time.RFC3339, filedAt.String); e == nil {
			ret.FiledAt = ts.UnixMilli()
		}
		ret.FiledBy, ret.EntryID, ret.PaidEntry = filedBy.String, entry.Int64, paid.Int64
		ret.Payable = payable
		return ret, nil
	case err != nil && err != sql.ErrNoRows:
		return nil, err
	}
	ret.Blocked, err = fileBlock(db, ret, today)
	ret.CanFile = ret.Blocked == "" && err == nil
	return ret, err
}

// fileBlock says why a term cannot be filed now, or "" when it can.
func fileBlock(db DB, ret *vatReturn, today string) (string, error) {
	if !ret.Ended {
		return "The term has not ended.", nil
	}
	if ret.Difference != 0 {
		return "The return does not equal the movement on the VAT accounts.", nil
	}
	prev := previousTerm(ret.vatTerm)
	var coded int64
	if err := db.QueryRow(`SELECT COUNT(*) FROM journal_lines WHERE vat_code<>'' AND entry_date<=?`, prev.To).Scan(&coded); err != nil {
		return "", err
	}
	if coded > 0 {
		var filed int64
		if err := db.QueryRow(`SELECT COUNT(*) FROM vat_returns WHERE term=? AND status='filed'`, prev.Label).Scan(&filed); err != nil {
			return "", err
		}
		if filed == 0 {
			return "The earlier term " + prev.Label + " is not filed.", nil
		}
	}
	var open string
	err := db.QueryRow(`SELECT label FROM periods WHERE ?>=start_date AND ?<=end_date AND status<>'open'`, today, today).Scan(&open)
	if err == nil {
		return "The period " + open + " is not open.", nil
	}
	if err != sql.ErrNoRows {
		return "", err
	}
	return "", nil
}

// fileVatCore files a term: it stores the revision and posts the settlement entry dated on the
// day given (today for a user), source `vat`, one line per VAT account moving what is not settled
// yet to the settlement account. No line carries a VAT code.
func fileVatCore(db DB, userID int64, at string, t vatTerm, day string) (int64, error) {
	ret, err := computeVatReturn(db, t)
	if err != nil {
		return 0, err
	}
	settled, err := settledVat(db, t.Label)
	if err != nil {
		return 0, err
	}
	var lines []postLine
	rows, err := db.Query(`SELECT l.account_id,SUM(l.base_credit-l.base_debit) FROM journal_lines l
JOIN journal_entries e ON e.id=l.entry_id
WHERE e.source<>'vat' AND l.entry_date>=? AND l.entry_date<=?
  AND l.account_id IN (SELECT account_id FROM vat_codes WHERE account_id IS NOT NULL UNION SELECT reverse_account_id FROM vat_codes WHERE reverse_account_id IS NOT NULL)
GROUP BY l.account_id HAVING SUM(l.base_credit-l.base_debit)<>0 ORDER BY l.account_id`, t.From, t.To)
	if err != nil {
		return 0, err
	}
	var total, change int64
	nets := []([2]int64){}
	for rows.Next() {
		var acc, net int64
		if err := rows.Scan(&acc, &net); err != nil {
			rows.Close()
			return 0, err
		}
		total += net
		nets = append(nets, [2]int64{acc, net - settled[acc]})
		delete(settled, acc)
	}
	if err := rows.Err(); err != nil {
		return 0, err
	}
	rows.Close()
	for _, acc := range sortedKeys(settled) {
		nets = append(nets, [2]int64{acc, -settled[acc]})
	}
	for _, n := range nets {
		acc, net := n[0], n[1]
		if net == 0 {
			continue
		}
		l := postLine{Account: acc, Memo: "VAT " + t.Label}
		if net > 0 {
			l.Debit, l.BaseDebit = net, net
		} else {
			l.Credit, l.BaseCredit = -net, -net
		}
		lines = append(lines, l)
		change += net
	}
	var settle int64
	if err := db.QueryRow(`SELECT id FROM accounts WHERE system_key='vat_settlement'`).Scan(&settle); err != nil {
		return 0, err
	}
	var entry any
	if len(lines) > 0 {
		l := postLine{Account: settle, Memo: "VAT " + t.Label}
		if change > 0 {
			l.Credit, l.BaseCredit = change, change
		} else {
			l.Debit, l.BaseDebit = -change, -change
		}
		if change != 0 {
			lines = append(lines, l)
		}
		id, _, err := postEntry(db, entryHeader{Date: day, Memo: "VAT return " + t.Label, Currency: "NOK", RatePpm: ppm, Source: "vat", UserID: userID, At: at}, lines)
		if err != nil {
			return 0, err
		}
		entry = id
	}
	return storeVatReturn(db, userID, at, ret, total, entry)
}

// vatTermFiledOn refuses a coded line dated inside a filed term (invariant 7).
func vatTermFiledOn(db DB, date string) error {
	var label string
	err := db.QueryRow(`SELECT term FROM vat_returns WHERE status='filed' AND from_date<=? AND to_date>=?`, date, date).Scan(&label)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	return fail(409, "vatTermFiled", "The VAT term "+label+" is filed, so nothing with a VAT code can be posted on "+date+".")
}

// suggestVat is score 75 of the match engine: an outgoing line that equals what is left to pay of a
// filed term becomes an entry to the settlement account.
func suggestVat(db DB, ln *lineCtx) ([]Suggestion, error) {
	if ln.Amount >= 0 || ln.Currency != "NOK" {
		return nil, nil
	}
	var term string
	err := db.QueryRow(`SELECT r.term FROM vat_returns r JOIN vat_return_versions v ON v.return_id=r.id WHERE r.status='filed' AND v.paid_entry_id IS NULL
 GROUP BY r.id HAVING SUM(v.amount)=? ORDER BY r.from_date LIMIT 1`, -ln.Amount).Scan(&term)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var code string
	if err := db.QueryRow(`SELECT code FROM accounts WHERE system_key='vat_settlement'`).Scan(&code); err != nil {
		return nil, err
	}
	return []Suggestion{{Score: 75, Kind: "vat", Badge: "vat", Acceptable: true, EntryNumber: term, EntryMemo: "VAT " + term, OtherAccount: code}}, nil
}

// markVatPaid records the entry that paid a filed term: a payment out of the bank to the
// settlement account of exactly what the term still owes sets paid_entry_id.
func markVatPaid(db DB, account, amount, entryID int64) error {
	if amount >= 0 {
		return nil
	}
	var id int64
	err := db.QueryRow(`SELECT r.id FROM vat_returns r JOIN vat_return_versions v ON v.return_id=r.id WHERE r.status='filed' AND v.paid_entry_id IS NULL
  AND +?=(SELECT id FROM accounts WHERE system_key='vat_settlement') GROUP BY r.id HAVING SUM(v.amount)=+? ORDER BY r.from_date LIMIT 1`, account, -amount).Scan(&id)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE vat_return_versions SET paid_entry_id=? WHERE return_id=? AND paid_entry_id IS NULL`, entryID, id); err != nil {
		return err
	}
	_, err = db.Exec(`UPDATE vat_returns SET paid_entry_id=? WHERE id=?`, entryID, id)
	return err
}
