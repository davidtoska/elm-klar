package main

import (
	"fmt"
	"strings"
	"testing"
)

type topicAnswer struct {
	Items []topicRow `json:"items"`
}

func (a topicAnswer) named(t *testing.T, name string) topicRow {
	t.Helper()
	for _, row := range a.Items {
		if row.Name == name {
			return row
		}
	}
	t.Fatalf("no contact reason %q", name)
	return topicRow{}
}

func topicBody(row topicRow, change map[string]any) map[string]any {
	body := map[string]any{"parentId": row.ParentID, "name": row.Name, "nameNb": row.NameNb, "queueId": row.QueueID, "words": row.Words, "archived": row.Archived, "version": row.Version}
	for k, v := range change {
		body[k] = v
	}
	return body
}

func TestTopicWrites(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	editor, agent := e.editor(), e.agent()
	save := func(method, path string, body map[string]any, want int) topicRow {
		t.Helper()
		status, raw := editor.write(method, path, body)
		if status != want {
			t.Fatalf("%s %s %v: %d %s, want %d", method, path, body, status, raw, want)
		}
		var row topicRow
		if status < 300 {
			decodeInto(t, raw, &row)
		}
		return row
	}
	area := save("POST", "/api/topics", map[string]any{"parentId": nil, "name": "Hardware", "nameNb": "Maskinvare", "queueId": 1, "words": []string{"ignored"}}, 201)
	if area.ParentID != nil || area.QueueID != nil || len(area.Words) != 0 || !area.Offered || area.Position != 7 {
		t.Fatalf("area: %+v", area)
	}
	reason := save("POST", "/api/topics", map[string]any{"parentId": area.ID, "name": "Card reader is dead", "nameNb": "Kortleseren er død", "queueId": 2, "words": []string{" Card  Reader ", "card reader", "kortleser"}}, 201)
	if *reason.ParentID != area.ID || *reason.QueueID != 2 || strings.Join(reason.Words, "|") != "card reader|kortleser" || *reason.Uses != 0 {
		t.Fatalf("reason: %+v", reason)
	}
	path := fmt.Sprintf("/api/topics/%d", reason.ID)
	for name, bad := range map[string]struct {
		change map[string]any
		field  string
	}{
		"short name":       {map[string]any{"name": "x"}, "name"},
		"no norwegian":     {map[string]any{"nameNb": " "}, "nameNb"},
		"unknown area":     {map[string]any{"parentId": 9999}, "parentId"},
		"a reason as area": {map[string]any{"parentId": 7}, "parentId"},
		"becomes an area":  {map[string]any{"parentId": nil}, "parentId"},
		"unknown queue":    {map[string]any{"queueId": 9999}, "queueId"},
		"two letter word":  {map[string]any{"words": []string{"ab"}}, "words"},
	} {
		status, raw := editor.write("PUT", path, topicBody(reason, bad.change))
		if status != 422 || fieldsOf(t, raw)[bad.field] == "" {
			t.Errorf("%s: %d %s", name, status, raw)
		}
	}
	if status, raw := editor.write("POST", "/api/topics", map[string]any{"parentId": area.ID, "name": "card reader is DEAD", "nameNb": "En annen", "words": []string{}}); status != 422 || fieldsOf(t, raw)["name"] == "" {
		t.Fatalf("the same name twice in an area: %d %s", status, raw)
	}
	save("PUT", path, topicBody(reason, map[string]any{"version": 0}), 409)
	save("PUT", "/api/topics/9999", topicBody(reason, nil), 404)
	for name, status := range map[string]int{"create": first(agent.write("POST", "/api/topics", map[string]any{"name": "Mine", "nameNb": "Min"})), "change": first(agent.write("PUT", path, topicBody(reason, nil)))} {
		if status != 403 {
			t.Errorf("an agent may %s: %d", name, status)
		}
	}

	// On a ticket: the reason can be chosen, and stays when it is archived.
	ticket := e.openTicketIn(2)
	put := func(topic any) (int, []byte) {
		var d struct{ Ticket Ticket }
		if status := e.lead().get(fmt.Sprintf("/api/tickets/%d", ticket), &d); status != 200 {
			t.Fatalf("ticket: %d", status)
		}
		return e.lead().write("PUT", fmt.Sprintf("/api/tickets/%d", ticket), map[string]any{"subject": d.Ticket.Subject, "status": d.Ticket.Status, "priority": d.Ticket.Priority, "queueId": d.Ticket.QueueID,
			"assigneeId": d.Ticket.AssigneeID, "waitingOn": d.Ticket.WaitingOn, "tags": []int64{}, "topicId": topic, "version": d.Ticket.Version})
	}
	if status, raw := put(reason.ID); status != 200 {
		t.Fatalf("choose the new reason: %d %s", status, raw)
	}
	reason = save("PUT", path, topicBody(reason, map[string]any{"archived": true, "name": "Card reader is broken"}), 200)
	if reason.Offered || *reason.Uses != 1 {
		t.Fatalf("archived: %+v", reason)
	}
	if status, raw := put(reason.ID); status != 200 {
		t.Fatalf("a ticket keeps its archived reason: %d %s", status, raw)
	}
	if status, raw := put(7); status != 200 {
		t.Fatalf("another reason: %d %s", status, raw)
	}
	if status, raw := put(reason.ID); status != 422 || fieldsOf(t, raw)["topic"] == "" {
		t.Fatalf("back to the archived one: %d %s", status, raw)
	}
	if status, raw := e.lead().write("POST", fmt.Sprintf("/api/tickets/%d/messages", ticket), map[string]any{"body": "Done.", "status": "solved", "topicId": reason.ID}); status != 422 {
		t.Fatalf("solve with the archived one: %d %s", status, raw)
	}

	// An archived area takes its reasons with it, and gives them back.
	reason = save("PUT", path, topicBody(reason, map[string]any{"archived": false}), 200)
	area = save("PUT", fmt.Sprintf("/api/topics/%d", area.ID), topicBody(area, map[string]any{"archived": true}), 200)
	var list topicAnswer
	agent.get("/api/topics?all=1", &list)
	if row := list.named(t, "Card reader is broken"); row.Offered || row.Archived || row.Uses != nil {
		t.Fatalf("a reason in an archived area, as an agent reads it: %+v", row)
	}
	save("PUT", fmt.Sprintf("/api/topics/%d", area.ID), topicBody(area, map[string]any{"archived": false}), 200)
	editor.get("/api/topics?all=1", &list)
	if row := list.named(t, "Card reader is broken"); !row.Offered || row.Uses == nil {
		t.Fatalf("the area is back: %+v", row)
	}
	for action, want := range map[string]int{"topic.create": 2, "topic.archive": 2, "topic.restore": 2} {
		if n := count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action=?`, action); n != want {
			t.Errorf("%s: %d audit rows, want %d", action, n, want)
		}
	}
}

func first(status int, _ []byte) int { return status }

// A desk without demo data: the assistant works from the desk's own reasons, words and
// queues, and never from the numbers of the demo.
func TestAssistantReadsTheDesksOwnReasons(t *testing.T) {
	t.Parallel()
	e, admin, _ := staffDesk(t)
	made := func(path string, body map[string]any) int64 {
		t.Helper()
		status, raw := admin.write("POST", path, body)
		if status != 201 {
			t.Fatalf("POST %s: %d %s", path, status, raw)
		}
		var row struct{ ID int64 }
		decodeInto(t, raw, &row)
		return row.ID
	}
	money := made("/api/queues", map[string]any{"name": "Money", "description": "Invoices"})
	org := made("/api/organisations", map[string]any{"name": "Fjord AS", "domain": "fjord.example", "plan": "business", "mrrMinor": 0})
	customer := made("/api/customers", map[string]any{"name": "Liv Dahl", "email": "liv@fjord.example", "orgId": org, "language": "en"})
	var list topicAnswer
	admin.get("/api/topics?all=1", &list)
	invoice := list.named(t, "Question about an invoice")
	if len(invoice.Words) == 0 {
		t.Fatal("the starter reasons have no words")
	}
	if status, raw := admin.write("PUT", fmt.Sprintf("/api/topics/%d", invoice.ID), topicBody(invoice, map[string]any{"queueId": money})); status != 200 {
		t.Fatalf("queue of the reason: %d %s", status, raw)
	}
	made("/api/tickets", map[string]any{"subject": "Charged twice", "body": "The invoice is wrong.", "priority": "normal", "channel": "email", "customerId": customer, "queueId": 1})
	ticket := int64(count(t, e, `SELECT MAX(id) FROM tickets`))
	answer := generate(t, admin, ticket)
	got := byKind(answer)
	if got["topic"].Value != topicValue(invoice.ID) || got["queue"].Value != topicValue(money) || len(got) != 2 {
		t.Fatalf("proposals: %+v", answer.Items)
	}
	if answer.Hint != "Question about an invoice · Money · normal" {
		t.Fatalf("hint %q", answer.Hint)
	}
	var decisions []map[string]any
	for _, p := range answer.Items {
		decisions = append(decisions, map[string]any{"id": p.ID, "revision": p.Revision, "approved": true})
	}
	if status, raw := decide(admin, ticket, decisions...); status != 200 {
		t.Fatalf("approve: %d %s", status, raw)
	}
	if count(t, e, `SELECT COUNT(*) FROM tickets WHERE id=? AND topic_id=? AND queue_id=?`, ticket, invoice.ID, money) != 1 {
		t.Fatal("the approved proposals are not on the ticket")
	}

	// The desk cannot be left without a reason to choose.
	admin.get("/api/topics?all=1", &list)
	refused := 0
	for _, row := range list.Items {
		if row.ParentID != nil {
			continue
		}
		status, raw := admin.write("PUT", fmt.Sprintf("/api/topics/%d", row.ID), topicBody(row, map[string]any{"archived": true}))
		if status == 422 && fieldsOf(t, raw)["archived"] != "" {
			refused++
		} else if status != 200 {
			t.Fatalf("archive %s: %d %s", row.Name, status, raw)
		}
	}
	if refused != 1 {
		t.Fatalf("%d areas were refused, want the last one only", refused)
	}
}
