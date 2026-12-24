package main

import (
	"sort"
)

// boardCardCap is the most cards a column carries (plan screen 13); `more` says how many are cut.
const boardCardCap = 50

// boardDoneDays is how far back a done column looks.
const boardDoneDays = 14

type BoardCard struct {
	IssueRow
	Blocked bool `json:"blocked"`
	Rank    int  `json:"rank"`
}

type BoardColumn struct {
	StatusInfo
	Limit  *int        `json:"limit"`
	Count  int         `json:"count"`
	Total  int         `json:"total"`
	More   int         `json:"more"`
	Points int         `json:"points"`
	Items  []BoardCard `json:"items"`
}

type BoardPerson struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
}

// board returns the cards of one project grouped by status, by rank, at most boardCardCap a column.
// scope=sprint is the active sprint, scope=all is the work in play (doing issues, planned work in an
// active or planned sprint, done issues of the last 14 days); without a scope it is the active
// sprint when the project has one. `count` is what the server counts in the column with the given
// filters; in the default scope without a filter it is the number a WIP limit is compared with.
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
	active, hasActive := activeSprintOf(c.DB, project)
	scope := c.Param("scope")
	if scope != "all" && scope != "sprint" {
		scope = "all"
		if hasActive {
			scope = "sprint"
		}
	}
	if scope == "sprint" && !hasActive {
		scope = "all"
	}
	w := &where{}
	w.add("i.project=?", project)
	w.scopeIssues(c, "i")
	w.add("i.triaged_at <> ''")
	legacy := c.Param("sprint")
	switch legacy {
	case "":
	case "none":
		w.add("i.sprint IS NULL")
	case "active":
		w.add("i.sprint IN (SELECT id FROM sprints WHERE project=? AND state='active')", project)
	default:
		w.add("i.sprint=?", legacy)
	}
	filtered := false
	if a := c.Param("assignee"); a != "" {
		filtered = true
		if a == "me" {
			w.add("i.assignee=?", c.User.ID)
		} else {
			w.add("i.assignee=?", a)
		}
	}
	if t := csv(c, "type"); len(t) > 0 {
		filtered = true
		w.in("i.type", t)
	}
	if q := c.Param("q"); q != "" {
		filtered = true
		w.add(`i.title LIKE ? ESCAPE '\'`, likePattern(q))
	}
	cutoff := stamp(c.Now().AddDate(0, 0, -boardDoneDays))
	blocked, err := blockedIssues(c.DB, project)
	if err != nil {
		return nil, err
	}
	lanes := c.Param("lanes")
	if lanes != "" && lanes != "assignee" {
		return nil, c.Invalid("lanes", "The board divides by assignee only.", "Tavlen deles bare etter ansvarlig.")
	}
	cols := []BoardColumn{}
	var wheres []*where
	people := map[int64]string{}
	for _, st := range flow {
		col := BoardColumn{StatusInfo: st, Items: []BoardCard{}}
		if lim := wipLimitOf(c.DB, project, st.Key); lim > 0 {
			col.Limit = &lim
		}
		cw := &where{parts: append([]string{"i.status=?"}, w.parts...), args: append([]any{st.Key}, w.args...)}
		if legacy == "" {
			switch {
			case st.Category == "done":
				cw.add("i.closed_at >= ?", cutoff)
				if scope == "sprint" {
					cw.add("i.sprint=?", active)
				}
			case scope == "sprint":
				cw.add("i.sprint=?", active)
			case st.Category == "todo":
				cw.add("i.sprint IN (SELECT id FROM sprints WHERE project=? AND state IN ('active','planned'))", project)
			}
		}
		if err = c.DB.QueryRow(`SELECT count(*),COALESCE(sum(i.estimate),0) FROM issues i`+cw.sql(), cw.args...).Scan(&col.Count, &col.Points); err != nil {
			return nil, err
		}
		rows, err := c.DB.Query(`SELECT `+issueColumns+`,i.rank `+issueFrom+cw.sql()+` ORDER BY i.rank, i.id LIMIT ?`, append(append([]any{}, cw.args...), boardCardCap)...)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var card BoardCard
			row, err := scanIssueWith(rows, &card.Rank)
			card.IssueRow = row
			if err != nil {
				rows.Close()
				return nil, err
			}
			card.Blocked = blocked[card.ID]
			if card.AssigneeID != nil {
				people[*card.AssigneeID] = card.AssigneeName
			}
			col.Items = append(col.Items, card)
		}
		rows.Close()
		col.Total = col.Count
		col.More = col.Count - len(col.Items)
		cols, wheres = append(cols, col), append(wheres, cw)
	}
	out := []BoardPerson{}
	for id, name := range people {
		out = append(out, BoardPerson{id, name})
	}
	sort.Slice(out, func(a, b int) bool { return out[a].Name < out[b].Name })
	answer := map[string]any{"projectId": project, "scope": scope, "hasActiveSprint": hasActive, "filtered": filtered, "columns": cols, "people": out}
	if lanes != "" {
		if answer["lanes"], err = boardLanes(c, cols, wheres, blocked); err != nil {
			return nil, err
		}
	}
	return answer, nil
}

// blockedIssues is the set of issues of a project that an open issue blocks.
func blockedIssues(db DB, project int64) (map[int64]bool, error) {
	rows, err := db.Query(`SELECT DISTINCT l.target FROM issue_links l JOIN issues t ON t.id=l.target JOIN issues s ON s.id=l.source
		LEFT JOIN workflow_statuses ws ON ws.project=s.project AND ws.key=s.status
		WHERE l.kind='blocks' AND t.project=? AND s.deleted_at='' AND COALESCE(ws.category,'todo')<>'done'`, project)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]bool{}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		out[id] = true
	}
	return out, rows.Err()
}
