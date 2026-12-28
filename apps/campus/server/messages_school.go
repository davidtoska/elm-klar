package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Messages to guardians (S25, screen 31). A draft is edited by its sender (the office: anyone's);
// sending expands the audience to guardians once and snapshots them. After that nothing changes
// but `read_at`. Messages stay in the database; nothing leaves the server.

const messageColumns = `m.id,m.version,m.subject,m.body,m.subject_nb,m.body_nb,u.name,m.sender_id,m.status,m.audience,
	m.created_at,COALESCE(m.sent_at,''),m.recipient_count,m.read_count`

const messageFrom = `messages m JOIN users u ON u.id=m.sender_id`

type messageRow struct {
	ID, Version                      int64
	Subject, Body, SubjectNb, BodyNb string
	Sender                           string
	SenderID                         int64
	Status, Audience                 string
	CreatedAt, SentAt                string
	Recipients, Read                 int64
}

func scanMessage(row interface{ Scan(...any) error }) (messageRow, error) {
	var m messageRow
	err := row.Scan(&m.ID, &m.Version, &m.Subject, &m.Body, &m.SubjectNb, &m.BodyNb, &m.Sender, &m.SenderID, &m.Status, &m.Audience,
		&m.CreatedAt, &m.SentAt, &m.Recipients, &m.Read)
	return m, err
}

func (m messageRow) json(c *Ctx, withBody bool) map[string]any {
	out := map[string]any{"id": m.ID, "version": m.Version, "subject": m.Subject, "sender": m.Sender, "status": m.Status,
		"audience": c.audienceFor(m.Audience), "createdAt": millis(m.CreatedAt), "recipientCount": m.Recipients, "readCount": m.Read}
	if m.SentAt != "" {
		out["sentAt"] = millis(m.SentAt)
	}
	if withBody {
		out["body"], out["subjectNb"], out["bodyNb"] = m.Body, m.SubjectNb, m.BodyNb
	}
	return out
}

// loadMessage reads one message the user may see: the office all, a teacher their own.
func (c *Ctx) loadMessage(id int64) (messageRow, error) {
	m, err := scanMessage(c.DB.QueryRow(`SELECT `+messageColumns+` FROM `+messageFrom+` WHERE m.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return m, c.NotFound()
	}
	if err != nil {
		return m, err
	}
	if c.User.Role == roleTeacher && m.SenderID != c.User.ID {
		return m, notYours(c, "Somebody else wrote this message. A teacher reads only their own.", "Denne meldingen er skrevet av en annen. En lærer leser bare sine egne.")
	}
	return m, nil
}

func (s *Server) messagesList(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: messageColumns, From: messageFrom,
		Sorts: map[string]string{"date": "COALESCE(m.sent_at,m.created_at)", "subject": "m.subject"},
		Sort:  "date", Desc: true, Key: "m.id",
	}
	statuses, err := c.Values("status", "draft", "sent")
	if err != nil {
		return nil, err
	}
	klar.In(l, "m.status", statuses)
	if c.User.Role == roleTeacher {
		l.Where("m.sender_id=?", c.User.ID)
	}
	l.Search(c.Param("q"), "m.subject")
	return c.Page(l, func(rows *sql.Rows) (any, error) {
		m, err := scanMessage(rows)
		return m.json(c, false), err
	})
}

func (s *Server) messageGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	m, err := c.loadMessage(id)
	if err != nil {
		return nil, err
	}
	return m.json(c, true), nil
}

func (s *Server) messageRecipients(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if _, err = c.loadMessage(id); err != nil {
		return nil, err
	}
	items, err := rowsToList(c.DB, `SELECT gu.id,gu.first_name||' '||gu.last_name,gu.language,st.id,st.first_name||' '||st.last_name,COALESCE(r.read_at,'')
		FROM message_recipients r JOIN guardians gu ON gu.id=r.guardian_id JOIN students st ON st.id=r.student_id
		WHERE r.message_id=? ORDER BY gu.sort_name,gu.id`,
		[]string{"guardianId", "guardian", "language", "studentId", "student", "readAt"}, id)
	if err != nil {
		return nil, err
	}
	for _, it := range items {
		if at, _ := it["readAt"].(string); at != "" {
			it["readAt"] = millis(at)
		} else {
			delete(it, "readAt")
		}
	}
	return map[string]any{"items": items, "total": len(items)}, nil
}

type messageIn struct {
	Version   int64          `json:"version"`
	Subject   string         `json:"subject"`
	Body      string         `json:"body"`
	SubjectNb string         `json:"subjectNb"`
	BodyNb    string         `json:"bodyNb"`
	Audience  []audienceNode `json:"audience"`
}

func (c *Ctx) validateMessage(in *messageIn) error {
	v := c.Fields()
	in.Subject, in.Body = strings.TrimSpace(in.Subject), strings.TrimSpace(in.Body)
	in.SubjectNb, in.BodyNb = strings.TrimSpace(in.SubjectNb), strings.TrimSpace(in.BodyNb)
	if n := len([]rune(in.Subject)); n < 1 || n > 140 {
		v.Add("subject", "Give a subject of 1 to 140 characters.", "Oppgi et emne på 1 til 140 tegn.")
	}
	if n := len([]rune(in.Body)); n < 1 || n > 20000 {
		v.Add("body", "Write a message of 1 to 20,000 characters.", "Skriv en melding på 1 til 20 000 tegn.")
	}
	if len([]rune(in.SubjectNb)) > 140 {
		v.Add("subjectNb", "At most 140 characters.", "Høyst 140 tegn.")
	}
	if len([]rune(in.BodyNb)) > 20000 {
		v.Add("bodyNb", "At most 20,000 characters.", "Høyst 20 000 tegn.")
	}
	if err := v.Err(); err != nil {
		return err
	}
	nodes, err := c.resolveAudience(in.Audience)
	if err != nil {
		return err
	}
	in.Audience = nodes
	return nil
}

func (s *Server) messageCreate(c *Ctx) (any, error) {
	var in messageIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateMessage(&in); err != nil {
		return nil, err
	}
	audience, _ := json.Marshal(in.Audience)
	res, err := c.DB.Exec(`INSERT INTO messages(subject,body,subject_nb,body_nb,sender_id,status,audience,created_at) VALUES(?,?,?,?,?,'draft',?,?)`,
		in.Subject, in.Body, in.SubjectNb, in.BodyNb, c.User.ID, string(audience), formatMoment(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.Audit("message.create", "message", id, "Message drafted: "+in.Subject, nil); err != nil {
		return nil, err
	}
	m, err := c.loadMessage(id)
	c.Status = 201
	return m.json(c, true), err
}

func alreadySent(c *Ctx) error {
	return c.Fail(409, "alreadySent", "This message has been sent and can no longer be changed.", "Meldingen er sendt og kan ikke endres.")
}

func (s *Server) messageUpdate(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in messageIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := c.loadMessage(id)
	if err != nil {
		return nil, err
	}
	if before.Status == "sent" {
		return nil, alreadySent(c)
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if err = c.validateMessage(&in); err != nil {
		return nil, err
	}
	audience, _ := json.Marshal(in.Audience)
	res, err := c.DB.Exec(`UPDATE messages SET subject=?,body=?,subject_nb=?,body_nb=?,audience=?,version=version+1 WHERE id=? AND version=? AND status='draft'`,
		in.Subject, in.Body, in.SubjectNb, in.BodyNb, string(audience), id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, changedFirst(c, "message", before.json(c, true))
	}
	if err = c.Audit("message.update", "message", id, "Message draft changed: "+in.Subject, nil); err != nil {
		return nil, err
	}
	m, err := c.loadMessage(id)
	return m.json(c, true), err
}

// messageSend is POST /api/messages/{id}/send. `version` is that of the draft the person saved; left out,
// nothing is compared.
func (s *Server) messageSend(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	shown, err := c.versionShown()
	if err != nil {
		return nil, err
	}
	m, err := c.loadMessage(id)
	if err != nil {
		return nil, err
	}
	if m.Status == "sent" {
		return nil, alreadySent(c)
	}
	if shown != 0 && shown != m.Version {
		return nil, changedFirst(c, "message", m.json(c, true))
	}
	nodes, err := c.resolveAudience(parseAudience(m.Audience))
	if err != nil {
		return nil, err
	}
	list, err := expandAudience(c.DB, nodes)
	if err != nil {
		return nil, err
	}
	if len(list) == 0 {
		return nil, c.Invalid("audience", "Nobody receives this: choose an audience with guardians who get messages.", "Ingen får denne: velg en mottakergruppe med foresatte som mottar meldinger.")
	}
	for _, r := range list {
		if _, err = c.DB.Exec(`INSERT INTO message_recipients(message_id,guardian_id,student_id) VALUES(?,?,?)`, id, r.Guardian, r.Student); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE messages SET status='sent',sent_at=?,recipient_count=?,version=version+1 WHERE id=?`, formatMoment(c.Now()), len(list), id); err != nil {
		return nil, err
	}
	if err = c.Audit("message.send", "message", id, "Message sent to "+plural(len(list), "guardian", "guardians")+": "+m.Subject, map[string]int{"recipients": len(list)}); err != nil {
		return nil, err
	}
	m, err = c.loadMessage(id)
	return m.json(c, true), err
}
