package main

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"
)

// Who may be given a ticket: a person whose role changes tickets and who works in the queue.
func TestAssigneeMustWorkInTheQueue(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin, lead := e.admin(), e.lead()
	ada, oda, vidar, eirin, jonas := e.userID("agent@helpdesk.test"), e.userID("observer@helpdesk.test"), e.userID("vidar.wold@helpdesk.test"), e.userID("editor@helpdesk.test"), e.userID("agent2@helpdesk.test")
	open, secret := e.openTicketIn(1), e.openTicketIn(6)
	for name, c := range map[string]struct {
		ticket, who int64
		status      int
	}{
		"an observer":                          {open, oda, 422},
		"a deactivated agent":                  {open, vidar, 422},
		"an editor outside the queue":          {open, eirin, 422},
		"a non-member of a restricted queue":   {secret, ada, 422},
		"a member of the restricted queue":     {secret, jonas, 200},
		"an agent of the queue":                {open, ada, 200},
		"a lead who is outside the restricted": {secret, e.userID("lead@helpdesk.test"), 422},
	} {
		status, body := putTicket(t, admin, c.ticket, map[string]any{"assigneeId": c.who})
		if status != c.status || status == 422 && fieldsOf(t, body)["assigneeId"] == "" {
			t.Errorf("%s: %d %s", name, status, body)
		}
	}
	if n := count(t, e, `SELECT COUNT(*) FROM notifications WHERE user_id=? AND ticket_id=?`, ada, secret); n != 0 {
		t.Fatalf("Ada has %d notices about a ticket she may not see", n)
	}
	// The same rule on the new ticket form and in a bulk change.
	status, body := lead.write("POST", "/api/tickets", map[string]any{"subject": "For the observer", "body": "Hello there.", "priority": "normal", "channel": "web", "customerId": 5, "queueId": 1, "assigneeId": oda})
	if status != 422 || fieldsOf(t, body)["assigneeId"] == "" {
		t.Fatalf("a new ticket for the observer: %d %s", status, body)
	}
	status, body = lead.write("POST", "/api/tickets/bulk", map[string]any{"ids": []int64{open}, "action": "assign", "assigneeId": oda})
	if status != 200 || !strings.Contains(string(body), "cannot take tickets") {
		t.Fatalf("a bulk change to the observer: %d %s", status, body)
	}
	if e.column(open, "assignee_id") != fmt.Sprint(ada) {
		t.Fatalf("the ticket went to %s", e.column(open, "assignee_id"))
	}
	// The list the client offers agrees with the rule.
	var people struct {
		Items []listedUser `json:"items"`
	}
	lead.get("/api/users", &people)
	for _, p := range people.Items {
		works := false
		for _, q := range p.WorkQueues {
			works = works || q == 1
			if q == 6 {
				t.Fatalf("the lead learns of the restricted queue through %s", p.Name)
			}
		}
		if works != mayTake(e.store.db, p.ID, 1) {
			t.Fatalf("%s: offered %v, allowed %v", p.Name, works, !works)
		}
	}
}

// A ticket that moves to a queue its assignee does not work in is nobody's, and the person
// hears nothing more about it.
func TestMoveReleasesAssignee(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin, ada := e.admin(), e.userID("agent@helpdesk.test")
	id := e.openTicketIn(1)
	if status, body := putTicket(t, admin, id, map[string]any{"assigneeId": ada}); status != 200 {
		t.Fatalf("assign: %d %s", status, body)
	}
	notices := func(c *client) string {
		var list struct {
			Items  []Notification `json:"items"`
			Unread int            `json:"unread"`
		}
		c.get("/api/notifications?limit=100", &list)
		for _, n := range list.Items {
			if n.TicketID != nil && *n.TicketID == id {
				return n.Title
			}
		}
		return ""
	}
	if notices(e.agent()) == "" {
		t.Fatal("Ada was not told about her new ticket")
	}
	if status, body := putTicket(t, admin, id, map[string]any{"queueId": 6}); status != 200 {
		t.Fatalf("move: %d %s", status, body)
	}
	if got := e.column(id, "assignee_id"); got != "" {
		t.Fatalf("still with %s after the move", got)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM ticket_events WHERE ticket_id=? AND kind='assignee' AND to_value='none'`, id); n != 1 {
		t.Fatalf("%d events of the release", n)
	}
	if title := notices(e.agent()); title != "" {
		t.Fatalf("an old notice still shows %q", title)
	}
	if err := notify(e.store.db, testNow, &ada, "assigned", id, "secret", ""); err != nil || count(t, e, `SELECT COUNT(*) FROM notifications WHERE title='secret'`) != 0 {
		t.Fatalf("a notice about a hidden ticket was written (%v)", err)
	}
	if status, body := admin.write("POST", fmt.Sprintf("/api/tickets/%d/followers", id), map[string]any{"userIds": []int64{ada}}); status != 422 {
		t.Fatalf("a follower who may not see the ticket: %d %s", status, body)
	}
}

func TestLosingTheQueueReturnsTickets(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin, jonas := e.admin(), e.userID("agent2@helpdesk.test")
	secret, open := e.openTicketIn(6), e.openTicketIn(1)
	for _, id := range []int64{secret, open} {
		if status, body := putTicket(t, admin, id, map[string]any{"assigneeId": jonas}); status != 200 {
			t.Fatalf("assign: %d %s", status, body)
		}
	}
	var version int
	_ = e.store.db.QueryRow(`SELECT version FROM queues WHERE id=6`).Scan(&version)
	if status, body := admin.write("PUT", "/api/queues/6/members", map[string]any{"userIds": []int64{e.userID("admin@helpdesk.test")}, "version": version}); status != 200 {
		t.Fatalf("members: %d %s", status, body)
	}
	if e.column(secret, "assignee_id") != "" || e.column(open, "assignee_id") != fmt.Sprint(jonas) {
		t.Fatalf("after leaving the queue: restricted with %q, open with %q", e.column(secret, "assignee_id"), e.column(open, "assignee_id"))
	}
	var u UserRow
	admin.get(fmt.Sprintf("/api/users/%d", jonas), &u)
	if status, body := admin.write("PUT", fmt.Sprintf("/api/users/%d", jonas), map[string]any{"name": u.Name, "role": "observer", "version": u.Version}); status != 200 {
		t.Fatalf("observer: %d %s", status, body)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM tickets WHERE assignee_id=? AND `+strings.ReplaceAll(activeSQL, "t.", ""), jonas); n != 0 {
		t.Fatalf("the new observer still has %d tickets", n)
	}
}

// A closed ticket takes no change but a team lead's reopening, and the page is told so.
func TestClosedTicketIsReadOnly(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.openTicketIn(1)
	if _, err := e.store.db.Exec(`UPDATE tickets SET status='closed',assignee_id=1,topic_id=7,resolved_at=?,closed_at=? WHERE id=?`, stamp(testNow), stamp(testNow), id); err != nil {
		t.Fatal(err)
	}
	for _, c := range []*client{e.agent(), e.lead()} {
		if status, body := putTicket(t, c, id, map[string]any{"priority": "urgent"}); status != 409 || problemCode(t, body) != "ticketClosed" {
			t.Fatalf("a change: %d %s", status, body)
		}
		if status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/followers", id), map[string]any{"userIds": []int64{1}}); status != 409 {
			t.Fatalf("a follower: %d %s", status, body)
		}
	}
	allowed := func(c *client) map[string]Allow { return c.detail(id).Allowed }
	if a := allowed(e.agent()); a["update"].OK || a["reopen"].OK || !strings.Contains(a["reopen"].Reason, "team lead") {
		t.Fatalf("an agent on a closed ticket: %+v", a)
	}
	if a := allowed(e.lead()); a["update"].OK || !a["reopen"].OK {
		t.Fatalf("a lead on a closed ticket: %+v", a)
	}
	if status, body := putTicket(t, e.lead(), id, map[string]any{"status": "open"}); status != 200 {
		t.Fatalf("reopen: %d %s", status, body)
	}
}

func TestAllowedNamesWhoMayAssign(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.openTicketIn(1)
	if _, err := e.store.db.Exec(`UPDATE tickets SET assignee_id=4 WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	if a := e.agent().detail(id).Allowed; a["assignSelf"].OK || a["assign"].OK || !a["update"].OK || !strings.Contains(a["assign"].Reason, "another agent's") {
		t.Fatalf("a colleague's ticket: %+v", a)
	}
	if a := e.lead().detail(id).Allowed; !a["assignSelf"].OK || !a["assign"].OK {
		t.Fatalf("the lead: %+v", a)
	}
	if a := e.observer().detail(id).Allowed; a["update"].OK || strings.Contains(a["update"].Reason, "ticket.") {
		t.Fatalf("the observer reads a code: %+v", a)
	}
	if status, _ := e.lead().write("POST", fmt.Sprintf("/api/tickets/%d/merge", id), map[string]any{"targetId": e.openTicketIn(2), "confirmDifferentCustomer": true}); status != 200 {
		t.Fatalf("merge: %d", status)
	}
	if a := e.lead().detail(id).Allowed; a["reopen"].OK {
		t.Fatalf("a merged ticket may be reopened: %+v", a)
	}
}

// The tags of the "Ticket created" automations stay, beside the ones chosen in the form.
func TestCreatedTicketKeepsAutomationTags(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	var customer int64
	if err := e.store.db.QueryRow(`SELECT cu.id FROM customers cu JOIN organisations o ON o.id=cu.org_id WHERE o.plan='enterprise' AND cu.language='nb' ORDER BY cu.id LIMIT 1`).Scan(&customer); err != nil {
		t.Fatal(err)
	}
	status, body := e.lead().write("POST", "/api/tickets", map[string]any{"subject": "Tags from two sides", "body": "Hello there.", "priority": "normal", "channel": "web", "customerId": customer, "queueId": 1, "tags": []int{6}})
	var d Detail
	decodeInto(t, body, &d)
	got := tagText(d.Ticket.Tags)
	if status != 201 || !strings.Contains(got, "vip") || !strings.Contains(got, "norsk") || !strings.Contains(got, "how-to") {
		t.Fatalf("tags %q (%d)", got, status)
	}
}

// The history says what changed, with names for ids.
func TestHistoryNamesTheChange(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead, id := e.lead(), e.openTicketIn(1)
	if _, err := e.store.db.Exec(`UPDATE tickets SET priority='low',assignee_id=NULL WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	if _, err := e.store.db.Exec(`DELETE FROM ticket_tags WHERE ticket_id=?`, id); err != nil {
		t.Fatal(err)
	}
	change := func(c map[string]any) []map[string]any {
		if status, body := putTicket(t, lead, id, c); status != 200 {
			t.Fatalf("change: %d %s", status, body)
		}
		var d struct {
			Changes []map[string]any `json:"changes"`
		}
		decodeInto(t, []byte(lead.detail(id).History[0].Detail), &d)
		return d.Changes
	}
	if got := change(map[string]any{"assigneeId": 4}); len(got) != 1 || got[0]["field"] != "assigneeId" || got[0]["from"] != "" || got[0]["to"] != "Jonas Moen" {
		t.Fatalf("assignee: %v", got)
	}
	if got := change(map[string]any{"tags": []int{1}}); len(got) != 1 || got[0]["field"] != "tags" || got[0]["to"] != "bug" {
		t.Fatalf("tags: %v", got)
	}
	if got := change(map[string]any{"queueId": 2}); len(got) != 1 || got[0]["from"] != "Billing" || got[0]["to"] != "Technical" {
		t.Fatalf("queue: %v", got)
	}
	// A bulk change leaves its own line on every ticket.
	e.at(testNow.Add(time.Minute))
	if status, body := lead.write("POST", "/api/tickets/bulk", map[string]any{"ids": []int64{id}, "action": "priority", "priority": "urgent"}); status != 200 {
		t.Fatalf("bulk: %d %s", status, body)
	}
	if h := lead.detail(id).History[0]; h.User != "Leon Berg" || !strings.Contains(h.Detail, `"to":"urgent"`) {
		t.Fatalf("bulk change in the history: %+v", h)
	}
	var page Page[AuditEntry]
	lead.get(fmt.Sprintf("/api/audit?entity=ticket&entityId=%d&action=ticket.update", id), &page)
	if len(page.Items) < 3 || !strings.Contains(page.Items[0].Detail, "Technical") {
		t.Fatalf("the audit log: %+v", page.Items)
	}
}

func TestMergeKeepsTheChannel(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	first, second := fixturePair(t, e)
	if _, err := e.store.db.Exec(`UPDATE tickets SET channel=CASE id WHEN ? THEN 'web' ELSE 'email' END WHERE id IN (?,?)`, second, first, second); err != nil {
		t.Fatal(err)
	}
	if _, err := e.store.db.Exec(`UPDATE messages SET via='' WHERE ticket_id=? AND author_kind='customer'`, second); err != nil {
		t.Fatal(err)
	}
	moved := e.lead().detail(second).Messages[0]
	if status, body := e.lead().write("POST", fmt.Sprintf("/api/tickets/%d/merge", second), map[string]any{"targetId": first}); status != 200 {
		t.Fatalf("merge: %d %s", status, body)
	}
	for _, m := range e.lead().detail(first).Messages {
		if m.ID == moved.ID && m.Via != "web" {
			t.Fatalf("the message now came by %q", m.Via)
		}
	}
}

// A view with a filter the ticket list refuses is refused itself, and says which part.
func TestViewFilterIsChecked(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	for params, part := range map[string]string{"priority=banana": "priority", "status=nonsense": "status", "status=open&foo=1": "foo", "queue=abc": "queue"} {
		status, body := c.write("POST", "/api/views", viewBody("Bad "+part, params, false, 0))
		if status != 422 || !strings.HasPrefix(fieldsOf(t, body)["params"], part+":") {
			t.Errorf("%s: %d %s", params, status, body)
		}
	}
	if status, body := c.write("POST", "/api/views", viewBody("Good", "status=open,new&assignee=me&sort=due&dir=asc", false, 0)); status != 201 {
		t.Fatalf("a good filter: %d %s", status, body)
	}
}

// What only reads leaves no row in the audit log.
func TestReadingLeavesNoAuditRow(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	id := e.chargedTwice()
	rule := map[string]any{"name": "Dry", "kind": "trigger", "event": "ticket.created", "combinator": "all", "active": true, "conditions": []any{}, "actions": []map[string]string{{"kind": "setPriority", "value": "high"}}}
	before := count(t, e, `SELECT COUNT(*) FROM klar_audit`)
	for path, body := range map[string]any{
		"/api/automations/dry-run":                      rule,
		"/api/notifications/read":                       map[string]any{"all": true},
		fmt.Sprintf("/api/tickets/%d/suggestions", id):  map[string]any{},
		fmt.Sprintf("/api/tickets/%d/assist", id):       map[string]any{"question": "Summarise"},
		fmt.Sprintf("/api/tickets/%d/macros/%d", id, 1): map[string]any{"preview": true},
	} {
		if status, out := lead.write("POST", path, body); status > 201 {
			t.Errorf("%s: %d %s", path, status, out)
		}
	}
	if n := count(t, e, `SELECT COUNT(*) FROM klar_audit`); n != before {
		var rows []string
		list, _ := e.store.db.Query(`SELECT action||' '||entity||' '||summary FROM klar_audit ORDER BY id DESC LIMIT ?`, n-before)
		for list.Next() {
			var s string
			_ = list.Scan(&s)
			rows = append(rows, s)
		}
		list.Close()
		t.Fatalf("%d new audit rows: %s", n-before, strings.Join(rows, "; "))
	}
}

// The dashboard's first response tile and the SLA report count the same tickets the same way.
func TestDashboardComplianceEqualsReport(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	var tile ComplianceTile
	c.get("/api/dashboard/compliance?scope=all", &tile)
	from, to := lastDays(testNow, tile.Days)
	var report struct {
		FirstResponse struct {
			Hit, Miss int
			Percent   float64
		} `json:"firstResponse"`
	}
	c.get("/api/reports/sla?from="+from.Format("2006-01-02")+"&to="+to.AddDate(0, 0, -1).Format("2006-01-02"), &report)
	f := report.FirstResponse
	if tile.Counted == 0 || tile.InTime != f.Hit || tile.Counted != f.Hit+f.Miss || tile.Percent != f.Percent {
		raw, _ := json.Marshal(tile)
		t.Fatalf("dashboard %s, report %+v", raw, f)
	}
}
