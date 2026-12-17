package main

import (
	"database/sql"
	"sort"
	"time"
)

// The tiles of Home (plan 4, screen 2). Each is its own request so one failing tile shows its own
// retry. A count tile answers `total` and the `conditions` of the list it opens, in the filter
// rule's own words, so the client builds the link and the test asks the list the same question.

// Condition is one `field operator values` of the issue list's filter rule.
type Condition struct {
	Field    string   `json:"field"`
	Operator string   `json:"operator"`
	Values   []string `json:"values"`
}

type countTile struct {
	Total      int         `json:"total"`
	Conditions []Condition `json:"conditions"`
	Scope      string      `json:"scope"`
	Projects   []string    `json:"projects"`
}

// dashboardTile serves GET /api/dashboard/{tile}.
func (s *Server) dashboardTile(c *Ctx) (any, error) {
	switch c.R.PathValue("tile") {
	case "mine":
		return tileMine(c)
	case "due":
		return tileDue(c)
	case "blocked":
		return tileBlocked(c)
	case "untriaged":
		return tileUntriaged(c)
	case "burndown":
		return tileBurndown(c)
	case "created-closed":
		return tileCreatedClosed(c)
	case "by-status":
		return tileByStatus(c)
	case "my-projects":
		return tileMyProjects(c)
	}
	return nil, c.NotFound()
}

func is(field string, values ...string) Condition {
	return Condition{Field: field, Operator: "is", Values: values}
}

// openIssues counts the visible issues that match conditions: extra holds the SQL and its arguments.
func countIssues(c *Ctx, extra func(w *where)) (int, error) {
	w := &where{}
	w.scopeIssues(c, "i")
	w.add("COALESCE(ws.category,'todo')<>'done'")
	extra(w)
	var n int
	err := c.DB.QueryRow(`SELECT count(*) `+issueFrom+w.sql(), w.args...).Scan(&n)
	return n, err
}

// myProjects lists the keys of the projects the person belongs to or leads (not archived).
func myProjects(c *Ctx, ledOnly bool) ([]int64, []string, error) {
	q := `SELECT p.id,p.key FROM projects p WHERE p.archived=0 AND (p.lead=?`
	if !ledOnly {
		q += ` OR p.id IN (SELECT project FROM project_members WHERE user=?)`
	}
	vis, vargs := visibleProjects(c, "p")
	q += `) AND ` + vis + ` ORDER BY p.key`
	args := []any{c.User.ID}
	if !ledOnly {
		args = append(args, c.User.ID)
	}
	rows, err := c.DB.Query(q, append(args, vargs...)...)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	ids, keys := []int64{}, []string{}
	for rows.Next() {
		var id int64
		var key string
		if err = rows.Scan(&id, &key); err != nil {
			return nil, nil, err
		}
		ids, keys = append(ids, id), append(keys, key)
	}
	return ids, keys, rows.Err()
}

func inProjects(ids []int64) (string, []any) {
	args := make([]any, len(ids))
	for i, id := range ids {
		args[i] = id
	}
	return "i.project IN (" + placeholders(len(ids)) + ")", args
}

func projectCondition(keys []string) []Condition {
	if len(keys) == 0 {
		return nil
	}
	if len(keys) == 1 {
		return []Condition{is("project", keys[0])}
	}
	return []Condition{{Field: "project", Operator: "anyOf", Values: keys}}
}

// mineTile: the issues assigned to the caller that are not done, and the first of them.
type mineTile struct {
	countTile
	Items []IssueRow `json:"items"`
}

func tileMine(c *Ctx) (any, error) {
	out := mineTile{countTile: countTile{Scope: "mine", Projects: []string{}, Conditions: []Condition{is("assignee", "me"), is("category", "open")}}}
	n, err := countIssues(c, func(w *where) { w.add("i.assignee=?", c.User.ID) })
	if err != nil {
		return nil, err
	}
	out.Total = n
	w := &where{}
	w.scopeIssues(c, "i")
	w.add("COALESCE(ws.category,'todo')<>'done'")
	w.add("i.assignee=?", c.User.ID)
	rows, err := c.DB.Query(issueSelect+issueFrom+w.sql()+` ORDER BY i.priority DESC, (i.due_date=''), i.due_date, i.id LIMIT 8`, w.args...)
	if err != nil {
		return nil, err
	}
	if out.Items, err = scanIssues(rows); err != nil {
		return nil, err
	}
	return out, nil
}

// tileDue: mine, not done, due from today to six days on.
func tileDue(c *Ctx) (any, error) {
	from := today(c)
	t, _ := parseDate(from)
	to := t.AddDate(0, 0, 6).Format("2006-01-02")
	n, err := countIssues(c, func(w *where) {
		w.add("i.assignee=?", c.User.ID)
		w.add("i.due_date<>'' AND i.due_date>=? AND i.due_date<=?", from, to)
	})
	return countTile{Total: n, Scope: "mine", Projects: []string{}, Conditions: []Condition{
		is("assignee", "me"), is("category", "open"), {Field: "due", Operator: "between", Values: []string{from, to}},
	}}, err
}

const blockedSQL = `EXISTS(SELECT 1 FROM issue_links k JOIN issues b ON b.id=k.source LEFT JOIN workflow_statuses bs ON bs.project=b.project AND bs.key=b.status WHERE k.kind='blocks' AND k.target=i.id AND b.deleted_at = '' AND COALESCE(bs.category,'todo')<>'done')`

// tileBlocked: a lead counts the blocked issues of the projects they lead; anyone else their own.
func tileBlocked(c *Ctx) (any, error) {
	ids, keys, err := myProjects(c, true)
	if err != nil {
		return nil, err
	}
	if len(ids) > 0 && c.User.Role != roleGuest {
		n, err := countIssues(c, func(w *where) {
			cond, args := inProjects(ids)
			w.add(cond, args...)
			w.add(blockedSQL)
		})
		return countTile{Total: n, Scope: "projects", Projects: keys, Conditions: append(projectCondition(keys), is("category", "open"), Condition{Field: "blocked", Operator: "true", Values: []string{}})}, err
	}
	n, err := countIssues(c, func(w *where) {
		w.add("i.assignee=?", c.User.ID)
		w.add(blockedSQL)
	})
	return countTile{Total: n, Scope: "mine", Projects: []string{}, Conditions: []Condition{is("assignee", "me"), is("category", "open"), {Field: "blocked", Operator: "true", Values: []string{}}}}, err
}

// tileUntriaged: issues nobody has triaged in the projects the person belongs to or leads (every
// visible project for someone who belongs to none).
func tileUntriaged(c *Ctx) (any, error) {
	ids, keys, err := myProjects(c, false)
	if err != nil {
		return nil, err
	}
	n, err := countIssues(c, func(w *where) {
		w.add("i.triaged_at=''")
		if len(ids) > 0 {
			cond, args := inProjects(ids)
			w.add(cond, args...)
		}
	})
	scope := "projects"
	if len(ids) == 0 {
		scope = "all"
	}
	return countTile{Total: n, Scope: scope, Projects: keys, Conditions: append(projectCondition(keys), is("category", "open"), Condition{Field: "triaged", Operator: "false", Values: []string{}})}, err
}

// tileBurndown: the active sprint of the person's current project; sprint is null without one.
func tileBurndown(c *Ctx) (any, error) {
	key, err := currentProjectKey(c.DB, c.User)
	if err != nil {
		return nil, err
	}
	empty := map[string]any{"project": nil, "sprint": nil}
	if key == nil {
		return empty, nil
	}
	var id int64
	err = c.DB.QueryRow(`SELECT s.id FROM sprints s JOIN projects p ON p.id=s.project WHERE p.key=? AND s.state='active' ORDER BY s.id LIMIT 1`, *key).Scan(&id)
	if err == sql.ErrNoRows {
		empty["project"] = *key
		return empty, nil
	}
	if err != nil {
		return nil, err
	}
	out, err := burndownOf(c, id)
	if err != nil {
		return nil, err
	}
	sp, err := sprintByID(c.DB, id)
	if err != nil {
		return nil, err
	}
	out["project"], out["sprint"] = *key, sp
	return out, nil
}

func tileCreatedClosed(c *Ctx) (any, error) {
	w := &where{}
	w.scopeIssues(c, "i")
	weeks, err := weeklyCounts(c, w, asOf(c))
	return map[string]any{"weeks": weeks}, err
}

// tileByStatus: the open issues by category of their status. The categories are the list's own
// `category` filter, so a click opens a list whose total is the segment.
func tileByStatus(c *Ctx) (any, error) {
	type segment struct {
		Category string `json:"category"`
		Count    int    `json:"count"`
	}
	w := &where{}
	w.scopeIssues(c, "i")
	w.add("COALESCE(ws.category,'todo')<>'done'")
	rows, err := c.DB.Query(`SELECT COALESCE(ws.category,'todo'),count(*) `+issueFrom+w.sql()+` GROUP BY 1`, w.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	got := map[string]int{}
	for rows.Next() {
		var k string
		var n int
		if err = rows.Scan(&k, &n); err != nil {
			return nil, err
		}
		got[k] = n
	}
	out := []segment{}
	total := 0
	for _, k := range []string{"todo", "doing"} {
		out = append(out, segment{k, got[k]})
		total += got[k]
	}
	return map[string]any{"segments": out, "total": total}, rows.Err()
}

// ProjectStanding is a lead's row: health and where the active sprint stands against its ideal line.
type ProjectStanding struct {
	Key       string  `json:"key"`
	Name      string  `json:"name"`
	Health    string  `json:"health"`
	Why       string  `json:"healthWhy"`
	SprintID  *int64  `json:"sprintId"`
	Sprint    string  `json:"sprintName"`
	DaysLeft  int     `json:"daysLeft"`
	Remaining int     `json:"remaining"`
	Ideal     float64 `json:"ideal"`
}

func tileMyProjects(c *Ctx) (any, error) {
	ids, _, err := myProjects(c, true)
	if err != nil {
		return nil, err
	}
	now := today(c)
	items := []ProjectStanding{}
	for _, id := range ids {
		var r ProjectStanding
		if err = c.DB.QueryRow(`SELECT key,name FROM projects WHERE id=?`, id).Scan(&r.Key, &r.Name); err != nil {
			return nil, err
		}
		r.Health, r.Why = projectHealth(c.DB, id, now)
		var sid int64
		var start, end string
		if c.DB.QueryRow(`SELECT id,name,start_date,end_date FROM sprints WHERE project=? AND state='active'`, id).Scan(&sid, &r.Sprint, &start, &end) == nil {
			r.SprintID = &sid
			var total int
			_ = c.DB.QueryRow(`SELECT COALESCE(SUM(i.estimate),0),COALESCE(SUM(CASE WHEN COALESCE(w.category,'todo')<>'done' THEN i.estimate ELSE 0 END),0)
 FROM issues i LEFT JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.sprint=? AND i.deleted_at=''`, sid).Scan(&total, &r.Remaining)
			from, ok1 := parseDate(start)
			to, ok2 := parseDate(end)
			t, ok3 := parseDate(now)
			if ok1 && ok2 && ok3 {
				left := 0
				if !t.After(to) {
					left = workingDays(t, to)
					r.DaysLeft = int(to.Sub(t) / (24 * time.Hour))
				}
				r.Ideal = float64(int(float64(total)*float64(left)/float64(maxInt(workingDays(from, to), 1))*10+0.5)) / 10
			}
		}
		items = append(items, r)
	}
	sort.SliceStable(items, func(a, b int) bool { return items[a].Key < items[b].Key })
	return map[string]any{"items": items, "total": len(items)}, nil
}
