package main

import (
	"bytes"
	"database/sql"
	csvfile "encoding/csv"
	"encoding/json"
	"fmt"
	"strconv"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The audit trail is klar's (klar_audit; Ctx.Audit writes it in the request's transaction).
// The list reads it for the client.

type AuditRow struct {
	ID         int64           `json:"id"`
	At         Moment          `json:"at"`
	UserID     *int64          `json:"userId"`
	UserName   string          `json:"userName"`
	Method     string          `json:"method"`
	Path       string          `json:"path"`
	Action     string          `json:"action"`
	Entity     string          `json:"entity"`
	EntityID   int64           `json:"entityId"`
	Summary    string          `json:"summary"`
	Idempotent string          `json:"idempotencyKey"`
	Detail     json.RawMessage `json:"detail"`
}

var auditSorts = map[string]string{"at": "a.at", "action": "a.action", "entity": "a.entity", "user": "u.name COLLATE NOCASE"}

// auditMethod and auditPath read the request from the row's detail (see request); the rows klar
// writes for sign-in, sign-out and the preferences have none and are known by their action.
const auditMethod = `COALESCE(json_extract(a.detail,'$.method'),CASE a.action WHEN 'auth.logout' THEN 'DELETE' WHEN 'auth.switch' THEN 'POST' WHEN 'auth.login' THEN 'POST' WHEN 'auth.failed' THEN 'POST' WHEN 'preferences.update' THEN 'PUT' ELSE '' END)`
const auditPath = `COALESCE(json_extract(a.detail,'$.path'),CASE a.action WHEN 'auth.switch' THEN '/api/demo-session' WHEN 'auth.login' THEN '/api/session' WHEN 'auth.failed' THEN '/api/session' WHEN 'auth.logout' THEN '/api/session' WHEN 'preferences.update' THEN '/api/preferences' ELSE '' END)`

// auditList is the filtered list both the table and the CSV read.
func auditList(c *Ctx) *klar.List {
	l := &klar.List{
		Columns: `a.id,a.at,a.user_id,COALESCE(u.name,a.user_name),` + auditMethod + `,` + auditPath + `,a.action,a.entity,a.entity_id,a.summary,a.idempotency_key,CASE WHEN json_valid(a.detail) THEN a.detail ELSE '{}' END`,
		From:    `klar_audit a LEFT JOIN users u ON u.id=a.user_id`,
		Sorts:   auditSorts, Sort: "at", Desc: true, Key: "a.id", PageSize: listPageSize,
	}
	klar.In(l, "a.entity", csv(c, "entity"))
	klar.In(l, "a.action", csv(c, "action"))
	if v := c.Param("user"); v != "" {
		l.Where("a.user_id=?", v)
	}
	l.Search(c.Param("q"), c.Say("a.summary", "audit_nb(a.entity,a.summary)"))
	if v := c.Param("from"); v != "" {
		l.Where("a.at>=?", v)
	}
	if v := c.Param("to"); v != "" {
		l.Where("a.at<=?", v+"T23:59:59Z")
	}
	return l
}

// scanAudit reads a row with its sentence in the reader's language (audit_text.go).
func scanAudit(c *Ctx, rows *sql.Rows) (AuditRow, error) {
	var r AuditRow
	var user sql.NullInt64
	var detail string
	if err := rows.Scan(&r.ID, &r.At, &user, &r.UserName, &r.Method, &r.Path, &r.Action, &r.Entity, &r.EntityID, &r.Summary, &r.Idempotent, &detail); err != nil {
		return r, err
	}
	if user.Valid {
		r.UserID = &user.Int64
	}
	r.Detail = json.RawMessage(detail)
	nb, _ := auditNb(r.Entity, r.Summary)
	r.Summary = c.Say(r.Summary, nb)
	return r, nil
}

func (s *Server) listAudit(c *Ctx) (any, error) {
	return c.Page(auditList(c), func(rows *sql.Rows) (any, error) { return scanAudit(c, rows) })
}

// exportAudit answers GET /api/audit/export.csv: every row the list's filters match, in the list's
// order (at most maxExportRows), and writes one audit row of its own after reading.
func (s *Server) exportAudit(c *Ctx) (any, error) {
	rows := []AuditRow{}
	total, err := c.All(auditList(c), maxExportRows, func(r *sql.Rows) error {
		row, err := scanAudit(c, r)
		rows = append(rows, row)
		return err
	})
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "audit", 0, fmt.Sprintf("Exported %d audit rows as CSV", len(rows)), request(c)); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	out := csvfile.NewWriter(&buf)
	_ = out.Write([]string{c.Say("Time", "Tidspunkt"), c.Say("User", "Bruker"), c.Say("Action", "Handling"), c.Say("Entity", "Objekt"), c.Say("Entity id", "Objekt-id"), c.Say("Summary", "Sammendrag"), c.Say("Request", "Forespørsel")})
	for _, r := range rows {
		cells := []string{string(r.At), r.UserName, r.Action, r.Entity, strconv.FormatInt(r.EntityID, 10), r.Summary, r.Method + " " + r.Path}
		for i := range cells {
			cells[i] = formulaGuard(cells[i])
		}
		_ = out.Write(cells)
	}
	if total > maxExportRows {
		_ = out.Write([]string{c.Say("The export stops at 100 000 rows.", "Eksporten stopper ved 100 000 rader.")})
	}
	out.Flush()
	return klar.File{Name: "tracker-audit-" + today(c) + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}
