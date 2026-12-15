package main

import (
	"database/sql"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// AuditRow is one line of the audit trail (klar_audit). Detail is the row's summary.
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

const auditColumns = `id,at,user_id,user_name,action,entity,entity_id,summary`

func scanAudit(r *sql.Rows) (AuditRow, error) {
	var a AuditRow
	err := r.Scan(&a.ID, &a.At, &a.UserID, &a.UserName, &a.Action, &a.Entity, &a.EntityID, &a.Detail)
	return a, err
}

// writeAudit is the seed's audit row, written outside a request where Ctx.Audit does not
// reach. A handler uses c.audit.
// KLAR-GO GAP: no audit write outside a request (Campus's seed writes klar_audit the same way).
func writeAudit(db DB, u *User, at time.Time, action, entity string, id int64, detail string) error {
	var uid any
	name := "system"
	if u != nil {
		uid, name = u.ID, u.Name
	}
	_, err := db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,?,?,?,?,?,'{}','')`,
		at.UTC().Format(time.RFC3339), uid, name, action, entity, id, detail)
	return err
}

// trailOf returns the audit rows of one record, oldest first.
func trailOf(db DB, entity string, id int64) ([]AuditRow, error) {
	rows, err := db.Query(`SELECT `+auditColumns+` FROM klar_audit WHERE entity=? AND entity_id=? ORDER BY id LIMIT 100`, entity, id)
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
	l := &klar.List{
		Columns: auditColumns,
		From:    `klar_audit`,
		Sorts:   map[string]string{"at": "at", "user": "user_name COLLATE NOCASE", "action": "action", "entity": "entity"},
		Sort:    "at", Desc: true, Key: "id",
	}
	l.Search(c.str("q"), "summary", "action", "user_name")
	c.dateFilter(l, "substr(at,1,10)")
	if c.oneOf("entity", "account", "customer", "invoice", "journal", "period", "system", "user") {
		l.Where("entity = ?", c.str("entity"))
	}
	if v := c.str("user"); v != "" {
		l.Where("user_name = ?", v)
	}
	if v := c.str("action"); v != "" {
		l.Where("action = ?", v)
	}
	return c.paged(l, func(r *sql.Rows) (any, error) { return scanAudit(r) })
}
