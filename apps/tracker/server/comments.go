package main

import (
	"database/sql"
	"net/http"
	"strconv"
	"strings"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// ---- comments and history ---------------------------------------------------------------------

type CommentRow struct {
	ID         int64  `json:"id"`
	IssueID    int64  `json:"issueId"`
	AuthorID   int64  `json:"authorId"`
	AuthorName string `json:"authorName"`
	Body       string `json:"body"`
	CreatedAt  Moment `json:"createdAt"`
}

func (s *Server) listComments(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	l := klar.List{Columns: `c.id,c.issue,c.author,u.name,c.body,c.created_at`, From: `comments c JOIN users u ON u.id=c.author`,
		Sorts: map[string]string{"created": "c.id"}, Sort: "created", Key: "c.id"}
	l.Where("c.issue=?", id)
	return paged(c, &l, func(rows *sql.Rows) (any, error) {
		var r CommentRow
		err := rows.Scan(&r.ID, &r.IssueID, &r.AuthorID, &r.AuthorName, &r.Body, &r.CreatedAt)
		return r, err
	})
}

func (s *Server) addComment(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Body string `json:"body"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	rec, err := loadIssue(c.DB, id)
	if err != nil {
		return nil, err
	}
	body := strings.TrimSpace(in.Body)
	switch {
	case body == "":
		return nil, c.Invalid("body", "Write a comment.", "Skriv en kommentar.")
	case utf8.RuneCountInString(body) > 5000:
		return nil, c.Invalid("body", "Use at most 5 000 characters.", "Bruk høyst 5 000 tegn.")
	}
	stamp := stamp(c.Now())
	res, err := c.DB.Exec(`INSERT INTO comments(issue,author,body,created_at) VALUES(?,?,?,?)`, id, c.User.ID, body, stamp)
	if err != nil {
		return nil, err
	}
	cid, _ := res.LastInsertId()
	if _, err = c.DB.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,'commented','','','',?)`, id, c.User.ID, stamp); err != nil {
		return nil, err
	}
	if err := c.Audit("create", "comment", cid, "Commented on "+rec.key(), request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return CommentRow{ID: cid, IssueID: id, AuthorID: c.User.ID, AuthorName: c.User.Name, Body: body, CreatedAt: Moment(stamp)}, nil
}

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
