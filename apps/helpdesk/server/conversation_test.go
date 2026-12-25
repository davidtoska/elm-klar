package main

import (
	"fmt"
	"strings"
	"testing"
)

// newOpenTicket makes a ticket through the API for the conversation tests.
func newOpenTicket(t *testing.T, c *client, subject string) int64 {
	t.Helper()
	status, body := c.write("POST", "/api/tickets", map[string]any{"subject": subject, "body": "Hello, the export is empty.", "priority": "normal", "channel": "email", "customerId": 5, "queueId": 1})
	if status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	var d Detail
	decodeInto(t, body, &d)
	return d.Ticket.ID
}

func TestMessagePaging(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	var long int64
	if err := e.store.db.QueryRow(`SELECT id FROM tickets WHERE subject='Kassesystem: recurring sync failure'`).Scan(&long); err != nil {
		t.Fatalf("the 210-message ticket: %v", err)
	}
	var d Detail
	c.get(fmt.Sprintf("/api/tickets/%d", long), &d)
	if len(d.Messages) != 50 || d.Earlier != 160 {
		t.Fatalf("the ticket answer holds the last 50 and says 160 earlier: %d %d", len(d.Messages), d.Earlier)
	}
	if d.Messages[0].ID >= d.Messages[49].ID {
		t.Fatal("messages are oldest first")
	}
	var page struct {
		Items   []Message
		Earlier int
	}
	c.get(fmt.Sprintf("/api/tickets/%d/messages?before=%d", long, d.Messages[0].ID), &page)
	if len(page.Items) != 50 || page.Earlier != 110 || page.Items[49].ID >= d.Messages[0].ID {
		t.Fatalf("an earlier page: %d items, %d earlier", len(page.Items), page.Earlier)
	}
	for _, m := range append(page.Items, d.Messages...) {
		if m.Via == "" {
			t.Fatalf("message %d has no via", m.ID)
		}
	}
	if status := c.get(fmt.Sprintf("/api/tickets/%d/messages?before=x", long), nil); status != 422 {
		t.Fatalf("a bad before: %d", status)
	}
	if status := c.get("/api/tickets/999999/messages?before=5", nil); status != 404 {
		t.Fatalf("an unknown ticket: %d", status)
	}
}

func TestInternalNoteIsNotPublic(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	id := newOpenTicket(t, c, "Internal note test")
	path := fmt.Sprintf("/api/tickets/%d/messages", id)
	status, body := c.write("POST", path, map[string]any{"body": "Customer is on the old plan", "internal": true})
	var d Detail
	decodeInto(t, body, &d)
	last := d.Messages[len(d.Messages)-1]
	if status != 201 || !last.Internal || last.Via != "web" {
		t.Fatalf("note: %d %+v", status, last)
	}
	// A note is no answer to the customer: no first response, the customer still waits.
	if d.Ticket.FirstRespondedAt != nil || d.Ticket.Awaiting != "agent" || d.Ticket.AssigneeID != nil {
		t.Fatalf("a note counted as a reply: %+v", d.Ticket)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM tickets WHERE id=? AND last_agent_message_at IS NOT NULL AND last_agent_message_at<>''`, id); n != 0 {
		t.Fatal("a note set the last agent message time")
	}
	// The observer reads the note but may write neither a note nor a reply.
	o := e.observer()
	var seen Detail
	o.get(fmt.Sprintf("/api/tickets/%d", id), &seen)
	if seen.Allowed["note"].OK || seen.Allowed["reply"].OK || seen.Allowed["reply"].Reason == "" {
		t.Fatalf("observer allowed: %+v", seen.Allowed)
	}
	if status, _ := o.write("POST", path, map[string]any{"body": "x", "internal": true}); status != 403 {
		t.Fatalf("observer note: %d", status)
	}
}

func TestSendWithStatus(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	id := newOpenTicket(t, c, "Send with status")
	path := fmt.Sprintf("/api/tickets/%d/messages", id)
	if status, body := c.write("POST", path, map[string]any{"body": "x", "status": "waiting"}); status != 422 || fieldsOf(t, body)["status"] == "" {
		t.Fatalf("unknown status: %d %s", status, body)
	}
	if status, _ := c.write("POST", path, map[string]any{"body": "x", "status": "pending", "waitingOn": "moon"}); status != 422 {
		t.Fatalf("unknown waitingOn: %d", status)
	}
	status, body := c.write("POST", path, map[string]any{"body": "Could you send the file?", "status": "pending", "waitingOn": "customer"})
	var d Detail
	decodeInto(t, body, &d)
	if status != 201 || d.Ticket.Status != "pending" || d.Ticket.WaitingOn != "customer" || d.Ticket.Sla.State != "paused" {
		t.Fatalf("send and set pending: %d %+v", status, d.Ticket)
	}
	// Solving needs a contact reason; the reply then solves in the same request.
	if status, _ = c.write("POST", path, map[string]any{"body": "Solved?", "status": "solved"}); status != 422 {
		t.Fatalf("solve without a reason: %d", status)
	}
	if count(t, e, `SELECT COUNT(*) FROM messages WHERE ticket_id=? AND body='Solved?'`, id) != 0 {
		t.Fatal("a refused send stored its message")
	}
	status, body = c.write("POST", path, map[string]any{"body": "Fixed, closing.", "status": "solved", "topicId": 7})
	decodeInto(t, body, &d)
	if status != 201 || d.Ticket.Status != "solved" || d.Ticket.ResolvedAt == nil {
		t.Fatalf("send and solve: %d %+v", status, d.Ticket)
	}
	if !d.Allowed["reply"].OK || !d.Allowed["update"].OK {
		t.Fatalf("a solved ticket still takes replies: %+v", d.Allowed)
	}
}

func TestDraftSaveLoadDeleteOnSend(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	id := newOpenTicket(t, c, "Draft test")
	draft := fmt.Sprintf("/api/tickets/%d/draft", id)
	if status, body := c.write("PUT", draft, map[string]any{"body": "Hi, I am looking", "internal": false}); status != 200 || !strings.Contains(string(body), "Hi, I am looking") {
		t.Fatalf("save: %d %s", status, body)
	}
	if status, _ := c.write("PUT", draft, map[string]any{"body": strings.Repeat("x", 20001)}); status != 422 {
		t.Fatalf("too long: %d", status)
	}
	var d Detail
	c.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	if d.Draft == nil || d.Draft.Body != "Hi, I am looking" || d.Draft.Internal {
		t.Fatalf("load: %+v", d.Draft)
	}
	// Saving it by itself while she types leaves no row in the audit log.
	if n := count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action IN ('ticket.draft','request.write')`); n != 0 {
		t.Fatalf("%d audit rows of drafts", n)
	}
	// A draft is the author's own: a colleague sees none.
	var other Detail
	e.lead().get(fmt.Sprintf("/api/tickets/%d", id), &other)
	if other.Draft != nil {
		t.Fatalf("a colleague sees the draft: %+v", other.Draft)
	}
	// An empty body deletes it.
	c.write("PUT", draft, map[string]any{"body": "  "})
	c.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	if d.Draft != nil {
		t.Fatal("an empty draft is kept")
	}
	// Sending the reply deletes the draft.
	c.write("PUT", draft, map[string]any{"body": "Almost done", "internal": true})
	status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/messages", id), map[string]any{"body": "Almost done", "internal": true})
	decodeInto(t, body, &d)
	if status != 201 || d.Draft != nil || count(t, e, `SELECT COUNT(*) FROM drafts WHERE ticket_id=?`, id) != 0 {
		t.Fatalf("send keeps the draft: %d %+v", status, d.Draft)
	}
	if status, _ := e.observer().write("PUT", draft, map[string]any{"body": "x"}); status != 403 {
		t.Fatalf("observer draft: %d", status)
	}
}

func TestMacroPlaceholders(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	id := newOpenTicket(t, c, "Macro test")
	if _, err := e.store.db.Exec(`UPDATE tickets SET topic_id=7 WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	var macros struct{ Items []Macro }
	c.get("/api/macros", &macros)
	var refund Macro
	for _, m := range macros.Items {
		if m.Name == "Refund issued" {
			refund = m
		}
	}
	var d Detail
	c.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	first := strings.Fields(d.Customer.Name)[0]
	before := len(d.Messages)
	status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/macros/%d", id, refund.ID), map[string]any{"preview": true})
	var preview struct {
		Body     string
		Language string
		Changes  struct{ Status, Tag string }
	}
	decodeInto(t, body, &preview)
	if status != 200 || !strings.HasPrefix(preview.Body, "Hi "+first+",") || strings.Contains(preview.Body, "{{") || preview.Language != "en" || preview.Changes.Status != "solved" || preview.Changes.Tag == "" {
		t.Fatalf("preview: %d %s", status, body)
	}
	c.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	if len(d.Messages) != before || d.Ticket.Status == "solved" {
		t.Fatal("a preview wrote")
	}
	// The reply sent from the preview carries the macro: its status and tag apply.
	status, body = c.write("POST", fmt.Sprintf("/api/tickets/%d/messages", id), map[string]any{"body": preview.Body + "\n\nEdited.", "macroId": refund.ID})
	decodeInto(t, body, &d)
	last := d.Messages[len(d.Messages)-1]
	if status != 201 || d.Ticket.Status != "solved" || last.Via != "macro" || last.MacroID == nil || *last.MacroID != refund.ID {
		t.Fatalf("send from macro: %d %+v %+v", status, d.Ticket, last)
	}
	hasTag := false
	for _, tag := range d.Ticket.Tags {
		if refund.AddTagID != nil && tag.ID == *refund.AddTagID {
			hasTag = true
		}
	}
	if !hasTag {
		t.Fatalf("the macro's tag: %+v", d.Ticket.Tags)
	}
}
