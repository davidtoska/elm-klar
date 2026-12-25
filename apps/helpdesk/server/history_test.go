package main

import (
	"encoding/json"
	"slices"
	"strconv"
	"strings"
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

// A reply that solves the ticket, or sets it pending, says so in the history, and so does the
// customer's answer that opens it again. A macro's changes are there once.
func TestHistorySaysWhatAReplyChanged(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	made := func() string {
		status, body := lead.write("POST", "/api/tickets", map[string]any{"subject": "Reply and move", "body": "Hi", "priority": "normal", "channel": "email", "customerId": 2, "queueId": 1, "tags": []int64{}})
		if status != 201 {
			t.Fatalf("create: %d %s", status, body)
		}
		var d Detail
		decodeInto(t, body, &d)
		return "/api/tickets/" + itoa(d.Ticket.ID)
	}
	changes := func(path, field string) (out []string) {
		var d Detail
		if status := lead.get(path, &d); status != 200 {
			t.Fatalf("read: %d", status)
		}
		for _, h := range d.History {
			var detail struct {
				Changes []klar.Change `json:"changes"`
			}
			_ = json.Unmarshal([]byte(h.Detail), &detail)
			for _, ch := range detail.Changes {
				if ch.Field == field {
					out = append(out, h.Action+" "+ch.From.(string)+">"+ch.To.(string))
				}
			}
		}
		return out
	}
	send := func(path string, body map[string]any) {
		if status, out := lead.write("POST", path, body); status != 201 && status != 200 {
			t.Fatalf("%s: %d %s", path, status, out)
		}
	}
	solved := made()
	send(solved+"/messages", map[string]any{"body": "Done.", "status": "solved", "topicId": topicID(0)})
	if got := changes(solved, "status"); !slices.Equal(got, []string{"ticket.reply new>solved"}) {
		t.Errorf("send and solve: %q", got)
	}
	if got := changes(solved, "assigneeId"); len(got) != 1 || !strings.HasPrefix(got[0], "ticket.reply >") {
		t.Errorf("who has it after the reply: %q", got)
	}
	waits := made()
	send(waits+"/messages", map[string]any{"body": "Which one?", "status": "pending", "waitingOn": "customer"})
	if got := changes(waits, "waitingOn"); !slices.Equal(got, []string{"ticket.reply >customer"}) {
		t.Errorf("send and set pending: %q", got)
	}
	id, _ := strconv.ParseInt(waits[strings.LastIndex(waits, "/")+1:], 10, 64)
	send("/api/demo/customer-reply", map[string]any{"ticketId": id})
	if got := changes(waits, "status"); !slices.Equal(got, []string{"demo.customerReply pending>open", "ticket.reply new>pending"}) {
		t.Errorf("the customer answers: %q", got)
	}
	var macro int64
	if err := e.store.db.QueryRow(`SELECT id FROM macros WHERE active=1 AND internal=0 AND id IN (SELECT macro_id FROM macro_actions WHERE kind='setStatus' AND value='solved') LIMIT 1`).Scan(&macro); err != nil {
		t.Fatal(err)
	}
	by := made()
	send(by+"/messages", map[string]any{"body": "Done.", "macroId": macro, "topicId": topicID(0)})
	if got := changes(by, "status"); len(got) != 1 {
		t.Errorf("a macro's status: %q", got)
	}
}
