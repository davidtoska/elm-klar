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
	OldName    string `json:"oldName"` // the project's name for a status; "" for any other value
	NewName    string `json:"newName"`
	At         Moment `json:"at"`
}

const activityColumns = `a.id,a.issue,p.key||'-'||i.number,i.title,a.actor,u.name,a.kind,a.field,a.old_value,a.new_value,
 CASE WHEN a.field='status' OR a.kind='reopened' THEN COALESCE((SELECT w.name FROM workflow_statuses w WHERE w.project=i.project AND w.key=a.old_value),'') ELSE '' END,
 CASE WHEN a.field='status' OR a.kind='reopened' THEN COALESCE((SELECT w.name FROM workflow_statuses w WHERE w.project=i.project AND w.key=a.new_value),'') ELSE '' END,a.at`
const activityJoins = `JOIN issues i ON i.id=a.issue JOIN projects p ON p.id=i.project JOIN users u ON u.id=a.actor`

func scanActivity(rows *sql.Rows) (any, error) {
	var r ActivityRow
	err := rows.Scan(&r.ID, &r.IssueID, &r.IssueKey, &r.IssueTitle, &r.ActorID, &r.ActorName, &r.Kind, &r.Field, &r.OldValue, &r.NewValue, &r.OldName, &r.NewName, &r.At)
	return r, err
}

// activityList is the activity of the issues a where lets through, newest first.
func activityList() klar.List {
	return klar.List{Columns: activityColumns, From: "activity a", Joins: activityJoins, Sorts: map[string]string{"at": "a.at"}, Sort: "at", Desc: true, Key: "a.id", PageSize: listPageSize}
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
	return c.Page(&l, scanActivity)
}

// workspaceActivity is the feed of the whole workspace, newest first. It needs report.read, which
// no customer has: a customer's narrower view of a project is not written here.
func (s *Server) workspaceActivity(c *Ctx) (any, error) {
	w := &where{}
	if v, ok := projectID(c.DB, c.Param("project")); ok {
		scope := &where{}
		scope.scopeIssues(c, "i")
		scope.add("i.project=?", v)
		w.add("a.issue IN (SELECT i.id FROM issues i"+scope.sql()+")", scope.args...)
	} else {
		// Almost every issue is visible, so the few that are not make the smaller set to look in.
		vis, args := visibleProjects(c, "v")
		w.add("a.issue NOT IN (SELECT i.id FROM issues i WHERE i.deleted_at<>'' UNION ALL SELECT i.id FROM issues i WHERE i.project NOT IN (SELECT v.id FROM projects v WHERE "+vis+"))", args...)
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
	return c.Page(&l, scanActivity)
}
