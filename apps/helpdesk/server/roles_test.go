package main

import (
	"fmt"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"net/url"
	"regexp"
	"strings"
	"testing"
)

// restrictedTicket puts one ticket with a known subject in the restricted queue (6), with
// a message and an audit row that name it, the way a real one would be written.
func (e *env) restrictedTicket() {
	e.t.Helper()
	at := stamp(testNow)
	for _, q := range []string{
		`INSERT INTO tickets(id,subject,status,priority,queue_id,customer_id,channel,created_at,updated_at,first_response_due,resolution_due,org_id)
		  VALUES(7731,'ZZ-RESTRICTED-7731','open','normal',6,1,'email','` + at + `','` + at + `','` + at + `','` + at + `',(SELECT org_id FROM customers WHERE id=1))`,
		`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at) VALUES(7731,'customer',1,'Someone',0,'ZZ-RESTRICTED-7731 body','` + at + `')`,
		`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary) VALUES('` + at + `',1,'Ada','ticket.update','ticket',7731,'ZZ-RESTRICTED-7731 changed')`,
	} {
		if _, err := e.store.db.Exec(q); err != nil {
			e.t.Fatalf("%v\n%s", err, q)
		}
	}
	if err := backfillDerived(e.store.db, testNow); err != nil {
		e.t.Fatal(err)
	}
}

// openTicketIn is an open ticket of a queue, taken from the seed.
func (e *env) openTicketIn(queue int) int64 {
	e.t.Helper()
	var id int64
	// The small seed is random: a queue with no open ticket gets its newest one opened.
	if _, err := e.store.db.Exec(`UPDATE tickets SET status='open' WHERE id=(SELECT id FROM tickets WHERE queue_id=? ORDER BY (status='open') DESC, id DESC LIMIT 1)`, queue); err != nil {
		e.t.Fatal(err)
	}
	if err := e.store.db.QueryRow(`SELECT id FROM tickets WHERE queue_id=? AND status='open' ORDER BY id LIMIT 1`, queue).Scan(&id); err != nil {
		e.t.Fatalf("no open ticket in queue %d: %v", queue, err)
	}
	return id
}

// putTicket saves a ticket the way the edit form does: the current values with some changed.
func putTicket(t *testing.T, c *client, id int64, change map[string]any) (int, []byte) {
	t.Helper()
	var d struct {
		Ticket struct {
			Subject    string `json:"subject"`
			Status     string `json:"status"`
			Priority   string `json:"priority"`
			QueueID    int64  `json:"queueId"`
			AssigneeID *int64 `json:"assigneeId"`
			WaitingOn  string `json:"waitingOn"`
			Version    int    `json:"version"`
			Tags       []struct {
				ID int64 `json:"id"`
			} `json:"tags"`
		} `json:"ticket"`
	}
	if status := c.get(fmt.Sprintf("/api/tickets/%d", id), &d); status != 200 {
		t.Fatalf("read ticket %d: %d", id, status)
	}
	tags := []int64{}
	for _, g := range d.Ticket.Tags {
		tags = append(tags, g.ID)
	}
	body := map[string]any{"subject": d.Ticket.Subject, "status": d.Ticket.Status, "priority": d.Ticket.Priority, "queueId": d.Ticket.QueueID,
		"assigneeId": d.Ticket.AssigneeID, "waitingOn": d.Ticket.WaitingOn, "version": d.Ticket.Version, "tags": tags}
	for k, v := range change {
		body[k] = v
	}
	return c.write("PUT", fmt.Sprintf("/api/tickets/%d", id), body)
}

func TestRestrictedQueueNeverLeaks(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	e.restrictedTicket()
	// The queue by its name too: a macro, a rule, an SLA plan, a reason and a member of it name it.
	leak := regexp.MustCompile(`ZZ-RESTRICTED|(^|[^0-9])7731([^0-9]|$)|Security and privacy`)
	jonas := e.as("agent2@helpdesk.test", "helpdesk-agent-2")
	admin := e.admin()
	for path, body := range map[string]map[string]any{
		"/api/macros": {"name": "ZZ-RESTRICTED macro", "bodies": map[string]string{"en": "Hello."}, "queueId": 6},
		"/api/automations": {"name": "Move it", "kind": "trigger", "event": "ticket.created", "combinator": "all",
			"conditions": []map[string]any{{"field": "queue", "op": "is", "values": []string{"6"}}}, "actions": []map[string]any{{"kind": "setQueue", "value": "6"}}},
	} {
		if status, answer := admin.write("POST", path, body); status != 201 {
			t.Fatalf("%s: %d %s", path, status, answer)
		}
	}
	if _, err := e.store.db.Exec(`UPDATE sla_plans SET match_queue_id=6 WHERE id=1; UPDATE topics SET queue_id=6 WHERE id=8`); err != nil {
		t.Fatal(err)
	}
	if status, answer := admin.write("PUT", "/api/users/1", map[string]any{"name": "Ada Lindqvist", "role": "agent", "active": true, "queues": []int{1, 2}, "version": 1}); status != 200 {
		t.Fatalf("a member: %d %s", status, answer)
	}
	// The members and the administrator do see it: the walk below can find a leak.
	for name, c := range map[string]*client{"member": jonas, "admin": admin} {
		status, body := c.do("GET", "/api/tickets/7731", nil, "")
		if status != 200 || !strings.Contains(string(body), "ZZ-RESTRICTED-7731") {
			t.Fatalf("%s reads the restricted ticket: %d %.200s", name, status, body)
		}
	}
	// The assistant offers solved tickets of the same reason as sources: Jonas, a member of the
	// restricted queue, makes proposals whose sources include 7731; nobody outside reads it.
	if _, err := e.store.db.Exec(`UPDATE tickets SET status='solved',topic_id=7,resolved_at=? WHERE id=7731`, stamp(testNow)); err != nil {
		t.Fatal(err)
	}
	assistID := e.chargedTwice()
	if got := generate(t, jonas, assistID); !strings.Contains(fmt.Sprint(got.Items[0].Sources), "ZZ-RESTRICTED") {
		t.Fatalf("a member's proposals have the restricted ticket as a source: %+v", got.Items[0].Sources)
	}
	for who, c := range map[string]*client{"agent": e.agent(), "lead": e.lead(), "observer": e.observer(), "editor": e.editor()} {
		if _, body := c.do("GET", fmt.Sprintf("/api/tickets/%d/suggestions", assistID), nil, ""); leak.Match(body) {
			t.Fatalf("%s sees the restricted ticket as an assistant source: %.300s", who, body)
		}
		for _, rt := range e.s.app.Routes() {
			if rt.Method != "GET" || rt.Permission == klar.Public {
				continue
			}
			path := concretePath(rt.Pattern)
			for _, query := range []string{"", "?q=ZZ-RESTRICTED-7731&pageSize=200", "?pageSize=200"} {
				status, body := c.do("GET", path+query, nil, "")
				if leak.Match(body) {
					t.Fatalf("%s sees the restricted ticket in GET %s%s (%d): %.300s", who, path, query, status, body)
				}
			}
		}
		for _, search := range []string{"/api/search?q=ZZ-RESTRICTED", "/api/search?q=%237731", "/api/audit?q=RESTRICTED"} {
			if _, body := c.do("GET", search, nil, ""); leak.Match(body) {
				t.Fatalf("%s sees the restricted ticket in %s: %.300s", who, search, body)
			}
		}
		// A question sent as a POST: the previews of the automation wizard.
		for _, path := range []string{"/api/automations/match-count", "/api/automations/dry-run"} {
			status, body := c.write("POST", path, map[string]any{"name": "Fishing", "kind": "trigger", "event": "ticket.created", "combinator": "all",
				"conditions": []map[string]any{{"field": "subject", "op": "contains", "values": []string{"ZZ-RESTRICTED"}}}, "actions": []map[string]any{{"kind": "setPriority", "value": "high"}}})
			if leak.Match(body) || (status == 200 && !regexp.MustCompile(`"(count|total)":0\b`).Match(body)) || (who == "lead") != (status == 200) {
				t.Fatalf("%s asks POST %s about the restricted ticket: %d %.300s", who, path, status, body)
			}
		}
		// A direct address, and every write on it, answers 404.
		for _, w := range []struct {
			method, path string
			body         any
		}{
			{"GET", "/api/tickets/7731", nil}, {"PUT", "/api/tickets/7731", map[string]any{"subject": "x", "version": 1}},
			{"POST", "/api/tickets/7731/messages", map[string]any{"body": "x"}},
			{"POST", "/api/tickets/7731/macros/1", map[string]any{}}, {"POST", "/api/tickets/7731/followers", map[string]any{"userIds": []int{}}},
		} {
			var status int
			if w.method == "GET" {
				status, _ = c.do("GET", w.path, nil, "")
			} else {
				status, _ = c.write(w.method, w.path, w.body)
			}
			if status != 404 && !(who == "observer" && status == 403) {
				t.Fatalf("%s %s %s: %d, want 404", who, w.method, w.path, status)
			}
		}
	}
}

func TestNonMemberCannotChange(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	editor := e.editor() // member of queues 3 and 4 only
	outside, inside := e.openTicketIn(1), e.openTicketIn(3)
	status, body := editor.write("POST", fmt.Sprintf("/api/tickets/%d/messages", outside), map[string]any{"body": "I am not a member"})
	var p klar.Problem
	decodeInto(t, body, &p)
	if status != 403 || p.Code != "notQueueMember" || !strings.Contains(p.Message, "Billing") {
		t.Fatalf("reply outside the queues: %d %s", status, body)
	}
	if status, body = putTicket(t, editor, outside, map[string]any{"priority": "urgent"}); status != 403 {
		t.Fatalf("edit outside the queues: %d %s", status, body)
	}
	if status, body = editor.write("POST", fmt.Sprintf("/api/tickets/%d/macros/1", outside), map[string]any{}); status != 403 {
		t.Fatalf("macro outside the queues: %d %s", status, body)
	}
	if count(t, e, `SELECT COUNT(*) FROM ticket_events WHERE ticket_id=?`, outside) != 0 {
		t.Fatal("a refused change wrote events")
	}
	if status, body = editor.write("POST", fmt.Sprintf("/api/tickets/%d/messages", inside), map[string]any{"body": "I am a member"}); status != 201 {
		t.Fatalf("reply inside the queues: %d %s", status, body)
	}
	// Reading is not changing: the editor still opens the ticket of another queue.
	if status = editor.get(fmt.Sprintf("/api/tickets/%d", outside), nil); status != 200 {
		t.Fatalf("read outside the queues: %d", status)
	}
	// A lead may change any open queue's ticket (ticket.assignAny), member or not.
	if _, err := e.store.db.Exec(`DELETE FROM queue_members WHERE user_id=2 AND queue_id=1`); err != nil {
		t.Fatal(err)
	}
	if status, body = e.lead().write("POST", fmt.Sprintf("/api/tickets/%d/messages", outside), map[string]any{"body": "a lead", "internal": true}); status != 201 {
		t.Fatalf("a lead outside the queue: %d %s", status, body)
	}
	// The observer reads and writes nothing.
	if status, _ = e.observer().write("POST", fmt.Sprintf("/api/tickets/%d/messages", inside), map[string]any{"body": "x"}); status != 403 {
		t.Fatalf("the observer replies: %d", status)
	}
}

func TestAssignSelfOnly(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	ada := e.agent()
	id := e.openTicketIn(1)
	assign := func(who string, to any) (int, []byte) {
		return putTicket(t, ada, id, map[string]any{"assigneeId": to})
	}
	set := func(assignee any) {
		if _, err := e.store.db.Exec(`UPDATE tickets SET assignee_id=?, version=version+1 WHERE id=?`, assignee, id); err != nil {
			t.Fatal(err)
		}
	}
	set(nil)
	if status, body := assign("take", 1); status != 200 {
		t.Fatalf("unassigned to me: %d %s", status, body)
	}
	if status, body := assign("release", nil); status != 200 {
		t.Fatalf("me to unassigned: %d %s", status, body)
	}
	if status, body := assign("give", 4); status != 403 {
		t.Fatalf("unassigned to a colleague: %d %s", status, body)
	}
	set(4)
	if status, body := assign("steal", 1); status != 403 {
		t.Fatalf("a colleague's ticket to me: %d %s", status, body)
	}
	if status, body := assign("unassign", nil); status != 403 {
		t.Fatalf("a colleague's ticket to unassigned: %d %s", status, body)
	}
	if e.column(id, "assignee_id") != "4" {
		t.Fatalf("a refused change moved the ticket to %q", e.column(id, "assignee_id"))
	}
	// A lead may give anyone any ticket.
	if status, body := putTicket(t, e.lead(), id, map[string]any{"assigneeId": 1}); status != 200 {
		t.Fatalf("a lead assigns: %d %s", status, body)
	}
}

func TestTicketEventsWritten(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	id := e.openTicketIn(1)
	kinds := func() map[string]int {
		out := map[string]int{}
		rows, err := e.store.db.Query(`SELECT kind FROM ticket_events WHERE ticket_id=?`, id)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		for rows.Next() {
			var k string
			rows.Scan(&k)
			out[k]++
		}
		return out
	}
	if status, body := putTicket(t, lead, id, map[string]any{"priority": "urgent", "queueId": 2, "assigneeId": 2, "status": "pending", "waitingOn": "vendor", "tags": []int64{1}}); status != 200 {
		t.Fatalf("edit: %d %s", status, body)
	}
	got := kinds()
	for _, kind := range []string{"priority", "queue", "assignee", "status", "tag.add"} {
		if got[kind] == 0 {
			t.Fatalf("no %q event after the edit: %v", kind, got)
		}
	}
	var who string
	var actorID int64
	if err := e.store.db.QueryRow(`SELECT actor_name,actor_id FROM ticket_events WHERE ticket_id=? AND kind='status'`, id).Scan(&who, &actorID); err != nil || who != "Leon Berg" || actorID != 2 {
		t.Fatalf("the status event names %q (%d): %v", who, actorID, err)
	}
	// A macro's changes carry its cause.
	macroTicket := e.openTicketIn(3)
	if status, body := e.lead().write("POST", fmt.Sprintf("/api/tickets/%d/macros/3", macroTicket), map[string]any{}); status != 200 {
		t.Fatalf("macro: %d %s", status, body)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM ticket_events WHERE ticket_id=? AND cause='macro:3'`, macroTicket); n < 2 {
		t.Fatalf("%d events carry the macro's cause, want a status and a tag at least", n)
	}
	// A new ticket starts with a created event, and the scheduler's sweep writes its own.
	status, body := lead.write("POST", "/api/tickets", map[string]any{"subject": "Events for a new ticket", "body": "Hello", "priority": "normal", "channel": "phone", "queueId": 1, "customerId": 1, "tags": []int64{}})
	if status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	if count(t, e, `SELECT COUNT(*) FROM ticket_events WHERE kind='created'`) != 1 || count(t, e, `SELECT COUNT(*) FROM ticket_events WHERE kind='sla.met'`) != 1 {
		t.Fatal("a phone ticket should have one created and one sla.met event")
	}
}

func TestCounts(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	e.restrictedTicket()
	type counted map[string]int
	read := func(c *client) counted {
		var out counted
		if c.get("/api/counts", &out) != 200 {
			t.Fatal("GET /api/counts failed")
		}
		return out
	}
	total := func(c *client, query string) int {
		var page Page[Ticket]
		if c.get("/api/tickets?pageSize=1&"+query, &page) != 200 {
			t.Fatalf("list %s failed", query)
		}
		return page.Total
	}
	active := url.QueryEscape("new,open,pending")
	for name, c := range map[string]*client{"agent": e.agent(), "lead": e.lead(), "observer": e.observer(), "admin": e.admin()} {
		got := read(c)
		want := counted{
			"open":       total(c, "status="+active),
			"mine":       total(c, "assignee=me&status="+active),
			"unassigned": total(c, "assignee=none&status="+active),
			"breached":   total(c, "sla=breached"),
			"atRisk":     total(c, "sla=atRisk"),
		}
		for k, v := range want {
			if got[k] != v {
				t.Fatalf("%s: counts[%s] = %d, the list says %d", name, k, got[k], v)
			}
		}
	}
	// The restricted ticket is counted for a member and the administrator, never for others.
	jonas := e.as("agent2@helpdesk.test", "helpdesk-agent-2")
	if read(jonas)["open"] != read(e.agent())["open"]+1 || read(e.admin())["open"] != read(jonas)["open"] {
		t.Fatalf("restricted ticket counts: agent %v, member %v, admin %v", read(e.agent()), read(jonas), read(e.admin()))
	}
	// needsReply is what the awaiting rule says, over the tickets the user sees.
	want := count(t, e, `SELECT COUNT(*) FROM tickets t WHERE t.status IN ('new','open','pending') AND t.queue_id<>6 AND (t.status='new' OR t.last_customer_message_at>t.last_agent_message_at)`)
	if got := read(e.agent())["needsReply"]; got != want {
		t.Fatalf("needsReply %d, want %d", got, want)
	}
}

func TestRolesAndPermissionTable(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	var table struct {
		Roles []struct {
			Name        string   `json:"name"`
			Permissions []string `json:"permissions"`
		} `json:"roles"`
		Permissions []struct {
			Name  string   `json:"name"`
			Roles []string `json:"roles"`
		} `json:"permissions"`
	}
	if e.observer().get("/api/roles", &table) != 200 {
		t.Fatal("GET /api/roles")
	}
	if len(table.Roles) != 5 || len(table.Permissions) != 35 {
		t.Fatalf("%d roles and %d permissions, want 5 and 35", len(table.Roles), len(table.Permissions))
	}
	sizes := map[string]int{"observer": 5, "agent": 19, "editor": 22, "lead": 33, "admin": 35}
	for _, r := range table.Roles {
		if len(r.Permissions) != sizes[r.Name] {
			t.Fatalf("%s holds %d permissions, want %d", r.Name, len(r.Permissions), sizes[r.Name])
		}
	}
	// The session tells the client its permissions and its queues.
	var s struct {
		Permissions []string
		Queues      []struct{ ID int }
	}
	e.editor().get("/api/session", &s)
	if len(s.Permissions) != 22 || len(s.Queues) != 2 {
		t.Fatalf("editor session: %d permissions, %d queues", len(s.Permissions), len(s.Queues))
	}
}
