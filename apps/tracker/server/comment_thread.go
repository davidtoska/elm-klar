package main

import (
	"database/sql"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type CommentRow struct {
	ID         int64  `json:"id"`
	IssueID    int64  `json:"issueId"`
	AuthorID   int64  `json:"authorId"`
	AuthorName string `json:"authorName"`
	Body       string `json:"body"`
	BodyLinked string `json:"bodyLinked"`
	ParentID   *int64 `json:"parentId"`
	CreatedAt  Moment `json:"createdAt"`
	EditedAt   Moment `json:"editedAt"`
	Removed    bool   `json:"removed"`
	Version    int    `json:"version"`
}

const commentColumns = `c.id,c.issue,c.author,u.name,c.body,c.parent,c.created_at,c.edited_at,c.deleted_at<>'',c.version`

func scanComment(c *Ctx, rows interface{ Scan(...any) error }) (CommentRow, error) {
	var r CommentRow
	var parent sql.NullInt64
	err := rows.Scan(&r.ID, &r.IssueID, &r.AuthorID, &r.AuthorName, &r.Body, &parent, &r.CreatedAt, &r.EditedAt, &r.Removed, &r.Version)
	if parent.Valid {
		r.ParentID = &parent.Int64
	}
	if r.Removed {
		r.Body = ""
	}
	r.BodyLinked = linkKeys(c, r.Body)
	return r, err
}

func (s *Server) listComments(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	l := klar.List{Columns: commentColumns, From: `comments c JOIN users u ON u.id=c.author`,
		Sorts: map[string]string{"created": "c.id"}, Sort: "created", Key: "c.id", PageSize: listPageSize}
	l.Where("c.issue=?", id)
	return c.Page(&l, func(rows *sql.Rows) (any, error) { return scanComment(c, rows) })
}

func checkBody(c *Ctx, in string) (string, error) {
	body := strings.TrimSpace(in)
	switch {
	case body == "":
		return "", c.Invalid("body", "Write a comment.", "Skriv en kommentar.")
	case utf8.RuneCountInString(body) > 10000:
		return "", c.Invalid("body", "Use at most 10 000 characters.", "Bruk høyst 10 000 tegn.")
	}
	return body, nil
}

var mentionRe = regexp.MustCompile(`(?:^|[^\w@])@([a-z]+\.[a-z]+)\b`)

// mentionedUsers resolves @first.last to the active users with that name.
func mentionedUsers(db DB, body string) ([]int64, error) {
	var out []int64
	seen := map[string]bool{}
	for _, m := range mentionRe.FindAllStringSubmatch(body, -1) {
		if seen[m[1]] {
			continue
		}
		seen[m[1]] = true
		var u int64
		err := db.QueryRow(`SELECT id FROM users WHERE active=1 AND lower(replace(name,' ','.'))=?`, m[1]).Scan(&u)
		if err == nil {
			out = append(out, u)
		}
	}
	return out, nil
}

func (s *Server) addComment(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Body   string `json:"body"`
		Parent *int64 `json:"parent"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	rec, err := loadIssue(c.DB, id)
	if err != nil {
		return nil, err
	}
	if err = requireWritable(c, rec.Project); err != nil {
		return nil, err
	}
	body, err := checkBody(c, in.Body)
	if err != nil {
		return nil, err
	}
	var parent any
	if in.Parent != nil {
		var pp sql.NullInt64
		var pi int64
		if err = c.DB.QueryRow(`SELECT issue,parent FROM comments WHERE id=?`, *in.Parent).Scan(&pi, &pp); err != nil || pi != id {
			return nil, c.Invalid("parent", "That comment is not on this issue.", "Den kommentaren er ikke på denne saken.")
		}
		if pp.Valid {
			return nil, c.Invalid("parent", "Replies go one level deep.", "Svar går bare ett nivå.")
		}
		parent = *in.Parent
	}
	now := stamp(c.Now())
	res, err := c.DB.Exec(`INSERT INTO comments(issue,author,body,created_at,parent) VALUES(?,?,?,?,?)`, id, c.User.ID, body, now, parent)
	if err != nil {
		return nil, err
	}
	cid, _ := res.LastInsertId()
	if _, err = c.DB.Exec(`UPDATE issues SET comment_count=comment_count+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,'commented','','','',?)`, id, c.User.ID, now); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`INSERT OR IGNORE INTO watchers(issue,user) VALUES(?,?)`, id, c.User.ID); err != nil {
		return nil, err
	}
	mentioned, _ := mentionedUsers(c.DB, body)
	if err = notify(c.DB, c, "mention", id, rec.key(), c.User.Name+" mentioned you on "+rec.key(), mentioned); err != nil {
		return nil, err
	}
	ws, err := watchersAndOwners(c.DB, id)
	if err != nil {
		return nil, err
	}
	var rest []int64
	for _, w := range ws {
		isMentioned := false
		for _, m := range mentioned {
			isMentioned = isMentioned || m == w
		}
		if !isMentioned {
			rest = append(rest, w)
		}
	}
	if err = notify(c.DB, c, "comment", id, rec.key(), c.User.Name+" commented on "+rec.key(), rest); err != nil {
		return nil, err
	}
	if err := c.Audit("create", "comment", cid, "Commented on "+rec.key(), request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return oneComment(c, cid)
}

func oneComment(c *Ctx, id int64) (any, error) {
	return scanComment(c, c.DB.QueryRow(`SELECT `+commentColumns+` FROM comments c JOIN users u ON u.id=c.author WHERE c.id=?`, id))
}

// ownComment loads a comment and checks that the caller sees its issue.
func ownComment(c *Ctx) (id, issue, author int64, version int, removed bool, err error) {
	if id, err = c.PathID("id"); err != nil {
		return
	}
	var del string
	if err = c.DB.QueryRow(`SELECT issue,author,version,deleted_at FROM comments WHERE id=?`, id).Scan(&issue, &author, &version, &del); err != nil {
		err = errMissing
		return
	}
	removed = del != ""
	if err = requireIssueVisible(c, issue); err != nil {
		return
	}
	return
}

func (s *Server) editComment(c *Ctx) (any, error) {
	id, issue, author, version, removed, err := ownComment(c)
	if err != nil {
		return nil, err
	}
	var in struct {
		Body    string `json:"body"`
		Version int    `json:"version"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if author != c.User.ID || removed {
		return nil, c.Fail(403, "forbidden", "Only the author may edit a comment.", "Bare forfatteren kan redigere en kommentar.")
	}
	if err = requireIssueWritable(c, issue); err != nil {
		return nil, err
	}
	body, err := checkBody(c, in.Body)
	if err != nil {
		return nil, err
	}
	if in.Version != version {
		return nil, c.Fail(409, "conflict", "The comment changed after you opened it.", "Kommentaren ble endret etter at du åpnet den.")
	}
	if _, err = c.DB.Exec(`UPDATE comments SET body=?,edited_at=?,version=version+1 WHERE id=?`, body, stamp(c.Now()), id); err != nil {
		return nil, err
	}
	if err = c.Audit("update", "comment", id, "Edited a comment on "+keyOf(c.DB, issue), request(c)); err != nil {
		return nil, err
	}
	return oneComment(c, id)
}

func (s *Server) deleteComment(c *Ctx) (any, error) {
	id, issue, author, version, removed, err := ownComment(c)
	if err != nil {
		return nil, err
	}
	if author != c.User.ID && c.User.Role != roleAdmin {
		return nil, c.Fail(403, "forbidden", "Only the author or an admin may delete a comment.", "Bare forfatteren eller en admin kan slette en kommentar.")
	}
	if err = requireIssueWritable(c, issue); err != nil {
		return nil, err
	}
	if v := c.Param("version"); v != "" {
		if n, _ := strconv.Atoi(v); n != version {
			return nil, c.Fail(409, "conflict", "The comment changed after you opened it.", "Kommentaren ble endret etter at du åpnet den.")
		}
	}
	if !removed {
		if _, err = c.DB.Exec(`UPDATE comments SET deleted_at=?,version=version+1 WHERE id=?`, stamp(c.Now()), id); err != nil {
			return nil, err
		}
		if _, err = c.DB.Exec(`UPDATE issues SET comment_count=MAX(comment_count-1,0) WHERE id=?`, issue); err != nil {
			return nil, err
		}
		if err = c.Audit("delete", "comment", id, "Deleted a comment on "+keyOf(c.DB, issue), request(c)); err != nil {
			return nil, err
		}
	}
	return oneComment(c, id)
}
