package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

var testNow = time.Date(2026, 12, 1, 12, 0, 0, 0, time.UTC)
var testSeed = seedConfig{Tickets: 400, Customers: 60, Orgs: 12, Staff: 8}

type env struct {
	t     *testing.T
	store *Store
	ts    *httptest.Server
}

func newEnv(t *testing.T) *env {
	t.Helper()
	store, err := openStore(filepath.Join(t.TempDir(), "test.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	if err = store.seed(testNow, testSeed); err != nil {
		t.Fatal(err)
	}
	s := newServer(store, t.TempDir())
	s.now = func() time.Time { return testNow }
	ts := httptest.NewServer(s)
	t.Cleanup(func() { ts.Close(); store.db.Close() })
	return &env{t, store, ts}
}

type client struct {
	e    *env
	http *http.Client
	n    int
}

// as returns a client signed in with one of the demo users.
func (e *env) as(email, password string) *client {
	e.t.Helper()
	jar, _ := cookiejar.New(nil)
	c := &client{e: e, http: &http.Client{Jar: jar}}
	if status, body := c.do("POST", "/api/session", map[string]string{"email": email, "password": password}, ""); status != 200 {
		e.t.Fatalf("sign-in %s: %d %s", email, status, body)
	}
	return c
}
func (e *env) agent() *client { return e.as("agent@helpdesk.test", "agent-demo-1") }
func (e *env) lead() *client  { return e.as("lead@helpdesk.test", "lead-demo-1") }
func (e *env) admin() *client { return e.as("admin@helpdesk.test", "admin-demo-1") }

func (c *client) do(method, path string, body any, key string) (int, []byte) {
	c.e.t.Helper()
	var r io.Reader
	if body != nil {
		raw, _ := json.Marshal(body)
		r = bytes.NewReader(raw)
	}
	req, _ := http.NewRequest(method, c.e.ts.URL+path, r)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if key != "" {
		req.Header.Set(idempotencyKey, key)
	}
	res, err := c.http.Do(req)
	if err != nil {
		c.e.t.Fatal(err)
	}
	defer res.Body.Close()
	out, _ := io.ReadAll(res.Body)
	return res.StatusCode, out
}

// write sends a write with a fresh Idempotency-Key.
func (c *client) write(method, path string, body any) (int, []byte) {
	c.n++
	return c.do(method, path, body, fmt.Sprintf("test-%p-%d", c, c.n))
}

func (c *client) get(path string, into any) int {
	c.e.t.Helper()
	status, out := c.do("GET", path, nil, "")
	if into != nil && status == 200 {
		if err := json.Unmarshal(out, into); err != nil {
			c.e.t.Fatalf("%s: %v: %s", path, err, out)
		}
	}
	return status
}

func decodeInto(t *testing.T, raw []byte, into any) {
	t.Helper()
	if err := json.Unmarshal(raw, into); err != nil {
		t.Fatalf("%v: %s", err, raw)
	}
}

func count(t *testing.T, e *env, query string, args ...any) int {
	t.Helper()
	var n int
	if err := e.store.db.QueryRow(query, args...).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

func fieldsOf(t *testing.T, raw []byte) map[string]string {
	t.Helper()
	var p Problem
	decodeInto(t, raw, &p)
	return p.Fields
}

func TestSignInAndSession(t *testing.T) {
	e := newEnv(t)
	anon := &client{e: e, http: &http.Client{}}
	if status := anon.get("/api/tickets", nil); status != 401 {
		t.Fatalf("anonymous list: %d", status)
	}
	if status, _ := anon.do("POST", "/api/session", map[string]string{"email": "agent@helpdesk.test", "password": "wrong"}, ""); status != 401 {
		t.Fatalf("wrong password: %d", status)
	}
	status, body := anon.do("POST", "/api/session", map[string]string{"email": "", "password": ""}, "")
	if status != 422 || fieldsOf(t, body)["email"] == "" || fieldsOf(t, body)["password"] == "" {
		t.Fatalf("empty sign-in: %d %s", status, body)
	}
	for _, who := range []struct{ email, password, role string }{
		{"agent@helpdesk.test", "agent-demo-1", "agent"}, {"lead@helpdesk.test", "lead-demo-1", "lead"}, {"admin@helpdesk.test", "admin-demo-1", "admin"},
	} {
		c := e.as(who.email, who.password)
		var s struct{ User User }
		if c.get("/api/session", &s) != 200 || s.User.Role != who.role {
			t.Fatalf("session of %s: %+v", who.email, s)
		}
	}
	if status, _ := e.agent().write("DELETE", "/api/session", nil); status != 204 {
		t.Fatalf("sign-out: %d", status)
	}
	if count(t, e, `SELECT COUNT(*) FROM audit WHERE action='session.failed'`) != 1 {
		t.Fatal("a failed sign-in is audited")
	}
	for i := 0; i < 6; i++ {
		anon.do("POST", "/api/session", map[string]string{"email": "lead@helpdesk.test", "password": "nope"}, "")
	}
	if status, _ := anon.do("POST", "/api/session", map[string]string{"email": "lead@helpdesk.test", "password": "lead-demo-1"}, ""); status != 429 {
		t.Fatalf("too many attempts: %d", status)
	}
}

func TestPasswordsAreHashed(t *testing.T) {
	e := newEnv(t)
	var hash string
	if err := e.store.db.QueryRow(`SELECT password_hash FROM users WHERE email='agent@helpdesk.test'`).Scan(&hash); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(hash, "agent-demo-1") || !strings.HasPrefix(hash, "pbkdf2-sha256$") {
		t.Fatalf("stored hash: %s", hash)
	}
}

func TestTicketListPagingSortingFiltering(t *testing.T) {
	e := newEnv(t)
	c := e.agent()
	var all Page[Ticket]
	if c.get("/api/tickets?size=25", &all) != 200 || all.Total != testSeed.Tickets || len(all.Items) != 25 || all.Page != 1 {
		t.Fatalf("first page: total %d items %d", all.Total, len(all.Items))
	}
	var p2 Page[Ticket]
	c.get("/api/tickets?size=25&page=2", &p2)
	if p2.Items[0].ID == all.Items[0].ID {
		t.Fatal("page 2 repeats page 1")
	}
	// Sorting: ascending and descending by created agree with each other.
	var asc, desc Page[Ticket]
	c.get("/api/tickets?sort=created&dir=asc&size=50", &asc)
	c.get("/api/tickets?sort=created&dir=desc&size=50", &desc)
	for i := 1; i < len(asc.Items); i++ {
		if asc.Items[i-1].CreatedAt > asc.Items[i].CreatedAt {
			t.Fatal("ascending order broken")
		}
	}
	if asc.Items[0].ID == desc.Items[0].ID {
		t.Fatal("directions give the same first ticket")
	}
	var byPriority Page[Ticket]
	c.get("/api/tickets?sort=priority&dir=desc&size=10", &byPriority)
	if byPriority.Items[0].Priority != "urgent" {
		t.Fatalf("priority sort starts with %s", byPriority.Items[0].Priority)
	}
	// Filtering agrees with the database.
	var open Page[Ticket]
	c.get("/api/tickets?status=new,open&size=100", &open)
	if want := count(t, e, `SELECT COUNT(*) FROM tickets WHERE status IN ('new','open')`); open.Total != want {
		t.Fatalf("status filter: %d, want %d", open.Total, want)
	}
	for _, tk := range open.Items {
		if tk.Status != "new" && tk.Status != "open" {
			t.Fatalf("status filter leaked %s", tk.Status)
		}
	}
	var breached Page[Ticket]
	c.get("/api/tickets?sla=breached&size=200", &breached)
	now := testNow.Format(timeLayout)
	want := count(t, e, `SELECT COUNT(*) FROM tickets WHERE status IN ('new','open','pending') AND ((first_responded_at IS NULL AND first_response_due<?) OR resolution_due<?)`, now, now)
	if breached.Total != want || want == 0 {
		t.Fatalf("breached: %d, want %d", breached.Total, want)
	}
	for _, tk := range breached.Items {
		if tk.Sla != "breached" {
			t.Fatalf("ticket %d is %s", tk.ID, tk.Sla)
		}
	}
	var risk, ok Page[Ticket]
	c.get("/api/tickets?sla=atRisk&size=200", &risk)
	c.get("/api/tickets?sla=ok&size=200", &ok)
	if breached.Total+risk.Total+ok.Total != count(t, e, `SELECT COUNT(*) FROM tickets WHERE status IN ('new','open','pending')`) {
		t.Fatalf("sla buckets %d+%d+%d do not add up to the active tickets", breached.Total, risk.Total, ok.Total)
	}
	var mine Page[Ticket]
	c.get("/api/tickets?assignee=me&size=200", &mine)
	for _, tk := range mine.Items {
		if tk.AssigneeID == nil || *tk.AssigneeID != 1 {
			t.Fatal("assignee=me leaked another agent's ticket")
		}
	}
	var none Page[Ticket]
	c.get("/api/tickets?assignee=none&size=200", &none)
	for _, tk := range none.Items {
		if tk.AssigneeID != nil {
			t.Fatal("assignee=none returned an assigned ticket")
		}
	}
	var search Page[Ticket]
	c.get("/api/tickets?q=refund&size=200", &search)
	for _, tk := range search.Items {
		if !strings.Contains(strings.ToLower(tk.Subject+tk.Customer+tk.Org), "refund") {
			t.Fatalf("search returned %q", tk.Subject)
		}
	}
	var byID Page[Ticket]
	c.get("/api/tickets?q=%237", &byID)
	if byID.Total != 1 || byID.Items[0].ID != 7 {
		t.Fatalf("#7 search: %+v", byID.Total)
	}
	// Bad parameters are field errors, not 500s.
	for _, q := range []string{"sort=nope", "dir=up", "status=weird", "size=0", "size=9999", "page=x", "sla=late", "queue=a"} {
		if status := c.get("/api/tickets?"+q, nil); status != 422 {
			t.Fatalf("%s: %d", q, status)
		}
	}
	// LIKE wildcards in the query are literal.
	var wild Page[Ticket]
	c.get("/api/tickets?q=%25", &wild)
	if wild.Total != 0 {
		t.Fatalf("a literal %% matched %d tickets", wild.Total)
	}
}

func TestCreateTicketValidation(t *testing.T) {
	e := newEnv(t)
	c := e.agent()
	status, body := c.write("POST", "/api/tickets", map[string]any{"subject": "x", "priority": "wow"})
	f := fieldsOf(t, body)
	if status != 422 || f["subject"] == "" || f["body"] == "" || f["priority"] == "" || f["customerId"] == "" || f["queueId"] == "" || f["channel"] == "" {
		t.Fatalf("validation: %d %s", status, body)
	}
	before := count(t, e, `SELECT COUNT(*) FROM tickets`)
	status, body = c.write("POST", "/api/tickets", map[string]any{"subject": "Printer on fire", "body": "It is **smoking**.", "priority": "urgent", "channel": "phone", "customerId": 1, "queueId": 2, "tags": []int{1, 5}})
	if status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	var d Detail
	decodeInto(t, body, &d)
	if d.Ticket.Status != "new" || len(d.Messages) != 1 || len(d.Ticket.Tags) != 2 || d.Ticket.Sla != "ok" && d.Ticket.Sla != "atRisk" {
		t.Fatalf("created ticket: %+v", d.Ticket)
	}
	if want := testNow.Add(30 * time.Minute).Format(timeLayout); d.Ticket.FirstResponseDue != want {
		t.Fatalf("urgent first-response due %s, want %s", d.Ticket.FirstResponseDue, want)
	}
	if count(t, e, `SELECT COUNT(*) FROM tickets`) != before+1 {
		t.Fatal("one ticket added")
	}
	// An agent may not hand a new ticket to another agent.
	status, body = c.write("POST", "/api/tickets", map[string]any{"subject": "For someone else", "body": "x", "priority": "low", "channel": "web", "customerId": 1, "queueId": 1, "assigneeId": 2})
	if status != 422 || fieldsOf(t, body)["assigneeId"] == "" {
		t.Fatalf("agent assigning another: %d %s", status, body)
	}
}

func TestIdempotentWrites(t *testing.T) {
	e := newEnv(t)
	c := e.agent()
	payload := map[string]any{"subject": "Only once please", "body": "hello", "priority": "normal", "channel": "email", "customerId": 3, "queueId": 1}
	before := count(t, e, `SELECT COUNT(*) FROM tickets`)
	s1, b1 := c.do("POST", "/api/tickets", payload, "key-1")
	s2, b2 := c.do("POST", "/api/tickets", payload, "key-1")
	if s1 != 201 || s2 != 201 || !bytes.Equal(b1, b2) {
		t.Fatalf("replay differs: %d %d", s1, s2)
	}
	if count(t, e, `SELECT COUNT(*) FROM tickets`) != before+1 {
		t.Fatal("a repeated key created two tickets")
	}
	if count(t, e, `SELECT COUNT(*) FROM audit WHERE action='ticket.create'`) != 1 {
		t.Fatal("a repeated key audited twice")
	}
	// The same key for another path is a conflict, and so is another user.
	if status, _ := c.do("POST", "/api/views", map[string]any{"name": "x1", "query": ""}, "key-1"); status != 422 {
		t.Fatalf("key reuse on another path: %d", status)
	}
	if status, _ := e.lead().do("POST", "/api/tickets", payload, "key-1"); status != 422 {
		t.Fatalf("key reuse by another user: %d", status)
	}
	// No key, no write.
	status, body := c.do("POST", "/api/tickets", payload, "")
	var p Problem
	decodeInto(t, body, &p)
	if status != 400 || p.Code != "idempotencyKeyRequired" {
		t.Fatalf("missing key: %d %s", status, body)
	}
	// A failed request stores nothing, so a corrected retry with the same key works.
	bad := map[string]any{"subject": "", "body": "", "priority": "normal"}
	if status, _ := c.do("POST", "/api/tickets", bad, "key-2"); status != 422 {
		t.Fatalf("invalid create: %d", status)
	}
	if status, _ := c.do("POST", "/api/tickets", payload, "key-2"); status != 201 {
		t.Fatalf("retry after failure: %d", status)
	}
}

func TestRevisionConflictAndPermissions(t *testing.T) {
	e := newEnv(t)
	agent, lead := e.agent(), e.lead()
	var d Detail
	var list Page[Ticket]
	agent.get("/api/tickets?assignee=none&status=new,open&size=1", &list)
	if len(list.Items) == 0 {
		t.Skip("no unassigned ticket in the seed")
	}
	id := list.Items[0].ID
	agent.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	tk := d.Ticket
	put := func(c *client, rev int, mutate func(m map[string]any)) (int, []byte) {
		m := map[string]any{"subject": tk.Subject, "status": tk.Status, "priority": tk.Priority, "queueId": tk.QueueID, "assigneeId": nil, "tags": []int{}, "revision": rev}
		mutate(m)
		return c.write("PUT", fmt.Sprintf("/api/tickets/%d", id), m)
	}
	// An agent takes it.
	status, body := put(agent, tk.Revision, func(m map[string]any) { m["assigneeId"] = 1; m["status"] = "open" })
	if status != 200 {
		t.Fatalf("take: %d %s", status, body)
	}
	// The old revision now conflicts and returns the current ticket.
	status, body = put(agent, tk.Revision, func(m map[string]any) { m["subject"] = "Stale edit" })
	var p Problem
	decodeInto(t, body, &p)
	if status != 409 || p.Code != "conflict" || p.Current == nil {
		t.Fatalf("stale revision: %d %s", status, body)
	}
	// A lead edits with the current revision and succeeds.
	agent.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	if status, body = put(lead, d.Ticket.Revision, func(m map[string]any) { m["assigneeId"] = 1; m["status"] = "open"; m["subject"] = "Renamed by lead" }); status != 200 {
		t.Fatalf("current revision: %d %s", status, body)
	}
}

func TestPermissionsByRole(t *testing.T) {
	e := newEnv(t)
	agent, lead, admin := e.agent(), e.lead(), e.admin()
	macro := map[string]any{"name": "Polite no", "body": "Sorry, no.", "setStatus": "solved"}
	if status, _ := agent.write("POST", "/api/macros", macro); status != 403 {
		t.Fatalf("agent creates macro: %d", status)
	}
	if status, _ := lead.write("POST", "/api/macros", macro); status != 201 {
		t.Fatalf("lead creates macro: %d", status)
	}
	if status, body := lead.write("POST", "/api/macros", macro); status != 422 || fieldsOf(t, body)["name"] == "" {
		t.Fatalf("duplicate macro name: %d %s", status, body)
	}
	if status := agent.get("/api/audit", nil); status != 403 {
		t.Fatalf("agent reads audit: %d", status)
	}
	if status := lead.get("/api/audit", nil); status != 200 {
		t.Fatalf("lead reads audit: %d", status)
	}
	user := map[string]any{"email": "new.agent@helpdesk.test", "name": "New Agent", "role": "agent", "password": "long-enough-1"}
	if status, _ := lead.write("POST", "/api/users", user); status != 403 {
		t.Fatalf("lead creates user: %d", status)
	}
	if status, body := admin.write("POST", "/api/users", map[string]any{"email": "bad", "name": "", "role": "king", "password": "short"}); status != 422 || len(fieldsOf(t, body)) != 4 {
		t.Fatalf("invalid user: %d %s", status, body)
	}
	if status, body := admin.write("POST", "/api/users", user); status != 201 {
		t.Fatalf("admin creates user: %d %s", status, body)
	}
	if status, body := admin.write("POST", "/api/users", user); status != 422 || fieldsOf(t, body)["email"] == "" {
		t.Fatalf("duplicate email: %d %s", status, body)
	}
	e.as("new.agent@helpdesk.test", "long-enough-1")
	if status, body := admin.write("PUT", "/api/users/3", map[string]any{"name": "Alma Strand", "role": "agent"}); status != 422 {
		t.Fatalf("admin demotes self: %d %s", status, body)
	}
	// An agent cannot reassign another agent's ticket; a lead can.
	var list Page[Ticket]
	agent.get("/api/tickets?status=open&size=200", &list)
	var theirs Ticket
	for _, tk := range list.Items {
		if tk.AssigneeID != nil && *tk.AssigneeID != 1 {
			theirs = tk
			break
		}
	}
	if theirs.ID == 0 {
		t.Fatal("seed has no open ticket of another agent")
	}
	put := func(c *client, assignee any) (int, []byte) {
		return c.write("PUT", fmt.Sprintf("/api/tickets/%d", theirs.ID), map[string]any{"subject": theirs.Subject, "status": theirs.Status, "priority": theirs.Priority, "queueId": theirs.QueueID, "assigneeId": assignee, "tags": []int{}, "revision": theirs.Revision})
	}
	if status, body := put(agent, 1); status != 403 || fieldsOf(t, body)["assigneeId"] == "" {
		t.Fatalf("agent steals: %d %s", status, body)
	}
	if status, body := put(lead, 1); status != 200 {
		t.Fatalf("lead reassigns: %d %s", status, body)
	}
}

func TestMessagesMacrosAndSLA(t *testing.T) {
	e := newEnv(t)
	c := e.agent()
	_, body := c.write("POST", "/api/tickets", map[string]any{"subject": "Clock test", "body": "Hello", "priority": "high", "channel": "web", "customerId": 5, "queueId": 1})
	var d Detail
	decodeInto(t, body, &d)
	id := d.Ticket.ID
	path := fmt.Sprintf("/api/tickets/%d/messages", id)
	if status, body := c.write("POST", path, map[string]any{"body": " "}); status != 422 || fieldsOf(t, body)["body"] == "" {
		t.Fatalf("empty message: %d %s", status, body)
	}
	// An internal note does not stop the clock or assign the ticket.
	status, body := c.write("POST", path, map[string]any{"body": "Looks like a billing bug", "internal": true})
	decodeInto(t, body, &d)
	if status != 201 || d.Ticket.FirstRespondedAt != nil || d.Ticket.AssigneeID != nil || !d.Messages[1].Internal {
		t.Fatalf("internal note: %d %+v", status, d.Ticket)
	}
	// A public reply does.
	status, body = c.write("POST", path, map[string]any{"body": "Hi, we are on it."})
	decodeInto(t, body, &d)
	if status != 201 || d.Ticket.FirstRespondedAt == nil || d.Ticket.AssigneeID == nil || d.Ticket.Status != "open" || len(d.Messages) != 3 {
		t.Fatalf("public reply: %d %+v", status, d.Ticket)
	}
	// A macro posts the rendered reply and applies its actions.
	var macros struct{ Items []Macro }
	c.get("/api/macros", &macros)
	var refund Macro
	for _, m := range macros.Items {
		if m.Name == "Refund issued" {
			refund = m
		}
	}
	status, body = c.write("POST", fmt.Sprintf("/api/tickets/%d/macros/%d", id, refund.ID), nil)
	decodeInto(t, body, &d)
	last := d.Messages[len(d.Messages)-1]
	if status != 200 || d.Ticket.Status != "solved" || d.Ticket.ResolvedAt == nil || !strings.Contains(last.Body, d.Customer.Name) || strings.Contains(last.Body, "{{") {
		t.Fatalf("macro: %d %+v %q", status, d.Ticket, last.Body)
	}
	if status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/macros/9999", id), nil); status != 404 {
		t.Fatalf("unknown macro: %d %s", status, body)
	}
	// CSAT: once, only when solved.
	rate := fmt.Sprintf("/api/tickets/%d/csat", id)
	if status, body := c.write("POST", rate, map[string]any{"score": 9}); status != 422 || fieldsOf(t, body)["score"] == "" {
		t.Fatalf("bad score: %d %s", status, body)
	}
	if status, body := c.write("POST", rate, map[string]any{"score": 5, "comment": "Fast"}); status != 200 {
		t.Fatalf("rate: %d %s", status, body)
	}
	if status, _ := c.write("POST", rate, map[string]any{"score": 1}); status != 409 {
		t.Fatalf("rate twice: %d", status)
	}
	// A closed ticket takes no message; only a lead reopens it.
	var tk Detail
	c.get(fmt.Sprintf("/api/tickets/%d", id), &tk)
	put := func(cl *client, status string, rev int) int {
		s, _ := cl.write("PUT", fmt.Sprintf("/api/tickets/%d", id), map[string]any{"subject": tk.Ticket.Subject, "status": status, "priority": tk.Ticket.Priority, "queueId": tk.Ticket.QueueID, "assigneeId": 1, "tags": []int{}, "revision": rev})
		return s
	}
	if put(c, "closed", tk.Ticket.Revision) != 200 {
		t.Fatal("close")
	}
	if status, _ := c.write("POST", path, map[string]any{"body": "late"}); status != 409 {
		t.Fatalf("message on closed: %d", status)
	}
	c.get(fmt.Sprintf("/api/tickets/%d", id), &tk)
	if put(c, "open", tk.Ticket.Revision) != 422 {
		t.Fatal("an agent must not reopen a closed ticket")
	}
	if put(e.lead(), "open", tk.Ticket.Revision) != 200 {
		t.Fatal("a lead reopens")
	}
	// An unanswered ticket cannot go back to new once answered.
	c.get(fmt.Sprintf("/api/tickets/%d", id), &tk)
	if put(c, "new", tk.Ticket.Revision) != 422 {
		t.Fatal("answered ticket back to new")
	}
}

func TestEveryWriteIsAudited(t *testing.T) {
	e := newEnv(t)
	agent, lead := e.agent(), e.lead()
	steps := []struct {
		c      *client
		method string
		path   string
		body   any
		action string
	}{
		{agent, "POST", "/api/tickets", map[string]any{"subject": "Audit me", "body": "x", "priority": "low", "channel": "chat", "customerId": 2, "queueId": 3}, "ticket.create"},
		{agent, "PUT", "/api/me", map[string]any{"name": "Ada Lindqvist", "language": "nb", "theme": "dark"}, "user.settings"},
		{agent, "POST", "/api/views", map[string]any{"name": "Mine", "query": "status=open"}, "view.create"},
		{lead, "POST", "/api/tags", map[string]any{"name": "newtag", "color": "info"}, "tag.create"},
		{lead, "POST", "/api/macros", map[string]any{"name": "Audit macro", "body": "x"}, "macro.create"},
		{lead, "PUT", "/api/sla", map[string]any{"items": []Policy{{"low", 60, 600}, {"normal", 30, 300}, {"high", 20, 200}, {"urgent", 10, 100}}}, "sla.update"},
	}
	for _, s := range steps {
		before := count(t, e, `SELECT COUNT(*) FROM audit`)
		if status, body := s.c.write(s.method, s.path, s.body); status >= 300 {
			t.Fatalf("%s %s: %d %s", s.method, s.path, status, body)
		}
		if count(t, e, `SELECT COUNT(*) FROM audit WHERE action=?`, s.action) == 0 || count(t, e, `SELECT COUNT(*) FROM audit`) != before+1 {
			t.Fatalf("%s %s wrote no single audit row %s", s.method, s.path, s.action)
		}
	}
	var log Page[AuditEntry]
	lead.get("/api/audit?action=macro.create", &log)
	if log.Total != 1 || log.Items[0].Actor != "Leon Berg" {
		t.Fatalf("audit list: %+v", log)
	}
	if status, body := lead.write("PUT", "/api/sla", map[string]any{"items": []Policy{{"low", 600, 60}, {"normal", 30, 300}, {"high", 20, 200}, {"urgent", 10, 100}}}); status != 422 || fieldsOf(t, body)["low.resolutionMinutes"] == "" {
		t.Fatalf("sla validation: %d %s", status, body)
	}
}

func TestSettingsViewsAndSearch(t *testing.T) {
	e := newEnv(t)
	c := e.agent()
	if status, body := c.write("PUT", "/api/me", map[string]any{"name": "A", "language": "xx", "theme": "pink"}); status != 422 || len(fieldsOf(t, body)) != 3 {
		t.Fatalf("settings validation: %d %s", status, body)
	}
	if status, body := c.write("POST", "/api/views", map[string]any{"name": "Shared try", "query": "", "shared": true}); status != 422 || fieldsOf(t, body)["shared"] == "" {
		t.Fatalf("agent shares: %d %s", status, body)
	}
	var views struct{ Items []View }
	c.get("/api/views", &views)
	if len(views.Items) < 4 {
		t.Fatalf("views: %+v", views.Items)
	}
	var someoneElses View
	for _, v := range views.Items {
		if v.OwnerID != 1 {
			someoneElses = v
		}
	}
	if status, _ := c.write("DELETE", fmt.Sprintf("/api/views/%d", someoneElses.ID), nil); status != 403 {
		t.Fatalf("delete a shared view of another: %d", status)
	}
	var hits struct{ Items []searchHit }
	c.get("/api/search?q=refund", &hits)
	if len(hits.Items) == 0 {
		t.Fatal("search found nothing")
	}
	var customers Page[Customer]
	if c.get("/api/customers?sort=tickets&dir=desc&size=5", &customers) != 200 || len(customers.Items) != 5 || customers.Items[0].Tickets < customers.Items[4].Tickets {
		t.Fatalf("customers: %+v", customers)
	}
	var orgs Page[Organisation]
	if c.get("/api/organisations?size=5", &orgs) != 200 || orgs.Total != testSeed.Orgs {
		t.Fatalf("organisations: %+v", orgs.Total)
	}
}

func TestDashboard(t *testing.T) {
	e := newEnv(t)
	var d Dashboard
	if e.agent().get("/api/dashboard?days=14", &d) != 200 {
		t.Fatal("dashboard")
	}
	if d.Open != count(t, e, `SELECT COUNT(*) FROM tickets WHERE status IN ('new','open','pending')`) || len(d.Daily) != 14 || len(d.Queues) != 5 || d.Breached == 0 {
		t.Fatalf("dashboard: open %d daily %d queues %d breached %d", d.Open, len(d.Daily), len(d.Queues), d.Breached)
	}
	sum := 0
	for _, q := range d.Queues {
		sum += q.Open
	}
	if sum != d.Open {
		t.Fatalf("queue loads add up to %d, open is %d", sum, d.Open)
	}
	if e.agent().get("/api/dashboard?days=1", nil) != 422 {
		t.Fatal("days out of range")
	}
}

func TestSeedIsDeterministicAndLarge(t *testing.T) {
	sum := func() (int, string) {
		s, err := openStore(filepath.Join(t.TempDir(), "seed.sqlite"))
		if err != nil {
			t.Fatal(err)
		}
		defer s.db.Close()
		if err = s.seed(testNow, demoSeed); err != nil {
			t.Fatal(err)
		}
		var tickets, messages int
		var digest string
		s.db.QueryRow(`SELECT COUNT(*) FROM tickets`).Scan(&tickets)
		s.db.QueryRow(`SELECT COUNT(*) FROM messages`).Scan(&messages)
		s.db.QueryRow(`SELECT group_concat(subject||status||created_at, '|') FROM (SELECT * FROM tickets ORDER BY id LIMIT 300)`).Scan(&digest)
		return tickets, fmt.Sprintf("%d %d %s", tickets, messages, digest)
	}
	n1, a := sum()
	_, b := sum()
	if n1 < 10000 {
		t.Fatalf("only %d tickets", n1)
	}
	if a != b {
		t.Fatal("the seed differs between runs")
	}
}

func TestMigrationsAreIdempotent(t *testing.T) {
	path := filepath.Join(t.TempDir(), "m.sqlite")
	s, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	s.db.Close()
	s, err = openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	var v int
	s.db.QueryRow(`SELECT MAX(version) FROM schema_migrations`).Scan(&v)
	if v != len(migrations) {
		t.Fatalf("schema version %d, want %d", v, len(migrations))
	}
}
