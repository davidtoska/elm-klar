package main

import (
	"database/sql"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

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
	l := &klar.List{Columns: `a.id,a.at,a.user_id,a.user_name,a.action,a.entity,a.entity_id,a.summary,a.detail`, From: `klar_audit a`, Sorts: auditSorts, Sort: "at", Desc: true, Key: "a.id"}
	// Rows about a ticket the user may not see stay out (queues.go).
	l.Where(`(a.entity<>'ticket' OR a.entity_id IN (SELECT t.id FROM tickets t WHERE ` + c.visibleTickets() + `))`)
	l.Search(c.Param("q"), "a.summary", "a.user_name", "a.action")
	if v := c.Param("entity"); v != "" {
		l.Where("a.entity=?", v)
	}
	if v := c.Param("action"); v != "" {
		klar.In(l, "a.action", csv(v))
	}
	if v := c.Param("user"); v != "" {
		n, err := parseID(v)
		if err != nil {
			return nil, c.Invalid("user", "User must be a user id.", "Bruker må være en bruker-id.")
		}
		l.Where("a.user_id=?", n)
	}
	if err := c.dateRange(l, "a.at"); err != nil {
		return nil, err
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) {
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
	rows, err := db.Query(`SELECT at,user_name,action,summary,detail FROM klar_audit WHERE entity=? AND entity_id=? ORDER BY id DESC LIMIT 100`, entity, id)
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
