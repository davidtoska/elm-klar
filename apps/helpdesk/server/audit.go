package main

import (
	"database/sql"
	"encoding/json"
)

// audit records a change in the transaction of the write (COMMON 1.9). summary is a short
// English sentence the client shows when it has no text for the action code; detail is
// JSON, for an edit {"changes":[{"field","from","to"}]}, or empty.
func (c *Ctx) audit(action, entity string, id int64, summary, detail string) error {
	var actor sql.NullInt64
	name := "System"
	if c.user != nil {
		actor, name = sql.NullInt64{Int64: c.user.ID, Valid: true}, c.user.Name
	} else if action == "auth.failed" {
		name = "anonymous"
	}
	c.audited = true
	_, err := c.db.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,?,?,?,?,?,?,?)`,
		stamp(c.now), actor, name, action, entity, id, summary, detail, c.key)
	return err
}

type change struct {
	Field string `json:"field"`
	From  string `json:"from"`
	To    string `json:"to"`
}

// changesDetail is the detail JSON of an edit.
func changesDetail(changes []change) string {
	raw, _ := json.Marshal(map[string]any{"changes": changes})
	return string(raw)
}

type AuditEntry struct {
	ID       int64  `json:"id"`
	At       moment `json:"at"`
	UserID   *int64 `json:"userId"`
	User     string `json:"user"`
	Action   string `json:"action"`
	Entity   string `json:"entity"`
	EntityID int64  `json:"entityId"`
	Summary  string `json:"summary"`
	Detail   string `json:"detail"`
}

var auditSorts = map[string]string{"id": "a.id", "at": "a.at", "user": "a.user_name COLLATE NOCASE", "action": "a.action", "entity": "a.entity"}

func listAudit(c *Ctx) (any, error) {
	l := &listSpec{
		columns:     `a.id,a.at,a.user_id,a.user_name,a.action,a.entity,a.entity_id,a.summary,a.detail`,
		from:        ` FROM audit_log a`,
		sorts:       auditSorts,
		defaultSort: "at", defaultDir: "desc",
	}
	if err := c.parseList(l); err != nil {
		return nil, err
	}
	// Rows about a ticket the user may not see stay out (queues.go).
	l.and(`(a.entity<>'ticket' OR a.entity_id IN (SELECT t.id FROM tickets t WHERE ` + c.visibleTickets() + `))`)
	l.like(c.query("q"), "a.summary", "a.user_name", "a.action")
	if v := c.query("entity"); v != "" {
		l.and("a.entity=?", v)
	}
	if v := c.query("action"); v != "" {
		l.in("a.action", csv(v))
	}
	if v := c.query("user"); v != "" {
		n, err := parseID(v)
		if err != nil {
			return nil, oneInvalid("user", c.say("User must be a user id.", "Bruker må være en bruker-id."))
		}
		l.and("a.user_id=?", n)
	}
	if err := c.dateRange(l, "a.at"); err != nil {
		return nil, err
	}
	return c.paged(l, func(rows *sql.Rows) (any, error) {
		var e AuditEntry
		var actor sql.NullInt64
		if err := rows.Scan(&e.ID, &e.At, &actor, &e.User, &e.Action, &e.Entity, &e.EntityID, &e.Summary, &e.Detail); err != nil {
			return nil, err
		}
		if actor.Valid {
			e.UserID = &actor.Int64
		}
		return e, nil
	})
}

// trailOf is the trail of one record, newest first, at most 100 rows.
func trailOf(db DB, entity string, id int64) ([]HistoryEntry, error) {
	rows, err := db.Query(`SELECT at,user_name,action,summary,detail FROM audit_log WHERE entity=? AND entity_id=? ORDER BY id DESC LIMIT 100`, entity, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []HistoryEntry{}
	for rows.Next() {
		var h HistoryEntry
		if err = rows.Scan(&h.At, &h.User, &h.Action, &h.Summary, &h.Detail); err != nil {
			return nil, err
		}
		out = append(out, h)
	}
	return out, rows.Err()
}
