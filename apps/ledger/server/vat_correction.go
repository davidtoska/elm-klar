package main

import (
	"database/sql"
	"encoding/json"
	"strings"
	"time"
)

// Correcting a filed VAT return (plan S32), the way the Norwegian return is corrected: the term is
// reopened with a reason, what was missing is posted, and the whole return is filed again as the
// next revision. Every filed revision is kept with its rows. The settlement entry of a revision is
// only the difference from what the earlier ones settled, and only that is left to pay.

// vatVersionsSQL is migration 23. The rows of a return filed before it are not known in SQL; they
// are stored when the term is reopened, and cannot have changed until then (invariant 7).
const vatVersionsSQL = `
ALTER TABLE vat_returns ADD COLUMN revision INTEGER NOT NULL DEFAULT 1;
ALTER TABLE vat_returns ADD COLUMN reopen_reason TEXT NOT NULL DEFAULT '';
CREATE TABLE vat_return_versions(
  id INTEGER PRIMARY KEY, return_id INTEGER NOT NULL REFERENCES vat_returns(id) ON DELETE CASCADE, revision INTEGER NOT NULL,
  filed_by INTEGER REFERENCES users(id), filed_at TEXT NOT NULL, reason TEXT NOT NULL DEFAULT '',
  entry_id INTEGER REFERENCES journal_entries(id), payable INTEGER NOT NULL, amount INTEGER NOT NULL,
  paid_entry_id INTEGER REFERENCES journal_entries(id), rows_json TEXT NOT NULL DEFAULT '', UNIQUE(return_id, revision));
INSERT INTO vat_return_versions(return_id,revision,filed_by,filed_at,entry_id,payable,amount,paid_entry_id)
  SELECT id,1,filed_by,COALESCE(filed_at,''),entry_id,payable,payable,paid_entry_id FROM vat_returns;
`

// vatVersion is one filed revision. Amount is what it settled: the payable of the first, the
// change of a later one.
type vatVersion struct {
	Revision int      `json:"revision"`
	FiledAt  int64    `json:"filedAt"`
	FiledBy  string   `json:"filedBy"`
	Reason   string   `json:"reason"`
	EntryID  int64    `json:"entryId"`
	EntryNo  string   `json:"entryNumber"`
	Payable  int64    `json:"payable"`
	Amount   int64    `json:"amount"`
	Paid     bool     `json:"paid"`
	Rows     []vatRow `json:"rows"`
}

func vatVersions(db DB, term string) ([]vatVersion, error) {
	rows, err := db.Query(`SELECT v.revision,v.filed_at,COALESCE(u.name,''),v.reason,COALESCE(v.entry_id,0),COALESCE(e.number,''),v.payable,v.amount,v.paid_entry_id IS NOT NULL,v.rows_json
 FROM vat_return_versions v JOIN vat_returns r ON r.id=v.return_id LEFT JOIN users u ON u.id=v.filed_by LEFT JOIN journal_entries e ON e.id=v.entry_id
 WHERE r.term=? ORDER BY v.revision`, term)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []vatVersion{}
	for rows.Next() {
		v := vatVersion{Rows: []vatRow{}}
		var at, stored string
		if err := rows.Scan(&v.Revision, &at, &v.FiledBy, &v.Reason, &v.EntryID, &v.EntryNo, &v.Payable, &v.Amount, &v.Paid, &stored); err != nil {
			return nil, err
		}
		if ts, e := time.Parse(time.RFC3339, at); e == nil {
			v.FiledAt = ts.UnixMilli()
		}
		if stored != "" {
			if err := json.Unmarshal([]byte(stored), &v.Rows); err != nil {
				return nil, err
			}
		}
		out = append(out, v)
	}
	return out, rows.Err()
}

// settledVat is what the filed revisions of a term have moved off each VAT account so far.
func settledVat(db DB, term string) (map[int64]int64, error) {
	rows, err := db.Query(`SELECT l.account_id,SUM(l.base_debit-l.base_credit) FROM vat_return_versions v JOIN vat_returns r ON r.id=v.return_id
 JOIN journal_lines l ON l.entry_id=v.entry_id JOIN accounts a ON a.id=l.account_id
 WHERE r.term=? AND COALESCE(a.system_key,'')<>'vat_settlement' GROUP BY l.account_id`, term)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]int64{}
	for rows.Next() {
		var account, amount int64
		if err := rows.Scan(&account, &amount); err != nil {
			return nil, err
		}
		out[account] = amount
	}
	return out, rows.Err()
}

// storeVatReturn writes the filed return and its version. total is the payable of the whole term.
func storeVatReturn(db DB, userID int64, at string, ret *vatReturn, total int64, entry any) (int64, error) {
	stored, err := json.Marshal(ret.Rows)
	if err != nil {
		return 0, err
	}
	var id, before int64
	var revision int
	var reason string
	err = db.QueryRow(`SELECT id,revision,payable,reopen_reason FROM vat_returns WHERE term=?`, ret.Label).Scan(&id, &revision, &before, &reason)
	switch {
	case err == sql.ErrNoRows:
		res, err := db.Exec(`INSERT INTO vat_returns(term,from_date,to_date,due_date,status,filed_by,filed_at,entry_id,payable,revision)
VALUES(?,?,?,?,'filed',?,?,?,?,1)`, ret.Label, ret.From, ret.To, ret.Due, userID, at, entry, total)
		if err != nil {
			return 0, err
		}
		id, _ = res.LastInsertId()
		revision = 1
	case err != nil:
		return 0, err
	default:
		revision++
		if _, err := db.Exec(`UPDATE vat_returns SET status='filed',filed_by=?,filed_at=?,entry_id=COALESCE(?,entry_id),payable=?,revision=?,reopen_reason='',
 paid_entry_id=CASE WHEN ?=0 THEN paid_entry_id END,version=version+1 WHERE id=?`, userID, at, entry, total, revision, total-before, id); err != nil {
			return 0, err
		}
	}
	_, err = db.Exec(`INSERT INTO vat_return_versions(return_id,revision,filed_by,filed_at,reason,entry_id,payable,amount,rows_json) VALUES(?,?,?,?,?,?,?,?,?)`,
		id, revision, userID, at, reason, entry, total, total-before, string(stored))
	return id, err
}

// POST /api/vat/terms/:term/reopen: a filed term may be posted to and filed again.
func reopenVatTerm(c *Ctx) (any, error) {
	t, err := termParam(c)
	if err != nil {
		return nil, err
	}
	var in struct {
		Reason string `json:"reason"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	reason := strings.TrimSpace(in.Reason)
	v := fieldErrors{}
	if reason == "" {
		v.add("reason", "Say what the correction is for.")
	} else if len([]rune(reason)) > 200 {
		v.add("reason", "Use at most 200 characters.")
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	ret, err := computeVatReturn(c.db, t)
	if err != nil {
		return nil, err
	}
	stored, err := json.Marshal(ret.Rows)
	if err != nil {
		return nil, err
	}
	var id int64
	err = c.db.QueryRow(`SELECT id FROM vat_returns WHERE term=? AND status='filed'`, t.Label).Scan(&id)
	if err == sql.ErrNoRows {
		return nil, fail(409, "notFiled", "Only a filed term can be reopened for correction.")
	}
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE vat_return_versions SET rows_json=? WHERE return_id=? AND rows_json=''`, string(stored), id); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE vat_returns SET status='open',reopen_reason=?,version=version+1 WHERE id=?`, reason, id); err != nil {
		return nil, err
	}
	if err := c.audit("vat.reopen", "vat_return", id, t.Label+": "+reason); err != nil {
		return nil, err
	}
	return termDetail(c, t)
}

// termDetail is the return page: the term with its filed revisions.
func termDetail(c *Ctx, t vatTerm) (any, error) {
	ret, err := termState(c.db, t, c.today)
	if err != nil {
		return nil, err
	}
	versions, err := vatVersions(c.db, t.Label)
	if err != nil {
		return nil, err
	}
	return struct {
		*vatReturn
		Versions []vatVersion `json:"versions"`
	}{ret, versions}, nil
}

// vatPaymentUndone forgets the entry that paid a term, when its bank match is undone.
func vatPaymentUndone(db DB, entry int64) error {
	if _, err := db.Exec(`UPDATE vat_return_versions SET paid_entry_id=NULL WHERE paid_entry_id=?`, entry); err != nil {
		return err
	}
	_, err := db.Exec(`UPDATE vat_returns SET paid_entry_id=NULL WHERE paid_entry_id=?`, entry)
	return err
}
