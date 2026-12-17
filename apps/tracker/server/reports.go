package main

import (
	"database/sql"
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
	w.scopeIssues(c, "i")
	if v, ok := projectID(c.DB, c.Param("project")); ok {
		w.add("i.project=?", v)
	}
	scope := w.sql()
	asOf := asOf(c)
	out := map[string]any{"asOf": asOf}

	var total, open, unassigned, overdue, points int
	err := c.DB.QueryRow(`SELECT count(*),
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

	if out["byStatus"], err = counts(c.DB, `SELECT i.status,COALESCE(MIN(ws.name),i.status),count(*),COALESCE(sum(i.estimate),0) FROM issues i LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status`+scope+` GROUP BY i.status ORDER BY COALESCE(MIN(ws.position),99)`, w.args...); err != nil {
		return nil, err
	}
	if out["byType"], err = counts(c.DB, `SELECT i.type,i.type,count(*),COALESCE(sum(i.estimate),0) FROM issues i`+scope+` GROUP BY i.type ORDER BY i.type`, w.args...); err != nil {
		return nil, err
	}
	pr, err := counts(c.DB, `SELECT i.priority,i.priority,count(*),COALESCE(sum(i.estimate),0) FROM issues i`+scope+` GROUP BY i.priority ORDER BY i.priority DESC`, w.args...)
	if err != nil {
		return nil, err
	}
	for i := range pr {
		n := int(pr[i].Key[0] - '0')
		pr[i].Key = priorityNames[n]
		pr[i].Name = priorityNames[n]
	}
	out["byPriority"] = pr

	weeks, err := weeklyCounts(c, w, asOf)
	if err != nil {
		return nil, err
	}
	out["weekly"] = weeks

	rows, err := c.DB.Query(`SELECT u.id,u.name,count(*),COALESCE(sum(i.estimate),0) FROM issues i JOIN users u ON u.id=i.assignee LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status`+andWhere(scope, `COALESCE(ws.category,'todo')<>'done'`)+` GROUP BY u.id ORDER BY count(*) DESC, u.name LIMIT 10`, w.args...)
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
	sw.scopeProjects(c, "p")
	if v, ok := projectID(c.DB, c.Param("project")); ok {
		sw.add("s.project=?", v)
	}
	srows, err := c.DB.Query(sprintSelect+sw.sql()+` ORDER BY p.key`, sw.args...)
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

// weeklyCounts counts the issues created and closed in each of the twelve weeks ending at the data
// clock, inside the conditions of w (which holds the issue scope).
func weeklyCounts(c *Ctx, w *where, asOf string) ([]Week, error) {
	scope := w.sql()
	var err error
	// Twelve weeks ending at the data clock.
	end, _ := parseDate(asOf)
	start := end.AddDate(0, 0, -(12*7 - 1))
	weeks := make([]Week, 12)
	for i := range weeks {
		weeks[i].Start = start.AddDate(0, 0, 7*i).Format("2006-01-02")
	}
	startText := start.Format("2006-01-02")
	bucket := func(query string, set func(i, n int), args ...any) error {
		rows, err := c.DB.Query(query, args...)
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
	return weeks, nil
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
	w.scopeIssues(c, "i")
	if v, ok := projectID(c.DB, c.Param("project")); ok {
		w.add("i.project=?", v)
	}
	if c.Param("open") == "1" {
		w.add("COALESCE(ws.category,'todo')<>'done'")
	}
	rows, err := c.DB.Query(issueSelect+issueFrom+w.sql()+` ORDER BY COALESCE(NULLIF(i.start_date,''),substr(i.created_at,1,10)), i.id LIMIT 300`, w.args...)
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
		err = c.DB.QueryRow(`SELECT count(*),
 COALESCE(sum(CASE WHEN w.category='done' THEN 1 ELSE 0 END),0),COALESCE(sum(i.estimate),0),COALESCE(sum(CASE WHEN w.category='done' THEN i.estimate ELSE 0 END),0),
 MAX(NULLIF(i.due_date,'')),MIN(NULLIF(i.start_date,''))
 FROM issues i LEFT JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.parent=? AND i.deleted_at = ''`, e.ID).
			Scan(&er.Children, &er.DoneChildren, &er.Points, &er.DonePoints, &due, &start)
		if err != nil {
			return nil, err
		}
		if er.StartDate == "" {
			er.StartDate = string(e.CreatedAt[:10])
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

// asOf is the data clock: the date of the newest issue change. Demo data is anchored in time,
// so charts and "overdue" are measured from there and not from the wall clock.
func asOf(c *Ctx) string {
	var v sql.NullString
	_ = c.DB.QueryRow(`SELECT MAX(substr(updated_at,1,10)) FROM issues WHERE deleted_at = ''`).Scan(&v)
	if v.Valid {
		return v.String
	}
	return "1970-01-01"
}
