package main

import (
	"database/sql"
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
	l, err := c.auditList()
	if err != nil {
		return nil, err
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanAudit(rows) })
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
