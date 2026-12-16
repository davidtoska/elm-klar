package main

import (
	"fmt"
	"testing"
	"time"
)

const (
	ingrid = "ingrid@fjordbase.example"
	astrid = "astrid@fjordbase.example"
	kari   = "kari@nordlys.example"
	ola    = "ola@nordlys.example"
)

func (ts *testServer) userID(email string) int64 {
	return ts.one(`SELECT id FROM users WHERE email=?`, email)
}

func (ts *testServer) startAs(c *client, memberEmail string, extra map[string]any) *result {
	body := map[string]any{"tenantId": ts.tenantID("nordlys"), "memberId": ts.userID(memberEmail), "reason": "ticket 4812: check the role", "minutes": 30}
	for k, v := range extra {
		body[k] = v
	}
	return c.send("POST", "/api/impersonations", body)
}

func sessionEmail(t *testing.T, c *client) (string, map[string]any) {
	t.Helper()
	r := c.get("/api/session")
	if r.code != 200 {
		t.Fatalf("session: %d %s", r.code, r.body)
	}
	body := r.obj(t)
	return body["user"].(map[string]any)["email"].(string), body
}

func probes(ts *testServer) {
	ts.srv.register(route{kind: "query", method: "POST", pattern: "/api/tenants/{tenant}/probe-query", scope: "tenant", permission: "member.read", handler: probeQuery})
	ts.srv.register(route{kind: "write", method: "POST", pattern: "/api/tenants/{tenant}/probe-write", scope: "tenant", permission: "member.read", handler: probeWrite})
}

func TestImpersonationRules(t *testing.T) {
	ts := newTestServer(t)
	probes(ts)
	nordlys := ts.tenantID("nordlys")
	if n := ts.count("impersonations"); n != smallSeed.support {
		t.Errorf("%d seeded sessions, want %d", n, smallSeed.support)
	}
	in := ts.as(ingrid)
	// Who may start: support and admin; billing, engineer and viewer may not; a member may not.
	for _, email := range []string{"jonas@fjordbase.example", "marte@fjordbase.example", "sindre@fjordbase.example", kari} {
		if r := ts.startAs(ts.as(email), ola, nil); r.code != 403 {
			t.Errorf("%s started a session: %d", email, r.code)
		}
	}
	// A reason of 10 characters, a length of 15, 30 or 60, a member of that tenant.
	if r := ts.startAs(in, ola, map[string]any{"reason": "short"}); r.code != 422 || r.obj(t)["fields"].(map[string]any)["reason"] == nil {
		t.Errorf("short reason: %d %s", r.code, r.body)
	}
	if r := ts.startAs(in, ola, map[string]any{"minutes": 20}); r.code != 422 {
		t.Errorf("20 minutes: %d", r.code)
	}
	if r := ts.startAs(in, ola, map[string]any{"tenantId": ts.tenantID("vestkyst")}); r.code != 404 {
		t.Errorf("a member of another tenant: %d", r.code)
	}
	// Writes need impersonate.write, which support does not hold.
	if r := ts.startAs(in, ola, map[string]any{"mode": "write"}); r.code != 403 {
		t.Errorf("write mode as support: %d", r.code)
	}
	if r := ts.startAs(in, ola, nil); r.code != 201 {
		t.Fatalf("start: %d %s", r.code, r.body)
	}
	email, body := sessionEmail(t, in)
	imp, _ := body["impersonation"].(map[string]any)
	actor, _ := body["actor"].(map[string]any)
	if email != ola || imp == nil || imp["mode"] != "read" || actor == nil || actor["email"] != ingrid || body["scope"] != "member" {
		t.Fatalf("session while viewing as Ola: %s", fmt.Sprint(body))
	}
	// Read: a query passes, a read passes, a write is read-only, the blocked list is closed.
	if r := in.send("POST", fmt.Sprintf("/api/tenants/%d/probe-query", nordlys), map[string]any{}, "Idempotency-Key", ""); r.code != 200 {
		t.Errorf("a query in read mode: %d %s", r.code, r.body)
	}
	if r := in.get(fmt.Sprintf("/api/tenants/%d/members", nordlys)); r.code != 200 {
		t.Errorf("a read in read mode: %d", r.code)
	}
	if r := in.send("POST", fmt.Sprintf("/api/tenants/%d/probe-write", nordlys), map[string]any{}); r.code != 403 || r.obj(t)["code"] != "readOnlyImpersonation" {
		t.Errorf("a write in read mode: %d %s", r.code, r.body)
	}
	for _, c := range []struct{ method, path string }{
		{"PUT", "/api/preferences"}, {"PUT", "/api/profile"}, {"GET", "/api/profile/sessions"}, {"PUT", "/api/saved-views/tenants"},
		{"POST", fmt.Sprintf("/api/tenants/%d/roles", nordlys)}, {"PUT", fmt.Sprintf("/api/tenants/%d/support-access", nordlys)},
	} {
		if r := in.send(c.method, c.path, map[string]any{"mode": "dark"}); r.code != 403 || r.obj(t)["code"] != "blockedWhileImpersonating" {
			t.Errorf("%s %s while viewing: %d %s", c.method, c.path, r.code, r.body)
		}
	}
	if r := in.get("/api/tenants/" + fmt.Sprint(ts.tenantID("vestkyst"))); r.code != 404 {
		t.Errorf("another tenant while viewing as a member: %d", r.code)
	}
	if r := in.get("/api/tenants"); r.code != 403 {
		t.Errorf("a platform list while viewing as a member: %d", r.code)
	}
	// No nesting: the staff user is a member for the length of the session.
	if r := ts.startAs(in, "emma@nordlys.example", nil); r.code != 403 {
		t.Errorf("nested start: %d", r.code)
	}
	// Stop works in read mode, and the session is Ingrid's again.
	if r := in.send("DELETE", "/api/impersonations/current", nil); r.code != 200 {
		t.Fatalf("stop: %d %s", r.code, r.body)
	}
	if email, body := sessionEmail(t, in); email != ingrid || body["impersonation"] != nil {
		t.Errorf("after stop: %s", email)
	}
	if r := in.send("DELETE", "/api/impersonations/current", nil); r.code != 409 {
		t.Errorf("stop without a session: %d", r.code)
	}
	if n := ts.one(`SELECT COUNT(*) FROM impersonations WHERE staff_id=? AND end_reason='stopped' AND ended_at IS NOT NULL AND reason LIKE 'ticket 4812: check%'`, ts.userID(ingrid)); n < 1 {
		t.Error("the stopped session was not recorded")
	}
	// Sign-out in read mode ends the session with its own reason.
	if r := ts.startAs(in, ola, nil); r.code != 201 {
		t.Fatalf("second start: %d", r.code)
	}
	if r := in.send("DELETE", "/api/session", nil); r.code != 204 {
		t.Errorf("sign out while viewing: %d", r.code)
	}
	if n := ts.one(`SELECT COUNT(*) FROM impersonations WHERE end_reason='signedOut' AND staff_id=? AND started_at >= '2026-12-13'`, ts.userID(ingrid)); n != 1 {
		t.Errorf("%d sessions ended by sign-out", n)
	}
	// A deactivated member cannot be viewed.
	if _, err := ts.store.db.Exec(`UPDATE users SET active=0 WHERE email='emma@nordlys.example'`); err != nil {
		t.Fatal(err)
	}
	in = ts.as(ingrid)
	if r := ts.startAs(in, "emma@nordlys.example", nil); r.code != 409 || r.obj(t)["code"] != "memberInactive" {
		t.Errorf("deactivated member: %d %s", r.code, r.body)
	}
}

func TestImpersonationExpiresByTheClock(t *testing.T) {
	ts := newTestServer(t)
	in := ts.as(ingrid)
	if r := ts.startAs(in, ola, map[string]any{"minutes": 30}); r.code != 201 {
		t.Fatalf("start: %d", r.code)
	}
	if email, _ := sessionEmail(t, in); email != ola {
		t.Fatalf("not viewing: %s", email)
	}
	ts.srv.now = func() time.Time { return testNow.Add(29 * time.Minute) }
	if email, _ := sessionEmail(t, in); email != ola {
		t.Errorf("ended early: %s", email)
	}
	ts.srv.now = func() time.Time { return testNow.Add(31 * time.Minute) }
	if email, body := sessionEmail(t, in); email != ingrid || body["impersonation"] != nil {
		t.Errorf("after 31 minutes the next request is %s", email)
	}
	if n := ts.one(`SELECT COUNT(*) FROM audit_full WHERE action='impersonation.expire' AND actor_kind='system' AND on_behalf_of_name='Ola Hansen' AND at >= '2026-12-13'`); n != 1 {
		t.Errorf("%d expire audit rows", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM impersonations WHERE end_reason='expired' AND started_at >= '2026-12-13'`); n != 1 {
		t.Errorf("%d expired sessions", n)
	}
	// A second request does not write a second row.
	sessionEmail(t, in)
	if n := ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='impersonation.expire' AND at >= '2026-12-13'`); n != 1 {
		t.Errorf("%d expire rows after a second request", n)
	}
}

func TestImpersonatedWritesAuditBothActors(t *testing.T) {
	ts := newTestServer(t)
	nordlys := ts.tenantID("nordlys")
	ad := ts.as(astrid)
	if r := ts.startAs(ad, kari, map[string]any{"mode": "write", "reason": "ticket 4790: invite the new colleague"}); r.code != 201 {
		t.Fatalf("start: %d %s", r.code, r.body)
	}
	r := ad.send("POST", fmt.Sprintf("/api/tenants/%d/invitations", nordlys), map[string]any{"invitations": []any{map[string]any{"email": "ny.kollega@nordlys.example", "roleId": 5}}})
	if r.code != 201 && r.code != 200 {
		t.Fatalf("invite as Kari: %d %s", r.code, r.body)
	}
	var user, kind, behalf string
	var behalfID int64
	if err := ts.store.db.QueryRow(`SELECT user_name,actor_kind,on_behalf_of_name,COALESCE(on_behalf_of_id,0) FROM audit_full WHERE action='invitation.create' ORDER BY id DESC LIMIT 1`).Scan(&user, &kind, &behalf, &behalfID); err != nil {
		t.Fatal(err)
	}
	if user != "Astrid Lund" || kind != "staff" || behalf != "Kari Nordmann" || behalfID != ts.userID(kari) {
		t.Errorf("the audit row names %q (%s) on behalf of %q", user, kind, behalf)
	}
	var keyOwner int64
	if err := ts.store.db.QueryRow(`SELECT user_id FROM klar_idempotency ORDER BY rowid DESC LIMIT 1`).Scan(&keyOwner); err != nil || keyOwner != ts.userID(astrid) {
		t.Errorf("the idempotency row belongs to %d, want the staff user (%v)", keyOwner, err)
	}
	if n := ts.one(`SELECT writes FROM impersonations WHERE staff_id=? ORDER BY id DESC LIMIT 1`, ts.userID(astrid)); n != 1 {
		t.Errorf("%d writes counted", n)
	}
	// The blocked list holds in write mode too.
	if r := ad.send("POST", fmt.Sprintf("/api/tenants/%d/roles", nordlys), map[string]any{"name": "X", "baseRoleId": 5}); r.code != 403 || r.obj(t)["code"] != "blockedWhileImpersonating" {
		t.Errorf("role.manage in write mode: %d %s", r.code, r.body)
	}
	// Stopping names both people too, and the detail lists the session's audit rows.
	if r := ad.send("DELETE", "/api/impersonations/current", nil); r.code != 200 {
		t.Fatalf("stop: %d", r.code)
	}
	id := ts.one(`SELECT MAX(id) FROM impersonations`)
	d := ad.get(fmt.Sprintf("/api/impersonations/%d", id))
	if d.code != 200 {
		t.Fatalf("detail: %d %s", d.code, d.body)
	}
	rows := d.obj(t)["audit"].([]any)
	if len(rows) < 3 {
		t.Errorf("the session has %d audit rows, want start, invitation and stop", len(rows))
	}
	// The list: filters, a viewer may read it, a member may not.
	l := ts.as("sindre@fjordbase.example").get("/api/impersonations?tenant=" + fmt.Sprint(nordlys) + "&mode=write")
	if l.code != 200 || len(l.items(t)) < 2 {
		t.Errorf("list: %d %s", l.code, l.body)
	}
	if r := ts.as(kari).get("/api/impersonations"); r.code != 403 {
		t.Errorf("member list: %d", r.code)
	}
	if r := ad.get("/api/impersonations?active=maybe"); r.code != 422 {
		t.Errorf("bad filter: %d", r.code)
	}
}

func TestSupportAccessWindow(t *testing.T) {
	ts := newTestServer(t)
	nordlys := ts.tenantID("nordlys")
	path := fmt.Sprintf("/api/tenants/%d/support-access", nordlys)
	k, in := ts.as(kari), ts.as(ingrid)
	if r := k.get(path); r.code != 200 || r.obj(t)["choice"] != "open" {
		t.Fatalf("Kari reads: %d %s", r.code, r.body)
	}
	if r := in.get(path); r.code != 200 {
		t.Errorf("support reads the consent: %d", r.code)
	}
	if r := ts.as(ola).send("PUT", path, map[string]any{"until": "off"}); r.code != 403 {
		t.Errorf("Ola changes it: %d", r.code)
	}
	// No staff role can switch it on or off.
	if r := in.send("PUT", path, map[string]any{"until": "open"}); r.code != 403 {
		t.Errorf("support: %d", r.code)
	}
	if r := ts.as(astrid).send("PUT", path, map[string]any{"until": "open"}); r.code != 403 || r.obj(t)["code"] != "customerOnly" {
		t.Errorf("admin: %d %s", r.code, r.body)
	}
	if r := k.send("PUT", path, map[string]any{"until": "forever"}); r.code != 422 {
		t.Errorf("unknown choice: %d", r.code)
	}
	// Off: viewing is refused with the consent's message.
	if r := k.send("PUT", path, map[string]any{"until": "off"}); r.code != 200 || r.obj(t)["choice"] != "off" {
		t.Fatalf("off: %d %s", r.code, r.body)
	}
	if r := ts.startAs(in, ola, nil); r.code != 409 || r.obj(t)["code"] != "supportAccessDisabled" {
		t.Errorf("start while off: %d %s", r.code, r.body)
	}
	// 24 hours: allowed now, refused after the window.
	if r := k.send("PUT", path, map[string]any{"until": "24h"}); r.code != 200 || r.obj(t)["choice"] != "24h" || r.obj(t)["untilAt"] == nil {
		t.Fatalf("24h: %d %s", r.code, r.body)
	}
	if r := ts.startAs(in, ola, nil); r.code != 201 {
		t.Fatalf("start inside the window: %d %s", r.code, r.body)
	}
	// Switching off ends the running session at once.
	if r := k.send("PUT", path, map[string]any{"until": "off"}); r.code != 200 {
		t.Fatalf("off again: %d", r.code)
	}
	if email, _ := sessionEmail(t, in); email != ingrid {
		t.Errorf("the session survived the withdrawn consent: %s", email)
	}
	if n := ts.one(`SELECT COUNT(*) FROM impersonations WHERE end_reason='accessRevoked' AND started_at >= '2026-12-13'`); n != 1 {
		t.Errorf("%d sessions ended by the consent", n)
	}
	if r := k.send("PUT", path, map[string]any{"until": "24h"}); r.code != 200 {
		t.Fatal("24h again")
	}
	ts.srv.now = func() time.Time { return testNow.Add(25 * time.Hour) }
	in = ts.as(ingrid) // the first sign-in is older than the session lifetime
	if r := ts.startAs(in, ola, nil); r.code != 409 || r.obj(t)["code"] != "supportAccessDisabled" {
		t.Errorf("start after the window: %d %s", r.code, r.body)
	}
	// Staff end a running session of someone else.
	ts.srv.now = func() time.Time { return testNow }
	k, in = ts.as(kari), ts.as(ingrid) // signing in at +25 hours swept the older sessions
	if r := k.send("PUT", path, map[string]any{"until": "7d"}); r.code != 200 || r.obj(t)["choice"] != "7d" {
		t.Fatalf("7d: %d %s", r.code, r.body)
	}
	if r := ts.startAs(in, ola, nil); r.code != 201 {
		t.Fatalf("start: %d", r.code)
	}
	id := ts.one(`SELECT MAX(id) FROM impersonations`)
	ad := ts.as(astrid)
	if r := ad.send("POST", fmt.Sprintf("/api/impersonations/%d/end", id), map[string]any{}); r.code != 200 || r.obj(t)["status"] != "ended" {
		t.Errorf("end by staff: %d %s", r.code, r.body)
	}
	if r := ad.send("POST", fmt.Sprintf("/api/impersonations/%d/end", id), map[string]any{}); r.code != 409 {
		t.Errorf("end twice: %d", r.code)
	}
	if email, _ := sessionEmail(t, in); email != ingrid {
		t.Errorf("Ingrid still views: %s", email)
	}
	// The consent page lists the past sessions.
	if r := k.get(path); len(r.obj(t)["sessions"].([]any)) < 4 {
		t.Errorf("sessions on the consent page: %s", r.body)
	}
}
