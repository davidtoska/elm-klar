package main

import (
	"fmt"
	"testing"
)

func TestDashboardTilesCore(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	for _, tile := range []string{"tenants", "trials", "members", "invitations"} {
		r := astrid.get("/api/dashboard/" + tile)
		if r.code != 200 {
			t.Fatalf("tile %s: %d %s", tile, r.code, r.body)
		}
	}
	body := astrid.get("/api/dashboard/tenants").obj(t)
	if int(ts.one(`SELECT COUNT(*) FROM tenants WHERE status='active'`)) != int(body["active"].(float64)) {
		t.Errorf("active tenants %v", body)
	}
	if int(ts.one(`SELECT COUNT(*) FROM tenants`)) != int(body["total"].(float64)) {
		t.Errorf("total tenants %v", body)
	}
	members := astrid.get("/api/dashboard/members").obj(t)
	if int(ts.one(`SELECT COUNT(*) FROM users WHERE kind='member' AND active=1`)) != int(members["active"].(float64)) {
		t.Errorf("members %v", members)
	}
	inv := astrid.get("/api/dashboard/invitations").obj(t)
	if int(ts.one(`SELECT COUNT(*) FROM invitations WHERE status='pending'`)) != int(inv["pending"].(float64)) {
		t.Errorf("invitations %v", inv)
	}
	if r := astrid.get("/api/dashboard/nope"); r.code != 404 {
		t.Errorf("unknown tile: %d", r.code)
	}
	if r := ts.as("kari@nordlys.example").get("/api/dashboard/tenants"); r.code != 403 {
		t.Errorf("tile as a member: %d", r.code)
	}
	if r := ts.anon().get("/api/dashboard/tenants"); r.code != 401 {
		t.Errorf("tile signed out: %d", r.code)
	}
}

func TestProfileAndOwnSessions(t *testing.T) {
	ts := newTestServer(t)
	c := ts.as("ola@nordlys.example")
	if r := c.send("PUT", "/api/profile", map[string]any{"name": "  "}); r.code != 422 {
		t.Errorf("empty name: %d", r.code)
	}
	long := make([]byte, 121)
	for i := range long {
		long[i] = 'a'
	}
	if r := c.send("PUT", "/api/profile", map[string]any{"name": string(long)}); r.code != 422 {
		t.Errorf("121 characters: %d", r.code)
	}
	r := c.send("PUT", "/api/profile", map[string]any{"name": "Ola H. Hansen"})
	if r.code != 200 || r.obj(t)["user"].(map[string]any)["name"] != "Ola H. Hansen" {
		t.Fatalf("rename: %d %s", r.code, r.body)
	}
	if ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='profile.update'`) != 1 {
		t.Error("no audit row for the rename")
	}
	// a second browser of the same person
	other := ts.anon()
	if r := other.send("POST", "/api/session", map[string]any{"email": "ola@nordlys.example", "password": "console-integrations-1"}); r.code != 200 {
		t.Fatalf("second sign-in: %d", r.code)
	}
	list := c.get("/api/profile/sessions").items(t)
	if len(list) < 2 {
		t.Fatalf("sessions: %d", len(list))
	}
	var current, foreign string
	for _, s := range list {
		if s["current"] == true {
			current = s["id"].(string)
		}
	}
	for _, s := range other.get("/api/profile/sessions").items(t) {
		if s["current"] == true {
			foreign = s["id"].(string)
		}
	}
	if current == "" || foreign == "" {
		t.Fatalf("current %q other %q", current, foreign)
	}
	if r := c.send("DELETE", "/api/profile/sessions/"+current, nil); r.code != 409 {
		t.Errorf("revoke the current session: %d", r.code)
	}
	if r := c.send("DELETE", "/api/profile/sessions/0000000000000000", nil); r.code != 404 {
		t.Errorf("unknown session: %d", r.code)
	}
	if r := c.send("DELETE", "/api/profile/sessions/"+foreign, nil); r.code != 200 {
		t.Errorf("revoke: %d %s", r.code, r.body)
	}
	if r := other.get("/api/session"); r.code != 401 {
		t.Errorf("the revoked session still works: %d", r.code)
	}
	// Kari cannot revoke Ola's session by its id
	kari := ts.as("kari@nordlys.example")
	if r := kari.send("DELETE", "/api/profile/sessions/"+current, nil); r.code != 404 {
		t.Errorf("another person's session: %d", r.code)
	}
	nb := ts.as("emma@nordlys.example")
	nb.lang = "nb"
	if r := nb.send("PUT", "/api/profile", map[string]any{"name": ""}); r.code != 422 || r.obj(t)["fields"].(map[string]any)["name"] != "Skriv inn et navn på 1 til 120 tegn." {
		t.Errorf("Norwegian message: %d %s", r.code, r.body)
	}
}

func TestDemoSwitchOnlyWithDemo(t *testing.T) {
	ts := newTestServer(t)
	c := ts.as("ingrid@fjordbase.example")
	before := ts.one(`SELECT COUNT(*) FROM klar_sessions s JOIN users u ON u.id=s.user_id WHERE u.email='ingrid@fjordbase.example'`)
	r := c.send("POST", "/api/session/switch", map[string]any{"email": "kari@nordlys.example"})
	if r.code != 200 {
		t.Fatalf("switch: %d %s", r.code, r.body)
	}
	s := r.obj(t)
	if s["scope"] != "member" || s["tenantId"] == nil {
		t.Errorf("after the switch: %s", r.body)
	}
	if got := c.get("/api/session").obj(t)["user"].(map[string]any)["email"]; got != "kari@nordlys.example" {
		t.Errorf("cookie not replaced: %v", got)
	}
	if ts.one(`SELECT COUNT(*) FROM klar_sessions s JOIN users u ON u.id=s.user_id WHERE u.email='ingrid@fjordbase.example'`) != before-1 {
		t.Error("the old session was kept")
	}
	if r := c.send("POST", "/api/session/switch", map[string]any{"email": "nobody@example.com"}); r.code != 422 {
		t.Errorf("a stranger: %d", r.code)
	}
	var someone string
	if err := ts.store.db.QueryRow(`SELECT email FROM users WHERE kind='member' AND email NOT LIKE '%nordlys.example' LIMIT 1`).Scan(&someone); err != nil {
		t.Fatal(err)
	}
	if r := c.send("POST", "/api/session/switch", map[string]any{"email": someone}); r.code != 422 {
		t.Errorf("a seeded member that is not a demo user: %d", r.code)
	}
	plain := newTestServerCfg(t, testConfig(false))
	if r := plain.anon().send("POST", "/api/session/switch", map[string]any{"email": "kari@nordlys.example"}); r.code != 404 && r.code != 405 {
		t.Errorf("switch without --demo: %d", r.code)
	}
	for _, rt := range plain.srv.routes {
		if rt.pattern == "/api/session/switch" {
			t.Error("the route exists without --demo")
		}
	}
	_ = fmt.Sprint
}
