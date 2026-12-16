package main

import (
	"database/sql"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The audit trail is klar's (klar_audit; Ctx.Audit writes it in the request's transaction).
// The list reads it for the client.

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

// auditMethod and auditPath read the request from the row's detail (see request); the rows klar
// writes for sign-in and sign-out have none and are known by their action.
const auditMethod = `COALESCE(json_extract(a.detail,'$.method'),CASE a.action WHEN 'auth.logout' THEN 'DELETE' WHEN 'auth.switch' THEN 'POST' WHEN 'auth.login' THEN 'POST' WHEN 'auth.failed' THEN 'POST' ELSE '' END)`
const auditPath = `COALESCE(json_extract(a.detail,'$.path'),CASE a.action WHEN 'auth.switch' THEN '/api/demo-session' WHEN 'auth.login' THEN '/api/session' WHEN 'auth.failed' THEN '/api/session' WHEN 'auth.logout' THEN '/api/session' ELSE '' END)`

func (s *Server) listAudit(c *Ctx) (any, error) {
	l := klar.List{
		Columns: `a.id,a.at,a.user_id,COALESCE(u.name,a.user_name),` + auditMethod + `,` + auditPath + `,a.action,a.entity,a.entity_id,a.summary,a.idempotency_key`,
		From:    `klar_audit a LEFT JOIN users u ON u.id=a.user_id`,
		Sorts:   auditSorts, Sort: "at", Desc: true, Key: "a.id",
	}
	klar.In(&l, "a.entity", csv(c, "entity"))
	klar.In(&l, "a.action", csv(c, "action"))
	if v := c.Param("user"); v != "" {
		l.Where("a.user_id=?", v)
	}
	l.Search(c.Param("q"), "a.summary")
	if v := c.Param("from"); v != "" {
		l.Where("a.at>=?", v)
	}
	if v := c.Param("to"); v != "" {
		l.Where("a.at<=?", v+"T23:59:59Z")
	}
	return paged(c, &l, func(rows *sql.Rows) (any, error) {
		var r AuditRow
		var user sql.NullInt64
		if err := rows.Scan(&r.ID, &r.At, &user, &r.UserName, &r.Method, &r.Path, &r.Action, &r.Entity, &r.EntityID, &r.Summary, &r.Idempotent); err != nil {
			return nil, err
		}
		if user.Valid {
			r.UserID = &user.Int64
		}
		return r, nil
	})
}
