package main

import "database/sql"

// AuditRow is one line of the audit log.
type AuditRow struct {
	ID       int64  `json:"id"`
	At       string `json:"at"`
	UserID   *int64 `json:"userId"`
	UserName string `json:"userName"`
	Action   string `json:"action"`
	Entity   string `json:"entity"`
	EntityID *int64 `json:"entityId"`
	Detail   string `json:"detail"`
}

const auditColumns = `id,at,user_id,user_name,action,entity,entity_id,detail`

func scanAudit(r *sql.Rows) (AuditRow, error) {
	var a AuditRow
	err := r.Scan(&a.ID, &a.At, &a.UserID, &a.UserName, &a.Action, &a.Entity, &a.EntityID, &a.Detail)
	return a, err
}

// trailOf returns the audit rows of one record, oldest first.
func trailOf(db DB, entity string, id int64) ([]AuditRow, error) {
	rows, err := db.Query(`SELECT `+auditColumns+` FROM audit_log WHERE entity=? AND entity_id=? ORDER BY id LIMIT 100`, entity, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []AuditRow{}
	for rows.Next() {
		a, err := scanAudit(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}

func listAudit(c *Ctx) (any, error) {
	l := &listSpec{
		columns:     auditColumns,
		from:        `audit_log`,
		sorts:       map[string]string{"at": "at", "user": "user_name COLLATE NOCASE", "action": "action", "entity": "entity"},
		defaultSort: "at", defaultDir: "desc",
	}
	l.like(c.str("q"), "detail", "action", "user_name")
	c.dateFilter(l, "substr(at,1,10)")
	if c.oneOf("entity", "account", "customer", "invoice", "journal", "period", "system", "user") {
		l.and("entity = ?", c.str("entity"))
	}
	if v := c.str("user"); v != "" {
		l.and("user_name = ?", v)
	}
	if v := c.str("action"); v != "" {
		l.and("action = ?", v)
	}
	return c.paged(l, func(r *sql.Rows) (any, error) { return scanAudit(r) })
}
