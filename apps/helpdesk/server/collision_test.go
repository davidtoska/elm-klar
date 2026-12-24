package main

import (
	"fmt"
	"testing"
	"time"
)

// collisionTicket makes a ticket as Ada and answers its id and the id of its last message.
func collisionTicket(t *testing.T, c *client) (int64, int64) {
	t.Helper()
	status, body := c.write("POST", "/api/tickets", map[string]any{"subject": "Collision test", "body": "Hello", "priority": "high", "channel": "web", "customerId": 5, "queueId": 1})
	var d Detail
	decodeInto(t, body, &d)
	if status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	return d.Ticket.ID, d.Messages[len(d.Messages)-1].ID
}

type activityBody struct {
	Code    string `json:"code"`
	Current struct {
		Messages      []Message `json:"messages"`
		LastMessageID int64     `json:"lastMessageId"`
	} `json:"current"`
}

func TestReplyNewActivity409(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	ada := e.agent()
	id, last := collisionTicket(t, ada)
	path := fmt.Sprintf("/api/tickets/%d/messages", id)
	if status, body := ada.write("POST", "/api/demo/customer-reply", map[string]any{"ticketId": id}); status != 200 {
		t.Fatalf("customer reply: %d %s", status, body)
	}
	before := count(t, e, `SELECT COUNT(*) FROM messages WHERE ticket_id=?`, id)
	status, body := ada.write("POST", path, map[string]any{"body": "Here is the answer", "lastMessageId": last})
	var p activityBody
	decodeInto(t, body, &p)
	if status != 409 || p.Code != "newActivity" || len(p.Current.Messages) != 1 || p.Current.Messages[0].AuthorKind != "customer" || p.Current.LastMessageID <= last {
		t.Fatalf("stale reply: %d %s", status, body)
	}
	if count(t, e, `SELECT COUNT(*) FROM messages WHERE ticket_id=?`, id) != before {
		t.Fatal("a refused reply stored a message")
	}
	// A colleague's internal note counts too; the caller's own message and a system line do not.
	jonas := e.as("agent2@helpdesk.test", "helpdesk-agent-2")
	if status, body := jonas.write("POST", path, map[string]any{"body": "Note from Jonas", "internal": true}); status != 201 {
		t.Fatalf("note: %d %s", status, body)
	}
	status, body = ada.write("POST", path, map[string]any{"body": "Here is the answer", "lastMessageId": last})
	decodeInto(t, body, &p)
	if status != 409 || len(p.Current.Messages) != 2 || !p.Current.Messages[1].Internal {
		t.Fatalf("with the note: %d %s", status, body)
	}
	// With the id the 409 gave, the reply goes through; then her own message is not "new".
	if status, body = ada.write("POST", path, map[string]any{"body": "Here is the answer", "lastMessageId": p.Current.LastMessageID}); status != 201 {
		t.Fatalf("reply with the new id: %d %s", status, body)
	}
	if status, body = ada.write("POST", path, map[string]any{"body": "And one more", "lastMessageId": p.Current.LastMessageID}); status != 201 {
		t.Fatalf("own message is not new activity: %d %s", status, body)
	}
}

func TestReplyForce(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	ada := e.agent()
	id, last := collisionTicket(t, ada)
	path := fmt.Sprintf("/api/tickets/%d/messages", id)
	ada.write("POST", "/api/demo/customer-reply", map[string]any{"ticketId": id})
	if status, _ := ada.write("POST", path, map[string]any{"body": "Sent anyway", "lastMessageId": last}); status != 409 {
		t.Fatalf("not forced: %d", status)
	}
	status, body := ada.write("POST", path, map[string]any{"body": "Sent anyway", "lastMessageId": last, "force": true})
	var d Detail
	decodeInto(t, body, &d)
	if status != 201 || d.Messages[len(d.Messages)-1].Body != "Sent anyway" {
		t.Fatalf("forced: %d %s", status, body)
	}
}

type presenceBody struct {
	Items []Colleague `json:"items"`
}

func TestPresenceExpires(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	ada, jonas := e.agent(), e.as("agent2@helpdesk.test", "helpdesk-agent-2")
	id, _ := collisionTicket(t, ada)
	viewing := fmt.Sprintf("/api/tickets/%d/presence?mode=viewing", id)
	var seen presenceBody
	if status := jonas.get(viewing, &seen); status != 200 || len(seen.Items) != 0 {
		t.Fatalf("alone: %d %+v", status, seen)
	}
	// Ada replies and has a draft: Jonas sees her mode and the draft time.
	if status, body := ada.write("PUT", fmt.Sprintf("/api/tickets/%d/draft", id), map[string]any{"body": "Half a reply"}); status != 200 {
		t.Fatalf("draft: %d %s", status, body)
	}
	ada.get(fmt.Sprintf("/api/tickets/%d/presence?mode=replying", id), &seen)
	if seen.Items == nil || len(seen.Items) != 1 || seen.Items[0].Name != "Jonas Moen" {
		t.Fatalf("Ada sees Jonas: %+v", seen)
	}
	jonas.get(viewing, &seen)
	if len(seen.Items) != 1 || seen.Items[0].Name != "Ada Lindqvist" || seen.Items[0].Mode != "replying" || seen.Items[0].DraftAt == nil || millis(string(*seen.Items[0].DraftAt)) != testNow.UnixMilli() {
		t.Fatalf("Jonas sees Ada: %+v", seen)
	}
	if status, _ := jonas.do("GET", fmt.Sprintf("/api/tickets/%d/presence?mode=dancing", id), nil, ""); status != 422 {
		t.Fatalf("bad mode: %d", status)
	}
	// 31 s later neither entry counts.
	e.s.now = func() time.Time { return testNow.Add(31 * time.Second) }
	jonas.get(viewing, &seen)
	if len(seen.Items) != 0 {
		t.Fatalf("after 31 s: %+v", seen)
	}
}

func TestDemoPresence(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	ada := e.agent()
	id, _ := collisionTicket(t, ada)
	in := map[string]any{"ticketId": id, "userId": 4, "mode": "replying", "seconds": 60}
	if status, body := ada.write("POST", "/api/demo/presence", in); status != 200 {
		t.Fatalf("demo presence: %d %s", status, body)
	}
	var seen presenceBody
	ada.get(fmt.Sprintf("/api/tickets/%d/presence?mode=viewing", id), &seen)
	if len(seen.Items) != 1 || seen.Items[0].Name != "Jonas Moen" || seen.Items[0].Mode != "replying" {
		t.Fatalf("Ada sees Jonas: %+v", seen)
	}
	// 59 s later he is still there, at 61 s he is not.
	e.s.now = func() time.Time { return testNow.Add(59 * time.Second) }
	if ada.get(fmt.Sprintf("/api/tickets/%d/presence?mode=viewing", id), &seen); len(seen.Items) != 1 {
		t.Fatalf("at 59 s: %+v", seen)
	}
	e.s.now = func() time.Time { return testNow.Add(61 * time.Second) }
	if ada.get(fmt.Sprintf("/api/tickets/%d/presence?mode=viewing", id), &seen); len(seen.Items) != 0 {
		t.Fatalf("at 61 s: %+v", seen)
	}
	for name, bad := range map[string]map[string]any{
		"mode":    {"ticketId": id, "userId": 4, "mode": "dancing"},
		"seconds": {"ticketId": id, "userId": 4, "mode": "viewing", "seconds": 9000},
	} {
		if status, body := ada.write("POST", "/api/demo/presence", bad); status != 422 || fieldsOf(t, body)[name] == "" {
			t.Fatalf("bad %s: %d %s", name, status, body)
		}
	}
	if status, _ := ada.write("POST", "/api/demo/presence", map[string]any{"ticketId": id, "userId": 9999, "mode": "viewing"}); status != 404 {
		t.Fatalf("unknown colleague: %d", status)
	}
	if status, _ := e.observer().write("POST", "/api/demo/presence", in); status != 403 {
		t.Fatalf("observer: %d", status)
	}
	if status, _ := e.observer().write("POST", "/api/demo/customer-reply", map[string]any{"ticketId": id}); status != 403 {
		t.Fatalf("observer customer reply: %d", status)
	}
}
