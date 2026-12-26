package main

import (
	"fmt"
	"strings"
	"testing"
)

type macroList struct{ Items []Macro }

func macroNamed(t *testing.T, c *client, name string) Macro {
	t.Helper()
	var list macroList
	c.get("/api/macros", &list)
	for _, m := range list.Items {
		if m.Name == name {
			return m
		}
	}
	t.Fatalf("no macro %q", name)
	return Macro{}
}

// nbTicket makes a ticket for a customer who writes Norwegian.
func nbTicket(t *testing.T, e *env, c *client) int64 {
	t.Helper()
	var cust int64
	if err := e.store.db.QueryRow(`SELECT id FROM customers WHERE language='nb' ORDER BY id LIMIT 1`).Scan(&cust); err != nil {
		t.Fatal(err)
	}
	status, body := c.write("POST", "/api/tickets", map[string]any{"subject": "Norsk sak", "body": "Hei, eksporten er tom.", "priority": "normal", "channel": "email", "customerId": cust, "queueId": 1})
	if status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	var d Detail
	decodeInto(t, body, &d)
	return d.Ticket.ID
}

type previewAnswer struct {
	Body     string
	Language string
	Fallback bool
}

func previewFor(t *testing.T, c *client, ticket, macro int64) previewAnswer {
	t.Helper()
	status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/macros/%d", ticket, macro), map[string]any{"preview": true})
	var p previewAnswer
	decodeInto(t, body, &p)
	if status != 200 {
		t.Fatalf("preview: %d %s", status, body)
	}
	return p
}

func TestMacroBodyByLanguage(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, lead := e.agent(), e.lead()
	nb := nbTicket(t, e, agent)
	en := newOpenTicket(t, agent, "English case")
	refund := macroNamed(t, agent, "Refund issued")
	if refund.Bodies["nb"] == "" || refund.Bodies["en"] == "" {
		t.Fatalf("the seed gives the macro both languages: %+v", refund.Bodies)
	}
	if p := previewFor(t, agent, nb, refund.ID); p.Language != "nb" || p.Fallback || !strings.HasPrefix(p.Body, "Hei ") {
		t.Fatalf("Norwegian customer: %+v", p)
	}
	if p := previewFor(t, agent, en, refund.ID); p.Language != "en" || p.Fallback || !strings.HasPrefix(p.Body, "Hi ") {
		t.Fatalf("English customer: %+v", p)
	}
	// A macro without a Norwegian body falls back to English and says so.
	status, body := lead.write("POST", "/api/macros", map[string]any{"name": "English only", "bodies": map[string]string{"en": "Hello {{customer.name}}"}})
	var made Macro
	decodeInto(t, body, &made)
	if status != 201 || made.Bodies["nb"] != "" {
		t.Fatalf("create: %d %s", status, body)
	}
	if p := previewFor(t, agent, nb, made.ID); p.Language != "en" || !p.Fallback || !strings.HasPrefix(p.Body, "Hello ") {
		t.Fatalf("fallback: %+v", p)
	}
	// Applying sends the Norwegian text (the macro solves, which needs a contact reason).
	e.store.db.Exec(`UPDATE tickets SET topic_id=7 WHERE id=?`, nb)
	if status, body = agent.write("POST", fmt.Sprintf("/api/tickets/%d/macros/%d", nb, refund.ID), map[string]any{}); status != 200 {
		t.Fatalf("apply: %d %s", status, body)
	}
	var last string
	if err := e.store.db.QueryRow(`SELECT body FROM messages WHERE ticket_id=? ORDER BY id DESC LIMIT 1`, nb).Scan(&last); err != nil || !strings.HasPrefix(last, "Hei ") {
		t.Fatalf("sent text %q %v", last, err)
	}
}

func TestUnknownPlaceholder422(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	for field, in := range map[string]map[string]any{
		"body":   {"name": "Bad one", "bodies": map[string]string{"en": "Hi {{customer.nickname}}"}},
		"bodyNb": {"name": "Bad two", "bodies": map[string]string{"en": "Hi", "nb": "Hei {{ticket.number}}"}},
	} {
		status, body := lead.write("POST", "/api/macros", in)
		if status != 422 || fieldsOf(t, body)[field] == "" {
			t.Fatalf("%s: %d %s", field, status, body)
		}
	}
	if status, body := lead.write("POST", "/api/macros/preview", map[string]any{"body": "Hi {{nope}}", "language": "en"}); status != 422 || fieldsOf(t, body)["body"] == "" {
		t.Fatalf("preview: %d %s", status, body)
	}
	status, body := lead.write("POST", "/api/macros/preview", map[string]any{"body": "Hi {{customer.firstName}} about {{ticket.subject}}", "language": "en"})
	var p previewAnswer
	decodeInto(t, body, &p)
	if status != 200 || p.Body != "Hi Kari about Charged twice for the November invoice" {
		t.Fatalf("sample preview: %d %s", status, body)
	}
	if status, _ := e.agent().write("POST", "/api/macros/preview", map[string]any{"body": "x"}); status != 403 {
		t.Fatalf("an agent previews: %d", status)
	}
}

func TestMacroActionsApplyInOrder(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, lead := e.agent(), e.lead()
	status, body := lead.write("POST", "/api/macros", map[string]any{
		"name": "Three things", "bodies": map[string]string{"en": "Done, {{customer.firstName}}."},
		"actions": []map[string]string{{"kind": "addTag", "value": "2"}, {"kind": "setPriority", "value": "urgent"}, {"kind": "assignTo", "value": "me"}},
	})
	var m Macro
	decodeInto(t, body, &m)
	if status != 201 || len(m.Actions) != 3 || m.Actions[0].Kind != "addTag" {
		t.Fatalf("create: %d %s", status, body)
	}
	id := newOpenTicket(t, agent, "Three actions")
	if status, body = agent.write("POST", fmt.Sprintf("/api/tickets/%d/macros/%d", id, m.ID), map[string]any{}); status != 200 {
		t.Fatalf("apply: %d %s", status, body)
	}
	rows, err := e.store.db.Query(`SELECT kind FROM ticket_events WHERE ticket_id=? AND cause=? AND kind IN ('tag.add','priority') ORDER BY id`, id, fmt.Sprintf("macro:%d", m.ID))
	if err != nil {
		t.Fatal(err)
	}
	var kinds []string
	for rows.Next() {
		var k string
		rows.Scan(&k)
		kinds = append(kinds, k)
	}
	rows.Close()
	if got := strings.Join(kinds, ","); got != "tag.add,priority" {
		t.Fatalf("events in order: %s", got)
	}
	var d Detail
	agent.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	tagged := false // among the tags the automations gave the new ticket
	for _, g := range d.Ticket.Tags {
		tagged = tagged || g.ID == 2
	}
	if d.Ticket.Priority != "urgent" || !tagged || d.Ticket.AssigneeID == nil {
		t.Fatalf("ticket after: %+v", d.Ticket)
	}
	if n := count(t, e, `SELECT usage_count FROM macros WHERE id=?`, m.ID); n != 1 {
		t.Fatalf("usage count %d", n)
	}
	// Reordering the actions reorders the changes.
	lead.write("PUT", fmt.Sprintf("/api/macros/%d", m.ID), map[string]any{"name": "Three things", "version": m.Version, "bodies": map[string]string{"en": "Done."},
		"actions": []map[string]string{{"kind": "setPriority", "value": "low"}, {"kind": "removeTag", "value": "2"}}})
	again := newOpenTicket(t, agent, "Two actions")
	agent.write("POST", fmt.Sprintf("/api/tickets/%d/macros/%d", again, m.ID), map[string]any{})
	agent.get(fmt.Sprintf("/api/tickets/%d", again), &d)
	if d.Ticket.Priority != "low" {
		t.Fatalf("priority %s", d.Ticket.Priority)
	}
	// A stale version is refused.
	if status, _ := lead.write("PUT", fmt.Sprintf("/api/macros/%d", m.ID), map[string]any{"name": "Three things", "version": m.Version, "bodies": map[string]string{"en": "x"}}); status != 409 {
		t.Fatalf("stale version: %d", status)
	}
}

func TestMacroDeleteInUse(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	_, body := lead.write("POST", "/api/macros", map[string]any{"name": "Auto reply", "bodies": map[string]string{"en": "Hello"}})
	var m Macro
	decodeInto(t, body, &m)
	res, err := e.store.db.Exec(`INSERT INTO automations(name,kind,event) VALUES('Uses the macro','trigger','ticket.created')`)
	if err != nil {
		t.Fatal(err)
	}
	aid, _ := res.LastInsertId()
	if _, err = e.store.db.Exec(`INSERT INTO automation_actions(automation_id,position,kind,value) VALUES(?,0,'sendReply',?)`, aid, fmt.Sprint(m.ID)); err != nil {
		t.Fatal(err)
	}
	path := fmt.Sprintf("/api/macros/%d", m.ID)
	status, body := lead.write("DELETE", path, nil)
	if status != 409 || !strings.Contains(string(body), "inUse") {
		t.Fatalf("delete in use: %d %s", status, body)
	}
	e.store.db.Exec(`DELETE FROM automation_actions WHERE automation_id=?`, aid)
	if status, _ = lead.write("DELETE", path, nil); status != 204 {
		t.Fatalf("delete free: %d", status)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM macro_bodies WHERE macro_id=?`, m.ID); n != 0 {
		t.Fatalf("bodies stay: %d", n)
	}
}

// A macro for a restricted queue tells of the queue: for a person who may not know of the queue
// it does not exist, neither in the lists nor by its address (helpdesk-g2-1).
func TestMacroOfRestrictedQueueIsHidden(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin, lead := e.admin(), e.lead()
	status, body := admin.write("POST", "/api/macros", map[string]any{"name": "Breach notice", "bodies": map[string]string{"en": "ZZ-LOCKED your account."}, "actions": []MacroAction{}, "queueId": 6})
	if status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	secret := macroNamed(t, admin, "Breach notice")
	jonas := e.as("agent2@helpdesk.test", "helpdesk-agent-2")
	if m := macroNamed(t, jonas, "Breach notice"); m.Queue != "Security and privacy" {
		t.Fatalf("a member of the queue sees the macro with its queue: %+v", m)
	}
	path := fmt.Sprintf("/api/macros/%d", secret.ID)
	leak := func(body []byte) bool {
		return strings.Contains(string(body), "Security and privacy") || strings.Contains(string(body), "Breach notice") || strings.Contains(string(body), "ZZ-LOCKED")
	}
	ticket := e.openTicketIn(1)
	for who, c := range map[string]*client{"agent": e.agent(), "editor": e.editor(), "lead": lead, "observer": e.observer()} {
		for _, get := range []string{"/api/macros", "/api/audit?pageSize=200", "/api/audit/export.csv", "/api/search?q=Breach"} {
			if _, body := c.do("GET", get, nil, ""); leak(body) {
				t.Errorf("%s reads the macro in %s: %.300s", who, get, body)
			}
		}
		if who == "observer" {
			continue
		}
		for _, w := range []struct {
			method, path string
			body         any
		}{
			{"POST", fmt.Sprintf("/api/tickets/%d/macros/%d", ticket, secret.ID), map[string]any{"preview": true}},
			{"POST", fmt.Sprintf("/api/tickets/%d/messages", ticket), map[string]any{"body": "x", "macroId": secret.ID}},
			{"PUT", path, map[string]any{"name": "Mine now", "bodies": secret.Bodies, "actions": []MacroAction{}, "version": secret.Version}},
			{"DELETE", path, nil},
		} {
			status, body := c.write(w.method, w.path, w.body)
			if leak(body) || (status != 404 && status != 403) || (who == "lead" && status != 404) {
				t.Errorf("%s %s %s: %d %.300s", who, w.method, w.path, status, body)
			}
		}
	}
	// Nor can the lead put a macro, a rule or an SLA plan on the queue: the answer would tell of it.
	reply := []map[string]any{{"kind": "sendReply", "value": fmt.Sprint(secret.ID)}}
	rule := map[string]any{"name": "Send it", "kind": "trigger", "event": "ticket.created", "combinator": "all", "actions": reply,
		"conditions": []map[string]any{{"field": "status", "op": "is", "values": []string{"open"}}}}
	if status, body = lead.write("POST", "/api/macros", map[string]any{"name": "For them", "bodies": map[string]string{"en": "Hello."}, "queueId": 6}); status != 422 {
		t.Errorf("the lead makes a macro for the queue: %d %s", status, body)
	}
	if status, body = lead.write("POST", "/api/automations", rule); status != 422 {
		t.Errorf("the lead makes a rule with the macro: %d %s", status, body)
	}
	if status, body = lead.write("POST", "/api/automations/dry-run", rule); status != 200 || leak(body) || !strings.Contains(string(body), "a macro that is not in your list") {
		t.Errorf("the dry run shows the text of the macro: %d %.400s", status, body)
	}
	// A rule that has it keeps it when the lead edits something else.
	status, body = admin.write("POST", "/api/automations", rule)
	var made Automation
	decodeInto(t, body, &made)
	if status != 201 {
		t.Fatalf("the administrator makes the rule: %d %s", status, body)
	}
	rule["name"], rule["version"] = "Send it always", made.Version
	if status, body = lead.write("PUT", fmt.Sprintf("/api/automations/%d", made.ID), rule); status != 200 || leak(body) {
		t.Errorf("the lead renames the rule: %d %s", status, body)
	}
	// The administrator still has all of it.
	if status, body = admin.write("PUT", path, map[string]any{"name": "Breach notice", "bodies": secret.Bodies, "actions": []MacroAction{}, "queueId": 6, "active": false, "version": secret.Version}); status != 200 {
		t.Errorf("the administrator saves the macro: %d %s", status, body)
	}
}

// The assistant works on without its usual macro when that belongs to a queue the person may not see.
func TestAssistWithoutHiddenMacro(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.chargedTwice()
	if _, err := e.store.db.Exec(`UPDATE macros SET queue_id=6`); err != nil {
		t.Fatal(err)
	}
	for _, item := range generate(t, e.agent(), id).Items {
		if item.Kind == "reply" {
			t.Errorf("the assistant proposes a macro of a hidden queue: %+v", item)
		}
	}
}
