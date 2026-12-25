package main

import (
	"encoding/json"
	"testing"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The creation is the oldest line, also when the rules changed the ticket in the same moment.
func TestHistoryStartsWithTheCreation(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	var customer int64
	if err := e.store.db.QueryRow(`SELECT c.id FROM customers c JOIN organisations o ON o.id=c.org_id WHERE o.plan='enterprise' AND c.language='nb' LIMIT 1`).Scan(&customer); err != nil {
		t.Fatal(err)
	}
	status, body := e.lead().write("POST", "/api/tickets", map[string]any{"subject": "Rekkefølgen", "body": "Hei", "priority": "normal", "channel": "email", "customerId": customer, "queueId": 1, "tags": []int64{}})
	if status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	var d Detail
	decodeInto(t, body, &d)
	if len(d.History) < 2 {
		t.Fatalf("no rule changed the ticket: %+v", d.History)
	}
	if last := d.History[len(d.History)-1]; last.Action != "ticket.create" {
		t.Fatalf("the oldest line is %+v", last)
	}
}

// Every change in the demo data says what it changed, happened while the ticket existed, and
// the last one of a field ends in what the ticket has.
func TestSeededHistoryFitsTheTickets(t *testing.T) {
	t.Parallel()
	s := seededStore(t, smallSeed)
	rows, err := s.db.Query(`SELECT a.at,a.detail,t.id,t.created_at,t.updated_at,t.status,t.priority,COALESCE(t.assignee_id,0)
	  FROM klar_audit a JOIN tickets t ON t.id=a.entity_id WHERE a.entity='ticket' AND a.action='ticket.update'`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	n := 0
	for rows.Next() {
		var at, raw, created, updated, status, priority, assignee string
		var id int64
		if err = rows.Scan(&at, &raw, &id, &created, &updated, &status, &priority, &assignee); err != nil {
			t.Fatal(err)
		}
		n++
		var d struct {
			Changes []klar.Change `json:"changes"`
		}
		if err = json.Unmarshal([]byte(raw), &d); err != nil || len(d.Changes) != 1 {
			t.Fatalf("ticket %d: a change without what changed: %s", id, raw)
		}
		if at < created || at > updated {
			t.Errorf("ticket %d: changed %s, but it lived from %s to %s", id, at, created, updated)
		}
		if status == "closed" {
			status = "solved" // it closes by itself after that
		}
		if want := map[string]string{"status": status, "priority": priority, "assigneeId": assignee}[d.Changes[0].Field]; d.Changes[0].To != want {
			t.Errorf("ticket %d: %+v, but the ticket has %q", id, d.Changes[0], want)
		}
	}
	if n < 100 {
		t.Fatalf("%d changes", n)
	}
}
