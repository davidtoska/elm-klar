package main

import (
	"database/sql"
	"strconv"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// ---- comments and history ---------------------------------------------------------------------

type ActivityRow struct {
	ID         int64  `json:"id"`
	IssueID    int64  `json:"issueId"`
	IssueKey   string `json:"issueKey"`
	IssueTitle string `json:"issueTitle"`
	ActorID    int64  `json:"actorId"`
	ActorName  string `json:"actorName"`
	Kind       string `json:"kind"`
	Field      string `json:"field"`
	OldValue   string `json:"oldValue"`
	NewValue   string `json:"newValue"`
	At         Moment `json:"at"`
}

const activityColumns = `a.id,a.issue,p.key||'-'||i.number,i.title,a.actor,u.name,a.kind,a.field,a.old_value,a.new_value,a.at`
const activityTables = `activity a JOIN issues i ON i.id=a.issue JOIN projects p ON p.id=i.project JOIN users u ON u.id=a.actor`

func scanActivity(rows *sql.Rows) (any, error) {
	var r ActivityRow
	err := rows.Scan(&r.ID, &r.IssueID, &r.IssueKey, &r.IssueTitle, &r.ActorID, &r.ActorName, &r.Kind, &r.Field, &r.OldValue, &r.NewValue, &r.At)
	return r, err
}

// activityList is the activity of the issues a where lets through, newest first.
func activityList() klar.List {
	return klar.List{Columns: activityColumns, From: activityTables, Sorts: map[string]string{"at": "a.at"}, Sort: "at", Desc: true, Key: "a.id"}
}

func (s *Server) issueActivity(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	l := activityList()
	l.Where("a.issue=?", id)
	return paged(c, &l, scanActivity)
}

// workspaceActivity is the feed of the whole workspace, newest first.
func (s *Server) workspaceActivity(c *Ctx) (any, error) {
	w := &where{}
	w.scopeIssues(c, "i")
	if v, ok := projectID(c.DB, c.Param("project")); ok {
		w.add("i.project=?", v)
	}
	if v := c.Param("actor"); v != "" {
		if v == "me" {
			v = strconv.FormatInt(c.User.ID, 10)
		}
		w.add("a.actor=?", v)
	}
	w.in("a.kind", csv(c, "kind"))
	l := activityList()
	w.into(&l)
	return paged(c, &l, scanActivity)
}
