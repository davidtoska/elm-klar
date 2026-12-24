package main

import (
	"fmt"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"testing"
	"time"
)

// Tests of slice S8: the three clocks on tickets, the state machine, the scheduler. They
// run on the Standard plan (calendar "Oslo office", Monday to Friday 08:00-17:00) with a
// clock the test moves.

// at moves the server clock; sessions made earlier stay valid however far it moves.
func (e *env) at(t time.Time) {
	e.s.now = func() time.Time { return t.UTC() }
	if _, err := e.store.db.Exec(`UPDATE klar_sessions SET expires_at='9999-12-31T00:00:00Z'`); err != nil {
		e.t.Fatal(err)
	}
}

func (e *env) standardCustomer() int64 {
	var id int64
	if err := e.store.db.QueryRow(`SELECT cu.id FROM customers cu JOIN organisations o ON o.id=cu.org_id WHERE o.plan='standard' ORDER BY cu.id LIMIT 1`).Scan(&id); err != nil {
		e.t.Fatal(err)
	}
	return id
}

func (e *env) column(id int64, col string) string {
	var v string
	if err := e.store.db.QueryRow(`SELECT COALESCE(`+col+`,'') FROM tickets WHERE id=?`, id).Scan(&v); err != nil {
		e.t.Fatal(err)
	}
	return v
}

func (c *client) newTicket(customer int64, channel, priority string) Detail {
	c.e.t.Helper()
	status, body := c.write("POST", "/api/tickets", map[string]any{"subject": "Clock case", "body": "It does not work.", "priority": priority, "channel": channel, "customerId": customer, "queueId": 1})
	if status != 201 {
		c.e.t.Fatalf("create: %d %s", status, body)
	}
	var d Detail
	decodeInto(c.e.t, body, &d)
	return d
}

func (c *client) detail(id int64) Detail {
	c.e.t.Helper()
	var d Detail
	if c.get(fmt.Sprintf("/api/tickets/%d", id), &d) != 200 {
		c.e.t.Fatalf("ticket %d not readable", id)
	}
	return d
}

func (c *client) reply(id int64, internal bool) Detail {
	c.e.t.Helper()
	status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/messages", id), map[string]any{"body": "We are looking at it.", "internal": internal})
	if status != 201 {
		c.e.t.Fatalf("reply: %d %s", status, body)
	}
	var d Detail
	decodeInto(c.e.t, body, &d)
	return d
}

// move saves the ticket as it is with the changes mutate makes.
func (c *client) move(id int64, mutate func(m map[string]any)) (int, []byte) {
	c.e.t.Helper()
	tk := c.detail(id).Ticket
	tags := []int64{}
	for _, g := range tk.Tags {
		tags = append(tags, g.ID)
	}
	// Topic 7 is the first contact reason; a solve needs one (S11). A test that wants none sets topicId nil and clears the column.
	m := map[string]any{"subject": tk.Subject, "status": tk.Status, "priority": tk.Priority, "queueId": tk.QueueID, "assigneeId": tk.AssigneeID, "tags": tags, "version": tk.Version, "topicId": 7}
	mutate(m)
	return c.write("PUT", fmt.Sprintf("/api/tickets/%d", id), m)
}

func mustMove(t *testing.T, status int, body []byte) {
	t.Helper()
	if status != 200 {
		t.Fatalf("move: %d %s", status, body)
	}
}

func TestFirstResponseStopsOnPublicReplyOnly(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	d := c.newTicket(e.standardCustomer(), "web", "normal")
	cal := loadCal(t, e, calOslo)
	due := cal.addMinutes(oslo(t, 2026, 12, 14, 9, 0), 480)
	if d.Ticket.Sla.Clock != "firstResponse" || d.Ticket.Sla.DueAt == nil || *d.Ticket.Sla.DueAt != due.UnixMilli() || !d.Ticket.Sla.Running {
		t.Fatalf("new ticket sla %+v, want first response due %v", d.Ticket.Sla, due)
	}
	e.at(oslo(t, 2026, 12, 14, 9, 10))
	d = c.reply(d.Ticket.ID, true)
	if d.Ticket.FirstRespondedAt != nil || d.Ticket.Sla.Clock != "firstResponse" {
		t.Fatalf("an internal note stopped the clock: %+v", d.Ticket.Sla)
	}
	e.at(oslo(t, 2026, 12, 14, 9, 20))
	d = c.reply(d.Ticket.ID, false)
	if d.Ticket.FirstRespondedAt == nil || d.Ticket.Sla.Clock != "resolution" {
		t.Fatalf("a public reply did not stop the clock: %+v", d.Ticket.Sla)
	}
	if got := e.column(d.Ticket.ID, "first_response_breached_at"); got != "" {
		t.Fatalf("an in-time reply stamped a breach: %s", got)
	}
}

func TestAgentCreatedPhoneTicketHasFirstResponseMet(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	d := c.newTicket(e.standardCustomer(), "phone", "high")
	if d.Ticket.FirstRespondedAt == nil || *d.Ticket.FirstRespondedAt != d.Ticket.CreatedAt || d.Ticket.Sla.Clock != "resolution" {
		t.Fatalf("phone ticket: responded %v clock %s", d.Ticket.FirstRespondedAt, d.Ticket.Sla.Clock)
	}
	if d.Ticket.Awaiting != "customer" && d.Ticket.Awaiting != "agent" {
		t.Fatalf("awaiting %q", d.Ticket.Awaiting)
	}
}

func TestNextResponseClockRestartsOnCustomerMessage(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	d := c.newTicket(e.standardCustomer(), "email", "normal")
	id := d.Ticket.ID
	e.at(oslo(t, 2026, 12, 14, 9, 20))
	c.reply(id, false)
	e.at(oslo(t, 2026, 12, 14, 10, 0))
	if err := customerMessage(e.store.db, oslo(t, 2026, 12, 14, 10, 0), id, "Any news?"); err != nil {
		t.Fatal(err)
	}
	d = c.detail(id)
	cal := loadCal(t, e, calOslo)
	want := cal.addMinutes(oslo(t, 2026, 12, 14, 10, 0), 960)
	if d.Ticket.Sla.Clock != "nextResponse" || d.Ticket.Sla.DueAt == nil || *d.Ticket.Sla.DueAt != want.UnixMilli() || d.Ticket.Awaiting != "agent" {
		t.Fatalf("after the customer message: %+v awaiting %s, want next response due %v", d.Ticket.Sla, d.Ticket.Awaiting, want)
	}
	e.at(oslo(t, 2026, 12, 14, 11, 0))
	d = c.reply(id, false)
	if d.Ticket.Sla.Clock != "resolution" || d.Ticket.Awaiting != "customer" || e.column(id, "next_response_due") != "" {
		t.Fatalf("after the reply: %+v awaiting %s", d.Ticket.Sla, d.Ticket.Awaiting)
	}
}

func TestPendingOnCustomerPausesResolution(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 11, 10, 0))
	id := c.newTicket(e.standardCustomer(), "email", "normal").Ticket.ID
	e.at(oslo(t, 2026, 12, 11, 10, 5))
	c.reply(id, false)
	before := e.column(id, "resolution_due")
	e.at(oslo(t, 2026, 12, 11, 16, 0))
	status, body := c.move(id, func(m map[string]any) { m["status"] = "pending"; m["waitingOn"] = "customer" })
	mustMove(t, status, body)
	d := c.detail(id)
	if d.Ticket.Sla.State != "paused" || d.Ticket.Sla.DueAt != nil || d.Ticket.Sla.Running || d.Ticket.WaitingOn != "customer" {
		t.Fatalf("paused ticket: %+v", d.Ticket.Sla)
	}
	if e.column(id, "next_due_at") != noClock {
		t.Fatal("a paused ticket has a running clock")
	}
	e.at(oslo(t, 2026, 12, 14, 10, 0))
	status, body = c.move(id, func(m map[string]any) { m["status"] = "open" })
	mustMove(t, status, body)
	if got := e.column(id, "sla_paused_minutes"); got != "180" {
		t.Fatalf("paused minutes %s, want 180", got)
	}
	cal := loadCal(t, e, calOslo)
	if got := cal.minutesBetween(parseStamp(before), parseStamp(e.column(id, "resolution_due"))); got != 180 {
		t.Fatalf("resolution due moved by %d business minutes, want 180", got)
	}
	if d = c.detail(id); d.Ticket.Sla.State == "paused" || d.Ticket.Sla.DueAt == nil {
		t.Fatalf("resumed ticket: %+v", d.Ticket.Sla)
	}
}

func TestPendingOnCustomerNeedsReplyFirst(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	id := c.newTicket(e.standardCustomer(), "email", "normal").Ticket.ID
	status, body := c.move(id, func(m map[string]any) { m["status"] = "pending"; m["waitingOn"] = "customer"; m["assigneeId"] = 2 })
	var p klar.Problem
	decodeInto(t, body, &p)
	if status != 422 || p.Code != "replyFirst" || p.Fields["status"] == "" {
		t.Fatalf("pending without a reply: %d %s", status, body)
	}
	// The same message and status in one request counts as the reply.
	status, body = c.write("POST", fmt.Sprintf("/api/tickets/%d/messages", id), map[string]any{"body": "Please send the invoice number.", "status": "pending", "waitingOn": "customer"})
	if status != 201 {
		t.Fatalf("reply and pending together: %d %s", status, body)
	}
	if d := c.detail(id); d.Ticket.Sla.State != "paused" {
		t.Fatalf("state %s", d.Ticket.Sla.State)
	}
}

func TestWaitingOnVendorDoesNotPause(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	id := c.newTicket(e.standardCustomer(), "email", "normal").Ticket.ID
	status, body := c.move(id, func(m map[string]any) { m["status"] = "pending"; m["waitingOn"] = "vendor"; m["assigneeId"] = 2 })
	mustMove(t, status, body)
	d := c.detail(id)
	if d.Ticket.Sla.State == "paused" || d.Ticket.Sla.DueAt == nil || !d.Ticket.Sla.Running || d.Ticket.WaitingOn != "vendor" {
		t.Fatalf("waiting on a vendor: %+v", d.Ticket.Sla)
	}
	if e.column(id, "sla_paused_at") != "" {
		t.Fatal("a vendor wait paused the ticket")
	}
}

func TestReopenResumesResolution(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	id := c.newTicket(e.standardCustomer(), "email", "normal").Ticket.ID
	e.at(oslo(t, 2026, 12, 14, 9, 10))
	c.reply(id, false)
	e.at(oslo(t, 2026, 12, 14, 10, 0))
	status, body := c.move(id, func(m map[string]any) { m["status"] = "solved" })
	mustMove(t, status, body)
	if d := c.detail(id); d.Ticket.Sla.State != "met" || d.Ticket.ResolvedAt == nil {
		t.Fatalf("solved ticket: %+v", d.Ticket.Sla)
	}
	e.at(oslo(t, 2026, 12, 15, 9, 0))
	status, body = c.move(id, func(m map[string]any) { m["status"] = "open" })
	mustMove(t, status, body)
	cal := loadCal(t, e, calOslo)
	// Mon 10:00 to Tue 09:00 is 7 + 1 business hours spent solved.
	if got := e.column(id, "sla_paused_minutes"); got != "480" {
		t.Fatalf("time spent solved %s, want 480", got)
	}
	want := cal.addMinutes(oslo(t, 2026, 12, 14, 9, 0), 2700+480)
	if got := e.column(id, "resolution_due"); got != stamp(want) {
		t.Fatalf("resolution due %s, want %s", got, stamp(want))
	}
	if e.column(id, "resolved_at") != "" || e.column(id, "reopen_count") != "1" {
		t.Fatal("a reopen clears resolved_at and counts once")
	}
}

func TestPriorityChangeRecomputes(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	id := c.newTicket(e.standardCustomer(), "email", "normal").Ticket.ID
	status, body := c.move(id, func(m map[string]any) { m["priority"] = "urgent" })
	mustMove(t, status, body)
	cal := loadCal(t, e, calOslo)
	created := oslo(t, 2026, 12, 14, 9, 0)
	if got := e.column(id, "first_response_due"); got != stamp(cal.addMinutes(created, 60)) {
		t.Fatalf("first response due %s after raising to urgent", got)
	}
	if got := e.column(id, "resolution_due"); got != stamp(cal.addMinutes(created, 480)) {
		t.Fatalf("resolution due %s after raising to urgent", got)
	}
}

func TestSlaWhereStates(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	var all Page[Ticket]
	if c.get("/api/tickets?pageSize=200", &all) != 200 || all.Total != e.visibleTickets() {
		t.Fatalf("all tickets: %d", all.Total)
	}
	byState := map[string]int{}
	for _, tk := range all.Items {
		byState[tk.Sla.State]++
	}
	for _, state := range []string{"breached", "atRisk", "paused", "ok", "met", "missed"} {
		var list Page[Ticket]
		if c.get("/api/tickets?sla="+state+"&pageSize=200", &list) != 200 || list.Total != byState[state] {
			t.Fatalf("sla=%s lists %d, the tickets say %d", state, list.Total, byState[state])
		}
		for _, tk := range list.Items {
			if tk.Sla.State != state {
				t.Fatalf("sla=%s listed a ticket in state %s", state, tk.Sla.State)
			}
		}
	}
	if byState["breached"] == 0 || byState["paused"] == 0 || byState["met"] == 0 {
		t.Fatalf("the seed lacks a state: %v", byState)
	}
	// sort=due: running clocks by due time, tickets without a running clock last.
	var due Page[Ticket]
	c.get("/api/tickets?status=new,open,pending&sort=due&dir=asc&pageSize=200", &due)
	var prev int64
	gap := false
	for _, tk := range due.Items {
		switch {
		case tk.Sla.DueAt == nil:
			gap = true
		case gap:
			t.Fatalf("ticket %d has a due time after tickets without one", tk.ID)
		case *tk.Sla.DueAt < prev:
			t.Fatalf("ticket %d is out of order", tk.ID)
		default:
			prev = *tk.Sla.DueAt
		}
	}
	if due.Items[0].Sla.State != "breached" {
		t.Fatalf("the first ticket by due is %s", due.Items[0].Sla.State)
	}
}

func TestStopAfterDueStampsBreach(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	late := c.newTicket(e.standardCustomer(), "email", "urgent").Ticket.ID
	inTime := c.newTicket(e.standardCustomer(), "email", "urgent").Ticket.ID
	e.at(oslo(t, 2026, 12, 14, 9, 30))
	c.reply(inTime, false)
	e.at(oslo(t, 2026, 12, 14, 11, 0))
	c.reply(late, false)
	if got := e.column(late, "first_response_breached_at"); got != stamp(oslo(t, 2026, 12, 14, 10, 0)) {
		t.Fatalf("late reply stamped %q", got)
	}
	if got := e.column(inTime, "first_response_breached_at"); got != "" {
		t.Fatalf("in-time reply stamped %q", got)
	}
	// Solving after the resolution due time stamps the resolution clock and the state is missed.
	e.at(oslo(t, 2026, 12, 15, 9, 0))
	status, body := c.move(late, func(m map[string]any) { m["status"] = "solved" })
	mustMove(t, status, body)
	if e.column(late, "resolution_breached_at") == "" || c.detail(late).Ticket.Sla.State != "missed" {
		t.Fatalf("solving 8 business hours late: %+v", c.detail(late).Ticket.Sla)
	}
}

func TestSchedulerStampsBreachOnce(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	id := c.newTicket(e.standardCustomer(), "email", "urgent").Ticket.ID
	audits := func(action string) int {
		return count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action=? AND entity_id=? AND user_name='System'`, action, id)
	}
	run := func(at time.Time) {
		if err := runScheduled(e.store.db, at.UTC()); err != nil {
			t.Fatal(err)
		}
	}
	run(oslo(t, 2026, 12, 14, 9, 50))
	run(oslo(t, 2026, 12, 14, 9, 51))
	if audits("ticket.slaAtRisk") != 1 || audits("ticket.slaBreached") != 0 {
		t.Fatalf("at risk announced %d times", audits("ticket.slaAtRisk"))
	}
	run(oslo(t, 2026, 12, 14, 10, 30))
	run(oslo(t, 2026, 12, 14, 10, 31))
	if audits("ticket.slaBreached") != 1 || e.column(id, "first_response_breached_at") != stamp(oslo(t, 2026, 12, 14, 10, 0)) {
		t.Fatalf("breach stamped %d times: %q", audits("ticket.slaBreached"), e.column(id, "first_response_breached_at"))
	}
}

func TestSlaPreview(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	cust := e.standardCustomer()
	var out struct {
		PlanName             string
		FirstResponseMinutes int
		FirstResponseMet     bool
		FirstResponseDueAt   *int64
		ResolutionDueAt      int64
	}
	path := fmt.Sprintf("/api/sla/preview?customer=%d&queue=1&priority=urgent&channel=web", cust)
	if c.get(path, &out) != 200 || out.PlanName != "Standard" || out.FirstResponseMinutes != 60 || out.FirstResponseMet || out.FirstResponseDueAt == nil {
		t.Fatalf("preview %+v", out)
	}
	if want := oslo(t, 2026, 12, 14, 10, 0).UnixMilli(); *out.FirstResponseDueAt != want {
		t.Fatalf("first response due %d, want %d", *out.FirstResponseDueAt, want)
	}
	out.FirstResponseDueAt = nil
	if c.get(fmt.Sprintf("/api/sla/preview?customer=%d&queue=1&priority=high&channel=phone", cust), &out) != 200 || !out.FirstResponseMet || out.FirstResponseDueAt != nil {
		t.Fatalf("phone preview %+v", out)
	}
	status, body := c.do("GET", "/api/sla/preview?customer=999999&queue=x&priority=wow", nil, "")
	f := fieldsOf(t, body)
	if status != 422 || f["customer"] == "" || f["queue"] == "" || f["priority"] == "" {
		t.Fatalf("bad preview: %d %s", status, body)
	}
}

func TestTicketStateMachine(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	cust := e.standardCustomer()
	moves := []struct {
		from, to string
		want     int
	}{
		{"new", "open", 200}, {"new", "solved", 200}, {"new", "new", 200},
		{"open", "new", 422}, {"open", "pending", 200}, {"open", "solved", 200},
		{"pending", "open", 200}, {"pending", "solved", 200}, {"pending", "new", 422},
		{"solved", "open", 200}, {"solved", "closed", 200}, {"solved", "pending", 422}, {"solved", "new", 422},
		{"closed", "open", 200}, {"closed", "solved", 422}, {"closed", "pending", 422},
	}
	for _, m := range moves {
		id := c.newTicket(cust, "email", "normal").Ticket.ID
		c.reply(id, false) // a public reply, so pending is allowed
		if _, err := e.store.db.Exec(`UPDATE tickets SET status=?,assignee_id=2,resolved_at=CASE WHEN ? IN ('solved','closed') THEN created_at END WHERE id=?`, m.from, m.from, id); err != nil {
			t.Fatal(err)
		}
		status, body := c.move(id, func(b map[string]any) {
			b["status"] = m.to
			if m.to == "pending" {
				b["waitingOn"] = "vendor"
			}
		})
		if status != m.want {
			t.Fatalf("%s -> %s: %d, want %d: %s", m.from, m.to, status, m.want, body)
		}
		if m.want == 200 && e.column(id, "status") != m.to {
			t.Fatalf("%s -> %s left %s", m.from, m.to, e.column(id, "status"))
		}
	}
}

func TestSolveNeedsAssignee(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	id := c.newTicket(e.standardCustomer(), "email", "normal").Ticket.ID
	status, body := c.move(id, func(m map[string]any) { m["status"] = "solved" })
	if status != 422 || fieldsOf(t, body)["assigneeId"] == "" {
		t.Fatalf("solving unassigned: %d %s", status, body)
	}
	status, body = c.move(id, func(m map[string]any) { m["status"] = "solved"; m["assigneeId"] = 2 })
	mustMove(t, status, body)
	// A reply that solves takes the ticket for its author.
	other := c.newTicket(e.standardCustomer(), "email", "normal").Ticket.ID
	status, body = c.write("POST", fmt.Sprintf("/api/tickets/%d/messages", other), map[string]any{"body": "Done.", "status": "solved", "topicId": 7})
	if status != 201 || e.column(other, "assignee_id") != "2" || e.column(other, "topic_id") != "7" {
		t.Fatalf("reply and solve: %d %s", status, body)
	}
}

// From S11 a ticket cannot be solved without a contact reason: 422 on field topic, from the
// edit and from a reply, and an area is not a reason.
func TestSolveNeedsTopic(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	id := c.newTicket(e.standardCustomer(), "email", "normal").Ticket.ID
	solve := func(m map[string]any) { m["status"] = "solved"; m["assigneeId"] = 2 }
	status, body := c.move(id, func(m map[string]any) { solve(m); m["topicId"] = nil })
	if status != 422 || fieldsOf(t, body)["topic"] == "" {
		t.Fatalf("solving without a reason: %d %s", status, body)
	}
	status, body = c.move(id, func(m map[string]any) { solve(m); m["topicId"] = 1 })
	if status != 422 || fieldsOf(t, body)["topic"] == "" {
		t.Fatalf("an area as the reason: %d %s", status, body)
	}
	status, body = c.write("POST", fmt.Sprintf("/api/tickets/%d/messages", id), map[string]any{"body": "Done.", "status": "solved"})
	if status != 422 || fieldsOf(t, body)["topic"] == "" {
		t.Fatalf("replying and solving without a reason: %d %s", status, body)
	}
	status, body = c.write("POST", fmt.Sprintf("/api/tickets/%d/messages", id), map[string]any{"body": "Done.", "status": "solved", "topicId": 9})
	if status != 201 || e.column(id, "topic_id") != "9" {
		t.Fatalf("replying and solving with a reason: %d %s", status, body)
	}
	var reason, area struct {
		Total int `json:"total"`
	}
	if c.get("/api/tickets?topic=9&pageSize=1", &reason) != 200 || reason.Total < 1 {
		t.Fatalf("filter by reason: %+v", reason)
	}
	if c.get("/api/tickets?topic=1&pageSize=1", &area) != 200 || area.Total < reason.Total { // area 1 holds reasons 7-10
		t.Fatalf("filter by area: %+v", area)
	}
	if c.get("/api/tickets?topic=x", &area) != 422 {
		t.Fatal("a bad topic filter is 422")
	}
}

func TestCustomerReplyReopens(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	cust := e.standardCustomer()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	solved := c.newTicket(cust, "email", "normal").Ticket.ID
	c.reply(solved, false)
	status, body := c.move(solved, func(m map[string]any) { m["status"] = "solved" })
	mustMove(t, status, body)
	pending := c.newTicket(cust, "email", "normal").Ticket.ID
	c.reply(pending, false)
	status, body = c.move(pending, func(m map[string]any) { m["status"] = "pending"; m["waitingOn"] = "customer" })
	mustMove(t, status, body)
	e.at(oslo(t, 2026, 12, 14, 12, 0))
	for _, id := range []int64{solved, pending} {
		if err := customerMessage(e.store.db, oslo(t, 2026, 12, 14, 12, 0), id, "Still broken."); err != nil {
			t.Fatal(err)
		}
	}
	if e.column(solved, "status") != "open" || e.column(solved, "reopen_count") != "1" {
		t.Fatalf("solved ticket: %s, reopened %s times", e.column(solved, "status"), e.column(solved, "reopen_count"))
	}
	if e.column(pending, "status") != "open" || e.column(pending, "reopen_count") != "0" || e.column(pending, "waiting_on") != "" {
		t.Fatalf("pending ticket: %s, reopened %s times", e.column(pending, "status"), e.column(pending, "reopen_count"))
	}
	if d := c.detail(pending); d.Ticket.Awaiting != "agent" || d.Ticket.Sla.Clock != "nextResponse" {
		t.Fatalf("after the customer wrote: %s %+v", d.Ticket.Awaiting, d.Ticket.Sla)
	}
	if _, err := e.store.db.Exec(`UPDATE tickets SET status='closed' WHERE id=?`, solved); err != nil {
		t.Fatal(err)
	}
	// A closed ticket takes no message; a follow-up ticket does (S32).
	if landed, err := customerMessageTo(e.store.db, testNow, solved, "Hello?"); err != nil || landed == solved {
		t.Fatalf("a closed ticket needs a follow-up: %d %v", landed, err)
	}
	if e.column(solved, "status") != "closed" {
		t.Fatal("the closed ticket stays closed")
	}
}

func TestDeriveDaysOslo(t *testing.T) {
	// 23:30 UTC on Tuesday 1 December is 00:30 on Wednesday 2 December in Oslo.
	day, hour, weekday := deriveDays(time.Date(2026, 12, 1, 23, 30, 0, 0, time.UTC))
	if day != "2026-12-02" || hour != 0 || weekday != 3 {
		t.Fatalf("got %s hour %d weekday %d", day, hour, weekday)
	}
	e := newEnv(t)
	c := e.lead()
	e.at(time.Date(2026, 12, 1, 23, 30, 0, 0, time.UTC))
	id := c.newTicket(e.standardCustomer(), "email", "normal").Ticket.ID
	if e.column(id, "created_day") != "2026-12-02" || e.column(id, "created_hour") != "0" || e.column(id, "created_weekday") != "3" {
		t.Fatalf("buckets %s %s %s", e.column(id, "created_day"), e.column(id, "created_hour"), e.column(id, "created_weekday"))
	}
	// Every seeded ticket has its buckets, and a second backfill changes nothing.
	if n := count(t, e, `SELECT COUNT(*) FROM tickets WHERE created_day=''`); n != 0 {
		t.Fatalf("%d tickets without buckets", n)
	}
	before := count(t, e, `SELECT SUM(next_due_at<>'9999-12-31T00:00:00Z') FROM tickets`)
	if err := backfillDerived(e.store.db, testNow); err != nil {
		t.Fatal(err)
	}
	if count(t, e, `SELECT SUM(next_due_at<>'9999-12-31T00:00:00Z') FROM tickets`) != before {
		t.Fatal("a second backfill changed the clocks")
	}
}

func TestSessionZone(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	var s struct {
		Zone struct {
			Name          string
			DefaultOffset int
			Eras          []zoneEra
		}
	}
	if e.agent().get("/api/session", &s) != 200 || s.Zone.Name != "Europe/Oslo" || s.Zone.DefaultOffset != 60 {
		t.Fatalf("zone %+v", s.Zone)
	}
	found := map[int64]int{}
	for i, era := range s.Zone.Eras {
		if i > 0 && era.StartMinutes >= s.Zone.Eras[i-1].StartMinutes {
			t.Fatal("eras are not newest first")
		}
		found[era.StartMinutes] = era.Offset
	}
	spring := time.Date(2026, 3, 29, 1, 0, 0, 0, time.UTC).Unix() / 60
	autumn := time.Date(2026, 10, 25, 1, 0, 0, 0, time.UTC).Unix() / 60
	if found[spring] != 120 || found[autumn] != 60 {
		t.Fatalf("the 2026 clock changes are missing: %v", found)
	}
}
