package main

import (
	"fmt"
	"strings"
	"testing"
)

// oldSystemLines takes the Norwegian text of the app's own lines away and lets the migration
// that added it write it again, as in a database from before it.
func oldSystemLines(t *testing.T, e *env) {
	t.Helper()
	if _, err := e.store.db.Exec(`UPDATE messages SET body_nb=''`); err != nil {
		t.Fatal(err)
	}
	_, updates, ok := strings.Cut(migrations[30].SQL, "DEFAULT '';")
	if !ok {
		t.Fatal("migration 31 is another one")
	}
	if _, err := e.store.db.Exec(updates); err != nil {
		t.Fatal(err)
	}
}

// fixturePair returns the two tickets of the demo duplicate pair, oldest first.
func fixturePair(t *testing.T, e *env) (int64, int64) {
	t.Helper()
	rows, err := e.store.db.Query(`SELECT id FROM tickets WHERE subject=? ORDER BY created_at,id`, fixExportPair)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var ids []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			t.Fatal(err)
		}
		ids = append(ids, id)
	}
	if len(ids) != 2 {
		t.Fatalf("the fixture pair has %d tickets", len(ids))
	}
	return ids[0], ids[1]
}

func TestPossibleDuplicate(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	first, second := fixturePair(t, e)
	var d Detail
	c.get(fmt.Sprintf("/api/tickets/%d", second), &d)
	if d.Ticket.MergedIntoID != nil || d.PossibleDuplicate == nil || d.PossibleDuplicate.ID != first || d.PossibleDuplicate.Minutes != 25 || !d.PossibleDuplicate.Earlier {
		t.Fatalf("the later ticket names the earlier one 25 minutes before: %+v", d.PossibleDuplicate)
	}
	c.get(fmt.Sprintf("/api/tickets/%d", first), &d)
	if d.PossibleDuplicate == nil || d.PossibleDuplicate.ID != second || d.PossibleDuplicate.Earlier {
		t.Fatalf("the earlier ticket names the later one: %+v", d.PossibleDuplicate)
	}
	// Outside two hours there is no hint.
	if _, err := e.store.db.Exec(`UPDATE tickets SET created_at='2026-11-01T08:00:00.000Z' WHERE id=?`, first); err != nil {
		t.Fatal(err)
	}
	c.get(fmt.Sprintf("/api/tickets/%d", second), &d)
	if d.PossibleDuplicate != nil {
		t.Fatalf("far apart, no hint: %+v", d.PossibleDuplicate)
	}
}

func TestMergeMovesMessages(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	first, second := fixturePair(t, e)
	before := count(t, e, `SELECT COUNT(*) FROM messages WHERE ticket_id IN (?,?)`, first, second)
	status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/merge", second), map[string]any{"targetId": first})
	if status != 200 {
		t.Fatalf("merge: %d %s", status, body)
	}
	var d Detail
	decodeInto(t, body, &d)
	if d.Ticket.ID != first || len(d.Messages) != before+2-1 && len(d.Messages) < before {
		t.Fatalf("the target holds both threads: %d messages, was %d", len(d.Messages), before)
	}
	for i := 1; i < len(d.Messages); i++ {
		if d.Messages[i].CreatedAt < d.Messages[i-1].CreatedAt {
			t.Fatal("messages are ordered by time")
		}
	}
	if n := count(t, e, `SELECT COUNT(*) FROM messages WHERE ticket_id=? AND original_ticket_id=?`, first, second); n != 1 {
		t.Fatalf("the moved message remembers its ticket: %d", n)
	}
	var src Detail
	c.get(fmt.Sprintf("/api/tickets/%d", second), &src)
	if src.Ticket.Status != "closed" || src.Ticket.MergedIntoID == nil || *src.Ticket.MergedIntoID != first {
		t.Fatalf("source closed and linked: %+v", src.Ticket.MergedIntoID)
	}
	if src.PossibleDuplicate != nil || d.PossibleDuplicate != nil {
		t.Fatal("no hint after the merge")
	}
	if len(src.Messages) != 1 || src.Messages[0].AuthorKind != "system" {
		t.Fatalf("the source keeps one system message: %d", len(src.Messages))
	}
	if m := src.Messages[0]; m.Body != fmt.Sprintf("This ticket was merged into #%d by Leon Berg.", first) || m.BodyNb != fmt.Sprintf("Denne saken ble slått sammen med #%d av Leon Berg.", first) {
		t.Fatalf("the line in both languages: %q %q", m.Body, m.BodyNb)
	}
	if m := d.Messages[len(d.Messages)-1]; !strings.HasPrefix(m.BodyNb, fmt.Sprintf("Sak #%d ble slått sammen med denne saken av ", second)) {
		t.Fatalf("the target's line in Norwegian: %q", m.BodyNb)
	}
	oldSystemLines(t, e)
	for _, was := range []Message{src.Messages[0], d.Messages[len(d.Messages)-1]} {
		var nb string
		if err := e.store.db.QueryRow(`SELECT body_nb FROM messages WHERE id=?`, was.ID).Scan(&nb); err != nil || nb != was.BodyNb {
			t.Fatalf("an older line in Norwegian: %q, want %q (%v)", nb, was.BodyNb, err)
		}
	}
	if n := count(t, e, `SELECT COUNT(*) FROM ticket_events WHERE kind='merged' AND ticket_id IN (?,?)`, first, second); n != 2 {
		t.Fatalf("a merged event on both: %d", n)
	}
}

func TestMergeRefusals(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	first, second := fixturePair(t, e)
	path := func(id int64) string { return fmt.Sprintf("/api/tickets/%d/merge", id) }
	if status, _ := e.agent().write("POST", path(second), map[string]any{"targetId": first}); status != 403 {
		t.Fatalf("an agent cannot merge: %d", status)
	}
	if status, _ := lead.write("POST", path(second), map[string]any{"targetId": second}); status != 409 {
		t.Fatalf("the same ticket: %d", status)
	}
	var other int64
	if err := e.store.db.QueryRow(`SELECT id FROM tickets WHERE customer_id<>(SELECT customer_id FROM tickets WHERE id=?) AND status IN ('new','open') AND merged_into_id IS NULL ORDER BY id LIMIT 1`, first).Scan(&other); err != nil {
		t.Fatal(err)
	}
	status, body := lead.write("POST", path(second), map[string]any{"targetId": other})
	if status != 409 || problemCode(t, body) != "differentCustomer" {
		t.Fatalf("different customers: %d %s", status, body)
	}
	var closed int64
	if err := e.store.db.QueryRow(`SELECT id FROM tickets WHERE status='closed' AND merged_into_id IS NULL AND queue_id IN (SELECT id FROM queues WHERE restricted=0) ORDER BY id LIMIT 1`).Scan(&closed); err != nil {
		t.Fatal(err)
	}
	status, body = lead.write("POST", path(second), map[string]any{"targetId": closed, "confirmDifferentCustomer": true})
	if status != 409 || problemCode(t, body) != "targetClosed" {
		t.Fatalf("a closed target: %d %s", status, body)
	}
	if status, _ = lead.write("POST", path(second), map[string]any{"targetId": other, "confirmDifferentCustomer": true}); status != 200 {
		t.Fatalf("confirmed across customers: %d", status)
	}
	status, body = lead.write("POST", path(second), map[string]any{"targetId": first})
	if status != 409 || problemCode(t, body) != "merged" {
		t.Fatalf("a merged source: %d %s", status, body)
	}
	status, body = lead.write("POST", path(first), map[string]any{"targetId": second})
	if status != 409 || problemCode(t, body) != "targetClosed" {
		t.Fatalf("a merged target: %d %s", status, body)
	}
}

func problemCode(t *testing.T, raw []byte) string {
	t.Helper()
	var p struct {
		Code   string            `json:"code"`
		Fields map[string]string `json:"fields"`
	}
	decodeInto(t, raw, &p)
	return p.Code
}

func TestMergedTicketRefusesWrites(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	first, second := fixturePair(t, e)
	if status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/merge", second), map[string]any{"targetId": first}); status != 200 {
		t.Fatalf("merge: %d %s", status, body)
	}
	var d Detail
	c.get(fmt.Sprintf("/api/tickets/%d", second), &d)
	for name, call := range map[string]func() (int, []byte){
		"reply": func() (int, []byte) {
			return c.write("POST", fmt.Sprintf("/api/tickets/%d/messages", second), map[string]any{"body": "Hello"})
		},
		"update": func() (int, []byte) {
			return c.write("PUT", fmt.Sprintf("/api/tickets/%d", second), map[string]any{"subject": "Changed", "status": "open", "priority": "normal", "queueId": d.Ticket.QueueID, "version": d.Ticket.Version})
		},
		"snooze": func() (int, []byte) {
			return c.write("POST", fmt.Sprintf("/api/tickets/%d/snooze", second), map[string]any{"snoozedUntilAt": 1796000000000})
		},
		"followers": func() (int, []byte) {
			return c.write("POST", fmt.Sprintf("/api/tickets/%d/followers", second), map[string]any{"userIds": []int64{}})
		},
		"draft": func() (int, []byte) {
			return c.write("PUT", fmt.Sprintf("/api/tickets/%d/draft", second), map[string]any{"body": "x"})
		},
	} {
		status, body := call()
		if status != 409 || problemCode(t, body) != "merged" || fieldsOf(t, body)["mergedInto"] != fmt.Sprint(first) {
			t.Fatalf("%s on a merged ticket: %d %s", name, status, body)
		}
	}
	if d.Allowed["reply"].OK {
		t.Fatal("the merged ticket allows no reply")
	}
}
