package main

import (
	"bytes"
	"io"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// emptyDesk is a server without demo data, as an installation starts.
func emptyDesk(t *testing.T) *env {
	t.Helper()
	s, err := newServer(filepath.Join(t.TempDir(), "desk.sqlite"), func() time.Time { return testNow }, false, nil)
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(s)
	t.Cleanup(func() { ts.Close(); s.app.Close() })
	return &env{t, s.store, ts, s, ""}
}

const deskPassword = "a-long-desk-password"

// The way from an empty file to a solved ticket, by the command and then the API only.
func TestRealDeskFromNothing(t *testing.T) {
	t.Parallel()
	e := emptyDesk(t)
	var out bytes.Buffer
	cfg := config{createAdmin: "Kari@Desk.test", adminName: "Kari Moe"}
	if err := runCreateAdmin(e.store, testNow, cfg, strings.NewReader(deskPassword+"\r\n"), &out); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(out.String(), deskPassword) {
		t.Fatal("the command printed the password")
	}
	admin := e.as("kari@desk.test", deskPassword)
	if admin.get("/api/demo-users", nil) == 200 {
		t.Fatal("a real desk has demo routes")
	}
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
	queue := made("/api/queues", map[string]any{"name": "Invoices", "description": "Money"})
	org := made("/api/organisations", map[string]any{"name": "Fjord AS", "domain": "fjord.example", "plan": "business", "mrrMinor": 120000})
	made("/api/users", map[string]any{"name": "Per Agent", "email": "per@desk.test", "role": "agent", "password": "per-has-a-password", "queues": []int64{queue}})
	customer := made("/api/customers", map[string]any{"name": "Liv Dahl", "email": "liv@fjord.example", "orgId": org, "language": "nb"})
	per := e.as("per@desk.test", "per-has-a-password")
	status, raw := per.write("POST", "/api/tickets", map[string]any{"subject": "Wrong amount", "body": "The invoice is wrong.", "priority": "high", "channel": "email", "customerId": customer, "queueId": queue})
	if status != 201 {
		t.Fatalf("ticket: %d %s", status, raw)
	}
	var plan string
	if err := e.store.db.QueryRow(`SELECT p.name FROM tickets t JOIN sla_plans p ON p.id=t.sla_plan_id WHERE t.customer_id=?`, customer).Scan(&plan); err != nil || plan != "Business" {
		t.Fatalf("the ticket got the plan %q (%v)", plan, err)
	}
	var topics struct {
		Items []struct {
			ID       int64
			ParentID *int64
		}
	}
	if per.get("/api/topics", &topics); len(topics.Items) == 0 {
		t.Fatal("no contact reasons: a ticket could not be solved")
	}
	// Every screen a desk opens first answers on a desk with almost nothing in it.
	for _, path := range []string{"/api/session", "/api/tickets", "/api/inbox?view=needsReply", "/api/customers", "/api/organisations", "/api/dashboard/counts", "/api/sla/plans", "/api/queues", "/api/kb/articles", "/api/macros", "/api/audit", "/api/users?page=1"} {
		if status := admin.get(path, nil); status != 200 {
			t.Errorf("%s: %d", path, status)
		}
	}
}

func TestCreateAdminRefusals(t *testing.T) {
	t.Parallel()
	e := emptyDesk(t)
	for name, try := range map[string][3]string{
		"not an email":   {"kari", "Kari Moe", deskPassword},
		"short password": {"kari@desk.test", "Kari Moe", "short"},
		"short name":     {"kari@desk.test", "K", deskPassword},
	} {
		if err := createAdmin(e.store, testNow, try[0], try[1], try[2]); err == nil {
			t.Errorf("%s was accepted", name)
		}
	}
	if count(t, e, `SELECT COUNT(*) FROM users`)+count(t, e, `SELECT COUNT(*) FROM queues`) != 0 {
		t.Fatal("a refused command wrote rows")
	}
	if demoRefusal(e.store) != "" {
		t.Fatal("an empty database may become the demo")
	}
	if err := createAdmin(e.store, testNow, "kari@desk.test", "", deskPassword); err != nil {
		t.Fatal(err)
	}
	if err := createAdmin(e.store, testNow, "ola@desk.test", "Ola Nes", deskPassword); err == nil || !strings.Contains(err.Error(), "already has an administrator") {
		t.Fatalf("a second first administrator: %v", err)
	}
	if demoRefusal(e.store) == "" {
		t.Fatal("--demo would write the synthetic company into a real desk")
	}
	if _, err := parseFlags([]string{"--demo", "--create-admin", "kari@desk.test"}, io.Discard); err == nil {
		t.Fatal("--create-admin with --demo was accepted")
	}
	demo := newEnv(t)
	if err := createAdmin(demo.store, testNow, "kari@desk.test", "Kari Moe", deskPassword); err == nil || !strings.Contains(err.Error(), "demo") {
		t.Fatalf("an administrator from the command line in the demo: %v", err)
	}
}

func TestCreateOrganisation(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	good := func(change map[string]any) map[string]any {
		body := map[string]any{"name": "Nordlys Kraft", "domain": " Nordlys.Example ", "plan": "business", "mrrMinor": 250000, "accountManagerId": nil, "notes": "New"}
		for k, v := range change {
			body[k] = v
		}
		return body
	}
	for role, c := range map[string]*client{"observer": e.observer(), "agent": e.agent(), "editor": e.editor()} {
		if status, _ := c.write("POST", "/api/organisations", good(nil)); status != 403 {
			t.Errorf("%s: %d, want 403", role, status)
		}
	}
	for field, bad := range map[string]any{"name": "x", "domain": "not a domain", "plan": "gold", "mrrMinor": -1, "accountManagerId": 99999} {
		if status, raw := lead.write("POST", "/api/organisations", good(map[string]any{field: bad})); status != 422 || fieldsOf(t, raw)[field] == "" {
			t.Errorf("%s=%v: %d %s", field, bad, status, raw)
		}
	}
	status, raw := lead.write("POST", "/api/organisations", good(nil))
	if status != 201 {
		t.Fatalf("create: %d %s", status, raw)
	}
	var made OrganisationDetail
	decodeInto(t, raw, &made)
	if made.Name != "Nordlys Kraft" || made.Domain != "nordlys.example" || made.Plan != "business" || made.MrrMinor != 250000 || made.Version != 1 || len(made.SlaPlans) == 0 {
		t.Fatalf("made: %+v", made)
	}
	if status, raw = lead.write("POST", "/api/organisations", good(map[string]any{"name": "NORDLYS kraft"})); status != 422 || fieldsOf(t, raw)["name"] == "" {
		t.Fatalf("the same name again: %d %s", status, raw)
	}
	// The name and the domain can be corrected; a change without them leaves them.
	path := "/api/organisations/" + itoa(made.ID)
	if status, raw = lead.write("PUT", path, made.body(map[string]any{"name": "Nordlys Energi", "domain": ""})); status != 200 {
		t.Fatalf("rename: %d %s", status, raw)
	}
	decodeInto(t, raw, &made)
	if status, raw = lead.write("PUT", path, made.body(nil)); status != 200 {
		t.Fatalf("change without the name: %d %s", status, raw)
	}
	decodeInto(t, raw, &made)
	if made.Name != "Nordlys Energi" || made.Domain != "" {
		t.Fatalf("after the changes: %+v", made)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='organisation.create'`) != 1 {
		t.Fatal("the new organisation was not audited once")
	}
}

func TestCreateQueue(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin := e.admin()
	body := map[string]any{"name": "Partners", "description": "Resellers", "restricted": true}
	for role, c := range map[string]*client{"observer": e.observer(), "agent": e.agent(), "editor": e.editor(), "lead": e.lead()} {
		if status, _ := c.write("POST", "/api/queues", body); status != 403 {
			t.Errorf("%s: %d, want 403", role, status)
		}
	}
	if status, raw := admin.write("POST", "/api/queues", map[string]any{"name": "Billing"}); status != 422 || fieldsOf(t, raw)["name"] == "" {
		t.Fatalf("a name that is taken: %d %s", status, raw)
	}
	status, raw := admin.write("POST", "/api/queues", body)
	if status != 201 {
		t.Fatalf("create: %d %s", status, raw)
	}
	var q QueueInfo
	decodeInto(t, raw, &q)
	if q.Name != "Partners" || !q.Restricted || q.Version != 1 || len(q.Members) != 0 {
		t.Fatalf("made: %+v", q)
	}
	// Restricted and without members: nobody but an administrator sees it.
	var seen queueAnswer
	e.lead().get("/api/queues", &seen)
	for _, other := range seen.Items {
		if other.ID == q.ID {
			t.Fatal("a lead who is not a member sees the restricted queue")
		}
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='queue.create'`) != 1 {
		t.Fatal("the new queue was not audited once")
	}
}
