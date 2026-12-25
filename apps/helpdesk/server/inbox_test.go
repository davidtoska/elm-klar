package main

import (
	"fmt"
	"strings"
	"sync"
	"testing"
	"time"
)

type inboxRow struct {
	ID             int64  `json:"id"`
	Status         string `json:"status"`
	Awaiting       string `json:"awaiting"`
	AssigneeID     *int64 `json:"assigneeId"`
	Preview        string `json:"preview"`
	HasDraft       bool   `json:"hasDraft"`
	SnoozedUntilAt *int64 `json:"snoozedUntilAt"`
	Version        int    `json:"version"`
}

// Two sessions press Take next 50 times each at once: no ticket is handed out twice, and
// every ticket handed out is assigned to the one who got it.
func TestTakeNextIsAtomic(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	a, b := e.agent(), e.agent()
	me := e.userID("agent@helpdesk.test")
	var mu sync.Mutex
	got := map[int64]int{}
	var wg sync.WaitGroup
	for _, c := range []*client{a, b} {
		wg.Add(1)
		go func(c *client, tag string) {
			defer wg.Done()
			for i := 0; i < 50; i++ {
				status, raw := c.do("POST", "/api/inbox/next", map[string]any{}, fmt.Sprintf("%s-%d", tag, i))
				if status != 200 {
					t.Errorf("take next: %d %s", status, raw)
					return
				}
				var out struct {
					Ticket *inboxRow `json:"ticket"`
				}
				decodeInto(t, raw, &out)
				if out.Ticket == nil {
					continue
				}
				mu.Lock()
				got[out.Ticket.ID]++
				mu.Unlock()
			}
		}(c, fmt.Sprintf("%p", c))
	}
	wg.Wait()
	if len(got) == 0 {
		t.Fatal("no ticket was taken")
	}
	for id, n := range got {
		if n != 1 {
			t.Fatalf("ticket %d handed out %d times", id, n)
		}
		if count(t, e, `SELECT COUNT(*) FROM tickets WHERE id=? AND assignee_id=? AND status IN ('open','pending')`, id, me) != 1 {
			t.Fatalf("ticket %d is not assigned to the taker", id)
		}
	}
	// When nothing is left the answer is 200 with no ticket.
	if left := count(t, e, `SELECT COUNT(*) FROM tickets t WHERE t.assignee_id IS NULL AND t.status IN ('new','open') AND `+myQueuesSQL, me); left == 0 {
		status, raw := a.write("POST", "/api/inbox/next", map[string]any{})
		if status != 200 || strings.TrimSpace(string(raw)) != `{"ticket":null}` {
			t.Fatalf("empty take next: %d %s", status, raw)
		}
	}
	// An observer may not take tickets.
	if status, _ := e.observer().write("POST", "/api/inbox/next", map[string]any{}); status != 403 {
		t.Fatalf("observer take next: %d", status)
	}
}

// Every view is ordered by the next due time, then id, and an unknown view is 422.
func TestInboxOrder(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	for _, view := range inboxViews {
		var p Page[inboxRow]
		if status := c.get("/api/inbox?view="+view+"&pageSize=100", &p); status != 200 {
			t.Fatalf("%s: %d", view, status)
		}
		ids := make([]any, len(p.Items))
		for i, it := range p.Items {
			ids[i] = it.ID
		}
		last := ""
		for _, id := range ids {
			var due string
			if err := e.store.db.QueryRow(`SELECT next_due_at FROM tickets WHERE id=?`, id).Scan(&due); err != nil {
				t.Fatal(err)
			}
			if due < last {
				t.Fatalf("%s: not ordered by due (%s after %s)", view, due, last)
			}
			last = due
		}
		var counts map[string]int
		c.get("/api/counts", &counts)
		if counts["inbox."+view] != p.Total {
			t.Fatalf("%s: count %d, list total %d", view, counts["inbox."+view], p.Total)
		}
	}
	if status := c.get("/api/inbox?view=everything", nil); status != 422 {
		t.Fatalf("unknown view: %d", status)
	}
}

// Needs reply holds the caller's active tickets where the customer waits, with the last
// customer message as the preview and the caller's draft marked.
func TestInboxNeedsReply(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	me := e.userID("agent@helpdesk.test")
	var p Page[inboxRow]
	c.get("/api/inbox?view=needsReply&pageSize=200", &p)
	want := count(t, e, `SELECT COUNT(*) FROM tickets t WHERE `+activeSQL+` AND t.assignee_id=? AND `+awaitingAgentSQL+` AND t.snoozed_until=''`, me)
	if p.Total != want || want == 0 {
		t.Fatalf("needs reply: total %d, database %d", p.Total, want)
	}
	for _, it := range p.Items {
		if it.Awaiting != "agent" || it.AssigneeID == nil || *it.AssigneeID != me {
			t.Fatalf("row %d: awaiting %s", it.ID, it.Awaiting)
		}
	}
	first := p.Items[0]
	if status, raw := c.write("PUT", fmt.Sprintf("/api/tickets/%d/draft", first.ID), map[string]any{"body": "Half a reply", "internal": false}); status != 200 {
		t.Fatalf("draft: %d %s", status, raw)
	}
	var again Page[inboxRow]
	c.get("/api/inbox?view=needsReply&pageSize=200", &again)
	if !again.Items[0].HasDraft || again.Items[0].ID != first.ID {
		t.Fatal("the row does not say Draft")
	}
	var body string
	if err := e.store.db.QueryRow(`SELECT body FROM messages WHERE ticket_id=? AND author_kind='customer' ORDER BY id DESC LIMIT 1`, first.ID).Scan(&body); err == nil && again.Items[0].Preview != preview(body) {
		t.Fatalf("preview %q, want %q", again.Items[0].Preview, preview(body))
	}
}

// Snooze hides a ticket from Needs reply and Mine until its time or the next customer
// message; the scheduler wakes it; bad times are refused.
func TestSnooze(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	var p Page[inboxRow]
	c.get("/api/inbox?view=needsReply&pageSize=200", &p)
	id := p.Items[0].ID
	path := fmt.Sprintf("/api/tickets/%d/snooze", id)
	ms := func(d time.Duration) int64 { return testNow.Add(d).UnixMilli() }
	if status, _ := c.write("POST", path, map[string]any{"snoozedUntilAt": ms(-time.Minute)}); status != 422 {
		t.Fatalf("past: %d", status)
	}
	if status, _ := c.write("POST", path, map[string]any{"snoozedUntilAt": ms(31 * 24 * time.Hour)}); status != 422 {
		t.Fatalf("31 days: %d", status)
	}
	if d := c.detail(id); d.SnoozedUntilAt != nil {
		t.Fatalf("snoozed before the snooze: %v", *d.SnoozedUntilAt)
	}
	if status, raw := c.write("POST", path, map[string]any{"snoozedUntilAt": ms(2 * time.Hour)}); status != 200 {
		t.Fatalf("snooze: %d %s", status, raw)
	} else if d := c.detail(id); !strings.Contains(string(raw), fmt.Sprintf(`"snoozedUntilAt":%d`, ms(2*time.Hour))) || d.SnoozedUntilAt == nil {
		t.Fatal("the ticket does not say that it is snoozed")
	}
	in := func(view string) bool {
		var q Page[inboxRow]
		c.get("/api/inbox?view="+view+"&pageSize=200", &q)
		for _, it := range q.Items {
			if it.ID == id {
				return true
			}
		}
		return false
	}
	if in("needsReply") || in("mine") || !in("snoozed") {
		t.Fatal("snoozed ticket in the wrong views")
	}
	if count(t, e, `SELECT COUNT(*) FROM ticket_events WHERE ticket_id=? AND kind='snoozed'`, id) != 1 {
		t.Fatal("no snoozed event")
	}
	// The scheduler wakes it once its time has passed.
	if err := runScheduled(e.store.db, testNow.Add(3*time.Hour)); err != nil {
		t.Fatal(err)
	}
	if count(t, e, `SELECT COUNT(*) FROM tickets WHERE id=? AND snoozed_until=''`, id) != 1 {
		t.Fatal("scheduler did not wake the ticket")
	}
	// A customer message wakes it too.
	if status, _ := c.write("POST", path, map[string]any{"snoozedUntilAt": ms(time.Hour)}); status != 200 {
		t.Fatal("snooze again")
	}
	if status, raw := c.write("POST", "/api/demo/customer-reply", map[string]any{"ticketId": id}); status != 200 {
		t.Fatalf("customer reply: %d %s", status, raw)
	}
	if count(t, e, `SELECT COUNT(*) FROM tickets WHERE id=? AND snoozed_until=''`, id) != 1 {
		t.Fatal("a customer message did not wake the ticket")
	}
	// null clears; an observer may not snooze.
	if status, _ := c.write("POST", path, map[string]any{"snoozedUntilAt": nil}); status != 200 {
		t.Fatal("clear")
	}
	if status, _ := e.observer().write("POST", path, map[string]any{"snoozedUntilAt": ms(time.Hour)}); status != 403 {
		t.Fatalf("observer snooze: %d", status)
	}
}
