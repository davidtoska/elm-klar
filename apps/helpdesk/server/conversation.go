package main

import (
	"database/sql"
	"errors"
	"net/http"
	"strconv"
	"strings"
)

// The conversation of a ticket (S14): messages paged from the end, what the person may
// do on the ticket, the reply draft kept on the server, and the macro preview.

// messagePage is how many messages the ticket answer holds and an earlier page adds.
const messagePage = 50

// Allow says whether the person may take an action on this ticket and, when not, why.
type Allow struct {
	OK     bool   `json:"ok"`
	Reason string `json:"reason"`
}

// Draft is the half-written reply of one person on one ticket.
type Draft struct {
	Body      string `json:"body"`
	Internal  bool   `json:"internal"`
	UpdatedAt moment `json:"updatedAt"`
}

// loadMessages reads up to messagePage messages of a ticket before the message id
// `before` (0: from the end), oldest first, and how many come before those.
func loadMessages(db DB, ticketID, before int64) ([]Message, int, error) {
	rows, err := db.Query(`SELECT m.id,m.ticket_id,m.author_kind,m.author_id,m.author_name,m.internal,m.body,m.created_at,
	 COALESCE(NULLIF(m.via,''), CASE WHEN m.author_kind='customer' THEN t.channel WHEN m.author_kind='system' THEN 'automation' ELSE 'web' END),m.macro_id
	 FROM messages m JOIN tickets t ON t.id=m.ticket_id WHERE m.ticket_id=? AND (?=0 OR m.id<?) ORDER BY m.id DESC LIMIT ?`, ticketID, before, before, messagePage)
	if err != nil {
		return nil, 0, err
	}
	out := []Message{}
	for rows.Next() {
		var m Message
		var author, macro sql.NullInt64
		var internal int
		if err = rows.Scan(&m.ID, &m.TicketID, &m.AuthorKind, &author, &m.AuthorName, &internal, &m.Body, &m.CreatedAt, &m.Via, &macro); err != nil {
			rows.Close()
			return nil, 0, err
		}
		if author.Valid {
			m.AuthorID = &author.Int64
		}
		if macro.Valid {
			m.MacroID = &macro.Int64
		}
		m.Internal = internal == 1
		out = append(out, m)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, 0, err
	}
	for i, j := 0, len(out)-1; i < j; i, j = i+1, j-1 {
		out[i], out[j] = out[j], out[i]
	}
	earlier := 0
	if len(out) > 0 {
		if err = db.QueryRow(`SELECT COUNT(*) FROM messages WHERE ticket_id=? AND id<?`, ticketID, out[0].ID).Scan(&earlier); err != nil {
			return nil, 0, err
		}
	}
	return out, earlier, nil
}

// allowed lists what the person may do on the ticket, with the reason when not, so the
// client draws a control disabled with that sentence. The server still checks each write.
func (c *Ctx) allowed(t Ticket) (map[string]Allow, error) {
	member := c.User.Can("ticket.assignAny") || c.isMember(t.QueueID)
	var queue string
	if !member {
		if err := c.DB.QueryRow(`SELECT name FROM queues WHERE id=?`, t.QueueID).Scan(&queue); err != nil {
			return nil, err
		}
	}
	check := func(permission string, needsOpen bool) Allow {
		switch {
		case !c.User.Can(permission):
			return Allow{Reason: c.Say("Needs the permission "+permission+".", "Krever tillatelsen "+permission+".")}
		case !member:
			return Allow{Reason: c.Say("You are not a member of "+queue+".", "Du er ikke medlem av "+queue+".")}
		case needsOpen && t.Status == "closed":
			return Allow{Reason: c.Say("The ticket is closed. A team lead can reopen it.", "Saken er lukket. En teamleder kan gjenåpne den.")}
		}
		return Allow{OK: true}
	}
	return map[string]Allow{
		"reply":  check("ticket.reply", true),
		"note":   check("ticket.note", true),
		"macro":  check("macro.use", true),
		"update": check("ticket.update", false),
	}, nil
}

// draftOf is the person's draft on the ticket, or nil.
func (c *Ctx) draftOf(ticketID int64) (*Draft, error) {
	var d Draft
	var internal int
	err := c.DB.QueryRow(`SELECT body,internal,updated_at FROM drafts WHERE user_id=? AND ticket_id=?`, c.User.ID, ticketID).Scan(&d.Body, &internal, &d.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	d.Internal = internal == 1
	return &d, nil
}

// listMessages is GET /tickets/{id}/messages?before=<message id>: the 50 messages before it.
func listMessages(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if _, err = c.ticket(id); err != nil {
		return nil, err
	}
	before, err := strconv.ParseInt(c.Param("before"), 10, 64)
	if err != nil || before <= 0 {
		return nil, c.Invalid("before", "Give the id of the oldest message shown.", "Oppgi id-en til den eldste meldingen som vises.")
	}
	items, earlier, err := loadMessages(c.DB, id, before)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": items, "earlier": earlier}, nil
}

type draftInput struct {
	Body     string `json:"body"`
	Internal bool   `json:"internal"`
}

// putDraft is PUT /tickets/{id}/draft: keeps the person's reply draft; an empty body
// deletes it. KLAR-GO GAP: every change leaves an audit row, so each autosave is one
// (ticket.draft); a draft is the person's own unsent text and needs none.
func putDraft(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in draftInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if length(in.Body) > 20000 {
		return nil, c.Invalid("body", "Write at most 20 000 characters.", "Skriv høyst 20 000 tegn.")
	}
	t, err := c.ticket(id)
	if err != nil {
		return nil, err
	}
	if err = c.requireMember(t.QueueID); err != nil {
		return nil, err
	}
	if strings.TrimSpace(in.Body) == "" {
		if _, err = c.DB.Exec(`DELETE FROM drafts WHERE user_id=? AND ticket_id=?`, c.User.ID, id); err != nil {
			return nil, err
		}
		if err = c.Audit("ticket.draft", "ticket", id, "Draft deleted", nil); err != nil {
			return nil, err
		}
		return map[string]any{"draft": nil}, nil
	}
	if _, err = c.DB.Exec(`INSERT INTO drafts(user_id,ticket_id,body,internal,updated_at) VALUES(?,?,?,?,?)
	 ON CONFLICT(user_id,ticket_id) DO UPDATE SET body=excluded.body,internal=excluded.internal,updated_at=excluded.updated_at`,
		c.User.ID, id, in.Body, boolInt(in.Internal), stamp(c.Now())); err != nil {
		return nil, err
	}
	if err = c.Audit("ticket.draft", "ticket", id, "Draft saved", nil); err != nil {
		return nil, err
	}
	d, err := c.draftOf(id)
	if err != nil {
		return nil, err
	}
	c.Status = http.StatusOK
	return map[string]any{"draft": d}, nil
}

// renderMacro fills the placeholders of a macro's reply for one ticket.
func (c *Ctx) renderMacro(t Ticket, m Macro) string {
	return strings.NewReplacer(
		"{{customer.firstName}}", firstWord(t.Customer),
		"{{customer.name}}", t.Customer,
		"{{agent.name}}", c.User.Name,
		"{{ticket.id}}", strconv.FormatInt(t.ID, 10),
	).Replace(m.Body)
}

// macroPreview is the answer to a macro apply with preview: the reply as it would be
// sent, the language it is written in, and the changes, with nothing written.
func (c *Ctx) macroPreview(t Ticket, m Macro) (any, error) {
	var language string
	if err := c.DB.QueryRow(`SELECT language FROM customers WHERE id=?`, t.CustomerID).Scan(&language); err != nil {
		return nil, err
	}
	tag := ""
	if m.AddTagID != nil {
		if err := c.DB.QueryRow(`SELECT name FROM tags WHERE id=?`, *m.AddTagID).Scan(&tag); err != nil {
			return nil, err
		}
	}
	return map[string]any{
		"macroId":  m.ID,
		"body":     c.renderMacro(t, m),
		"internal": m.Internal,
		// Macros have an English body only until S28 adds the Norwegian one.
		"language":         "en",
		"customerLanguage": language,
		"changes": map[string]any{
			"status":     m.SetStatus,
			"priority":   m.SetPriority,
			"tag":        tag,
			"assignToMe": m.AssignToMe,
		},
	}, nil
}
