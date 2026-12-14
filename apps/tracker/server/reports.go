package main

import (
	"database/sql"
	"net/http"
	"regexp"
	"strings"
	"time"
)

type Count struct {
	Key   string `json:"key"`
	Name  string `json:"name"`
	Count int    `json:"count"`
	Value int    `json:"points"`
}

type Week struct {
	Start   string `json:"start"`
	Created int    `json:"created"`
	Closed  int    `json:"closed"`
}

type Workload struct {
	UserID int64  `json:"userId"`
	Name   string `json:"name"`
	Open   int    `json:"open"`
	Points int    `json:"points"`
}

func counts(db DB, query string, args ...any) ([]Count, error) {
	rows, err := db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Count{}
	for rows.Next() {
		var k Count
		if err = rows.Scan(&k.Key, &k.Name, &k.Count, &k.Value); err != nil {
			return nil, err
		}
		out = append(out, k)
	}
	return out, rows.Err()
}

// dashboard gathers the numbers of the start page, for one project or all.
func (s *Server) dashboard(c *Ctx) (any, error) {
	w := &where{}
	if v, ok := projectID(c.db, c.q("project")); ok {
		w.add("i.project=?", v)
	}
	scope := w.sql()
	asOf := c.asOf()
	out := map[string]any{"asOf": asOf}

	var total, open, unassigned, overdue, points int
	err := c.db.QueryRow(`SELECT count(*),
 COALESCE(sum(CASE WHEN COALESCE(ws.category,'todo')<>'done' THEN 1 ELSE 0 END),0),
 COALESCE(sum(CASE WHEN COALESCE(ws.category,'todo')<>'done' AND i.assignee IS NULL THEN 1 ELSE 0 END),0),
 COALESCE(sum(CASE WHEN COALESCE(ws.category,'todo')<>'done' AND i.due_date<>'' AND i.due_date<? THEN 1 ELSE 0 END),0),
 COALESCE(sum(CASE WHEN COALESCE(ws.category,'todo')<>'done' THEN i.estimate ELSE 0 END),0)
 FROM issues i LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status`+scope, append([]any{asOf}, w.args...)...).
		Scan(&total, &open, &unassigned, &overdue, &points)
	if err != nil {
		return nil, err
	}
	out["totals"] = map[string]int{"issues": total, "open": open, "unassigned": unassigned, "overdue": overdue, "openPoints": points}

	if out["byStatus"], err = counts(c.db, `SELECT i.status,COALESCE(MIN(ws.name),i.status),count(*),COALESCE(sum(i.estimate),0) FROM issues i LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status`+scope+` GROUP BY i.status ORDER BY COALESCE(MIN(ws.position),99)`, w.args...); err != nil {
		return nil, err
	}
	if out["byType"], err = counts(c.db, `SELECT i.type,i.type,count(*),COALESCE(sum(i.estimate),0) FROM issues i`+scope+` GROUP BY i.type ORDER BY i.type`, w.args...); err != nil {
		return nil, err
	}
	pr, err := counts(c.db, `SELECT i.priority,i.priority,count(*),COALESCE(sum(i.estimate),0) FROM issues i`+scope+` GROUP BY i.priority ORDER BY i.priority DESC`, w.args...)
	if err != nil {
		return nil, err
	}
	for i := range pr {
		n := int(pr[i].Key[0] - '0')
		pr[i].Key = priorityNames[n]
		pr[i].Name = priorityNames[n]
	}
	out["byPriority"] = pr

	// Twelve weeks ending at the data clock.
	end, _ := parseDate(asOf)
	start := end.AddDate(0, 0, -(12*7 - 1))
	weeks := make([]Week, 12)
	for i := range weeks {
		weeks[i].Start = start.AddDate(0, 0, 7*i).Format("2006-01-02")
	}
	startText := start.Format("2006-01-02")
	bucket := func(query string, set func(i, n int), args ...any) error {
		rows, err := c.db.Query(query, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var idx, n int
			if err = rows.Scan(&idx, &n); err != nil {
				return err
			}
			if idx >= 0 && idx < 12 {
				set(idx, n)
			}
		}
		return rows.Err()
	}
	create := `SELECT CAST((julianday(substr(i.created_at,1,10))-julianday(?))/7 AS INTEGER),count(*) FROM issues i` + andWhere(scope, `i.created_at>=?`) + ` GROUP BY 1`
	if err = bucket(create, func(i, n int) { weeks[i].Created = n }, append(append([]any{startText}, w.args...), startText)...); err != nil {
		return nil, err
	}
	closed := `SELECT CAST((julianday(substr(a.at,1,10))-julianday(?))/7 AS INTEGER),count(*) FROM activity a JOIN issues i ON i.id=a.issue JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=a.new_value` + andWhere(scope, `a.field='status' AND ws.category='done' AND a.at>=?`) + ` GROUP BY 1`
	if err = bucket(closed, func(i, n int) { weeks[i].Closed = n }, append(append([]any{startText}, w.args...), startText)...); err != nil {
		return nil, err
	}
	out["weekly"] = weeks

	rows, err := c.db.Query(`SELECT u.id,u.name,count(*),COALESCE(sum(i.estimate),0) FROM issues i JOIN users u ON u.id=i.assignee LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status`+andWhere(scope, `COALESCE(ws.category,'todo')<>'done'`)+` GROUP BY u.id ORDER BY count(*) DESC, u.name LIMIT 10`, w.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	load := []Workload{}
	for rows.Next() {
		var l Workload
		if err = rows.Scan(&l.UserID, &l.Name, &l.Open, &l.Points); err != nil {
			return nil, err
		}
		load = append(load, l)
	}
	out["workload"] = load

	sw := &where{}
	sw.add("s.state='active'")
	if v, ok := projectID(c.db, c.q("project")); ok {
		sw.add("s.project=?", v)
	}
	srows, err := c.db.Query(sprintSelect+sw.sql()+` ORDER BY p.key`, sw.args...)
	if err != nil {
		return nil, err
	}
	defer srows.Close()
	sprints := []SprintRow{}
	for srows.Next() {
		r, err := scanSprint(srows)
		if err != nil {
			return nil, err
		}
		sprints = append(sprints, r)
	}
	out["activeSprints"] = sprints
	return out, nil
}

// andWhere adds one condition to an existing " WHERE ..." clause or starts one.
func andWhere(scope, cond string) string {
	if scope == "" {
		return " WHERE " + cond
	}
	return scope + " AND " + cond
}

type BoardColumn struct {
	StatusInfo
	Total  int        `json:"total"`
	Points int        `json:"points"`
	Items  []IssueRow `json:"items"`
}

// board returns the cards of one project grouped by status. A column carries at most 40 cards;
// total says how many exist.
func (s *Server) board(c *Ctx) (any, error) {
	project, ok := projectID(c.db, c.q("project"))
	if !ok || project < 0 {
		return nil, fieldError("project", "Name the project.")
	}
	flow, err := workflowOf(c.db, project)
	if err != nil {
		return nil, err
	}
	w := &where{}
	w.add("i.project=?", project)
	switch sp := c.q("sprint"); sp {
	case "":
	case "none":
		w.add("i.sprint IS NULL")
	case "active":
		w.add("i.sprint IN (SELECT id FROM sprints WHERE project=? AND state='active')", project)
	default:
		w.add("i.sprint=?", sp)
	}
	if a := c.q("assignee"); a != "" {
		if a == "me" {
			w.add("i.assignee=?", c.actor.ID)
		} else {
			w.add("i.assignee=?", a)
		}
	}
	w.in("i.type", c.csv("type"))
	if q := c.q("q"); q != "" {
		w.add(`i.title LIKE ? ESCAPE '\'`, likePattern(q))
	}
	cols := []BoardColumn{}
	for _, st := range flow {
		col := BoardColumn{StatusInfo: st, Items: []IssueRow{}}
		cw := &where{parts: append([]string{"i.status=?"}, w.parts...), args: append([]any{st.Key}, w.args...)}
		if err = c.db.QueryRow(`SELECT count(*),COALESCE(sum(i.estimate),0) FROM issues i`+cw.sql(), cw.args...).Scan(&col.Total, &col.Points); err != nil {
			return nil, err
		}
		rows, err := c.db.Query(issueSelect+issueFrom+cw.sql()+` ORDER BY i.priority DESC, i.id LIMIT 40`, cw.args...)
		if err != nil {
			return nil, err
		}
		if col.Items, err = scanIssues(rows); err != nil {
			return nil, err
		}
		cols = append(cols, col)
	}
	return map[string]any{"projectId": project, "columns": cols}, nil
}

type EpicRow struct {
	IssueRow
	Children     int `json:"childCount"`
	DoneChildren int `json:"doneChildren"`
	Points       int `json:"points"`
	DonePoints   int `json:"donePoints"`
}

// roadmap lists the epics of a project with their progress. An epic without dates uses the
// day it was created as its start and the end of its last child's sprint or due date as its end.
func (s *Server) roadmap(c *Ctx) (any, error) {
	w := &where{}
	w.add("i.type='epic'")
	if v, ok := projectID(c.db, c.q("project")); ok {
		w.add("i.project=?", v)
	}
	if c.q("open") == "1" {
		w.add("COALESCE(ws.category,'todo')<>'done'")
	}
	rows, err := c.db.Query(issueSelect+issueFrom+w.sql()+` ORDER BY COALESCE(NULLIF(i.start_date,''),substr(i.created_at,1,10)), i.id LIMIT 300`, w.args...)
	if err != nil {
		return nil, err
	}
	epics, err := scanIssues(rows)
	if err != nil {
		return nil, err
	}
	out := make([]EpicRow, 0, len(epics))
	for _, e := range epics {
		er := EpicRow{IssueRow: e}
		var due, start sql.NullString
		err = c.db.QueryRow(`SELECT count(*),
 COALESCE(sum(CASE WHEN w.category='done' THEN 1 ELSE 0 END),0),COALESCE(sum(i.estimate),0),COALESCE(sum(CASE WHEN w.category='done' THEN i.estimate ELSE 0 END),0),
 MAX(NULLIF(i.due_date,'')),MIN(NULLIF(i.start_date,''))
 FROM issues i LEFT JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.parent=?`, e.ID).
			Scan(&er.Children, &er.DoneChildren, &er.Points, &er.DonePoints, &due, &start)
		if err != nil {
			return nil, err
		}
		if er.StartDate == "" {
			er.StartDate = e.CreatedAt[:10]
			if start.Valid && start.String < er.StartDate {
				er.StartDate = start.String
			}
		}
		if er.DueDate == "" && due.Valid {
			er.DueDate = due.String
		}
		out = append(out, er)
	}
	return map[string]any{"items": out, "total": len(out)}, nil
}

var issueKeyPattern = regexp.MustCompile(`^([A-Za-z][A-Za-z0-9]{1,5})-(\d+)$`)

// search feeds the command palette: issues by key or title, and projects.
func (s *Server) search(c *Ctx) (any, error) {
	q := c.q("q")
	issues := []IssueRow{}
	projects := []ProjectRow{}
	if q == "" {
		return map[string]any{"issues": issues, "projects": projects}, nil
	}
	if m := issueKeyPattern.FindStringSubmatch(q); m != nil {
		rows, err := c.db.Query(issueSelect+issueFrom+`WHERE p.key=? AND i.number=?`, strings.ToUpper(m[1]), m[2])
		if err != nil {
			return nil, err
		}
		if issues, err = scanIssues(rows); err != nil {
			return nil, err
		}
	}
	rows, err := c.db.Query(issueSelect+issueFrom+`WHERE (i.title LIKE ? ESCAPE '\' OR (p.key||'-'||i.number) LIKE ? ESCAPE '\') ORDER BY i.updated_at DESC LIMIT 8`, likePattern(q), likePattern(q))
	if err != nil {
		return nil, err
	}
	more, err := scanIssues(rows)
	if err != nil {
		return nil, err
	}
	for _, m := range more {
		dup := false
		for _, i := range issues {
			dup = dup || i.ID == m.ID
		}
		if !dup {
			issues = append(issues, m)
		}
	}
	prows, err := c.db.Query(projectSelect+`WHERE p.archived=0 AND (p.name LIKE ? ESCAPE '\' OR p.key LIKE ? ESCAPE '\') ORDER BY p.name LIMIT 5`, likePattern(q), likePattern(q))
	if err != nil {
		return nil, err
	}
	defer prows.Close()
	for prows.Next() {
		p, err := scanProject(prows)
		if err != nil {
			return nil, err
		}
		projects = append(projects, p)
	}
	return map[string]any{"issues": issues, "projects": projects}, prows.Err()
}

type AuditRow struct {
	ID         int64  `json:"id"`
	At         string `json:"at"`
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
	if err := c.db.QueryRow(`SELECT count(*) FROM audit a`+w.sql(), w.args...).Scan(&total); err != nil {
		return nil, err
	}
	args := append(append([]any{}, w.args...), pg.Size, pg.Offset)
	rows, err := c.db.Query(`SELECT a.id,a.at,a.user,COALESCE(u.name,''),a.method,a.path,a.action,a.entity,a.entity_id,a.summary,a.idempotency_key FROM audit a LEFT JOIN users u ON u.id=a.user`+w.sql()+` ORDER BY `+c.sortClause(auditSorts, "a.id DESC")+` LIMIT ? OFFSET ?`, args...)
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

func (s *Server) routes() {
	m := s.mux
	m.HandleFunc("POST /api/v1/session", s.signIn)
	m.HandleFunc("DELETE /api/v1/session", s.signOut)
	m.HandleFunc("GET /api/v1/health", func(w http.ResponseWriter, r *http.Request) {
		respond(w, 200, map[string]any{"ok": true, "schema": s.store.schemaVersion(), "time": time.Now().UTC().Format(time.RFC3339)})
	})
	if s.demo {
		m.HandleFunc("GET /api/v1/demo-users", s.demoUsers)
	}
	s.read("/api/v1/session", s.getSession)
	s.write("PUT /api/v1/preferences", roleViewer, s.putPreferences)

	s.read("/api/v1/users", s.listUsers)
	s.read("/api/v1/projects", s.listProjects)
	s.read("/api/v1/projects/{id}", s.getProject)
	s.write("POST /api/v1/projects", roleAdmin, s.createProject)
	s.write("PUT /api/v1/projects/{id}", roleAdmin, s.updateProject)
	s.write("PUT /api/v1/projects/{id}/workflow", roleAdmin, s.putWorkflow)
	s.write("PUT /api/v1/projects/{id}/members", roleAdmin, s.putMembers)
	s.write("POST /api/v1/projects/{id}/labels", roleAdmin, s.createLabel)
	s.write("DELETE /api/v1/labels/{id}", roleAdmin, s.deleteLabel)
	s.read("/api/v1/labels", s.listLabels)

	s.read("/api/v1/issues", s.listIssues)
	s.read("/api/v1/issues/{id}", s.getIssue)
	s.read("/api/v1/issue-keys/{key}", s.getIssueByKey)
	s.read("/api/v1/issues/{id}/comments", s.listComments)
	s.read("/api/v1/issues/{id}/activity", s.issueActivity)
	s.write("POST /api/v1/issues", roleMember, s.createIssue)
	s.write("PUT /api/v1/issues/{id}", roleMember, s.updateIssue)
	s.write("DELETE /api/v1/issues/{id}", roleAdmin, s.deleteIssue)
	s.write("POST /api/v1/issues/bulk", roleMember, s.bulkUpdate)
	s.write("POST /api/v1/issues/{id}/comments", roleMember, s.addComment)
	s.read("/api/v1/activity", s.workspaceActivity)

	s.read("/api/v1/sprints", s.listSprints)
	s.read("/api/v1/sprints/{id}", s.getSprint)
	s.write("POST /api/v1/sprints", roleAdmin, s.createSprint)
	s.write("PUT /api/v1/sprints/{id}", roleAdmin, s.updateSprint)
	s.write("POST /api/v1/sprints/{id}/start", roleAdmin, s.startSprint)
	s.write("POST /api/v1/sprints/{id}/close", roleAdmin, s.closeSprint)

	s.read("/api/v1/saved-views", s.listViews)
	s.write("POST /api/v1/saved-views", roleViewer, s.createView)
	s.write("DELETE /api/v1/saved-views/{id}", roleViewer, s.deleteView)

	s.read("/api/v1/dashboard", s.dashboard)
	s.read("/api/v1/sprints/{id}/burndown", s.burndown)
	s.read("/api/v1/board", s.board)
	s.read("/api/v1/roadmap", s.roadmap)
	s.read("/api/v1/search", s.search)
	s.read("/api/v1/audit", func(c *Ctx) (any, error) {
		if err := requireRole(c.actor, roleAdmin); err != nil {
			return nil, err
		}
		return s.listAudit(c)
	})
}
