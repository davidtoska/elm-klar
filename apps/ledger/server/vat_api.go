package main

import (
	"database/sql"
	"encoding/json"
	"time"
)

// GET /api/vat/terms: the six terms of this and the last year that has coded lines, newest first.
func listVatTerms(c *Ctx) (any, error) {
	today := parseDay(c.today)
	var first string
	if err := c.db.QueryRow(`SELECT COALESCE(MIN(entry_date),'') FROM journal_lines WHERE vat_code<>''`).Scan(&first); err != nil {
		return nil, err
	}
	current := termContaining(today)
	out := []*vatReturn{}
	for t := current; ; t = previousTerm(t) {
		if first != "" && t.To < first && len(out) > 0 {
			break
		}
		if first == "" && len(out) >= 6 {
			break
		}
		s, err := filedTerm(c.db, t)
		if err == nil && s == nil {
			s, err = termState(c.db, t, c.today)
		}
		if err != nil {
			return nil, err
		}
		out = append(out, s)
		if len(out) >= 24 {
			break
		}
	}
	return map[string]any{"rows": out, "total": len(out), "current": current.Label}, nil
}

// filedTerm is a filed term as it was filed: the term is locked, so the list reads the stored
// return instead of adding up its lines again (the page of one term still does). Nil for a term
// that is not filed.
func filedTerm(db DB, t vatTerm) (*vatReturn, error) {
	ret := &vatReturn{vatTerm: t, Status: "filed", Ended: true}
	var at, rows string
	err := db.QueryRow(`SELECT r.revision,r.reopen_reason,COALESCE(r.filed_at,''),COALESCE(u.name,''),COALESCE(r.entry_id,0),COALESCE(r.paid_entry_id,0),r.payable,v.rows_json
 FROM vat_returns r JOIN vat_return_versions v ON v.return_id=r.id AND v.revision=r.revision LEFT JOIN users u ON u.id=r.filed_by
 WHERE r.term=? AND r.status='filed' AND v.rows_json<>''`, t.Label).Scan(&ret.Revision, &ret.Reason, &at, &ret.FiledBy, &ret.EntryID, &ret.PaidEntry, &ret.Payable, &rows)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	if ts, e := time.Parse(time.RFC3339, at); e == nil {
		ret.FiledAt = ts.UnixMilli()
	}
	ret.Movement = ret.Payable
	return ret, json.Unmarshal([]byte(rows), &ret.Rows)
}

func termParam(c *Ctx) (vatTerm, error) {
	t, ok := parseTerm(c.r.PathValue("term"))
	if !ok {
		return t, fail(404, "notFound", "There is no such VAT term.")
	}
	return t, nil
}

func getVatTerm(c *Ctx) (any, error) {
	t, err := termParam(c)
	if err != nil {
		return nil, err
	}
	return termDetail(c, t)
}

type vatLine struct {
	ID      int64  `json:"id"`
	EntryID int64  `json:"entryId"`
	Number  string `json:"number"`
	Date    string `json:"date"`
	Memo    string `json:"memo"`
	MemoNb  string `json:"memoNb,omitempty"`
	Account string `json:"account"`
	Code    string `json:"code"`
	Basis   *int64 `json:"basis"` // null on a line the return takes no basis from
	Tax     int64  `json:"tax"`
}

// GET /api/vat/terms/:term/lines?code=: the journal lines behind one row of the return (at most 200).
// The basis stands where computeVatReturn takes it from, so the lines add up to the row: on the
// VAT line of a code with tax, on the coded line itself of a zero-rated one.
func vatTermLines(c *Ctx) (any, error) {
	t, err := termParam(c)
	if err != nil {
		return nil, err
	}
	code := c.str("code")
	rows, err := c.db.Query(`SELECT l.id,e.id,e.number,l.entry_date,COALESCE(NULLIF(l.memo,''),e.memo),a.code,l.vat_code,
  CASE WHEN v.rate_bp=0 OR v.direction='none' THEN
         CASE WHEN l.generated=1 THEN NULL WHEN v.direction='input' THEN l.base_debit-l.base_credit ELSE l.base_credit-l.base_debit END
       WHEN l.generated=1 AND l.account_id=v.account_id THEN
         CASE WHEN (l.base_credit>l.base_debit)=(v.direction='output') THEN l.vat_base ELSE -l.vat_base END
  END,
  CASE WHEN l.generated=1 THEN l.base_credit-l.base_debit ELSE 0 END
FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id JOIN accounts a ON a.id=l.account_id JOIN vat_codes v ON v.code=l.vat_code
WHERE l.vat_code=? AND e.source<>'vat' AND l.entry_date>=? AND l.entry_date<=? ORDER BY l.entry_date,l.id LIMIT 200`, code, t.From, t.To)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []vatLine{}
	for rows.Next() {
		var l vatLine
		if err := rows.Scan(&l.ID, &l.EntryID, &l.Number, &l.Date, &l.Memo, &l.Account, &l.Code, &l.Basis, &l.Tax); err != nil {
			return nil, err
		}
		l.MemoNb = memoNb(l.Memo)
		out = append(out, l)
	}
	return map[string]any{"rows": out, "total": len(out), "code": code, "term": t.Label}, rows.Err()
}

// POST /api/vat/terms/:term/file
func fileVatTerm(c *Ctx) (any, error) {
	t, err := termParam(c)
	if err != nil {
		return nil, err
	}
	s, err := termState(c.db, t, c.today)
	if err != nil {
		return nil, err
	}
	if s.Status == "filed" {
		return nil, fail(409, "alreadyFiled", "This term is already filed.")
	}
	if s.Blocked != "" {
		return nil, fail(409, "cannotFile", s.Blocked)
	}
	id, err := fileVatCore(c.db, c.user.ID, c.stamp(), t, c.today)
	if err != nil {
		return nil, err
	}
	if err := c.audit("vat.file", "vat_return", id, t.Label); err != nil {
		return nil, err
	}
	if err := notifyWith(c.db, c.stamp(), "vat.file", c.user.ID, "vat.filed", map[string]any{"term": t.Label, "by": c.user.Name}, "vat_return", id); err != nil {
		return nil, err
	}
	c.status = 201
	return termDetail(c, t)
}
