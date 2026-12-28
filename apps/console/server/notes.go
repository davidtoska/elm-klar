package main

import (
	"database/sql"
	"strings"
	"unicode/utf8"
)

// Internal notes on a tenant (E3): a thread per topic, written and read by staff only. The
// routes are platform routes: a member (or staff viewing as a member) gets 403 before the
// handler runs, so notes are never answered to them.

type noteItem struct {
	ID         int64  `json:"id"`
	ParentID   int64  `json:"parentId"`
	AuthorID   int64  `json:"authorId"`
	AuthorName string `json:"authorName"`
	Body       string `json:"body"`
	At         *int64 `json:"at"`
	EditedAt   *int64 `json:"editedAt"`
	Resolved   bool   `json:"resolved"`
}

func (c *Ctx) noteTenant() (int64, error) {
	id, err := c.PathID("id")
	if err != nil {
		return 0, err
	}
	var n int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM tenants WHERE id=?`, id).Scan(&n); err != nil {
		return 0, err
	}
	if n == 0 {
		return 0, c.NotFound()
	}
	return id, nil
}

func listNoteItems(db DB, tenant int64) ([]noteItem, error) {
	rows, err := db.Query(`SELECT n.id,COALESCE(n.parent_id,0),n.author_id,u.name,n.body_md,n.at,n.edited_at,n.resolved
FROM tenant_notes n JOIN users u ON u.id=n.author_id WHERE n.tenant_id=? ORDER BY n.at,n.id`, tenant)
	if err != nil {
		return nil, err
	}
	defer func() { _ = rows.Close() }()
	items := []noteItem{}
	for rows.Next() {
		var it noteItem
		var at string
		var edited sql.NullString
		var resolved int
		if err := rows.Scan(&it.ID, &it.ParentID, &it.AuthorID, &it.AuthorName, &it.Body, &at, &edited, &resolved); err != nil {
			return nil, err
		}
		it.At, it.EditedAt, it.Resolved = moment(at), nullMoment(edited), resolved == 1
		items = append(items, it)
	}
	return items, rows.Err()
}

// listNotes: GET /api/tenants/{id}/notes (tenant.read).
func listNotes(c *Ctx) (any, error) {
	id, err := c.noteTenant()
	if err != nil {
		return nil, err
	}
	items, err := listNoteItems(c.DB, id)
	return map[string]any{"items": items}, err
}

// createNote: POST /api/tenants/{id}/notes (tenant.update): a new topic, or a reply when
// parentId names a topic of the same tenant.
func createNote(c *Ctx) (any, error) {
	id, err := c.noteTenant()
	if err != nil {
		return nil, err
	}
	var in struct {
		Body     string `json:"body"`
		ParentID int64  `json:"parentId"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.Body = strings.TrimSpace(in.Body)
	if n := utf8.RuneCountInString(in.Body); n < 1 || n > 4000 {
		return nil, c.Invalid("body", "Write a note of 1 to 4000 characters.", "Skriv et notat på 1 til 4000 tegn.")
	}
	var parent any
	if in.ParentID != 0 {
		var top sql.NullInt64
		err := c.DB.QueryRow(`SELECT parent_id FROM tenant_notes WHERE id=? AND tenant_id=?`, in.ParentID, id).Scan(&top)
		if err == sql.ErrNoRows {
			return nil, c.Invalid("parentId", "That topic does not exist on this organisation.", "Den samtalen finnes ikke på denne organisasjonen.")
		}
		if err != nil {
			return nil, err
		}
		if top.Valid {
			return nil, c.Invalid("parentId", "Reply to the topic, not to a reply.", "Svar på samtalen, ikke på et svar.")
		}
		parent = in.ParentID
	}
	res, err := c.DB.Exec(`INSERT INTO tenant_notes(tenant_id,parent_id,author_id,body_md,at) VALUES(?,?,?,?,?)`, id, parent, c.User.ID, in.Body, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	nid, _ := res.LastInsertId()
	if err := c.auditIn(id, "note.create", "note", nid, c.User.Name+" wrote an internal note on "+tenantNameOf(c.DB, id), nil); err != nil {
		return nil, err
	}
	c.Status = 201
	items, err := listNoteItems(c.DB, id)
	return map[string]any{"items": items, "id": nid}, err
}

// resolveNote: POST /api/tenants/{id}/notes/resolve (tenant.update): marks a topic resolved, or
// open again.
func resolveNote(c *Ctx) (any, error) {
	id, err := c.noteTenant()
	if err != nil {
		return nil, err
	}
	var in struct {
		NoteID   int64 `json:"noteId"`
		Resolved bool  `json:"resolved"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	flag := 0
	if in.Resolved {
		flag = 1
	}
	var before int
	err = c.DB.QueryRow(`SELECT resolved FROM tenant_notes WHERE id=? AND tenant_id=? AND parent_id IS NULL`, in.NoteID, id).Scan(&before)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if before == flag {
		items, err := listNoteItems(c.DB, id)
		return c.asItIs(map[string]any{"items": items}, err)
	}
	if _, err := c.DB.Exec(`UPDATE tenant_notes SET resolved=?,edited_at=? WHERE id=?`, flag, stamp(c.Now()), in.NoteID); err != nil {
		return nil, err
	}
	word := " reopened "
	if in.Resolved {
		word = " resolved "
	}
	if err := c.auditIn(id, "note.resolve", "note", in.NoteID, c.User.Name+word+"an internal note", nil); err != nil {
		return nil, err
	}
	items, err := listNoteItems(c.DB, id)
	return map[string]any{"items": items}, err
}
