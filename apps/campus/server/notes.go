package main

import (
	"strings"
)

// Student notes (S26): the Notes tab of the student page. A restricted note is for the office only.

var noteCategories = []string{"academic", "pastoral", "behaviour", "contact"}

func (c *Ctx) office() bool { return c.User.Role == roleAdministrator || c.User.Role == roleRegistrar }

// addNote writes one note of the signed-in user.
func (c *Ctx) addNote(student int64, category, body string, restricted bool) error {
	r := 0
	if restricted {
		r = 1
	}
	_, err := c.DB.Exec(`INSERT INTO student_notes(student_id,at,author_id,category,body,restricted) VALUES(?,?,?,?,?,?)`,
		student, formatMoment(c.Now()), c.User.ID, category, body, r)
	return err
}

// notesAccess: the office, or the homeroom teacher of the student. Other teachers get a 404, as
// the student's limited view has no Notes tab.
func (c *Ctx) notesAccess(student int64) error {
	var n int
	_ = c.DB.QueryRow(`SELECT count(*) FROM students WHERE id=?`, student).Scan(&n)
	if n == 0 || !(c.office() || c.homeroomOf(student)) {
		return c.NotFound()
	}
	return nil
}

func (s *Server) notesList(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = c.notesAccess(id); err != nil {
		return nil, err
	}
	query := `SELECT n.id,n.at,COALESCE(u.name,''),n.category,n.body,n.restricted FROM student_notes n LEFT JOIN users u ON u.id=n.author_id WHERE n.student_id=?`
	if !c.office() {
		query += ` AND n.restricted=0`
	}
	items, err := rowsToList(c.DB, query+` ORDER BY n.at DESC,n.id DESC LIMIT 200`, []string{"id", "at", "author", "category", "body", "restricted"}, id)
	if err != nil {
		return nil, err
	}
	for _, it := range items {
		at, _ := it["at"].(string)
		it["at"] = millis(at)
		it["restricted"] = it["restricted"] == int64(1)
		if body, _ := it["body"].(string); it["category"] == "contact" {
			it["body"] = c.stored("note", body)
		}
	}
	return map[string]any{"items": items}, nil
}

func (s *Server) notesAdd(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Category   string `json:"category"`
		Body       string `json:"body"`
		Restricted bool   `json:"restricted"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if err = c.notesAccess(id); err != nil {
		return nil, err
	}
	in.Body = strings.TrimSpace(in.Body)
	f := c.Fields()
	if !oneOfStrings(in.Category, noteCategories) {
		f.Add("category", "Choose a category.", "Velg en kategori.")
	}
	if n := len([]rune(in.Body)); n < 1 || n > 2000 {
		f.Add("body", "Write a note of 1 to 2,000 characters.", "Skriv et notat på 1 til 2 000 tegn.")
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	if in.Restricted && !c.office() {
		return nil, forbidden(c, "student.write")
	}
	if err = c.addNote(id, in.Category, in.Body, in.Restricted); err != nil {
		return nil, err
	}
	var noteID int64
	_ = c.DB.QueryRow(`SELECT last_insert_rowid()`).Scan(&noteID)
	if err = c.Audit("note.create", "student", id, "Note added ("+in.Category+")", nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return map[string]any{"id": noteID}, nil
}
