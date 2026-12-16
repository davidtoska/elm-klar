package main

import (
	"database/sql"
)

// backlogCap is the most rows the backlog answer carries (plan 4, endpoint table); `truncated` says
// when the project has more.
const backlogCap = 2000

type BacklogRow struct {
	IssueRow
	Rank int `json:"rank"`
}

type BacklogAnswer struct {
	Items     []BacklogRow `json:"items"`
	Total     int          `json:"total"`
	Points    int          `json:"points"`
	Truncated bool         `json:"truncated"`
	Velocity  int          `json:"velocity"`
}

// backlog returns the triaged, open issues of one project in rank order (ties by id), at most
// backlogCap of them. An issue in a closed sprint that is not done is open and is listed too.
func (s *Server) backlog(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = requireProjectVisible(c, id); err != nil {
		return nil, err
	}
	w := &where{}
	w.add("i.project=?", id)
	w.scopeIssues(c, "i")
	w.add("i.triaged_at <> ''")
	w.add("COALESCE(ws.category,'todo') <> 'done'")
	out := BacklogAnswer{Items: []BacklogRow{}}
	var points sql.NullInt64
	if err = c.DB.QueryRow(`SELECT count(*), sum(i.estimate) `+issueFrom+w.sql(), w.args...).Scan(&out.Total, &points); err != nil {
		return nil, err
	}
	out.Points = int(points.Int64)
	rows, err := c.DB.Query(issueSelect[:len(issueSelect)-1]+`, i.rank `+issueFrom+w.sql()+` ORDER BY i.rank, i.id LIMIT ?`, append(w.args, backlogCap)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var r BacklogRow
		if r.IssueRow, err = scanIssueWith(rows, &r.Rank); err != nil {
			return nil, err
		}
		out.Items = append(out.Items, r)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	out.Truncated = out.Total > len(out.Items)
	out.Velocity = velocityOf(c.DB, id, 0)
	return out, nil
}
