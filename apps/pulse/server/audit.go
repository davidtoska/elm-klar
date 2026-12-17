package main

import (
	"database/sql"
	"encoding/json"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type auditNote struct {
	ID       int64           `json:"id"`
	At       int64           `json:"at"`
	UserID   *int64          `json:"userId"`
	UserName string          `json:"userName"`
	Action   string          `json:"action"`
	Entity   string          `json:"entity"`
	EntityID string          `json:"entityId"`
	Summary  string          `json:"summary"`
	Detail   json.RawMessage `json:"detail"`
}

const auditColumns = `id,at,user_id,user_name,action,entity,entity_id,summary,detail`

func scanAudit(rows *sql.Rows) (any, error) {
	var a auditNote
	var at, detail string
	var uid sql.NullInt64
	if err := rows.Scan(&a.ID, &at, &uid, &a.UserName, &a.Action, &a.Entity, &a.EntityID, &a.Summary, &detail); err != nil {
		return nil, err
	}
	a.At = stampMillis(at)
	if a.EntityID == "0" { // klar keeps "no record" as 0
		a.EntityID = ""
	}
	if uid.Valid {
		a.UserID = &uid.Int64
	}
	a.Detail = json.RawMessage(detail)
	return a, nil
}

// systemAudit writes the row of a change made by the simulated platform, outside a request, in the
// shape Ctx.Audit writes (klar-go doc.go, Tables). sys is the id of the system user; id is the
// record's number as text.
func systemAudit(db DB, at time.Time, sys any, action, entity, id, summary string) error {
	_, err := db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary) VALUES(?,?,'System',?,?,?,?)`,
		stamp(at), sys, action, entity, id, summary)
	return err
}

// trailOf is the trail of one record inside the record's own answer: at most 100 rows, newest first.
func trailOf(db DB, entity, id string) ([]auditNote, error) {
	rows, err := db.Query(`SELECT `+auditColumns+` FROM klar_audit WHERE entity=? AND entity_id=? ORDER BY at DESC, id DESC LIMIT 100`, entity, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []auditNote{}
	for rows.Next() {
		v, err := scanAudit(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, v.(auditNote))
	}
	return out, rows.Err()
}

// auditFields is the whitelist of the audit list's rule= filter: who, what, on which record, when.
var auditFields = map[string]ruleField{
	"actor":  {kind: kindText, column: "user_name"},
	"action": {kind: kindText, column: "action"},
	"entity": {kind: kindText, column: "entity"},
	"date":   {kind: kindDate, column: "CAST(strftime('%s',at) AS INTEGER)"},
}

// listAudit is GET /audit: the rule, entity, user, action, q, from and to filter it.
func (s *Server) listAudit(c *Ctx) (any, error) {
	l, err := c.auditList()
	if err != nil {
		return nil, err
	}
	return c.Page(l, scanAudit)
}

// auditList reads the request of the list and of its CSV export, which share every parameter.
func (c *Ctx) auditList() (*klar.List, error) {
	l := &klar.List{
		Columns: auditColumns, From: "klar_audit", Key: "id",
		Sorts: map[string]string{"at": "at", "action": "action", "user": "user_name", "entity": "entity"},
		Sort:  "at", Desc: true,
	}
	for _, name := range []string{"entity", "action"} {
		values, err := c.Values(name)
		if err != nil {
			return nil, err
		}
		klar.In(l, name, values)
	}
	users, err := c.Values("user")
	if err != nil {
		return nil, err
	}
	klar.In(l, "CAST(user_id AS TEXT)", users)
	l.Search(c.Param("q"), "summary", "user_name", "action", "entity_id")
	from, err := c.Date("from")
	if err != nil {
		return nil, err
	}
	to, err := c.Date("to")
	if err != nil {
		return nil, err
	}
	if from != "" {
		l.Where("at >= ?", stamp(parseDay(from)))
	}
	if to != "" {
		l.Where("at < ?", stamp(parseDay(to).AddDate(0, 0, 1)))
	}
	return l, c.ruleList(l, auditFields)
}

// exportAudit is GET /audit/export.csv: every row the list parameters match, newest first.
func (s *Server) exportAudit(c *Ctx) (any, error) {
	l, err := c.auditList()
	if err != nil {
		return nil, err
	}
	var lines []auditNote
	total, err := c.All(l, maxExportRows, func(rows *sql.Rows) error {
		v, err := scanAudit(rows)
		if err != nil {
			return err
		}
		lines = append(lines, v.(auditNote))
		return nil
	})
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "audit", "", "Exported the audit trail", map[string]any{"rows": len(lines)}); err != nil {
		return nil, err
	}
	w := c.csvWriter("pulse-audit-"+c.Now().UTC().Format("2006-01-02")+".csv",
		[]string{c.Say("Time", "Tid"), c.Say("Person", "Person"), c.Say("Action", "Handling"), c.Say("Record", "Post"), c.Say("Summary", "Sammendrag")})
	for _, a := range lines {
		_ = w.Write([]string{stamp(time.UnixMilli(a.At)), csvCell(a.UserName), a.Action, csvCell(a.Entity + " " + a.EntityID), csvCell(a.Summary)})
	}
	if total > maxExportRows {
		_ = w.Write([]string{c.Say("Cut at 100000 rows.", "Kuttet ved 100000 rader.")})
	}
	return w.file(), nil
}

// parseDay reads a YYYY-MM-DD the request holder already checked.
func parseDay(day string) time.Time {
	t, _ := time.Parse("2006-01-02", day)
	return t
}
