package main

import (
	"database/sql"
	"encoding/json"
	"time"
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
	if uid.Valid {
		a.UserID = &uid.Int64
	}
	a.Detail = json.RawMessage(detail)
	return a, nil
}

// audit writes one row in the transaction of the change (or on the pool, for sign-in). The actor is
// the signed-in person; detail is JSON: {"changes":[{"field","from","to"}]} for an edit.
func (c *Ctx) audit(action, entity, id, summary string, detail any) error {
	c.audited = true
	var uid any
	name := ""
	if c.user != nil {
		uid, name = c.user.ID, c.user.Name
	}
	return writeAudit(c.db, c.now(), uid, name, action, entity, id, summary, detail, c.key)
}

func writeAudit(db DB, at time.Time, userID any, userName, action, entity, id, summary string, detail any, key string) error {
	raw := "{}"
	if detail != nil {
		b, err := json.Marshal(detail)
		if err != nil {
			return err
		}
		raw = string(b)
	}
	_, err := db.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,?,?,?,?,?,?,?)`,
		stamp(at), userID, userName, action, entity, id, summary, raw, key)
	return err
}

// trailOf is the trail of one record inside the record's own answer: at most 100 rows, newest first.
func trailOf(db DB, entity, id string) ([]auditNote, error) {
	rows, err := db.Query(`SELECT `+auditColumns+` FROM audit_log WHERE entity=? AND entity_id=? ORDER BY at DESC, id DESC LIMIT 100`, entity, id)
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

// listAudit is GET /audit: entity, user, action, q, from and to filter it.
func (s *Server) listAudit(c *Ctx) (any, error) {
	l := &listSpec{
		columns: auditColumns, from: "audit_log", primaryKey: "id",
		sorts:       map[string]string{"at": "at", "action": "action", "user": "user_name", "entity": "entity"},
		defaultSort: "at", defaultDir: "desc",
	}
	l.in("entity", c.csvParam(l, "entity"))
	l.in("action", c.csvParam(l, "action"))
	l.in("CAST(user_id AS TEXT)", c.csvParam(l, "user"))
	l.like(c.q("q"), "summary", "user_name", "action", "entity_id")
	if from, ok := c.dateParam(l, "from"); ok {
		l.and("at >= ?", stamp(from))
	}
	if to, ok := c.dateParam(l, "to"); ok {
		l.and("at < ?", stamp(to.AddDate(0, 0, 1)))
	}
	return c.paged(l, scanAudit)
}
