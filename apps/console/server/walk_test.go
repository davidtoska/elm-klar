package main

import (
	"flag"
	"fmt"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"sort"
	"strings"
	"testing"
)

func fill(pattern string, tenant, id int64) string {
	p := strings.ReplaceAll(pattern, "{tenant}", fmt.Sprint(tenant))
	return strings.ReplaceAll(p, "{id}", fmt.Sprint(id))
}

// probe handlers for the walking tests: a write that always writes, and a query that reads.
func probeWrite(c *Ctx) (any, error) {
	if _, err := c.DB.Exec(`INSERT INTO number_series(name,next) VALUES('probe',2) ON CONFLICT(name) DO UPDATE SET next=next+1`); err != nil {
		return nil, err
	}
	if err := c.audit("probe.write", "probe", 0, "probe", nil); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true}, nil
}

func probeQuery(c *Ctx) (any, error) { return map[string]any{"ok": true}, nil }

// holds says whether a demo user has a permission on a route's scope.
func holds(ts *testServer, d demoAccount, rt route, nordlys int64) bool {
	if d.Kind == "staff" {
		if rt.scope == "tenant" {
			return setOf(staffTenantPerms(d.Role))[rt.permission]
		}
		return setOf(staffPlatform[d.Role])[rt.permission]
	}
	if rt.scope == "platform" {
		return false
	}
	var role int64
	if err := ts.store.db.QueryRow(`SELECT role_id FROM users WHERE email=?`, d.Email).Scan(&role); err != nil {
		ts.t.Fatal(err)
	}
	p, err := memberPerms(ts.store.db, role)
	if err != nil {
		ts.t.Fatal(err)
	}
	return p[rt.permission]
}

func TestRouteTableShape(t *testing.T) {
	ts := newTestServer(t)
	seen := map[string]bool{}
	for _, rt := range ts.srv.routes {
		key := rt.method + " " + rt.pattern
		if seen[key] {
			t.Errorf("%s is registered twice", key)
		}
		seen[key] = true
		switch rt.kind {
		case "read":
			if rt.method != "GET" {
				t.Errorf("%s: a read that is not a GET", key)
			}
		case "write":
			if rt.method == "GET" {
				t.Errorf("%s: a write that is a GET", key)
			}
		case "query":
			if rt.method != "POST" {
				t.Errorf("%s: a query that is not a POST", key)
			}
		default:
			t.Errorf("%s: kind %q", key, rt.kind)
		}
		switch rt.scope {
		case "platform":
			if !isPlatformPermission(rt.permission) || strings.Contains(rt.pattern, "{tenant}") {
				t.Errorf("%s: platform route with permission %q", key, rt.permission)
			}
		case "tenant":
			if !isTenantPermission(rt.permission) || !strings.Contains(rt.pattern, "{tenant}") {
				t.Errorf("%s: tenant route with permission %q", key, rt.permission)
			}
		case "signedIn", "open":
			if rt.permission != "" {
				t.Errorf("%s: %s route names a permission", key, rt.scope)
			}
		default:
			t.Errorf("%s: scope %q", key, rt.scope)
		}
		if rt.scope == "open" && rt.kind == "write" {
			t.Errorf("%s: an open route cannot be a change", key)
		}
		if rt.handler == nil {
			t.Errorf("%s has no handler", key)
		}
	}
	if len(ts.srv.routes) < 12 {
		t.Errorf("only %d routes", len(ts.srv.routes))
	}
}

func TestEveryWriteNeedsItsPermission(t *testing.T) {
	ts := newTestServer(t)
	nordlys := ts.tenantID("nordlys")
	// This slice has no write that needs a permission yet, so the walk is proven on probe
	// routes registered on this server only; later slices' real routes are walked the same way.
	ts.srv.register(route{kind: "write", method: "POST", pattern: "/api/probe/platform", scope: "platform", permission: "tenant.update", handler: probeWrite})
	ts.srv.register(route{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/probe", scope: "tenant", permission: "member.invite", handler: probeWrite})
	ts.srv.register(route{kind: "query", method: "POST", pattern: "/api/probe/query", scope: "platform", permission: "flag.write", handler: probeQuery})
	ts.srv.register(route{kind: "query", method: "POST", pattern: "/api/tenants/{tenant}/probe-query", scope: "tenant", permission: "role.manage", handler: probeQuery})
	clients := map[string]*client{}
	for _, d := range demoAccounts {
		clients[d.Email] = ts.as(d.Email)
	}
	denied, allowed := 0, 0
	for _, rt := range ts.srv.routes {
		if rt.scope != "platform" && rt.scope != "tenant" {
			continue
		}
		path := fill(rt.pattern, nordlys, 1)
		for _, d := range demoAccounts {
			can := holds(ts, d, rt, nordlys)
			before := ts.snapshot()
			r := clients[d.Email].send(rt.method, path, map[string]any{})
			if !can {
				denied++
				if r.code != 403 {
					t.Errorf("%s %s as %s (%s): %d, want 403", rt.method, rt.pattern, d.Email, d.Role, r.code)
				}
				if rt.kind != "read" {
					sameSnapshot(t, before, ts.snapshot(), rt.method+" "+rt.pattern+" as "+d.Email)
				}
			} else if r.code == 403 && r.obj(t)["code"] != "customerOnly" { // support access is the customer's alone (S8)
				t.Errorf("%s %s as %s: refused although the role holds %s", rt.method, rt.pattern, d.Email, rt.permission)
			} else {
				allowed++
			}
		}
	}
	if denied < 20 || allowed < 10 {
		t.Errorf("the walk was thin: %d refusals, %d passes", denied, allowed)
	}
	// A probe write that passes really writes, so the snapshot comparison above can fail.
	before := ts.snapshot()
	if r := clients["ingrid@fjordbase.example"].send("POST", "/api/probe/platform", map[string]any{}); r.code != 200 {
		t.Fatalf("probe write as support: %d %s", r.code, r.body)
	}
	if after := ts.snapshot(); after["klar_audit"] != before["klar_audit"]+1 || after["klar_idempotency"] != before["klar_idempotency"]+1 {
		t.Error("a permitted write left no audit row and answer")
	}
}

func TestQueryRoutesWriteNothing(t *testing.T) {
	ts := newTestServer(t)
	ts.srv.register(route{kind: "query", method: "POST", pattern: "/api/probe/query", scope: "platform", permission: "tenant.read", handler: probeQuery})
	c := ts.as("sindre@fjordbase.example")
	before := ts.snapshot()
	last := ts.one(`SELECT MAX(id) FROM klar_audit`)
	for i := 0; i < 3; i++ {
		// a query takes no Idempotency-Key
		if r := c.send("POST", "/api/probe/query", map[string]any{}, "Idempotency-Key", ""); r.code != 200 {
			t.Fatalf("query: %d %s", r.code, r.body)
		}
	}
	if r := c.send("POST", "/api/probe/query", map[string]any{}, "Content-Type", "text/plain"); r.code != 415 {
		t.Errorf("query not JSON: %d", r.code)
	}
	sameSnapshot(t, before, ts.snapshot(), "query")
	if ts.one(`SELECT MAX(id) FROM klar_audit`) != last {
		t.Error("a query wrote an audit row")
	}
}

func TestMemberCannotReachOtherTenant(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	own, other := ts.tenantID("nordlys"), ts.tenantID("vestkyst")
	foreignMember := ts.one(`SELECT id FROM users WHERE tenant_id=? AND kind='member' ORDER BY id LIMIT 1`, other)
	walked := 0
	for _, rt := range ts.srv.routes {
		if rt.scope != "tenant" {
			continue
		}
		walked++
		r := kari.send(rt.method, fill(rt.pattern, other, foreignMember), map[string]any{})
		if r.code != 404 {
			t.Errorf("%s %s with another tenant: %d, want 404", rt.method, rt.pattern, r.code)
		}
		if strings.Contains(rt.pattern, "{id}") {
			r := kari.send(rt.method, fill(rt.pattern, own, foreignMember), map[string]any{})
			if r.code != 404 {
				t.Errorf("%s %s with another tenant's record: %d, want 404", rt.method, rt.pattern, r.code)
			}
		}
	}
	if walked < 3 {
		t.Errorf("walked %d tenant routes", walked)
	}
	// Platform routes are 403 for a member, and a tenant that does not exist is 404 for staff.
	for _, rt := range ts.srv.routes {
		if rt.scope == "platform" {
			if r := kari.send(rt.method, fill(rt.pattern, own, 1), map[string]any{}); r.code != 403 {
				t.Errorf("%s %s as a member: %d, want 403", rt.method, rt.pattern, r.code)
			}
		}
	}
	if r := ts.as("astrid@fjordbase.example").get("/api/tenants/999999"); r.code != 404 {
		t.Errorf("a missing tenant: %d", r.code)
	}
	if r := ts.as("astrid@fjordbase.example").get("/api/tenants/abc"); r.code != 404 {
		t.Errorf("a malformed tenant: %d", r.code)
	}
}

func TestClosedAndSuspendedTenantStates(t *testing.T) {
	ts := newTestServer(t)
	nordlys := ts.tenantID("nordlys")
	kari := ts.as("kari@nordlys.example")
	if _, err := ts.store.db.Exec(`UPDATE tenants SET status='cancelled', closed_at='2026-12-03T09:00:00Z', delete_after=NULL WHERE id=?`, nordlys); err != nil {
		t.Fatal(err)
	}
	if r := kari.get(fmt.Sprintf("/api/tenants/%d/members", nordlys)); r.code != 409 || r.obj(t)["code"] != "tenantClosed" {
		t.Errorf("members of a closed tenant: %d %s", r.code, r.body)
	}
	r := kari.get(fmt.Sprintf("/api/tenants/%d", nordlys))
	body := r.obj(t)
	if r.code != 200 || body["status"] != "cancelled" || body["closedAt"] == nil || body["orgNumber"] != nil {
		t.Errorf("the closed tenant's own page: %d %s", r.code, r.body)
	}
	if r := ts.as("astrid@fjordbase.example").get(fmt.Sprintf("/api/tenants/%d/members", nordlys)); r.code != 200 {
		t.Errorf("staff reading a closed tenant: %d", r.code)
	}
	ts.srv.register(route{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/probe-member", scope: "tenant", permission: "member.invite", handler: probeWrite})
	ts.srv.register(route{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/probe-billing", scope: "tenant", permission: "billing.changePlan", handler: probeWrite})
	if _, err := ts.store.db.Exec(`UPDATE tenants SET status='suspended', closed_at=NULL WHERE id=?`, nordlys); err != nil {
		t.Fatal(err)
	}
	if r := kari.send("POST", fmt.Sprintf("/api/tenants/%d/probe-member", nordlys), map[string]any{}); r.code != 409 || r.obj(t)["code"] != "tenantSuspended" {
		t.Errorf("a write on a suspended tenant: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", fmt.Sprintf("/api/tenants/%d/probe-billing", nordlys), map[string]any{}); r.code != 200 {
		t.Errorf("billing on a suspended tenant: %d %s", r.code, r.body)
	}
	if r := kari.get(fmt.Sprintf("/api/tenants/%d/members", nordlys)); r.code != 200 {
		t.Errorf("reading a suspended tenant: %d", r.code)
	}
}

func TestOpenRoutesAreListed(t *testing.T) {
	ts := newTestServer(t)
	want := []string{"GET /api/demo-users", "GET /api/health", "GET /api/invitations/accept/{token}", "GET /api/sso/{slug}", "POST /api/invitations/accept/{token}", "POST /api/session", "POST /api/session/switch", "POST /api/sso/{slug}"}
	got := []string{}
	for _, rt := range ts.srv.app.Routes() {
		if rt.Permission == klar.Public {
			got = append(got, rt.Method+" "+rt.Pattern)
		}
	}
	sort.Strings(got)
	if strings.Join(got, "|") != strings.Join(want, "|") {
		t.Errorf("open routes %v, want %v: an open route is added by changing this list in the same commit", got, want)
	}
	for _, rt := range routeTable(false) {
		if rt.pattern == "/api/demo-users" || rt.pattern == "/api/sso/{slug}" {
			t.Error("the demo route exists without --demo")
		}
	}
}

// TestEveryRouteIsHit fails when a registered route was never requested by any test of the
// whole run. It needs the whole run, so it stands down when -run narrows the tests.
func TestEveryRouteIsHit(t *testing.T) {
	if f := flag.Lookup("test.run"); f != nil && f.Value.String() != "" {
		t.Skip("needs the whole run: -run is set")
	}
	hits.mu.Lock()
	defer hits.mu.Unlock()
	for _, rt := range routeTable(true) {
		if hits.m[rt.method+" "+rt.pattern] == 0 {
			t.Errorf("no test requested %s %s", rt.method, rt.pattern)
		}
	}
	for _, pattern := range personalRoutes {
		if hits.m[pattern] == 0 {
			t.Errorf("no test requested %s", pattern)
		}
	}
}
