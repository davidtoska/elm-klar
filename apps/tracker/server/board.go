package main

import ()

type BoardColumn struct {
	StatusInfo
	Total  int        `json:"total"`
	Points int        `json:"points"`
	Items  []IssueRow `json:"items"`
}

// board returns the cards of one project grouped by status. A column carries at most 40 cards;
// total says how many exist.
func (s *Server) board(c *Ctx) (any, error) {
	project, ok := projectID(c.DB, c.Param("project"))
	if !ok || project < 0 {
		return nil, c.Invalid("project", "Name the project.", "Oppgi prosjektet.")
	}
	if err := requireProjectVisible(c, project); err != nil {
		return nil, err
	}
	flow, err := workflowOf(c.DB, project)
	if err != nil {
		return nil, err
	}
	w := &where{}
	w.add("i.project=?", project)
	w.scopeIssues(c, "i")
	switch sp := c.Param("sprint"); sp {
	case "":
	case "none":
		w.add("i.sprint IS NULL")
	case "active":
		w.add("i.sprint IN (SELECT id FROM sprints WHERE project=? AND state='active')", project)
	default:
		w.add("i.sprint=?", sp)
	}
	if a := c.Param("assignee"); a != "" {
		if a == "me" {
			w.add("i.assignee=?", c.User.ID)
		} else {
			w.add("i.assignee=?", a)
		}
	}
	w.in("i.type", csv(c, "type"))
	if q := c.Param("q"); q != "" {
		w.add(`i.title LIKE ? ESCAPE '\'`, likePattern(q))
	}
	cols := []BoardColumn{}
	for _, st := range flow {
		col := BoardColumn{StatusInfo: st, Items: []IssueRow{}}
		cw := &where{parts: append([]string{"i.status=?"}, w.parts...), args: append([]any{st.Key}, w.args...)}
		if err = c.DB.QueryRow(`SELECT count(*),COALESCE(sum(i.estimate),0) FROM issues i`+cw.sql(), cw.args...).Scan(&col.Total, &col.Points); err != nil {
			return nil, err
		}
		rows, err := c.DB.Query(issueSelect+issueFrom+cw.sql()+` ORDER BY i.priority DESC, i.id LIMIT 40`, cw.args...)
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
