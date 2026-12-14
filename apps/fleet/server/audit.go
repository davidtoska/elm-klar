package main

import (
	"database/sql"
	"encoding/json"
	"strconv"
	"time"
)

// auditRow writes one audit row through db (a transaction inside a write). Sign-in and
// sign-out use it directly; handlers use c.audit.
func auditRow(db querier, at time.Time, userID int64, userName, action, entity string, entityID int64, summary string, detail any, key string) error {
	text := "{}"
	if detail != nil {
		raw, err := json.Marshal(detail)
		if err != nil {
			return err
		}
		text = string(raw)
	}
	var id, uid any
	if entityID > 0 {
		id = entityID
	}
	if userID > 0 {
		uid = userID
	}
	_, err := db.Exec("INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,?,?,?,?,?,?,?)",
		at.UTC().Format(time.RFC3339Nano), uid, userName, action, entity, id, summary, text, key)
	return err
}

// audit records a change in the transaction of the write that makes it. detail is
// {"changes":[{"field","from","to"}]} for an edit. A write that commits without calling it
// gets a generic row from the wrapper, so no change goes unaudited.
func (c *Ctx) audit(action, entity string, id int64, summary string, detail any) {
	c.audited = true
	// A failure here must fail the write: the wrapper checks auditErr after the handler.
	if err := auditRow(c.db, c.now(), c.u.ID, c.u.Name, action, entity, id, summary, detail, c.key); err != nil && c.auditErr == nil {
		c.auditErr = err
	}
}

type auditEntry struct {
	ID       int64           `json:"id"`
	At       int64           `json:"at"`
	UserID   *int64          `json:"userId"`
	UserName string          `json:"userName"`
	Action   string          `json:"action"`
	Entity   string          `json:"entity"`
	EntityID *int64          `json:"entityId"`
	Summary  string          `json:"summary"`
	Detail   json.RawMessage `json:"detail"`
}

const auditColumns = "a.id,a.at,a.user_id,a.user_name,a.action,a.entity,a.entity_id,a.summary,a.detail"

func scanAudit(rows *sql.Rows) (any, error) {
	var e auditEntry
	var at, detail string
	var uid, eid sql.NullInt64
	if err := rows.Scan(&e.ID, &at, &uid, &e.UserName, &e.Action, &e.Entity, &eid, &e.Summary, &detail); err != nil {
		return nil, err
	}
	e.At = millis(at)
	if uid.Valid {
		e.UserID = &uid.Int64
	}
	if eid.Valid {
		e.EntityID = &eid.Int64
	}
	e.Detail = json.RawMessage(detail)
	if !json.Valid(e.Detail) {
		e.Detail = json.RawMessage("{}")
	}
	return e, nil
}

// trailOf is the audit trail of one record, newest first, at most 100 rows.
func (c *Ctx) trailOf(entity string, id int64) ([]auditEntry, error) {
	rows, err := c.db.Query("SELECT "+auditColumns+" FROM audit_log a WHERE a.entity=? AND a.entity_id=? ORDER BY a.id DESC LIMIT 100", entity, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []auditEntry{}
	for rows.Next() {
		item, err := scanAudit(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, item.(auditEntry))
	}
	return out, rows.Err()
}

var auditSorts = map[string]string{"at": "a.at", "user": "a.user_name", "action": "a.action", "entity": "a.entity", "id": "a.id"}

func (s *Server) auditList(c *Ctx) (any, error) {
	l := &listSpec{columns: auditColumns, from: "audit_log a", pk: "a.id", sorts: auditSorts, defaultSort: "at", defaultDir: "desc"}
	v := c.r.URL.Query()
	if e := v.Get("entity"); e != "" {
		l.and("a.entity=?", e)
	}
	if a := v.Get("action"); a != "" {
		l.and("a.action=?", a)
	}
	if raw := v.Get("user"); raw != "" {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || n < 1 {
			return nil, fieldProblem("user", "Must be a user id.", "Må være en bruker-id.")
		}
		l.and("a.user_id=?", n)
	}
	if err := c.dateRange(l, "a.at"); err != nil {
		return nil, err
	}
	l.like(v.Get("q"), "a.user_name", "a.summary", "a.detail")
	return c.paged(l, scanAudit)
}
