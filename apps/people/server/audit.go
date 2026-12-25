package main

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"encoding/json"
	"fmt"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// auditEntry is one row of the audit log. Detail is the JSON the write stored; for an edit
// it holds {"changes":[{"field","from","to"}]}, which the audit drawer shows as a Diff.
type auditEntry struct {
	ID       int64           `json:"id"`
	At       Moment          `json:"at"`
	ActorID  int64           `json:"actorId"`
	Actor    string          `json:"actor"`
	Action   string          `json:"action"`
	Entity   string          `json:"entity"`
	EntityID int64           `json:"entityId"`
	Summary  string          `json:"summary"`
	Detail   json.RawMessage `json:"detail"`
}

const auditColumns = `a.id,a.at,COALESCE(u.employee_id,0),a.user_name,a.action,a.entity,a.entity_id,a.summary,COALESCE(a.detail,'{}')`

func scanAudit(rows *sql.Rows) (auditEntry, error) {
	var a auditEntry
	var detail string
	err := rows.Scan(&a.ID, &a.At, &a.ActorID, &a.Actor, &a.Action, &a.Entity, &a.EntityID, &a.Summary, &detail)
	if !json.Valid([]byte(detail)) {
		detail = "{}"
	}
	a.Detail = json.RawMessage(detail)
	return a, err
}

// auditFilter is the list of the log with its filters: entity, action, actor (an employee
// id), entityId, from and to (days) and q over the actor and the summary as the reader sees it.
func (s *Server) auditFilter(q *req) (klar.List, error) {
	l := klar.List{
		Columns: auditColumns,
		From:    `klar_audit a LEFT JOIN users u ON u.id=a.user_id`,
		Sorts:   map[string]string{"id": "a.id", "at": "a.at", "actor": "a.user_name COLLATE NOCASE", "entity": "a.entity", "action": "a.action"},
		Sort:    "id", Desc: true, Key: "a.id",
	}
	if v := q.param("entity"); v != "" {
		l.Where(`a.entity=?`, v)
	}
	if v := q.param("action"); v != "" {
		l.Where(`a.action=?`, v)
	}
	if v := q.intParam("actor", 0); v != 0 {
		l.Where(`u.employee_id=?`, v)
	}
	if v := q.intParam("entityId", 0); v != 0 {
		l.Where(`a.entity_id=?`, v)
	}
	fromDay, err := q.dateParam("from")
	if err != nil {
		return l, err
	}
	toDay, err := q.dateParam("to")
	if err != nil {
		return l, err
	}
	if fromDay != "" {
		l.Where(`a.at>=?`, fromDay)
	}
	if toDay != "" {
		l.Where(`a.at<=?`, toDay+"~")
	}
	if v := strings.TrimSpace(q.param("q")); v != "" {
		shown := "people_trail_en"
		if norwegian(q.R) {
			shown = "people_trail_nb"
		}
		pattern := klar.LikePattern(foldText(v))
		l.Where(`(people_fold(a.user_name) LIKE ? ESCAPE '\' OR `+shown+`(a.summary) LIKE ? ESCAPE '\')`, pattern, pattern)
	}
	return l, nil
}

// The audit trail is klar's table. Its user_id is the id of a user; the API names the
// person, so the actor is the user's employee (0 for the system's own rows).
func (s *Server) listAudit(q *req, db DB) (any, error) {
	l, err := s.auditFilter(q)
	if err != nil {
		return nil, err
	}
	return q.Page(&l, func(rows *sql.Rows) (any, error) {
		a, err := scanAudit(rows)
		a.Summary = q.trailText(a.Summary)
		return a, err
	})
}

// exportAudit answers the rows of the filtered log as a CSV: a header and one line per row
// (total + 1 lines). The export is itself audited, after the rows are read.
func (s *Server) exportAudit(q *req, db DB) (any, error) {
	l, err := s.auditFilter(q)
	if err != nil {
		return nil, err
	}
	rows := [][]string{}
	total, err := q.All(&l, maxExportRows, func(r *sql.Rows) error {
		a, err := scanAudit(r)
		if err != nil {
			return err
		}
		rows = append(rows, []string{string(a.At), a.Actor, a.Action, a.Entity, fmt.Sprint(a.EntityID), oneLine(q.trailText(a.Summary))})
		return nil
	})
	if err != nil {
		return nil, err
	}
	if err := q.audit(db, "export.csv", "audit", 0, fmt.Sprintf("Exported %d audit rows as CSV", len(rows))); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	_ = w.Write([]string{q.say("When", "Tidspunkt"), q.say("Actor", "Utført av"), q.say("Action", "Handling"), q.say("Entity", "Type"), q.say("Record", "Post"), q.say("Summary", "Sammendrag")})
	for _, r := range rows {
		for i := range r {
			r[i] = formulaGuard(r[i])
		}
		_ = w.Write(r)
	}
	if total > maxExportRows {
		_ = w.Write([]string{q.say("The export stops at 100 000 rows.", "Eksporten stopper ved 100 000 rader.")})
	}
	w.Flush()
	return klar.File{Name: "people-audit-" + q.today() + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}
