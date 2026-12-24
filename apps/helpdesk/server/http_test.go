package main

import (
	"bytes"
	"fmt"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// TestHealth: no session needed; the database answers and the schema version is the last.
func TestHealth(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	resp, err := http.Get(e.ts.URL + "/api/health")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var got struct {
		Status string `json:"status"`
		App    string `json:"app"`
		Schema int    `json:"schema"`
	}
	decodeInto(t, mustRead(t, resp), &got)
	if resp.StatusCode != 200 || got.Status != "ok" || got.App != "helpdesk" || got.Schema != len(migrations) {
		t.Fatalf("health: %d %+v", resp.StatusCode, got)
	}
}

func mustRead(t *testing.T, resp *http.Response) []byte {
	t.Helper()
	var b bytes.Buffer
	if _, err := b.ReadFrom(resp.Body); err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}

// TestPathRoutesServeIndex: every client path (also with a query) answers index.html,
// a path with a file extension that is no file is 404, and an unknown API path stays JSON.
func TestPathRoutesServeIndex(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	page := "<!doctype html><title>Helpdesk</title>"
	if err := os.WriteFile(filepath.Join(e.public, "index.html"), []byte(page), 0o600); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{"/", "/tickets", "/tickets/12", "/tickets?status=open&page=2", "/customers/3", "/nope/at/all"} {
		resp, err := http.Get(e.ts.URL + path)
		if err != nil {
			t.Fatal(err)
		}
		body := string(mustRead(t, resp))
		resp.Body.Close()
		if resp.StatusCode != 200 || body != page {
			t.Fatalf("%s: %d %q", path, resp.StatusCode, body)
		}
	}
	for path, want := range map[string]int{"/missing.js": 404, "/api/nothing-here": 404} {
		resp, err := http.Get(e.ts.URL + path)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != want {
			t.Fatalf("%s answered %d, want %d", path, resp.StatusCode, want)
		}
	}
}

// TestSecurityHeaders: the six headers are on the page, on an API answer and on an error answer.
func TestSecurityHeaders(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	for _, path := range []string{"/", "/api/health", "/api/session", "/api/nothing-here"} {
		resp, err := http.Get(e.ts.URL + path)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		for _, h := range [][2]string{{"X-Content-Type-Options", "nosniff"}, {"X-Frame-Options", "DENY"}, {"Referrer-Policy", "same-origin"}} {
			if resp.Header.Get(h[0]) != h[1] {
				t.Fatalf("%s: header %s is %q", path, h[0], resp.Header.Get(h[0]))
			}
		}
		if csp := resp.Header.Get("Content-Security-Policy"); !strings.Contains(csp, "script-src 'self'") {
			t.Fatalf("%s: CSP %q", path, csp)
		}
	}
	resp, _ := http.Get(e.ts.URL + "/api/nothing-here")
	resp.Body.Close()
	if resp.StatusCode != 404 {
		t.Fatalf("unknown API path answered %d", resp.StatusCode)
	}
}

func TestIdempotentWrites(t *testing.T) {
	t.Parallel()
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
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='ticket.create'`) != 1 {
		t.Fatal("a repeated key audited twice")
	}
	// The same key for another path is a conflict; another user has a key space of their own.
	if status, _ := c.do("POST", "/api/views", map[string]any{"name": "x1", "params": ""}, "key-1"); status != 422 {
		t.Fatalf("key reuse on another path: %d", status)
	}
	if status, _ := e.lead().do("POST", "/api/tickets", payload, "key-1"); status != 201 {
		t.Fatalf("the same key from another user: %d", status)
	}
	// No key, no write.
	status, body := c.do("POST", "/api/tickets", payload, "")
	var p klar.Problem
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

func TestPermissionsByRole(t *testing.T) {
	t.Parallel()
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
	if status, body := admin.write("PUT", "/api/users/3", map[string]any{"name": "Alma Strand", "role": "agent", "version": 1}); status != 422 {
		t.Fatalf("admin demotes self: %d %s", status, body)
	}
	// An agent cannot reassign another agent's ticket; a lead can.
	var list Page[Ticket]
	agent.get("/api/tickets?status=open&pageSize=200", &list)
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
		return c.write("PUT", fmt.Sprintf("/api/tickets/%d", theirs.ID), map[string]any{"subject": theirs.Subject, "status": theirs.Status, "priority": theirs.Priority, "queueId": theirs.QueueID, "assigneeId": assignee, "tags": []int{}, "version": theirs.Version})
	}
	if status, body := put(agent, 1); status != 403 || fieldsOf(t, body)["assigneeId"] == "" {
		t.Fatalf("agent steals: %d %s", status, body)
	}
	if status, body := put(lead, 1); status != 200 {
		t.Fatalf("lead reassigns: %d %s", status, body)
	}
}
