package main

import (
	"database/sql"
	"strconv"
	"strings"
	"unicode/utf8"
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
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	if err = c.requireIssueVisible(id); err != nil {
		return nil, err
	}
	pg := c.paging(50)
	var total int
	if err = c.db.QueryRow(`SELECT count(*) FROM comments WHERE issue=?`, id).Scan(&total); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT c.id,c.issue,c.author,u.name,c.body,c.created_at FROM comments c JOIN users u ON u.id=c.author WHERE c.issue=? ORDER BY c.id LIMIT ? OFFSET ?`, id, pg.Size, pg.Offset)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []CommentRow{}
	for rows.Next() {
		var r CommentRow
		if err = rows.Scan(&r.ID, &r.IssueID, &r.AuthorID, &r.AuthorName, &r.Body, &r.CreatedAt); err != nil {
			return nil, err
		}
		items = append(items, r)
	}
	return Page{Items: items, Total: total, Page: pg.Page, PageSize: pg.Size}, rows.Err()
}

func (s *Server) addComment(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in struct {
		Body string `json:"body"`
	}
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	rec, err := loadIssue(c.db, id)
	if err != nil {
		return 0, nil, err
	}
	body := strings.TrimSpace(in.Body)
	switch {
	case body == "":
		return 0, nil, c.fieldError("body", c.say("Write a comment.", "Skriv en kommentar."))
	case utf8.RuneCountInString(body) > 5000:
		return 0, nil, c.fieldError("body", c.say("Use at most 5 000 characters.", "Bruk høyst 5 000 tegn."))
	}
	stamp := c.nowText()
	res, err := c.db.Exec(`INSERT INTO comments(issue,author,body,created_at) VALUES(?,?,?,?)`, id, c.actor.ID, body, stamp)
	if err != nil {
		return 0, nil, err
	}
	cid, _ := res.LastInsertId()
	if _, err = c.db.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,'commented','','','',?)`, id, c.actor.ID, stamp); err != nil {
		return 0, nil, err
	}
	c.note("create", "comment", cid, "Commented on "+rec.key())
	return 201, CommentRow{ID: cid, IssueID: id, AuthorID: c.actor.ID, AuthorName: c.actor.Name, Body: body, CreatedAt: Moment(stamp)}, nil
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

const activitySelect = `SELECT a.id,a.issue,p.key||'-'||i.number,i.title,a.actor,u.name,a.kind,a.field,a.old_value,a.new_value,a.at FROM activity a JOIN issues i ON i.id=a.issue JOIN projects p ON p.id=i.project JOIN users u ON u.id=a.actor `

func scanActivity(rows *sql.Rows) ([]ActivityRow, error) {
	defer rows.Close()
	out := []ActivityRow{}
	for rows.Next() {
		var r ActivityRow
		if err := rows.Scan(&r.ID, &r.IssueID, &r.IssueKey, &r.IssueTitle, &r.ActorID, &r.ActorName, &r.Kind, &r.Field, &r.OldValue, &r.NewValue, &r.At); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *Server) issueActivity(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	if err = c.requireIssueVisible(id); err != nil {
		return nil, err
	}
	pg := c.paging(50)
	var total int
	if err = c.db.QueryRow(`SELECT count(*) FROM activity WHERE issue=?`, id).Scan(&total); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(activitySelect+`WHERE a.issue=? ORDER BY a.id DESC LIMIT ? OFFSET ?`, id, pg.Size, pg.Offset)
	if err != nil {
		return nil, err
	}
	items, err := scanActivity(rows)
	return Page{Items: items, Total: total, Page: pg.Page, PageSize: pg.Size}, err
}

// workspaceActivity is the feed of the whole workspace, newest first.
func (s *Server) workspaceActivity(c *Ctx) (any, error) {
	w := &where{}
	w.scopeIssues(c, "i")
	if v, ok := projectID(c.db, c.q("project")); ok {
		w.add("i.project=?", v)
	}
	if v := c.q("actor"); v != "" {
		if v == "me" {
			v = strconv.FormatInt(c.actor.ID, 10)
		}
		w.add("a.actor=?", v)
	}
	w.in("a.kind", c.csv("kind"))
	pg := c.paging(50)
	var total int
	if err := c.db.QueryRow(`SELECT count(*) FROM activity a JOIN issues i ON i.id=a.issue`+w.sql(), w.args...).Scan(&total); err != nil {
		return nil, err
	}
	args := append(append([]any{}, w.args...), pg.Size, pg.Offset)
	rows, err := c.db.Query(activitySelect+w.sql()+` ORDER BY a.id DESC LIMIT ? OFFSET ?`, args...)
	if err != nil {
		return nil, err
	}
	items, err := scanActivity(rows)
	return Page{Items: items, Total: total, Page: pg.Page, PageSize: pg.Size}, err
}
