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
	page, err := c.Page(l, func(rows *sql.Rows) (any, error) { return scanAudit(rows) })
	if err != nil {
		return nil, err
	}
	names, raw := c.changeNames(), page.Items.([]any)
	for i := range raw {
		e := raw[i].(AuditEntry)
		e.Detail = names.detail(e.Detail)
		raw[i] = e
	}
	return page, nil
}
