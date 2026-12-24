package main

import (
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"
	"time"
	"unicode"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Attachments (S41). A file is uploaded on its own (one file, one Idempotency-Key) and
// waits as "unsent": message_id is NULL, only the person who uploaded it sees it, and
// ticket_id is the ticket it is meant for, or NULL for the new-ticket form. A reply, a note
// or a new ticket names the unsent files by id and takes them over. After that whoever may
// read the ticket may download them.

const (
	// maxAttachment is the largest file: 2 MiB. maxUploadBody leaves room for the
	// multipart lines around it.
	maxAttachment = 2 << 20
	maxUploadBody = maxAttachment + 64<<10
	// maxFilesPerMessage is how many files one message carries, and how many unsent ones a
	// person may keep on one ticket.
	maxFilesPerMessage = 10
	// maxLooseFiles is how many unsent files a person may have that belong to no ticket yet.
	maxLooseFiles = 50
	// How long an unsent file is kept: without a ticket one day, with a draft thirty.
	looseFileLife = 24 * time.Hour
	draftFileLife = 30 * 24 * time.Hour
)

// Attachment is a file as the answers show it; the bytes come from GET /attachments/{id}.
type Attachment struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
	Mime string `json:"mime"`
	Size int64  `json:"size"`
}

// attachmentKind decides what a file is from its first bytes (never from its name or the
// type the client claims) and answers "" for a kind the desk does not take. Only a text file
// uses its name, to tell a CSV from other text.
func attachmentKind(name string, body []byte) string {
	kind, _, _ := strings.Cut(http.DetectContentType(body), ";")
	switch kind {
	case "image/png", "image/jpeg", "image/gif", "image/webp", "application/pdf":
		return kind
	case "text/plain":
		if strings.EqualFold(filepath.Ext(name), ".csv") {
			return "text/csv"
		}
		return kind
	}
	return ""
}

// cleanFileName keeps a file name as a label: no control characters, at most 120
// characters with the extension kept.
func cleanFileName(name string) string {
	name = strings.TrimSpace(strings.Map(func(r rune) rune {
		if unicode.IsControl(r) || r == unicode.ReplacementChar {
			return -1
		}
		return r
	}, name))
	runes := []rune(name)
	if len(runes) > 120 {
		ext := []rune(filepath.Ext(name))
		if len(ext) > 10 {
			ext = nil
		}
		runes = append(runes[:120-len(ext)], ext...)
	}
	if len(runes) == 0 {
		return "file"
	}
	return string(runes)
}

// uploadAttachment is POST /attachments (multipart: "file" and, on a ticket, "ticketId").
func uploadAttachment(c *Ctx) (any, error) {
	var file klar.Part
	var ticketID int64
	files := 0
	for _, p := range c.Parts() {
		switch {
		case p.Name == "file" && p.Filename != "":
			file = p
			files++
		case p.Name == "ticketId" && p.Filename == "":
			n, err := strconv.ParseInt(string(p.Body), 10, 64)
			if err != nil || n <= 0 {
				return nil, c.Invalid("ticketId", "Choose a ticket.", "Velg en sak.")
			}
			ticketID = n
		}
	}
	if files != 1 || len(file.Body) == 0 {
		return nil, c.Invalid("file", "Choose one file that is not empty.", "Velg én fil som ikke er tom.")
	}
	if len(file.Body) > maxAttachment {
		return nil, c.Invalid("file", "The file is larger than 2 MB.", "Filen er større enn 2 MB.")
	}
	name := cleanFileName(file.Filename)
	kind := attachmentKind(name, file.Body)
	if kind == "" {
		return nil, c.Invalid("file", "Attach an image (PNG, JPEG, GIF, WebP), a PDF or a text file.", "Legg ved et bilde (PNG, JPEG, GIF, WebP), en PDF eller en tekstfil.")
	}
	var target any
	limit, unsent := maxLooseFiles, 0
	if ticketID > 0 {
		t, err := c.writable(ticketID)
		if err != nil {
			return nil, err
		}
		if err = c.requireMember(t.QueueID); err != nil {
			return nil, err
		}
		target, limit = ticketID, maxFilesPerMessage
	}
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM attachments WHERE uploaded_by=? AND message_id IS NULL AND ticket_id IS ?`, c.User.ID, target).Scan(&unsent); err != nil {
		return nil, err
	}
	if unsent >= limit {
		n := strconv.Itoa(limit)
		return nil, c.Invalid("file", "You already have "+n+" files waiting here. Remove one first.", "Du har allerede "+n+" filer som venter her. Fjern en først.")
	}
	res, err := c.DB.Exec(`INSERT INTO attachments(ticket_id,name,mime,size,bytes,uploaded_by,created_at) VALUES(?,?,?,?,?,?,?)`,
		target, name, kind, len(file.Body), file.Body, c.User.ID, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	// The audit row names the ticket when there is one, so the log's visibility rule for
	// restricted tickets holds; the file's name stays out of it while the file is unsent.
	entity, entityID := "attachment", id
	if ticketID > 0 {
		entity, entityID = "ticket", ticketID
	}
	if err = c.Audit("attachment.upload", entity, entityID, fmt.Sprintf("%s, %d bytes", kind, len(file.Body)), nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return Attachment{ID: id, Name: name, Mime: kind, Size: int64(len(file.Body))}, nil
}

// downloadAttachment is GET /attachments/{id}: 404 when the ticket is not visible to the
// person, or when the file is someone else's unsent one.
//
// KLAR-GO GAP: klar.File always answers Content-Disposition: attachment, so a picture opened
// in a tab is saved instead of shown. The pictures of the conversation are drawn by <img>,
// which does not look at that header.
func downloadAttachment(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var a Attachment
	var ticket, message, owner sql.NullInt64
	var body []byte
	err = c.DB.QueryRow(`SELECT id,ticket_id,message_id,uploaded_by,name,mime,bytes FROM attachments WHERE id=?`, id).Scan(&a.ID, &ticket, &message, &owner, &a.Name, &a.Mime, &body)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if !message.Valid && owner.Int64 != c.User.ID {
		return nil, c.NotFound()
	}
	if ticket.Valid {
		if _, err = c.ticket(ticket.Int64); err != nil {
			return nil, err
		}
	}
	kind := a.Mime
	if strings.HasPrefix(kind, "text/") {
		kind += "; charset=utf-8"
	}
	return klar.File{Name: a.Name, Type: kind, Body: body}, nil
}

// deleteAttachment is DELETE /attachments/{id}: an unsent file of my own. A sent file is part
// of the conversation and stays.
func deleteAttachment(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var owner int64
	var ticket, message sql.NullInt64
	err = c.DB.QueryRow(`SELECT uploaded_by,ticket_id,message_id FROM attachments WHERE id=?`, id).Scan(&owner, &ticket, &message)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && !message.Valid && owner != c.User.ID) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if message.Valid {
		if _, err = c.ticket(ticket.Int64); err != nil {
			return nil, err
		}
		return nil, c.Fail(409, "attachmentSent", "The file is part of a sent message and cannot be removed.", "Filen hører til en sendt melding og kan ikke fjernes.")
	}
	if _, err = c.DB.Exec(`DELETE FROM attachments WHERE id=?`, id); err != nil {
		return nil, err
	}
	entity, entityID := "attachment", id
	if ticket.Valid {
		entity, entityID = "ticket", ticket.Int64
	}
	if err = c.Audit("attachment.remove", entity, entityID, "Unsent file removed", nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusNoContent
	return nil, nil
}

// attach gives unsent files of mine to a message. staged is the ticket they were uploaded
// for (nil for the new-ticket form). An id that is not such a file refuses the whole write.
func (c *Ctx) attach(ids []int64, staged *int64, ticketID, messageID int64) error {
	if len(ids) > maxFilesPerMessage {
		return c.Invalid("attachmentIds", "Attach at most 10 files.", "Legg ved høyst 10 filer.")
	}
	var from any
	if staged != nil {
		from = *staged
	}
	for _, id := range ids {
		res, err := c.DB.Exec(`UPDATE attachments SET ticket_id=?,message_id=? WHERE id=? AND uploaded_by=? AND message_id IS NULL AND ticket_id IS ?`,
			ticketID, messageID, id, c.User.ID, from)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n != 1 {
			return c.Invalid("attachmentIds", "A file is no longer available. Remove it and attach it again.", "En fil er ikke lenger tilgjengelig. Fjern den og legg den ved på nytt.")
		}
	}
	return nil
}

// myUnsent lists my files that wait on a ticket, so they come back with the draft.
func (c *Ctx) myUnsent(ticketID int64) ([]Attachment, error) {
	rows, err := c.DB.Query(`SELECT id,name,mime,size FROM attachments WHERE uploaded_by=? AND message_id IS NULL AND ticket_id=? ORDER BY id`, c.User.ID, ticketID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Attachment{}
	for rows.Next() {
		var a Attachment
		if err = rows.Scan(&a.ID, &a.Name, &a.Mime, &a.Size); err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}

// withAttachments fills in the files of each message.
func withAttachments(db DB, messages []Message) error {
	if len(messages) == 0 {
		return nil
	}
	at := map[int64]int{}
	args := make([]any, len(messages))
	for i := range messages {
		messages[i].Attachments = []Attachment{}
		at[messages[i].ID], args[i] = i, messages[i].ID
	}
	rows, err := db.Query(`SELECT message_id,id,name,mime,size FROM attachments WHERE message_id IN (`+placeholders(len(args))+`) ORDER BY id`, args...)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var message int64
		var a Attachment
		if err = rows.Scan(&message, &a.ID, &a.Name, &a.Mime, &a.Size); err != nil {
			return err
		}
		m := &messages[at[message]]
		m.Attachments = append(m.Attachments, a)
	}
	return rows.Err()
}

// dropOldUploads deletes unsent files nobody came back for; the scheduler calls it.
func dropOldUploads(db DB, now time.Time) error {
	_, err := db.Exec(`DELETE FROM attachments WHERE message_id IS NULL AND created_at < CASE WHEN ticket_id IS NULL THEN ? ELSE ? END`,
		stamp(now.Add(-looseFileLife)), stamp(now.Add(-draftFileLife)))
	return err
}
