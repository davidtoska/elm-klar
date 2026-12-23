package main

import (
	"database/sql"
	"encoding/json"
	"strconv"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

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
	if eid.Valid && eid.Int64 != 0 { // klar stores "no one record" as 0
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
	rows, err := c.db.Query("SELECT "+auditColumns+" FROM klar_audit a WHERE a.entity=? AND a.entity_id=? ORDER BY a.id DESC LIMIT 100", entity, id)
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
	l := &klar.List{Columns: auditColumns, From: "klar_audit a", Key: "a.id", Sorts: auditSorts, Sort: "at", Desc: true}
	v := c.r.URL.Query()
	if e := v.Get("entity"); e != "" {
		l.Where("a.entity=?", e)
	}
	if a := v.Get("action"); a != "" {
		l.Where("a.action=?", a)
	}
	if raw := v.Get("user"); raw != "" {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || n < 1 {
			return nil, fieldProblem("user", "Must be a user id.", "Må være en bruker-id.")
		}
		l.Where("a.user_id=?", n)
	}
	if err := c.dateRange(l, "a.at"); err != nil {
		return nil, err
	}
	l.Search(c.Param("q"), "a.user_name", "a.summary", "a.detail")
	return c.paged(l, scanAudit)
}

// auditOptions is GET /api/audit/options: the users, entities and actions the trail holds,
// for the filters of the audit screen (who reads the trail need not be a user administrator).
func (s *Server) auditOptions(c *Ctx) (any, error) {
	names := func(query string) ([]string, error) {
		rows, err := c.db.Query(query)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		out := []string{}
		for rows.Next() {
			var name string
			if err := rows.Scan(&name); err != nil {
				return nil, err
			}
			out = append(out, name)
		}
		return out, rows.Err()
	}
	entities, err := names("SELECT DISTINCT entity FROM klar_audit ORDER BY entity")
	if err != nil {
		return nil, err
	}
	actions, err := names("SELECT DISTINCT action FROM klar_audit ORDER BY action")
	if err != nil {
		return nil, err
	}
	rows, err := c.db.Query("SELECT id,name FROM users ORDER BY name,id")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	users := []map[string]any{}
	for rows.Next() {
		var id int64
		var name string
		if err := rows.Scan(&id, &name); err != nil {
			return nil, err
		}
		users = append(users, map[string]any{"id": id, "name": name})
	}
	return map[string]any{"entities": entities, "actions": actions, "users": users}, rows.Err()
}

// auditExport is GET /api/audit/export.csv: the trail as the query describes it. The route
// needs audit.read; the file also needs export.csv.
func (s *Server) auditExport(c *Ctx) (any, error) {
	if !c.u.Can("export.csv") {
		return nil, apiError(403, "forbidden", "You need the permission export.csv.", "Du trenger tillatelsen export.csv.")
	}
	lang := c.Say(langEN, langNB)
	header := []string{
		pick(lang, "Time", "Tidspunkt"), pick(lang, "User", "Bruker"), pick(lang, "Action", "Handling"),
		pick(lang, "Entity", "Type"), pick(lang, "Id", "Id"), pick(lang, "Summary", "Sammendrag"), pick(lang, "Detail", "Detaljer"),
	}
	return c.exportList("audit", header, func() (any, error) { return s.auditList(c) }, func(item any) []string {
		e := item.(auditEntry)
		id := ""
		if e.EntityID != nil {
			id = strconv.FormatInt(*e.EntityID, 10)
		}
		return []string{time.UnixMilli(e.At).In(osloZone()).Format("2006-01-02 15:04:05"), e.UserName, e.Action, e.Entity, id, e.Summary, string(e.Detail)}
	})
}
