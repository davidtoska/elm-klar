package main

import "strings"

// calendar is GET /api/calendar?from=&to=&projects=WEB,API: what has a date over the projects the
// caller sees. The epics and sprints of the schedule, the releases by their target or release day, and
// the open issues with a due date that are the caller's, or that nobody has and are overdue.
func (s *Server) calendar(c *Ctx) (any, error) {
	from, to, err := period(c)
	if err != nil {
		return nil, err
	}
	projects, err := calendarProjects(c)
	if err != nil {
		return nil, err
	}
	events, day := []ScheduleEvent{}, today(c)
	for _, id := range projects {
		some, err := scheduleOf(c.DB, id, from, to, day)
		if err != nil {
			return nil, err
		}
		events = append(events, some...)
	}
	if len(projects) > 0 {
		dated, err := datedEvents(c, projects, from, to, day)
		if err != nil {
			return nil, err
		}
		events = append(events, dated...)
	}
	events, cut := capEvents(events)
	return map[string]any{"items": events, "truncated": cut}, nil
}

// calendarProjects resolves the asked keys, or all live projects the caller sees when none is asked.
// A key the caller does not see is a 404, like the project itself.
func calendarProjects(c *Ctx) ([]int64, error) {
	w := &where{}
	w.scopeProjects(c, "p")
	keys := csv(c, "projects")
	if len(keys) == 0 {
		w.add("p.archived=0")
	}
	for i := range keys {
		keys[i] = strings.ToUpper(keys[i])
	}
	w.in("p.key", keys)
	rows, err := c.DB.Query(`SELECT p.id FROM projects p`+w.sql()+` ORDER BY p.key`, w.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out, seen := []int64{}, map[string]bool{}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	for _, k := range keys {
		seen[k] = true
	}
	if len(keys) > 0 && len(out) != len(seen) {
		return nil, errMissing
	}
	return out, rows.Err()
}

func datedEvents(c *Ctx, projects []int64, from, to, day string) ([]ScheduleEvent, error) {
	in := placeholders(len(projects))
	ids := make([]any, len(projects))
	for i, id := range projects {
		ids[i] = id
	}
	scope, scopeArgs := issueScope(c, "i")
	args := append([]any{}, ids...)
	args = append(args, from, to)
	args = append(args, day)
	args = append(args, ids...)
	args = append(args, from, to, c.User.ID, day)
	args = append(args, scopeArgs...)
	args = append(args, maxScheduleEvents+1)
	rows, err := c.DB.Query(`SELECT * FROM (
SELECT 'release' AS kind, r.id AS id, '' AS key, p.key AS project, r.name AS title, CASE WHEN r.state='planned' THEN r.target_date ELSE substr(r.released_at,1,10) END AS day, CASE WHEN r.state='planned' THEN 'planned' ELSE 'done' END AS state
  FROM releases r JOIN projects p ON p.id=r.project WHERE r.project IN (`+in+`) AND CASE WHEN r.state='planned' THEN r.target_date ELSE substr(r.released_at,1,10) END BETWEEN ? AND ?
UNION ALL
SELECT 'issue', i.id, p.key||'-'||i.number, p.key, i.title, i.due_date, CASE WHEN i.due_date<? THEN 'overdue' ELSE 'open' END
  FROM issues i JOIN projects p ON p.id=i.project JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status
  WHERE i.project IN (`+in+`) AND i.type<>'epic' AND w.category<>'done' AND i.due_date BETWEEN ? AND ? AND (i.assignee=? OR (i.assignee IS NULL AND i.due_date<?)) AND `+scope+`
) ORDER BY day, kind, id LIMIT ?`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []ScheduleEvent
	for rows.Next() {
		var e ScheduleEvent
		if err = rows.Scan(&e.Kind, &e.ID, &e.Key, &e.Project, &e.Title, &e.StartDate, &e.State); err != nil {
			return nil, err
		}
		e.EndDate = e.StartDate
		out = append(out, e)
	}
	return out, rows.Err()
}
