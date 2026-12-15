package main

import (
	"database/sql"
	"strings"
)

// writeAudit stores the notes of a write in the audit table, in the write's own transaction.
// A write that noted nothing still gets one generic row, so no change goes unaudited.
func (c *Ctx) writeAudit(stamp string) error {
	if len(c.notes) == 0 {
		c.note(strings.ToLower(c.r.Method), "request", 0, c.r.Method+" "+c.r.URL.Path)
	}
	for _, n := range c.notes {
		if _, err := c.db.Exec(`INSERT INTO audit_log(at,user,user_name,method,path,action,entity,entity_id,summary,idempotency_key) VALUES(?,?,?,?,?,?,?,?,?,?)`,
			stamp, c.actor.ID, c.actor.Name, c.r.Method, c.r.URL.Path, n.action, n.entity, n.id, n.summary, c.key); err != nil {
			return err
		}
	}
	return nil
}

type AuditRow struct {
	ID         int64  `json:"id"`
	At         Moment `json:"at"`
	UserID     *int64 `json:"userId"`
	UserName   string `json:"userName"`
	Method     string `json:"method"`
	Path       string `json:"path"`
	Action     string `json:"action"`
	Entity     string `json:"entity"`
	EntityID   int64  `json:"entityId"`
	Summary    string `json:"summary"`
	Idempotent string `json:"idempotencyKey"`
}

var auditSorts = map[string]string{"at": "a.id", "action": "a.action", "entity": "a.entity", "user": "u.name COLLATE NOCASE"}

func (s *Server) listAudit(c *Ctx) (any, error) {
	w := &where{}
	w.in("a.entity", c.csv("entity"))
	w.in("a.action", c.csv("action"))
	if v := c.q("user"); v != "" {
		w.add("a.user=?", v)
	}
	if q := c.q("q"); q != "" {
		w.add(`a.summary LIKE ? ESCAPE '\'`, likePattern(q))
	}
	if v := c.q("from"); v != "" {
		w.add("a.at>=?", v)
	}
	if v := c.q("to"); v != "" {
		w.add("a.at<=?", v+"T23:59:59Z")
	}
	pg := c.paging(50)
	var total int
	if err := c.db.QueryRow(`SELECT count(*) FROM audit_log a`+w.sql(), w.args...).Scan(&total); err != nil {
		return nil, err
	}
	args := append(append([]any{}, w.args...), pg.Size, pg.Offset)
	rows, err := c.db.Query(`SELECT a.id,a.at,a.user,COALESCE(u.name,a.user_name),a.method,a.path,a.action,a.entity,a.entity_id,a.summary,a.idempotency_key FROM audit_log a LEFT JOIN users u ON u.id=a.user`+w.sql()+` ORDER BY `+c.sortClause(auditSorts, "a.id DESC")+` LIMIT ? OFFSET ?`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []AuditRow{}
	for rows.Next() {
		var r AuditRow
		var user sql.NullInt64
		if err = rows.Scan(&r.ID, &r.At, &user, &r.UserName, &r.Method, &r.Path, &r.Action, &r.Entity, &r.EntityID, &r.Summary, &r.Idempotent); err != nil {
			return nil, err
		}
		if user.Valid {
			r.UserID = &user.Int64
		}
		items = append(items, r)
	}
	return Page{Items: items, Total: total, Page: pg.Page, PageSize: pg.Size}, rows.Err()
}
