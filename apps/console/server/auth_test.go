package main

import (
	"net/http"
	"reflect"
	"sort"
	"strings"
	"testing"
	"time"
)

func TestHealth(t *testing.T) {
	ts := newTestServer(t)
	r := ts.anon().get("/api/health")
	if r.code != 200 || string(r.body) != `{"app":"console","schema":17,"status":"ok"}`+"\n" {
		t.Fatalf("%d %s", r.code, r.body)
	}
}

func strs(v any) []string {
	out := []string{}
	for _, x := range v.([]any) {
		out = append(out, x.(string))
	}
	return out
}

func TestSessionAnswers(t *testing.T) {
	ts := newTestServer(t)
	nordlys := float64(ts.tenantID("nordlys"))
	check := func(email, scope string, tenant any, want []string) {
		c := ts.as(email)
		out := c.get("/api/session").obj(t)
		if out["scope"] != scope || out["tenantId"] != tenant || out["pollMs"] != float64(10000) || out["demo"] != true {
			t.Errorf("%s: scope %v tenant %v pollMs %v demo %v", email, out["scope"], out["tenantId"], out["pollMs"], out["demo"])
		}
		got := strs(out["permissions"])
		sort.Strings(got)
		sort.Strings(want)
		if !reflect.DeepEqual(got, want) {
			t.Errorf("%s: permissions %v, want %v", email, got, want)
		}
		if prefs := out["preferences"].(map[string]any); prefs["theme"] != "klar" || len(prefs) != 5 {
			t.Errorf("%s: preferences %v", email, prefs)
		}
	}
	check("astrid@fjordbase.example", "staff", nil, platformPermissions)
	check("sindre@fjordbase.example", "staff", nil, []string{"tenant.read", "staff.read", "plan.read", "flag.read", "invoice.read", "report.read", "audit.read", "delivery.read"})
	check("kari@nordlys.example", "member", nordlys, allTenantPermissions())
	check("ola@nordlys.example", "member", nordlys, without(systemRoles()[2].Permissions, "webhook.secret"))
	// staff see the tenant permissions of their role too: the client's controls follow them.
	for _, p := range []struct {
		email string
		want  []string
	}{{"astrid@fjordbase.example", allTenantPermissions()}, {"ingrid@fjordbase.example", staffTenantPerms("support")}, {"jonas@fjordbase.example", staffTenantPerms("billing")},
		{"marte@fjordbase.example", staffTenantPerms("engineer")}, {"sindre@fjordbase.example", readsOf(allTenantPermissions())}, {"kari@nordlys.example", allTenantPermissions()}} {
		if got := strs(ts.as(p.email).get("/api/session").obj(t)["tenantPermissions"]); !reflect.DeepEqual(got, p.want) {
			t.Errorf("%s: tenant permissions %v, want %v", p.email, got, p.want)
		}
	}
	emma := ts.as("emma@nordlys.example").get("/api/session").obj(t)
	if len(strs(emma["permissions"])) != 9 {
		t.Errorf("Emma has %v", emma["permissions"])
	}
	if r := ts.anon().get("/api/session"); r.code != 401 || r.obj(t)["code"] != "unauthenticated" {
		t.Errorf("signed out: %d %s", r.code, r.body)
	}
}

func TestSignInAndThrottle(t *testing.T) {
	ts := newTestServer(t)
	c := ts.anon()
	login := func(email, password string) *result {
		return c.send("POST", "/api/session", map[string]any{"email": email, "password": password})
	}
	ok := login("INGRID@fjordbase.example", "console-support-1")
	if ok.code != 200 || ok.obj(t)["scope"] != "staff" {
		t.Fatalf("sign-in: %d %s", ok.code, ok.body)
	}
	var cookie *http.Cookie
	for _, ck := range ok.cks {
		if ck.Name == sessionCookie {
			cookie = ck
		}
	}
	if cookie == nil || !cookie.HttpOnly || cookie.SameSite != http.SameSiteStrictMode || cookie.Path != "/" || cookie.MaxAge != int((12*time.Hour)/time.Second) {
		t.Fatalf("cookie: %+v", cookie)
	}
	if n := ts.one(`SELECT COUNT(*) FROM klar_sessions WHERE token_hash=?`, tokenHash(cookie.Value)); n != 1 {
		t.Error("the session stores no hash of the token")
	}
	if ts.one(`SELECT COUNT(*) FROM klar_sessions WHERE token_hash=?`, cookie.Value) != 0 {
		t.Error("the session stores the token itself")
	}
	if r := login("", ""); r.code != 422 || r.obj(t)["fields"].(map[string]any)["email"] == nil || r.obj(t)["fields"].(map[string]any)["password"] == nil {
		t.Errorf("empty sign-in: %d %s", r.code, r.body)
	}
	if r := login("nobody@fjordbase.example", "x"); r.code != 401 || r.obj(t)["code"] != "badCredentials" {
		t.Errorf("unknown address: %d %s", r.code, r.body)
	}
	if r := login("deaktivert@nordlys.example", "x"); r.code != 401 {
		t.Errorf("deactivated user: %d", r.code)
	}
	for i := 0; i < 5; i++ {
		if r := login("jonas@fjordbase.example", "wrong"); r.code != 401 {
			t.Fatalf("wrong password %d: %d", i, r.code)
		}
	}
	if r := login("jonas@fjordbase.example", "console-billing-1"); r.code != 429 || r.obj(t)["code"] != "tooManyAttempts" {
		t.Errorf("sixth attempt: %d %s", r.code, r.body)
	}
	if r := login("marte@fjordbase.example", "console-engineer-1"); r.code != 200 {
		t.Errorf("another address is throttled: %d", r.code)
	}
	ts.srv.now = func() time.Time { return testNow.Add(61 * time.Second) }
	if r := login("jonas@fjordbase.example", "console-billing-1"); r.code != 200 {
		t.Errorf("after the minute: %d %s", r.code, r.body)
	}
	if n := ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='auth.failed'`); n < 6 {
		t.Errorf("%d failed sign-ins audited", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM audit_full WHERE action='auth.login' AND actor_kind='staff' AND ip<>'' AND user_agent=''`); n < 1 {
		t.Error("no audited sign-in with the IP")
	}
	c2 := ts.as("kari@nordlys.example")
	if r := c2.send("DELETE", "/api/session", nil); r.code != 204 {
		t.Errorf("sign out: %d %s", r.code, r.body)
	}
	if r := c2.get("/api/session"); r.code != 401 {
		t.Errorf("after sign-out: %d", r.code)
	}
}

func TestDeactivatedUserSessionEnds(t *testing.T) {
	ts := newTestServer(t)
	c := ts.as("emma@nordlys.example")
	if r := c.get("/api/session"); r.code != 200 {
		t.Fatalf("%d", r.code)
	}
	if _, err := ts.store.db.Exec(`UPDATE users SET active=0 WHERE email='emma@nordlys.example'`); err != nil {
		t.Fatal(err)
	}
	if r := c.get("/api/session"); r.code != 401 {
		t.Errorf("a deactivated user's session still works: %d", r.code)
	}
	if r := ts.anon().send("POST", "/api/session", map[string]any{"email": "emma@nordlys.example", "password": "console-member-1"}); r.code != 401 {
		t.Errorf("a deactivated user signed in: %d", r.code)
	}
	old := ts.as("ola@nordlys.example")
	ts.srv.now = func() time.Time { return testNow.Add(13 * time.Hour) }
	if r := old.get("/api/session"); r.code != 401 {
		t.Errorf("an expired session still works: %d", r.code)
	}
}

func TestCustomRoleInheritsAndOverrides(t *testing.T) {
	ts := newTestServer(t)
	nordlys := ts.tenantID("nordlys")
	role := func(key string) int64 {
		return ts.one(`SELECT id FROM roles WHERE tenant_id=? AND key=?`, nordlys, key)
	}
	perms := func(id int64) map[string]bool {
		p, err := memberPerms(ts.store.db, id)
		if err != nil {
			t.Fatal(err)
		}
		return p
	}
	dev := setOf(systemRoles()[2].Permissions)
	integrations := perms(role("integrations"))
	if integrations["webhook.secret"] || !integrations["webhook.manage"] || !integrations["apikey.create"] || len(integrations) != len(dev)-1 {
		t.Errorf("Integrations: %d permissions, secret %v", len(integrations), integrations["webhook.secret"])
	}
	member := setOf(systemRoles()[4].Permissions)
	lead := perms(role("support-lead"))
	if !lead["member.invite"] || !lead["invitation.resend"] || lead["member.update"] || len(lead) != len(member)+2 {
		t.Errorf("Support lead: %d permissions", len(lead))
	}
	if fin := perms(role("finance-read-only")); fin["billing.changePlan"] || fin["billing.cancel"] || !fin["billing.invoices"] || !fin["billing.read"] {
		t.Errorf("Finance read-only: %v", fin)
	}
	if owner := perms(1); len(owner) != 31 {
		t.Errorf("Owner has %d permissions", len(owner))
	}
	// A change in the table takes effect at once: no cache.
	id := role("integrations")
	if _, err := ts.store.db.Exec(`INSERT INTO role_permissions(role_id,permission,access) VALUES(?,?,'denied'),(?,?,'granted')`, id, "apikey.create", id, "usage.export"); err != nil {
		t.Fatal(err)
	}
	if after := perms(id); after["apikey.create"] || !after["usage.export"] || !after["webhook.manage"] {
		t.Error("a new grant or denial did not take effect")
	}
	// The change reaches the request path: Ola's session now lacks the key permission.
	ola := ts.as("ola@nordlys.example")
	got := strs(ola.get("/api/session").obj(t)["permissions"])
	for _, p := range got {
		if p == "apikey.create" {
			t.Error("the session still lists apikey.create")
		}
	}
}

func TestIdempotencyReplayReuseMissing(t *testing.T) {
	ts := newTestServer(t)
	c := ts.as("kari@nordlys.example")
	first := c.send("PUT", "/api/preferences", map[string]any{"locale": "nb"}, "Idempotency-Key", "k-1")
	if first.code != 200 || first.hdr.Get("Idempotent-Replay") != "" {
		t.Fatalf("first: %d %s", first.code, first.body)
	}
	audits := ts.count("klar_audit")
	again := c.send("PUT", "/api/preferences", map[string]any{"locale": "nb"}, "Idempotency-Key", "k-1")
	if again.code != 200 || again.hdr.Get("Idempotent-Replay") != "true" || string(again.body) != string(first.body) {
		t.Errorf("replay: %d %s", again.code, again.body)
	}
	if ts.count("klar_audit") != audits {
		t.Error("a replay wrote an audit row")
	}
	if r := c.send("PUT", "/api/preferences", map[string]any{"locale": "en"}, "Idempotency-Key", "k-1"); r.code != 422 || r.obj(t)["code"] != "idempotencyKeyReused" {
		t.Errorf("reuse: %d %s", r.code, r.body)
	}
	if r := c.send("PUT", "/api/preferences", map[string]any{"locale": "en"}, "Idempotency-Key", ""); r.code != 400 || r.obj(t)["code"] != "idempotencyKeyRequired" {
		t.Errorf("missing key: %d %s", r.code, r.body)
	}
	if r := c.send("PUT", "/api/preferences", map[string]any{"locale": "en"}, "Content-Type", "text/plain", "Idempotency-Key", "k-2"); r.code != 415 {
		t.Errorf("not JSON: %d", r.code)
	}
	stored := ts.count("klar_idempotency")
	if r := c.send("PUT", "/api/preferences", map[string]any{"locale": "xx"}, "Idempotency-Key", "k-3"); r.code != 422 {
		t.Errorf("bad value: %d", r.code)
	}
	if ts.count("klar_idempotency") != stored {
		t.Error("a failed request stored an answer")
	}
	if r := c.send("PUT", "/api/preferences", map[string]any{"locale": "en"}, "Idempotency-Key", "k-3"); r.code != 200 {
		t.Errorf("the same key after the fix: %d %s", r.code, r.body)
	}
	if r := c.send("PUT", "/api/preferences", map[string]any{"colour": "red"}, "Idempotency-Key", "k-4"); r.code != 422 || r.obj(t)["fields"].(map[string]any)["colour"] == nil {
		t.Errorf("unknown setting: %d %s", r.code, r.body)
	}
	if r := c.send("PUT", "/api/preferences", []int{1}, "Idempotency-Key", "k-5"); r.code != 400 {
		t.Errorf("not an object: %d", r.code)
	}
	// Keys belong to the user: another user may use the same text.
	other := ts.as("emma@nordlys.example")
	if r := other.send("PUT", "/api/preferences", map[string]any{"mode": "dark"}, "Idempotency-Key", "k-1"); r.code != 200 || r.hdr.Get("Idempotent-Replay") != "" {
		t.Errorf("another user's key: %d", r.code)
	}
	prefs := c.get("/api/session").obj(t)["preferences"].(map[string]any)
	if prefs["locale"] != "en" || prefs["mode"] != "system" {
		t.Errorf("preferences: %v", prefs)
	}
}

func TestSecurityHeaders(t *testing.T) {
	ts := newTestServer(t)
	want := map[string]string{
		"X-Content-Type-Options": "nosniff", "Referrer-Policy": "same-origin", "X-Frame-Options": "DENY",
		"Cross-Origin-Opener-Policy": "same-origin", "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
		"Content-Security-Policy": "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'",
	}
	for _, path := range []string{"/", "/api/health", "/api/session", "/api/nothing"} {
		r := ts.anon().get(path)
		for k, v := range want {
			if r.hdr.Get(k) != v {
				t.Errorf("%s %s: %q", path, k, r.hdr.Get(k))
			}
		}
	}
	if ts.anon().get("/api/health").hdr.Get("Cache-Control") != "no-store" || ts.anon().get("/").hdr.Get("Cache-Control") != "no-store" {
		t.Error("cache headers")
	}
	if r := ts.anon().get("/api/nothing"); r.code != 404 || r.obj(t)["code"] != "notFound" {
		t.Errorf("unknown API path: %d %s", r.code, r.body)
	}
	c := ts.as("kari@nordlys.example")
	if r := c.send("PUT", "/api/preferences", map[string]any{"mode": "dark"}, "Origin", "http://evil.example"); r.code != 403 {
		t.Errorf("a write from another origin: %d", r.code)
	}
	if r := c.send("PUT", "/api/preferences", map[string]any{"mode": "dark"}, "Origin", "http://example.com"); r.code != 200 {
		t.Errorf("a write from the same origin: %d %s", r.code, r.body)
	}
}

func TestDemoUsersOnlyWithDemo(t *testing.T) {
	ts := newTestServer(t)
	r := ts.anon().get("/api/demo-users")
	items := r.items(t)
	if r.code != 200 || len(items) != 8 || items[0]["email"] != "astrid@fjordbase.example" || items[5]["scope"] != "member" {
		t.Fatalf("%d %s", r.code, r.body)
	}
	if strings.Contains(string(r.body), "console-") || strings.Contains(string(r.body), "password") {
		t.Error("the demo list carries a password")
	}
	plain := newTestServerCfg(t, testConfig(false))
	if r := plain.anon().get("/api/demo-users"); r.code != 404 {
		t.Errorf("without --demo: %d", r.code)
	}
	if r := plain.anon().get("/api/session"); r.code != 401 || plain.anon().get("/api/health").code != 200 {
		t.Error("a server without --demo still answers")
	}
}

func TestClockFlag(t *testing.T) {
	cfg, err := parseFlags([]string{"--demo", "--clock", "2026-12-13T09:00:00Z"})
	if err != nil {
		t.Fatal(err)
	}
	if d := cfg.clock()().Sub(time.Date(2026, 12, 13, 9, 0, 0, 0, time.UTC)); d < 0 || d > time.Minute {
		t.Errorf("the clock is %s from the flag", d)
	}
	for _, args := range [][]string{{"--clock", "2026-12-13T09:00:00Z"}, {"--demo", "--clock", "tomorrow"}, {"--host", "0.0.0.0"}, {"--seed-size", "huge"}} {
		if _, err := parseFlags(args); err == nil {
			t.Errorf("%v was accepted", args)
		}
	}
	if osloDay(time.Date(2026, 12, 13, 23, 30, 0, 0, time.UTC)) != time.Date(2026, 12, 14, 0, 0, 0, 0, time.UTC) {
		t.Error("the seed date is not the Oslo date")
	}
}

func TestFaultFlagNeedsDemo(t *testing.T) {
	if _, err := parseFlags([]string{"--fault", "/api/plans"}); err == nil || err.Error() != "--fault needs --demo" {
		t.Fatalf("--fault without --demo: %v", err)
	}
	cfg, err := parseFlags([]string{"--demo", "--fault", "/api/plans,/api/flags", "--poll-ms", "1000"})
	if err != nil || cfg.fault != "/api/plans,/api/flags" || cfg.pollMs != 1000 {
		t.Fatalf("both flags: %+v %v", cfg, err)
	}
	ts := newTestServerCfg(t, cfg)
	c := ts.as("kari@nordlys.example")
	r := c.get("/api/plans")
	if r.code != 500 || r.obj(t)["code"] != "internal" || r.obj(t)["fields"] == nil {
		t.Errorf("the faulty path: %d %s", r.code, r.body)
	}
	if ts.as("astrid@fjordbase.example").get("/api/flags").code != 500 {
		t.Error("the second path of the list answers")
	}
	if c.get("/api/permissions").code != 200 || c.get("/api/plans/1").code != 200 {
		t.Error("another path is affected by --fault")
	}
	if c.get("/api/session").obj(t)["pollMs"] != float64(1000) {
		t.Error("--poll-ms is not in the session")
	}
}

func TestNorwegianMessages(t *testing.T) {
	ts := newTestServer(t)
	c := ts.anon()
	c.lang = "nb"
	r := c.send("POST", "/api/session", map[string]any{"email": "", "password": ""})
	if got := r.obj(t)["fields"].(map[string]any)["email"]; got != "Skriv inn en e-postadresse." {
		t.Errorf("sign-in message: %v", got)
	}
	if r := c.send("POST", "/api/session", map[string]any{"email": "x@y.example", "password": "z"}); r.obj(t)["message"] != "E-posten eller passordet er feil." {
		t.Errorf("bad credentials: %s", r.body)
	}
	k := ts.as("kari@nordlys.example")
	k.lang = "nb"
	if r := k.get("/api/tenants/2"); r.obj(t)["message"] != "Posten finnes ikke." {
		t.Errorf("not found: %s", r.body)
	}
	if r := k.get("/api/tenants"); r.obj(t)["message"] != "Rollen din har ikke lov til dette. Det krever tenant.read." {
		t.Errorf("forbidden: %s", r.body)
	}
	if r := k.send("PUT", "/api/preferences", map[string]any{"locale": "xx"}); r.obj(t)["fields"].(map[string]any)["locale"] != "Denne verdien er ikke tillatt." {
		t.Errorf("preference: %s", r.body)
	}
}
