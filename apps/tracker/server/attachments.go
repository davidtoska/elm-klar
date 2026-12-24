package main

import (
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"path"
	"strings"
	"unicode"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Attachments of an issue (E5). The bytes lie in the database: they follow the issue's transaction,
// its visibility and its deletion. A file is only ever answered as a download, never shown in the page.

const (
	attachmentMaxBytes = 2_000_000 // 2 MB, as Format.bytes writes it
	attachmentMaxCount = 10
	// attachmentBody is the cap of the whole request: a file a little over the limit is refused with a
	// sentence on the file, not by the body cap.
	attachmentBody = 3 << 20
)

type AttachmentRow struct {
	ID            int64  `json:"id"`
	Name          string `json:"name"`
	Mime          string `json:"mime"`
	Size          int64  `json:"size"`
	CreatedByName string `json:"createdByName"`
	CreatedAt     Moment `json:"createdAt"`
	CanDelete     bool   `json:"canDelete"`
	author        int64
}

const attachmentSelect = `SELECT a.id,a.name,a.mime,a.size,u.name,a.created_at,a.created_by FROM attachments a JOIN users u ON u.id=a.created_by`

func scanAttachment(c *Ctx, row interface{ Scan(...any) error }) (AttachmentRow, error) {
	var r AttachmentRow
	err := row.Scan(&r.ID, &r.Name, &r.Mime, &r.Size, &r.CreatedByName, &r.CreatedAt, &r.author)
	r.CanDelete = mayDeleteAttachment(c, r.author)
	return r, err
}

// mayDeleteAttachment is the rule of the plan: the author, or a lead (who holds issue.delete).
func mayDeleteAttachment(c *Ctx, author int64) bool {
	return c.User.ID == author && c.User.Can("issue.comment") || c.User.Can("issue.delete")
}

func attachmentsOf(c *Ctx, issue int64) ([]AttachmentRow, error) {
	rows, err := c.DB.Query(attachmentSelect+` WHERE a.issue=? AND a.deleted_at='' ORDER BY a.id`, issue)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []AttachmentRow{}
	for rows.Next() {
		r, err := scanAttachment(c, rows)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *Server) listAttachments(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	items, err := attachmentsOf(c, id)
	return map[string]any{"items": items, "maxCount": attachmentMaxCount, "maxBytes": attachmentMaxBytes}, err
}

// attachmentName keeps the base name, without control characters and at most 120 characters.
func attachmentName(in string) string {
	name := path.Base(strings.ReplaceAll(in, `\`, "/"))
	name = strings.TrimSpace(strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return -1
		}
		return r
	}, name))
	if name == "" || name == "." || name == "/" {
		return "file"
	}
	if utf8.RuneCountInString(name) > 120 {
		ext := path.Ext(name)
		if utf8.RuneCountInString(ext) > 10 {
			ext = ""
		}
		name = string([]rune(strings.TrimSuffix(name, ext))[:120-utf8.RuneCountInString(ext)]) + ext
	}
	return name
}

func requireOpenProject(c *Ctx, project int64) error {
	var archived int
	_ = c.DB.QueryRow(`SELECT archived FROM projects WHERE id=?`, project).Scan(&archived)
	if archived == 1 {
		return c.Fail(409, "projectArchived", "The project is archived. Nothing in it can change.", "Prosjektet er arkivert. Ingenting i det kan endres.")
	}
	return nil
}

func (s *Server) addAttachment(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = requireIssueVisible(c, id); err != nil {
		return nil, err
	}
	rec, err := loadIssue(c.DB, id)
	if err != nil {
		return nil, err
	}
	if err = requireOpenProject(c, rec.Project); err != nil {
		return nil, err
	}
	var file klar.Part
	for _, p := range c.Parts() {
		if p.Name == "file" && p.Filename != "" {
			file = p
		}
	}
	switch {
	case len(file.Body) == 0:
		return nil, c.Invalid("file", "The file is empty.", "Filen er tom.")
	case len(file.Body) > attachmentMaxBytes:
		return nil, c.Invalid("file", "The file is larger than 2 MB.", "Filen er større enn 2 MB.")
	}
	var n int
	if err = c.DB.QueryRow(`SELECT count(*) FROM attachments WHERE issue=? AND deleted_at=''`, id).Scan(&n); err != nil {
		return nil, err
	}
	if n >= attachmentMaxCount {
		return nil, c.Fail(409, "tooManyAttachments", fmt.Sprintf("An issue has at most %d attachments. Delete one first.", attachmentMaxCount), fmt.Sprintf("En sak har høyst %d vedlegg. Slett et først.", attachmentMaxCount))
	}
	name, now := attachmentName(file.Filename), stamp(c.Now())
	res, err := c.DB.Exec(`INSERT INTO attachments(issue,name,mime,size,bytes,created_by,created_at) VALUES(?,?,?,?,?,?,?)`,
		id, name, http.DetectContentType(file.Body), len(file.Body), file.Body, c.User.ID, now)
	if err != nil {
		return nil, err
	}
	aid, _ := res.LastInsertId()
	if err = attachmentEvent(c, id, "attached", "", name); err != nil {
		return nil, err
	}
	if err = c.Audit("create", "attachment", aid, "Attached "+name+" to "+rec.key(), request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return scanAttachment(c, c.DB.QueryRow(attachmentSelect+` WHERE a.id=?`, aid))
}

func attachmentEvent(c *Ctx, issue int64, kind, old, new string) error {
	_, err := c.DB.Exec(`INSERT INTO activity(issue,actor,kind,field,old_value,new_value,at) VALUES(?,?,?,'attachment',?,?,?)`, issue, c.User.ID, kind, old, new, stamp(c.Now()))
	return err
}

// loadAttachment finds a live attachment of an issue the caller sees.
func loadAttachment(c *Ctx) (AttachmentRow, int64, error) {
	id, err := c.PathID("id")
	if err != nil {
		return AttachmentRow{}, 0, err
	}
	var issue int64
	err = c.DB.QueryRow(`SELECT issue FROM attachments WHERE id=? AND deleted_at=''`, id).Scan(&issue)
	if errors.Is(err, sql.ErrNoRows) {
		return AttachmentRow{}, 0, errMissing
	}
	if err != nil {
		return AttachmentRow{}, 0, err
	}
	if err = requireIssueVisible(c, issue); err != nil {
		return AttachmentRow{}, 0, err
	}
	r, err := scanAttachment(c, c.DB.QueryRow(attachmentSelect+` WHERE a.id=?`, id))
	return r, issue, err
}

func (s *Server) downloadAttachment(c *Ctx) (any, error) {
	r, _, err := loadAttachment(c)
	if err != nil {
		return nil, err
	}
	var body []byte
	if err = c.DB.QueryRow(`SELECT bytes FROM attachments WHERE id=?`, r.ID).Scan(&body); err != nil {
		return nil, err
	}
	return klar.File{Name: r.Name, Type: r.Mime, Body: body}, nil
}

// deleteAttachment empties the bytes and keeps the row, so the history still names the file.
func (s *Server) deleteAttachment(c *Ctx) (any, error) {
	r, issue, err := loadAttachment(c)
	if err != nil {
		return nil, err
	}
	if !r.CanDelete {
		return nil, c.Fail(403, "forbidden", "Only the person who attached the file or a lead may delete it.", "Bare den som la ved filen eller en leder kan slette den.")
	}
	rec, err := loadIssue(c.DB, issue)
	if err != nil {
		return nil, err
	}
	if err = requireOpenProject(c, rec.Project); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE attachments SET deleted_at=?,bytes=x'' WHERE id=?`, stamp(c.Now()), r.ID); err != nil {
		return nil, err
	}
	if err = attachmentEvent(c, issue, "detached", r.Name, ""); err != nil {
		return nil, err
	}
	if err = c.Audit("delete", "attachment", r.ID, "Deleted "+r.Name+" from "+rec.key(), request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusNoContent
	return nil, nil
}
