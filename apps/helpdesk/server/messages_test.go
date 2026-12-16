package main

import (
	"fmt"
	"strings"
	"testing"
)

func TestMessagesMacrosAndSLA(t *testing.T) {
	e := newEnv(t)
	c := e.agent()
	_, body := c.write("POST", "/api/tickets", map[string]any{"subject": "Clock test", "body": "Hello", "priority": "high", "channel": "web", "customerId": 5, "queueId": 1})
	var d Detail
	decodeInto(t, body, &d)
	id := d.Ticket.ID
	path := fmt.Sprintf("/api/tickets/%d/messages", id)
	if status, body := c.write("POST", path, map[string]any{"body": " "}); status != 422 || fieldsOf(t, body)["body"] == "" {
		t.Fatalf("empty message: %d %s", status, body)
	}
	// An internal note does not stop the clock or assign the ticket.
	status, body := c.write("POST", path, map[string]any{"body": "Looks like a billing bug", "internal": true})
	decodeInto(t, body, &d)
	if status != 201 || d.Ticket.FirstRespondedAt != nil || d.Ticket.AssigneeID != nil || !d.Messages[1].Internal {
		t.Fatalf("internal note: %d %+v", status, d.Ticket)
	}
	// A public reply does.
	status, body = c.write("POST", path, map[string]any{"body": "Hi, we are on it."})
	decodeInto(t, body, &d)
	if status != 201 || d.Ticket.FirstRespondedAt == nil || d.Ticket.AssigneeID == nil || d.Ticket.Status != "open" || len(d.Messages) != 3 {
		t.Fatalf("public reply: %d %+v", status, d.Ticket)
	}
	// A macro posts the rendered reply and applies its actions.
	var macros struct{ Items []Macro }
	c.get("/api/macros", &macros)
	var refund Macro
	for _, m := range macros.Items {
		if m.Name == "Refund issued" {
			refund = m
		}
	}
	// "Refund issued" solves the ticket, which needs a contact reason (S11).
	if status, body = c.write("POST", fmt.Sprintf("/api/tickets/%d/macros/%d", id, refund.ID), map[string]any{}); status != 422 {
		t.Fatalf("a solving macro on a ticket without a reason: %d %s", status, body)
	}
	if _, err := e.store.db.Exec(`UPDATE tickets SET topic_id=7 WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	status, body = c.write("POST", fmt.Sprintf("/api/tickets/%d/macros/%d", id, refund.ID), map[string]any{})
	decodeInto(t, body, &d)
	last := d.Messages[len(d.Messages)-1]
	if status != 200 || d.Ticket.Status != "solved" || d.Ticket.ResolvedAt == nil || !strings.Contains(last.Body, "Hi "+strings.Fields(d.Customer.Name)[0]+",") || strings.Contains(last.Body, "{{") {
		t.Fatalf("macro: %d %+v %q", status, d.Ticket, last.Body)
	}
	if status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/macros/9999", id), map[string]any{}); status != 404 {
		t.Fatalf("unknown macro: %d %s", status, body)
	}
	// CSAT: once, only when solved.
	rate := fmt.Sprintf("/api/tickets/%d/csat", id)
	if status, body := c.write("POST", rate, map[string]any{"score": 9}); status != 422 || fieldsOf(t, body)["score"] == "" {
		t.Fatalf("bad score: %d %s", status, body)
	}
	if status, body := c.write("POST", rate, map[string]any{"score": 5, "comment": "Fast"}); status != 200 {
		t.Fatalf("rate: %d %s", status, body)
	}
	if status, _ := c.write("POST", rate, map[string]any{"score": 1}); status != 409 {
		t.Fatalf("rate twice: %d", status)
	}
	// A closed ticket takes no message; only a lead reopens it.
	var tk Detail
	c.get(fmt.Sprintf("/api/tickets/%d", id), &tk)
	put := func(cl *client, status string, rev int) int {
		s, _ := cl.write("PUT", fmt.Sprintf("/api/tickets/%d", id), map[string]any{"subject": tk.Ticket.Subject, "status": status, "priority": tk.Ticket.Priority, "queueId": tk.Ticket.QueueID, "assigneeId": 1, "tags": []int{}, "version": rev})
		return s
	}
	if put(c, "closed", tk.Ticket.Version) != 200 {
		t.Fatal("close")
	}
	if status, _ := c.write("POST", path, map[string]any{"body": "late"}); status != 409 {
		t.Fatalf("message on closed: %d", status)
	}
	c.get(fmt.Sprintf("/api/tickets/%d", id), &tk)
	if put(c, "open", tk.Ticket.Version) != 422 {
		t.Fatal("an agent must not reopen a closed ticket")
	}
	if put(e.lead(), "open", tk.Ticket.Version) != 200 {
		t.Fatal("a lead reopens")
	}
	// An unanswered ticket cannot go back to new once answered.
	c.get(fmt.Sprintf("/api/tickets/%d", id), &tk)
	if put(c, "new", tk.Ticket.Version) != 422 {
		t.Fatal("answered ticket back to new")
	}
}
