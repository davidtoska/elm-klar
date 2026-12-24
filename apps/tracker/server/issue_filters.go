package main

import (
	"strconv"
	"strings"
)

// today is the Oslo date of the server clock: what "overdue" and the session's `today` mean.
func today(c *Ctx) string { return osloDate(c.Now()) }

// The issue list filters of plan section 6. Every parameter is checked by validateList first (an
// unknown name or value is 422), so what arrives here is well-formed except for the rules that
// span parameters, which issueFilters refuses itself.

var (
	boolValues     = []string{"1", "0", "true", "false"}
	priorityValues = []string{"low", "medium", "high", "urgent"}
)

func isWholeNumber(v string) bool {
	n, err := strconv.ParseInt(v, 10, 64)
	return err == nil && n > 0
}

// personValue accepts an id, `me` and (when none is true) `none`.
func personValue(none bool) func(string) bool {
	return func(v string) bool { return v == "me" || (none && v == "none") || isWholeNumber(v) }
}

func projectValue(v string) bool {
	return isWholeNumber(v) || (len(v) >= 2 && len(v) <= 5 && strings.ToUpper(v) == v && !strings.ContainsAny(v, "-,'\" "))
}

func isTrue(v string) bool { return v == "1" || v == "true" }

var issueRule = &listRule{
	filters: map[string][]string{
		"project": nil, "status": nil, "category": {"todo", "doing", "done", "open"},
		"type": issueTypes, "priority": priorityValues, "assignee": nil, "reporter": nil,
		"sprint": nil, "label": nil, "parent": nil, "release": nil,
		"blocked": boolValues, "overdue": boolValues, "triaged": boolValues, "watching": boolValues, "archived": boolValues,
		"dueFrom": nil, "dueTo": nil, "createdFrom": nil, "createdTo": nil,
		"statusNot": nil, "typeNot": issueTypes, "priorityNot": priorityValues,
		"assigneeNot": nil, "labelNot": nil, "sprintNot": nil,
	},
	valid: map[string]func(string) bool{
		"project":     projectValue,
		"assignee":    personValue(true),
		"assigneeNot": personValue(true),
		"reporter":    personValue(false),
		"sprint":      sprintValue,
		"sprintNot":   sprintValue,
		"release":     func(v string) bool { return v == "none" || isWholeNumber(v) },
		"parent":      func(v string) bool { return v == "none" || isWholeNumber(v) || keyPattern(v) },
	},
	dates: []string{"from", "to", "dueFrom", "dueTo", "createdFrom", "createdTo"},
}

func sprintValue(v string) bool { return v == "none" || v == "active" || isWholeNumber(v) }

// keyPattern is WEB-12: letters, a dash, digits.
func keyPattern(v string) bool {
	dash := strings.LastIndex(v, "-")
	if dash < 2 || dash > 5 {
		return false
	}
	return strings.ToUpper(v[:dash]) == v[:dash] && isWholeNumber(v[dash+1:])
}

// idList turns the values of an id filter into a condition on a nullable column. none matches NULL,
// me the caller, active (sprints only) the active sprint of the issue's project. negate flips the
// whole condition and keeps NULL on the right side of it.
func idCondition(c *Ctx, column string, values []string, negate bool) (string, []any) {
	var ids []any
	var parts []string
	for _, v := range values {
		switch v {
		case "none":
			parts = append(parts, column+" IS NULL")
		case "active":
			parts = append(parts, column+" IN (SELECT id FROM sprints WHERE state='active')")
		case "me":
			ids = append(ids, c.User.ID)
		default:
			n, _ := strconv.ParseInt(v, 10, 64)
			ids = append(ids, n)
		}
	}
	if len(ids) > 0 {
		parts = append(parts, column+" IN ("+placeholders(len(ids))+")")
	}
	cond := "(" + strings.Join(parts, " OR ") + ")"
	if negate {
		// NULL is "not in" any list, so a negation keeps the unset rows unless `none` was named.
		return "NOT COALESCE(" + cond + ",0)", ids
	}
	return cond, ids
}

func issueFilters(c *Ctx) (*where, error) {
	w := &where{}
	w.scopeIssues(c, "i")

	var projects []int64
	for _, k := range csv(c, "project") {
		id, _ := projectID(c.DB, k)
		projects = append(projects, id)
	}
	if len(projects) > 0 {
		args := make([]any, len(projects))
		for i, p := range projects {
			args[i] = p
		}
		w.add("i.project IN ("+placeholders(len(args))+")", args...)
	}
	if (len(csv(c, "status")) > 0 || len(csv(c, "statusNot")) > 0) && len(projects) != 1 {
		name := "status"
		if len(csv(c, "status")) == 0 {
			name = "statusNot"
		}
		return nil, c.Invalid(name, "Statuses belong to a project: name exactly one project.", "Statuser hører til et prosjekt: oppgi nøyaktig ett prosjekt.")
	}
	w.in("i.status", csv(c, "status"))
	if v := csv(c, "statusNot"); len(v) > 0 {
		args := make([]any, len(v))
		for i, s := range v {
			args[i] = s
		}
		w.add("i.status NOT IN ("+placeholders(len(v))+")", args...)
	}
	switch cat := c.Param("category"); cat {
	case "":
	case "open":
		w.add("COALESCE(ws.category,'todo')<>'done'")
	default:
		w.add("COALESCE(ws.category,'todo')=?", cat)
	}
	w.in("i.type", csv(c, "type"))
	if v := csv(c, "typeNot"); len(v) > 0 {
		args := make([]any, len(v))
		for i, s := range v {
			args[i] = s
		}
		w.add("i.type NOT IN ("+placeholders(len(v))+")", args...)
	}
	for _, f := range []struct {
		param string
		not   bool
	}{{"priority", false}, {"priorityNot", true}} {
		vals := csv(c, f.param)
		if len(vals) == 0 {
			continue
		}
		args := make([]any, len(vals))
		for i, n := range vals {
			args[i] = priorityValue(n)
		}
		op := " IN ("
		if f.not {
			op = " NOT IN ("
		}
		w.add("i.priority"+op+placeholders(len(vals))+")", args...)
	}
	if v := csv(c, "assignee"); len(v) > 0 {
		cond, args := idCondition(c, "i.assignee", v, false)
		w.add(cond, args...)
	}
	if v := csv(c, "assigneeNot"); len(v) > 0 {
		cond, args := idCondition(c, "i.assignee", v, true)
		w.add(cond, args...)
	}
	if v := csv(c, "reporter"); len(v) > 0 {
		cond, args := idCondition(c, "i.reporter", v, false)
		w.add(cond, args...)
	}
	if v := csv(c, "sprint"); len(v) > 0 {
		cond, args := idCondition(c, "i.sprint", v, false)
		w.add(cond, args...)
	}
	if v := csv(c, "release"); len(v) > 0 {
		cond, args := idCondition(c, "i.release", v, false)
		w.add(cond, args...)
	}
	if v := csv(c, "sprintNot"); len(v) > 0 {
		cond, args := idCondition(c, "i.sprint", v, true)
		w.add(cond, args...)
	}
	for _, f := range []struct {
		param string
		not   bool
	}{{"label", false}, {"labelNot", true}} {
		labels := csv(c, f.param)
		if len(labels) == 0 {
			continue
		}
		args := make([]any, len(labels))
		for i, l := range labels {
			args[i] = l
		}
		exists := "EXISTS"
		if f.not {
			exists = "NOT EXISTS"
		}
		w.add(exists+"(SELECT 1 FROM issue_labels il JOIN labels l ON l.id=il.label WHERE il.issue=i.id AND l.name IN ("+placeholders(len(labels))+"))", args...)
	}
	if v := c.Param("parent"); v != "" {
		switch {
		case v == "none":
			w.add("i.parent IS NULL")
		case isWholeNumber(v):
			w.add("i.parent=?", v)
		default:
			w.add("i.parent=(SELECT x.id FROM issues x JOIN projects xp ON xp.id=x.project WHERE xp.key||'-'||x.number=? AND x.deleted_at = '')", strings.ToUpper(v))
		}
	}
	if v := c.Param("blocked"); v != "" {
		// Blocked: an open issue that an unfinished issue blocks.
		cond := `EXISTS(SELECT 1 FROM issue_links k JOIN issues b ON b.id=k.source LEFT JOIN workflow_statuses bs ON bs.project=b.project AND bs.key=b.status WHERE k.kind='blocks' AND k.target=i.id AND b.deleted_at = '' AND COALESCE(bs.category,'todo')<>'done')`
		if !isTrue(v) {
			cond = "NOT " + cond
		}
		w.add(cond)
	}
	if v := c.Param("overdue"); v != "" {
		cond := "(i.due_date<>'' AND i.due_date<? AND COALESCE(ws.category,'todo')<>'done')"
		if !isTrue(v) {
			cond = "NOT " + cond
		}
		w.add(cond, today(c))
	}
	if v := c.Param("triaged"); v != "" {
		if isTrue(v) {
			w.add("i.triaged_at<>''")
		} else {
			w.add("i.triaged_at=''")
		}
	}
	if v := c.Param("watching"); v != "" {
		cond := "EXISTS(SELECT 1 FROM watchers wt WHERE wt.issue=i.id AND wt.user=?)"
		if !isTrue(v) {
			cond = "NOT " + cond
		}
		w.add(cond, c.User.ID)
	}
	// archived is a property of the project: an issue is archived when its project is. Without the
	// parameter both kinds are listed.
	if v := c.Param("archived"); v != "" {
		if isTrue(v) {
			w.add("p.archived=1")
		} else {
			w.add("p.archived=0")
		}
	}
	// from/to bound the update date, dueFrom/dueTo the due date, createdFrom/createdTo the creation
	// date. All are inclusive calendar dates (UTC for the two moments).
	for _, f := range []struct{ param, column, op string }{
		{"from", "substr(i.updated_at,1,10)", ">="}, {"to", "substr(i.updated_at,1,10)", "<="},
		{"dueFrom", "i.due_date", ">="}, {"dueTo", "i.due_date", "<="},
		{"createdFrom", "substr(i.created_at,1,10)", ">="}, {"createdTo", "substr(i.created_at,1,10)", "<="},
	} {
		if v := c.Param(f.param); v != "" {
			cond := f.column + " " + f.op + " ?"
			if strings.HasPrefix(f.param, "due") {
				cond = "i.due_date<>'' AND " + cond
			}
			w.add(cond, v)
		}
	}
	if q := c.Param("q"); q != "" {
		match, args := matchIssues(q)
		cond := match + ` OR (p.key||'-'||i.number)=?`
		args = append(args, strings.ToUpper(q))
		if isWholeNumber(q) {
			cond += " OR i.number=?"
			args = append(args, q)
		}
		w.add("("+cond+")", args...)
	}
	return w, nil
}

// IssueSummary answers GET /api/issues/summary for the same filters as the list.
type IssueSummary struct {
	Total       int `json:"total"`
	Points      int `json:"points"`
	Unestimated int `json:"unestimated"`
	Open        int `json:"open"`
	Overdue     int `json:"overdue"`
}

func (s *Server) issueSummary(c *Ctx) (any, error) {
	w, err := issueFilters(c)
	if err != nil {
		return nil, err
	}
	var out IssueSummary
	args := append([]any{today(c)}, w.args...)
	err = c.DB.QueryRow(`SELECT count(*),COALESCE(SUM(i.estimate),0),COALESCE(SUM(i.has_estimate=0),0),COALESCE(SUM(COALESCE(ws.category,'todo')<>'done'),0),COALESCE(SUM(i.due_date<>'' AND i.due_date<? AND COALESCE(ws.category,'todo')<>'done'),0) `+issueFrom+w.sql(), args...).
		Scan(&out.Total, &out.Points, &out.Unestimated, &out.Open, &out.Overdue)
	return out, err
}
