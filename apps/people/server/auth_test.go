package main

import (
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestSignInAndThrottle(t *testing.T) {
	_, ts := newTestServer(t, 100)
	anon := &client{t: t, base: ts.URL}
	if r := anon.get("/api/session"); r.status != 401 {
		t.Fatalf("anonymous /api/session: %d", r.status)
	}
	if r := anon.signInRaw("nobody@people.example", "x"); r.status != 401 {
		t.Fatalf("unknown user: %d", r.status)
	}
	if r := anon.signInRaw("", ""); r.status != 422 || fieldOf(r, "email") == "" || fieldOf(r, "password") == "" {
		t.Fatalf("empty sign in: %d %v", r.status, r.body)
	}
	hr := signIn(t, ts.URL, "hr@people.example", "people-hr-1")
	me := hr.get("/api/session")
	if me.status != 200 || me.body["user"].(map[string]any)["role"] != "hr" || me.body["demo"] != true {
		t.Fatalf("session: %v", me.body)
	}
	if r := hr.write("DELETE", "/api/session", nil); r.status != 204 {
		t.Fatalf("sign out: %d", r.status)
	}
	if r := hr.get("/api/session"); r.status != 401 {
		t.Fatalf("the session survived sign out: %d", r.status)
	}
	// Five wrong passwords for one address inside a minute: 429, also for the right one.
	for i := 0; i < 5; i++ {
		if r := anon.signInRaw("manager@people.example", "wrong"); r.status != 401 || r.body["code"] != "badCredentials" {
			t.Fatalf("wrong password %d: %d %v", i, r.status, r.body)
		}
	}
	if r := anon.signInRaw("manager@people.example", "people-manager-1"); r.status != 429 || r.body["code"] != "tooManyAttempts" {
		t.Fatalf("sixth attempt: %d %v", r.status, r.body)
	}
	// Another address is not affected.
	if r := anon.signInRaw("employee@people.example", "people-employee-1"); r.status != 200 {
		t.Fatalf("another address: %d", r.status)
	}
}

func TestSessionCookieStrictAndHashed(t *testing.T) {
	s, ts := newTestServer(t, 100)
	c := &client{t: t, base: ts.URL}
	if r := c.signInRaw("hr@people.example", "people-hr-1"); r.status != 200 {
		t.Fatalf("sign in: %d", r.status)
	}
	ck := c.cookie
	if ck == nil || !ck.HttpOnly || ck.SameSite != http.SameSiteStrictMode || ck.Path != "/" {
		t.Fatalf("cookie is not HttpOnly, Strict and Path=/: %+v", ck)
	}
	if ck.MaxAge != 12*3600 {
		t.Fatalf("cookie lifetime: Max-Age %d", ck.MaxAge)
	}
	if len(ck.Value) != 64 {
		t.Fatalf("the token should be 32 random bytes in hex, got %d characters", len(ck.Value))
	}
	if count(s.db, `SELECT COUNT(*) FROM klar_sessions WHERE token_hash=?`, ck.Value) != 0 || count(s.db, `SELECT COUNT(*) FROM klar_sessions WHERE token_hash=?`, tokenHash(ck.Value)) != 1 {
		t.Fatal("the sessions table must hold the SHA-256 of the token, not the token")
	}
}

func TestBearerHeaderIsNotACredential(t *testing.T) {
	_, ts := newTestServer(t, 100)
	c := &client{t: t, base: ts.URL}
	c.signInRaw("hr@people.example", "people-hr-1")
	other := &client{t: t, base: ts.URL}
	if r := other.sendWith("GET", "/api/session", nil, "", map[string]string{"Authorization": "Bearer " + c.cookie.Value}); r.status != 401 {
		t.Fatalf("a bearer header signed in: %d", r.status)
	}
}

func TestPreferencesAcceptOnlyTokens(t *testing.T) {
	_, r := setup(t)
	if got := r.employee.write("PUT", "/api/preferences", preferences{"nb", "dark", "compact"}); got.status != 200 {
		t.Fatalf("valid preferences: %d %v", got.status, got.body)
	}
	// The client takes today from the server's clock: "Overdue", the date on a printed confirmation.
	if got := r.employee.get("/api/session"); got.body["now"] != float64(testClock.UnixMilli()) {
		t.Fatalf("the clock of the server: %v", got.body["now"])
	}
	if got := r.employee.get("/api/session"); got.body["preferences"].(map[string]any)["mode"] != "dark" {
		t.Fatalf("preferences were not stored: %v", got.body)
	}
	for _, bad := range []preferences{{"fr", "dark", "compact"}, {"nb", "neon", "compact"}, {"nb", "dark", "huge"}} {
		if got := r.employee.write("PUT", "/api/preferences", bad); got.status != 422 {
			t.Fatalf("%v: %d", bad, got.status)
		}
	}
	if got := r.employee.send("PUT", "/api/preferences", map[string]any{"locale": "nb", "mode": "dark", "density": "normal", "theme": "x"}, "k-unknown"); got.status != 400 {
		t.Fatalf("an unknown field must be 400: %d", got.status)
	}
}

func TestSecurityHeaders(t *testing.T) {
	_, r := setup(t)
	want := map[string]string{
		"X-Content-Type-Options":     "nosniff",
		"Referrer-Policy":            "same-origin",
		"X-Frame-Options":            "DENY",
		"Cross-Origin-Opener-Policy": "same-origin",
		"Permissions-Policy":         "camera=(), microphone=(), geolocation=()",
	}
	check := func(what string, h http.Header) {
		for k, v := range want {
			if h.Get(k) != v {
				t.Fatalf("%s: header %s is %q", what, k, h.Get(k))
			}
		}
		if csp := h.Get("Content-Security-Policy"); !strings.Contains(csp, "script-src 'self'") || !strings.Contains(csp, "frame-ancestors 'none'") || !strings.Contains(csp, "base-uri 'none'") {
			t.Fatalf("%s: CSP %q", what, csp)
		}
	}
	page := r.hr.get("/")
	check("page", page.header)
	if page.header.Get("Cache-Control") != "no-store" { // klar sends a page with no-store, every other file with no-cache
		t.Fatalf("static Cache-Control: %q", page.header.Get("Cache-Control"))
	}
	api := r.hr.get("/api/employees")
	check("api", api.header)
	if api.header.Get("Cache-Control") != "no-store" {
		t.Fatalf("API Cache-Control: %q", api.header.Get("Cache-Control"))
	}
	check("error", r.hr.get("/api/employees/99999").header)
	// A write from another origin is refused, from this one it works.
	evil := r.hr.sendWith("PUT", "/api/preferences", preferences{"en", "light", "normal"}, "k-origin", map[string]string{"Origin": "http://evil.example"})
	if evil.status != 403 {
		t.Fatalf("cross-origin write: %d", evil.status)
	}
	host := strings.TrimPrefix(r.hr.base, "http://")
	if ok := r.hr.sendWith("PUT", "/api/preferences", preferences{"en", "light", "normal"}, "k-origin-2", map[string]string{"Origin": "http://" + host}); ok.status != 200 {
		t.Fatalf("same-origin write: %d", ok.status)
	}
}

func TestWritesNeedJson(t *testing.T) {
	_, r := setup(t)
	if got := r.hr.sendWith("PUT", "/api/preferences", nil, "k-plain", map[string]string{"Content-Type": "text/plain"}); got.status != 400 { // no body has no media type to refuse, but this route needs one
		t.Fatalf("empty body: %d", got.status)
	}
	req, _ := http.NewRequest("PUT", r.hr.base+"/api/preferences", strings.NewReader(`{"locale":"en"}`))
	req.Header.Set("Content-Type", "text/plain")
	req.Header.Set(idempotencyHeader, "k-text")
	req.AddCookie(r.hr.cookie)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != 415 {
		t.Fatalf("a non-JSON write: %d", resp.StatusCode)
	}
}

func TestHealth(t *testing.T) {
	_, ts := newTestServer(t, 100)
	anon := &client{t: t, base: ts.URL}
	r := anon.get("/api/health")
	if r.status != 200 || r.body["status"] != "ok" || r.body["app"] != "people" || r.body["schema"] != float64(len(migrations)) {
		t.Fatalf("health: %d %v", r.status, r.body)
	}
}

func TestClockFlagNeedsDemo(t *testing.T) {
	real := func() time.Time { return testClock }
	if _, err := resolveClock(false, "2026-06-10", real); err == nil || !strings.Contains(err.Error(), "--demo") {
		t.Fatalf("--clock without --demo must be refused and name --demo: %v", err)
	}
	if _, err := resolveClock(true, "tomorrow", real); err == nil {
		t.Fatal("a bad value must be refused")
	}
	now, err := resolveClock(true, "2026-06-10", real)
	if err != nil {
		t.Fatal(err)
	}
	if want := time.Date(2026, 6, 9, 22, 0, 0, 0, time.UTC); !now().Equal(want) {
		t.Fatalf("a plain date is midnight in Oslo (22:00 UTC the day before in summer): %v", now())
	}
	now, _ = resolveClock(true, "2026-06-10T08:30:00Z", real)
	if want := time.Date(2026, 6, 10, 8, 30, 0, 0, time.UTC); !now().Equal(want) {
		t.Fatalf("a moment is taken as given: %v", now())
	}
	if none, _ := resolveClock(false, "", real); !none().Equal(testClock) {
		t.Fatal("without the flag the clock is the real one")
	}
	if got := (&Server{now: func() time.Time { return time.Date(2026, 12, 31, 23, 30, 0, 0, time.UTC) }}).today(); got != "2027-01-01" {
		t.Fatalf("today is the Oslo date, got %s", got)
	}
}

func TestDemoSession(t *testing.T) {
	// Without --demo the two routes do not exist.
	_, plain := newTestServerDemo(t, 100, false)
	hr := signIn(t, plain.URL, "hr@people.example", "people-hr-1")
	if r := hr.send("POST", "/api/demo-session", map[string]string{"email": "employee@people.example"}, ""); r.status != 404 {
		t.Fatalf("demo-session without --demo: %d", r.status)
	}
	if r := (&client{t: t, base: plain.URL}).get("/api/demo-users"); r.status != 404 {
		t.Fatalf("demo-users without --demo: %d", r.status)
	}
	if hr.get("/api/session").body["demo"] != false {
		t.Fatal("the session says demo without --demo")
	}

	s, ts := newTestServer(t, 100)
	list := (&client{t: t, base: ts.URL}).get("/api/demo-users")
	if list.status != 200 || strings.Contains(string(list.raw), "password") || !strings.Contains(string(list.raw), "hr@people.example") {
		t.Fatalf("demo users: %d %s", list.status, list.raw)
	}
	hr = signIn(t, ts.URL, "hr@people.example", "people-hr-1")
	old := *hr.cookie
	// An address that is not a demo user is refused and the old session stays.
	if r := hr.send("POST", "/api/demo-session", map[string]string{"email": "nobody@people.example"}, ""); r.status != 404 || r.body["code"] != "notFound" {
		t.Fatalf("not a demo user: %d %v", r.status, r.body)
	}
	if r := hr.get("/api/session"); r.status != 200 || r.body["user"].(map[string]any)["role"] != "hr" {
		t.Fatalf("the old session must stay: %d", r.status)
	}
	// Anonymous callers cannot switch.
	if r := (&client{t: t, base: ts.URL}).send("POST", "/api/demo-session", map[string]string{"email": "hr@people.example"}, ""); r.status != 401 {
		t.Fatalf("anonymous switch: %d", r.status)
	}
	// A switch needs no key, gives the new user's permissions and ends the old cookie.
	before := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='auth.switch'`)
	raw, _ := http.NewRequest("POST", ts.URL+"/api/demo-session", strings.NewReader(`{"email":"employee@people.example"}`))
	raw.Header.Set("Content-Type", "application/json")
	raw.AddCookie(hr.cookie)
	resp, err := http.DefaultClient.Do(raw)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != 200 {
		t.Fatalf("switch: %d", resp.StatusCode)
	}
	var fresh *http.Cookie
	for _, ck := range resp.Cookies() {
		if ck.Name == sessionCookie {
			fresh = ck
		}
	}
	if fresh == nil || fresh.Value == old.Value || fresh.SameSite != http.SameSiteStrictMode {
		t.Fatalf("no new Strict cookie: %+v", fresh)
	}
	if r := (&client{t: t, base: ts.URL, cookie: &old}).get("/api/session"); r.status != 401 {
		t.Fatalf("the old cookie still works: %d", r.status)
	}
	now := (&client{t: t, base: ts.URL, cookie: fresh}).get("/api/session")
	if now.status != 200 || now.body["user"].(map[string]any)["role"] != "employee" {
		t.Fatalf("new session: %d %v", now.status, now.body)
	}
	for _, p := range now.body["permissions"].([]any) {
		if p == "audit.view" {
			t.Fatal("the employee got an HR permission")
		}
	}
	if after := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='auth.switch'`); after != before+1 {
		t.Fatalf("auth.switch audit rows: %d -> %d", before, after)
	}
}

func TestPasswordHashing(t *testing.T) {
	h := hashPassword("secret-1")
	if strings.Contains(h, "secret-1") || !verifyPassword("secret-1", h) || verifyPassword("secret-2", h) || verifyPassword("x", "garbage") {
		t.Fatal("password hashing is wrong")
	}
	if hashPassword("secret-1") == h {
		t.Fatal("hashes must be salted")
	}
}

func TestWritesNeedIdempotencyKey(t *testing.T) {
	_, r := setup(t)
	if got := r.hr.send("POST", "/api/departments", validDept("Alpha"), ""); got.status != 400 || got.body["code"] != "idempotencyKeyRequired" {
		t.Fatalf("POST without key: %d %v", got.status, got.body)
	}
	if got := r.hr.send("PUT", "/api/me/preferences", preferences{"en", "dark", "compact"}, ""); got.status != 400 {
		t.Fatalf("PUT without key: %d", got.status)
	}
	if got := r.hr.send("DELETE", "/api/departments/1", nil, ""); got.status != 400 {
		t.Fatalf("DELETE without key: %d", got.status)
	}
}

func TestIdempotentReplay(t *testing.T) {
	s, r := setup(t)
	before := count(s.db, `SELECT COUNT(*) FROM departments`)
	body := validDept("Replay")
	first := r.hr.send("POST", "/api/departments", body, "same-key")
	second := r.hr.send("POST", "/api/departments", body, "same-key")
	if first.status != 201 || second.status != 201 {
		t.Fatalf("statuses %d %d %v", first.status, second.status, second.body)
	}
	if first.body["id"] != second.body["id"] || second.header.Get("Idempotent-Replay") != "true" || first.header.Get("Idempotent-Replay") != "" {
		t.Fatalf("replay did not return the first answer: %v %v", first.body["id"], second.body["id"])
	}
	if got := count(s.db, `SELECT COUNT(*) FROM departments`); got != before+1 {
		t.Fatalf("departments %d, want %d", got, before+1)
	}
	if got := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='create' AND entity='department'`); got != 1 {
		t.Fatalf("audit rows for the replayed create: %d", got)
	}
}

func TestIdempotencyKeyReuse(t *testing.T) {
	_, r := setup(t)
	if got := r.hr.send("POST", "/api/departments", validDept("One"), "reuse-key"); got.status != 201 {
		t.Fatalf("first create: %d", got.status)
	}
	if got := r.hr.send("POST", "/api/departments", validDept("Other"), "reuse-key"); got.status != 422 || got.body["code"] != "idempotencyKeyReused" {
		t.Fatalf("same key, other body: %d %v", got.status, got.body)
	}
	if got := r.manager.send("POST", "/api/leave/requests", map[string]any{}, "reuse-key"); got.status == 200 || got.status == 201 {
		t.Fatalf("same key, other user must not replay: %d", got.status)
	}
	long := strings.Repeat("k", 121)
	if got := r.hr.send("POST", "/api/departments", validDept("Long"), long); got.status != 400 {
		t.Fatalf("a key of 121 characters: %d", got.status)
	}
}

func TestIdempotencyFailedStoresNothing(t *testing.T) {
	s, r := setup(t)
	if got := r.hr.send("POST", "/api/departments", validDept(""), "retry-key"); got.status != 422 {
		t.Fatalf("invalid create: %d", got.status)
	}
	if got := count(s.db, `SELECT COUNT(*) FROM klar_idempotency WHERE key='retry-key'`); got != 0 {
		t.Fatalf("a failed request stored %d idempotency rows", got)
	}
	if got := r.hr.send("POST", "/api/departments", validDept("Fixed"), "retry-key"); got.status != 201 {
		t.Fatalf("corrected create: %d %v", got.status, got.body)
	}
}

func TestDeactivatedUserLosesSession(t *testing.T) {
	s, ts := newTestServer(t, 60)
	c := signIn(t, ts.URL, "employee@people.example", "people-employee-1")
	if c.get("/api/session").status != 200 {
		t.Fatal("the session does not work")
	}
	if _, err := s.db.Exec(`UPDATE users SET active=0 WHERE email='employee@people.example'`); err != nil {
		t.Fatal(err)
	}
	if got := c.get("/api/session"); got.status != 401 {
		t.Fatalf("a deactivated user kept the session: %d", got.status)
	}
	if r := (&client{t: t, base: ts.URL}).signInRaw("employee@people.example", "people-employee-1"); r.status != 401 {
		t.Fatalf("a deactivated user signed in: %d", r.status)
	}
}

func TestMessagesInNorwegian(t *testing.T) {
	_, r := setup(t)
	nb := map[string]string{"Accept-Language": "nb"}
	cases := []struct {
		name string
		got  reply
	}{
		{"employees", r.hr.sendWith("GET", "/api/employees?sort=nope", nil, "", nb)},
		{"leave", r.employee.sendWith("GET", "/api/leave/requests?scope=all", nil, "", nb)},
		{"reviews", r.employee.sendWith("GET", "/api/review-cycles", nil, "", nb)},
		{"departments", r.hr.sendWith("GET", "/api/departments/99999", nil, "", nb)},
		{"employee form", r.hr.sendWith("POST", "/api/departments", validDept(""), "nb-1", nb)},
		{"roles", r.hr.sendWith("PUT", "/api/roles/grants", map[string]any{"changes": []any{}}, "nb-2", nb)},
		{"job change", r.hr.sendWith("POST", "/api/employees/30/changes", map[string]any{"effectiveFrom": "2026-07-01", "reason": "nope", "title": "Lead"}, "nb-3", nb)},
		{"termination", r.hr.sendWith("POST", "/api/employees/30/termination", map[string]any{"lastDay": "2020-01-01", "reason": "nope"}, "nb-4", nb)},
		{"leave request", r.employee.sendWith("POST", "/api/leave/requests", map[string]any{"type": "vacation", "startDate": "2026-07-10", "endDate": "2026-07-01"}, "nb-5", nb)},
		{"calendar", r.hr.sendWith("GET", "/api/leave/calendar?from=nope", nil, "", nb)},
		{"documents", r.hr.sendWith("GET", "/api/documents?category=nope", nil, "", nb)},
		{"checklists", r.hr.sendWith("GET", "/api/checklists/99999", nil, "", nb)},
		{"goals", r.hr.sendWith("GET", "/api/goals/99999", nil, "", nb)},
		{"pay", r.employee.sendWith("GET", "/api/pay", nil, "", nb)},
		{"pay round", r.hr.sendWith("GET", "/api/pay-rounds/99999", nil, "", nb)},
		{"organisation", r.hr.sendWith("GET", "/api/org?asOf=nope", nil, "", nb)},
		{"proposals", r.hr.sendWith("GET", "/api/proposals/99999", nil, "", nb)},
		{"views", r.hr.sendWith("DELETE", "/api/saved-views/99999", nil, "nb-6", nb)},
		{"users", r.hr.sendWith("GET", "/api/users/99999", nil, "", nb)},
		{"audit", r.hr.sendWith("GET", "/api/audit?from=nope", nil, "", nb)},
		{"reports", r.hr.sendWith("GET", "/api/reports/absence?from=nope", nil, "", nb)},
		{"session", (&client{t: t, base: r.hr.base}).sendWith("GET", "/api/session", nil, "", nb)},
	}
	for _, c := range cases {
		en := map[string]string{}
		_ = en
		msg, _ := c.got.body["message"].(string)
		if c.got.status < 400 || msg == "" {
			t.Fatalf("%s: %d %s", c.name, c.got.status, c.got.raw)
		}
		for _, word := range []string{"The ", "You ", "Sign in", "Check the", "Enter ", "Choose ", "This ", "Use ", "Only ", "must "} {
			if len(msg) >= len(word) && msg[:len(word)] == word {
				t.Fatalf("%s is still English: %q", c.name, msg)
			}
		}
		if f, ok := c.got.body["fields"].(map[string]any); ok {
			for k, v := range f {
				if text, _ := v.(string); text == "Enter an email address like name@company.example." || text == "Unknown sort key "+k {
					t.Fatalf("%s field %s is English: %q", c.name, k, text)
				}
			}
		}
	}
	// Norwegian differs from English for the same request.
	en := r.hr.get("/api/employees/99999")
	no := r.hr.sendWith("GET", "/api/employees/99999", nil, "", nb)
	if en.body["message"] == no.body["message"] {
		t.Fatalf("not translated: %v", no.body["message"])
	}
}
