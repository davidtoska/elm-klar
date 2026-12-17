package main

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

func (ts *testServer) secPath(suffix string) string {
	return fmt.Sprintf("/api/tenants/%d/%s", ts.tenantID("nordlys"), suffix)
}

// savePolicy sends one section with the version just read.
func savePolicy(t *testing.T, ts *testServer, c *client, section string, fields map[string]any) *result {
	cur := c.get(ts.secPath("security")).obj(t)
	body := map[string]any{"section": section, "version": cur["version"]}
	for k, v := range fields {
		body[k] = v
	}
	return c.send("PUT", ts.secPath("security"), body)
}

func TestTotpVectors(t *testing.T) {
	// RFC 6238 appendix B, SHA-1, eight digits.
	key := []byte("12345678901234567890")
	for _, v := range []struct {
		at   int64
		want string
	}{{59, "94287082"}, {1111111109, "07081804"}, {1111111111, "14050471"}, {1234567890, "89005924"}, {2000000000, "69279037"}, {20000000000, "65353130"}} {
		if got := totpCode(key, time.Unix(v.at, 0), 8); got != v.want {
			t.Errorf("t=%d: %s, want %s", v.at, got, v.want)
		}
	}
	secret := b32.EncodeToString(key)
	now := time.Unix(1111111109, 0)
	code := totpCode(key, now, 6)
	if !totpValid(secret, code, now) || !totpValid(secret, code, now.Add(30*time.Second)) || totpValid(secret, code, now.Add(5*time.Minute)) || totpValid(secret, "12", now) {
		t.Error("the window of a code is one step either side")
	}
}

func TestPolicyRowsExist(t *testing.T) {
	ts := newTestServer(t)
	if a, b := ts.count("security_policies"), ts.count("tenants"); a != b {
		t.Errorf("%d policies for %d tenants", a, b)
	}
	astrid := ts.as("astrid@fjordbase.example")
	body := newTenantBody(t, "sikkerhet", "eva@sikkerhet.example")
	if r := astrid.send("POST", "/api/tenants", body); r.code != 201 {
		t.Fatalf("create: %d %s", r.code, r.body)
	}
	if a, b := ts.count("security_policies"), ts.count("tenants"); a != b {
		t.Errorf("a new tenant has no policy: %d for %d", a, b)
	}
}

func TestPolicyEnforcedOnSession(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	members := ts.secPath("members")
	if r := savePolicy(t, ts, kari, "sessions", map[string]any{"sessionHours": 1, "idleMinutes": 30}); r.code != 200 {
		t.Fatalf("sessions: %d %s", r.code, r.body)
	}
	if r := savePolicy(t, ts, kari, "sessions", map[string]any{"sessionHours": 0, "idleMinutes": 4}); r.code != 422 {
		t.Errorf("out of range: %d", r.code)
	}
	if r := kari.get(members); r.code != 200 {
		t.Fatalf("fresh session: %d", r.code)
	}
	// Idle: 31 minutes without a request ends the session; signing in again works.
	ts.clockAt(testNow.Add(31 * time.Minute))
	if r := kari.get(members); r.code != 401 {
		t.Errorf("idle session: %d %s", r.code, r.body)
	}
	if r := kari.get("/api/session"); r.code != 401 {
		t.Errorf("session answer after idle: %d", r.code)
	}
	d := demoAccounts[5]
	if r := kari.send("POST", "/api/session", map[string]any{"email": d.Email, "password": d.Password}); r.code != 200 {
		t.Fatalf("sign in again with the old cookie: %d %s", r.code, r.body)
	}
	// Lifetime: kept busy every 20 minutes, the session still ends after the hour.
	for _, m := range []time.Duration{51, 71} {
		ts.clockAt(testNow.Add(m * time.Minute))
		if r := kari.get(members); r.code != 200 {
			t.Fatalf("busy session at %d minutes: %d", m, r.code)
		}
	}
	ts.clockAt(testNow.Add(91 * time.Minute))
	if r := kari.get(members); r.code != 401 {
		t.Errorf("session older than its hour: %d", r.code)
	}
	// Addresses: staff set a list that leaves the test client out.
	ts.clockAt(testNow)
	astrid := ts.as("astrid@fjordbase.example")
	kari2 := ts.as("kari@nordlys.example")
	if r := savePolicy(t, ts, astrid, "ips", map[string]any{"allowedIps": []string{"198.51.100.0/24", "203.0.113.7"}}); r.code != 200 {
		t.Fatalf("ips by staff: %d %s", r.code, r.body)
	}
	if r := kari2.get(members); r.code != 403 || r.obj(t)["code"] != "ipNotAllowed" {
		t.Errorf("outside the list: %d %s", r.code, r.body)
	}
	if r := ts.anon().send("POST", "/api/session", map[string]any{"email": d.Email, "password": d.Password}); r.code != 403 {
		t.Errorf("sign in from outside the list: %d", r.code)
	}
	if r := astrid.get(members); r.code != 200 {
		t.Errorf("staff are not bound by the list: %d", r.code)
	}
	if r := savePolicy(t, ts, astrid, "ips", map[string]any{"allowedIps": []string{}}); r.code != 200 {
		t.Fatalf("clear: %d", r.code)
	}
	if r := kari2.get(members); r.code != 200 {
		t.Errorf("after the list is cleared: %d", r.code)
	}
}

func TestSecurityLockoutRefused(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	before := kari.get(ts.secPath("security")).obj(t)
	r := savePolicy(t, ts, kari, "ips", map[string]any{"allowedIps": []string{"198.51.100.0/24"}})
	if r.code != 422 || r.obj(t)["code"] != "wouldLockYouOut" {
		t.Fatalf("lockout: %d %s", r.code, r.body)
	}
	after := kari.get(ts.secPath("security")).obj(t)
	if after["version"] != before["version"] || len(after["allowedIps"].([]any)) != 0 {
		t.Errorf("a refused list was stored: %v", after)
	}
	if r := savePolicy(t, ts, kari, "ips", map[string]any{"allowedIps": []string{"not an address"}}); r.code != 422 || r.obj(t)["fields"].(map[string]any)["allowedIps"] == nil {
		t.Errorf("a bad entry: %d %s", r.code, r.body)
	}
	if r := savePolicy(t, ts, kari, "ips", map[string]any{"allowedIps": []string{"192.0.2.0/24"}}); r.code != 200 {
		t.Errorf("a list with the caller: %d %s", r.code, r.body)
	}
	// A stale version is a conflict.
	if r := kari.send("PUT", ts.secPath("security"), map[string]any{"section": "password", "version": 1, "minPasswordLength": 12}); r.code != 409 {
		t.Errorf("stale version: %d", r.code)
	}
	if r := ts.as("ola@nordlys.example").send("PUT", ts.secPath("security"), map[string]any{"section": "password", "version": 1, "minPasswordLength": 12}); r.code != 403 {
		t.Errorf("a role without security.manage: %d", r.code)
	}
}

func TestPasswordMinLength(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	if r := savePolicy(t, ts, kari, "password", map[string]any{"minPasswordLength": 7}); r.code != 422 {
		t.Errorf("below 8: %d", r.code)
	}
	if r := savePolicy(t, ts, kari, "password", map[string]any{"minPasswordLength": 14}); r.code != 200 {
		t.Fatalf("14: %d %s", r.code, r.body)
	}
	cur := "console-owner-1"
	if r := kari.send("POST", "/api/profile/password", map[string]any{"current": "wrong", "new": "0123456789abcdef"}); r.code != 422 || r.obj(t)["fields"].(map[string]any)["current"] == nil {
		t.Errorf("wrong current: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", "/api/profile/password", map[string]any{"current": cur, "new": "0123456789ab"}); r.code != 422 || r.obj(t)["fields"].(map[string]any)["new"] == nil {
		t.Errorf("12 characters under a minimum of 14: %d %s", r.code, r.body)
	}
	// The accept page uses the same rule.
	inv := kari.send("POST", invPath(ts, ""), inviteBody([2]any{"nina@nordlys.example", 3}))
	token := strings.TrimPrefix(inv.items(t)[0]["acceptLink"].(string), "/invite/")
	if info := ts.anon().get("/api/invitations/accept/" + token).obj(t); info["minPasswordLength"] != float64(14) {
		t.Errorf("accept info: %v", info)
	}
	if r := ts.anon().send("POST", "/api/invitations/accept/"+token, map[string]any{"name": "Nina", "password": "0123456789ab"}); r.code != 422 {
		t.Errorf("accept with 12 characters: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", "/api/profile/password", map[string]any{"current": cur, "new": "0123456789abcd"}); r.code != 200 {
		t.Fatalf("14 characters: %d %s", r.code, r.body)
	}
	if r := ts.anon().send("POST", "/api/session", map[string]any{"email": "kari@nordlys.example", "password": "0123456789abcd"}); r.code != 200 {
		t.Errorf("sign in with the new password: %d", r.code)
	}
	// Staff have no organisation: the floor is 10.
	if r := ts.as("sindre@fjordbase.example").send("POST", "/api/profile/password", map[string]any{"current": "console-viewer-1", "new": "short"}); r.code != 422 {
		t.Errorf("staff short password: %d", r.code)
	}
}

func TestMfaEnrolFlow(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	emma := ts.as("emma@nordlys.example")
	members := ts.secPath("members")
	if r := kari.get(ts.secPath("security/impact")); r.code != 200 || r.obj(t)["withoutMfa"] == nil {
		t.Fatalf("impact: %d %s", r.code, r.body)
	}
	active := ts.one(`SELECT COUNT(*) FROM users WHERE tenant_id=? AND kind='member' AND active=1 AND mfa='none'`, ts.tenantID("nordlys"))
	// A grace period first: nobody is asked yet.
	if r := savePolicy(t, ts, kari, "mfa", map[string]any{"requireMfa": true, "mfaGraceDays": 7}); r.code != 200 {
		t.Fatalf("require: %d %s", r.code, r.body)
	}
	if got := kari.get(ts.secPath("security/impact")).obj(t)["withoutMfa"]; got != float64(active) {
		t.Errorf("impact %v, want %d", got, active)
	}
	if r := emma.get(members); r.code != 200 {
		t.Errorf("inside the grace: %d", r.code)
	}
	if s := emma.get("/api/session").obj(t)["secondFactor"].(map[string]any); s["state"] != "none" || s["dueAt"] == nil {
		t.Errorf("grace state: %v", s)
	}
	if r := savePolicy(t, ts, kari, "mfa", map[string]any{"requireMfa": true, "mfaGraceDays": 0}); r.code != 200 {
		t.Fatalf("no grace: %d", r.code)
	}
	if s := emma.get("/api/session").obj(t)["secondFactor"].(map[string]any); s["state"] != "enrol" {
		t.Fatalf("Emma should enrol: %v", s)
	}
	if r := emma.get(members); r.code != 403 || r.obj(t)["code"] != "mfaRequired" {
		t.Errorf("the enrolment wall: %d %s", r.code, r.body)
	}
	if r := emma.get("/api/mfa/enrol"); r.code != 200 || r.obj(t)["enrolled"] != false {
		t.Errorf("enrol state: %d %s", r.code, r.body)
	}
	start := emma.send("POST", "/api/mfa/enrol", map[string]any{})
	if start.code != 200 {
		t.Fatalf("start: %d %s", start.code, start.body)
	}
	secret, demo := start.obj(t)["secret"].(string), start.obj(t)["demoCode"].(string)
	if len(secret) != 32 || len(demo) != 6 {
		t.Errorf("secret %q code %q", secret, demo)
	}
	if r := emma.send("POST", "/api/mfa/enrol", map[string]any{"code": "000000"}); r.code != 422 || r.obj(t)["code"] != "wrongCode" {
		if demo != "000000" {
			t.Errorf("wrong code: %d %s", r.code, r.body)
		}
	}
	if r := emma.send("POST", "/api/mfa/enrol", map[string]any{"code": demo}); r.code != 200 {
		t.Fatalf("finish: %d %s", r.code, r.body)
	}
	if r := emma.get(members); r.code != 200 {
		t.Errorf("after enrolment: %d %s", r.code, r.body)
	}
	if r := emma.send("POST", "/api/mfa/enrol", map[string]any{}); r.code != 409 {
		t.Errorf("enrol twice: %d", r.code)
	}
	// A new sign-in asks for the code after the password.
	d := demoAccounts[7]
	again := ts.anon()
	r := again.send("POST", "/api/session", map[string]any{"email": d.Email, "password": d.Password})
	if r.code != 200 || r.obj(t)["secondFactor"].(map[string]any)["state"] != "code" {
		t.Fatalf("sign in: %d %s", r.code, r.body)
	}
	if r := again.get(members); r.code != 403 || r.obj(t)["code"] != "mfaRequired" {
		t.Errorf("before the code: %d %s", r.code, r.body)
	}
	if r := again.send("POST", "/api/session/mfa", map[string]any{"code": "abcdef"}); r.code != 422 {
		t.Errorf("wrong code: %d", r.code)
	}
	var stored string
	if err := ts.store.db.QueryRow(`SELECT totp_secret FROM users WHERE email=?`, d.Email).Scan(&stored); err != nil {
		t.Fatal(err)
	}
	key, _ := b32.DecodeString(stored)
	if r := again.send("POST", "/api/session/mfa", map[string]any{"code": totpCode(key, testNow, 6)}); r.code != 200 {
		t.Fatalf("right code: %d %s", r.code, r.body)
	}
	if r := again.get(members); r.code != 200 {
		t.Errorf("after the code: %d", r.code)
	}
	if r := ts.as("astrid@fjordbase.example").get("/api/mfa/enrol"); r.code != 200 {
		t.Errorf("staff enrol state: %d", r.code)
	}
}

func TestDomainVerify(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	path := ts.secPath("domains")
	list := kari.get(path).obj(t)["items"].([]any)
	if len(list) != 2 {
		t.Fatalf("seeded domains: %d", len(list))
	}
	if r := kari.send("POST", path, map[string]any{"name": "not a domain"}); r.code != 422 {
		t.Errorf("bad name: %d", r.code)
	}
	r := kari.send("POST", path, map[string]any{"name": "Shop.Nordlys-Test.example"})
	if r.code != 201 {
		t.Fatalf("add: %d %s", r.code, r.body)
	}
	d := r.obj(t)
	id := int64(d["id"].(float64))
	rec := d["record"].(map[string]any)
	if d["status"] != "pending" || rec["type"] != "TXT" || rec["host"] != "_console-challenge.shop.nordlys-test.example" || !strings.HasPrefix(rec["value"].(string), "console-verify=") {
		t.Errorf("record: %v", d)
	}
	if r := kari.send("POST", path, map[string]any{"name": "shop.nordlys-test.example"}); r.code != 409 {
		t.Errorf("duplicate: %d", r.code)
	}
	verify := fmt.Sprintf("%s/%d/verify", path, id)
	if r := kari.send("POST", verify, map[string]any{}); r.code != 200 || r.obj(t)["status"] != "failed" || r.obj(t)["checkedAt"] == nil {
		t.Errorf("no record yet: %d %s", r.code, r.body)
	}
	if _, err := ts.store.db.Exec(`INSERT INTO simulated_dns(name,txt) VALUES(?,?)`, rec["host"], rec["value"]); err != nil {
		t.Fatal(err)
	}
	if r := kari.send("POST", verify, map[string]any{}); r.code != 200 || r.obj(t)["status"] != "verified" {
		t.Errorf("with the record: %d %s", r.code, r.body)
	}
	pending := ts.one(`SELECT id FROM domains WHERE name='mail.nordlys.example'`)
	if r := kari.send("POST", fmt.Sprintf("%s/%d/verify", path, pending), map[string]any{}); r.obj(t)["status"] != "verified" {
		t.Errorf("seeded pending domain: %s", r.body)
	}
	if r := ts.as("ola@nordlys.example").send("DELETE", fmt.Sprintf("%s/%d", path, id), nil); r.code != 403 {
		t.Errorf("delete without domain.manage: %d", r.code)
	}
	if r := kari.send("DELETE", fmt.Sprintf("%s/%d", path, id), nil); r.code != 200 {
		t.Errorf("delete: %d %s", r.code, r.body)
	}
	other := ts.one(`SELECT id FROM domains WHERE name='nordlys.example'`)
	if r := ts.as("astrid@fjordbase.example").send("DELETE", fmt.Sprintf("/api/tenants/%d/domains/%d", ts.tenantID("vestkyst"), other), nil); r.code != 404 {
		t.Errorf("another tenant's domain: %d", r.code)
	}
}

func TestTenantSessionsListAndRevoke(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	emma := ts.as("emma@nordlys.example")
	items := kari.get(ts.secPath("sessions")).obj(t)["items"].([]any)
	var mine []string
	for _, it := range items {
		m := it.(map[string]any)
		if m["email"] == "emma@nordlys.example" {
			mine = append(mine, m["id"].(string))
		}
	}
	if len(mine) == 0 {
		t.Fatalf("Emma's session is not listed: %v", items)
	}
	for _, id := range mine {
		if r := kari.send("DELETE", ts.secPath("sessions/"+id), nil); r.code != 200 {
			t.Fatalf("revoke: %d %s", r.code, r.body)
		}
	}
	if r := emma.get("/api/session"); r.code != 401 {
		t.Errorf("Emma after revoke: %d", r.code)
	}
	if r := kari.send("DELETE", ts.secPath("sessions/"+mine[0]), nil); r.code != 404 {
		t.Errorf("revoke twice: %d", r.code)
	}
}
