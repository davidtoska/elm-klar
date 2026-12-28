package main

import (
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestMigrationsFreshAndReopen(t *testing.T) {
	path := t.TempDir() + "/m.sqlite"
	s, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	if got := s.schemaVersion(); got != len(migrations) {
		t.Fatalf("schema %d, want %d", got, len(migrations))
	}
	s.db.Close()
	s, err = openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	var n int
	_ = s.db.QueryRow(`SELECT count(*) FROM schema_migrations`).Scan(&n)
	if n != len(migrations) {
		t.Fatalf("reopening changed the migrations: %d", n)
	}
}

func TestClockFlag(t *testing.T) {
	now, err := newClock("2026-12-14T10:20:00+01:00", true)
	if err != nil {
		t.Fatal(err)
	}
	if d := now().Sub(testNow); d < 0 || d > time.Minute {
		t.Fatalf("clock is %v from the flag", d)
	}
	if _, err = newClock("2026-12-14T10:20:00+01:00", false); err == nil {
		t.Fatal("--clock without --demo must be refused")
	}
	if _, err = newClock("yesterday", true); err == nil {
		t.Fatal("a bad value must be refused")
	}
	if real, err := newClock("", false); err != nil || time.Since(real()) > time.Minute {
		t.Fatal("no flag means the real clock")
	}
}

func TestHealth(t *testing.T) {
	a := newApp(t, false)
	r := a.get("/api/health", "")
	m := r.json()
	if r.status != 200 || m["status"] != "ok" || m["app"] != "campus" || int(m["schema"].(float64)) != len(migrations) {
		t.Fatalf("%d %s", r.status, r.body)
	}
}

func TestUnknownApiPathIsJSON404(t *testing.T) {
	a := newApp(t, false)
	r := a.get("/api/nothing/here", "")
	if r.status != 404 || r.json()["code"] != "notFound" || !strings.HasPrefix(r.header.Get("Content-Type"), "application/json") {
		t.Fatalf("%d %s", r.status, r.body)
	}
}

func TestSecurityHeaders(t *testing.T) {
	a := newApp(t, false)
	for _, path := range []string{"/", "/api/health", "/api/nothing"} {
		h := a.get(path, "").header
		for _, k := range []string{"X-Content-Type-Options", "Referrer-Policy", "X-Frame-Options", "Cross-Origin-Opener-Policy", "Permissions-Policy", "Content-Security-Policy"} {
			if h.Get(k) == "" {
				t.Errorf("%s lacks %s", path, k)
			}
		}
	}
	if a.get("/api/health", "").header.Get("Cache-Control") != "no-store" || a.get("/", "").header.Get("Cache-Control") != "no-store" {
		t.Error("cache headers: the API and the page are no-store")
	}
	if a.get("/boot.js", "").header.Get("Cache-Control") != "no-cache" {
		t.Error("cache headers: scripts are no-cache")
	}
	if r := a.get("/some/deep/link", ""); r.status != 200 || !strings.Contains(string(r.body), "<title>Campus") {
		t.Errorf("deep links serve the page: %d", r.status)
	}
}

func TestSignInAndSession(t *testing.T) {
	a := newApp(t, true)
	r := a.do("POST", "/api/session", map[string]string{"email": "ASTRID.lund@solbakken.example", "password": demoSecret(roleAdministrator, 1)}, opts{key: "-"})
	if r.status != 200 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	c := r.cookies[0]
	if c.Name != "campus_session" || !c.HttpOnly || c.SameSite != http.SameSiteStrictMode || c.Path != "/" || c.MaxAge != 12*3600 {
		t.Fatalf("cookie %+v", c)
	}
	m := a.get("/api/session", c.Value).json()
	if m["role"] != roleAdministrator || m["demo"] != true {
		t.Fatalf("%v", m)
	}
	if got := int64(m["nowMs"].(float64)); got != testNow.UnixMilli() {
		t.Fatalf("nowMs %d, want %d", got, testNow.UnixMilli())
	}
	eras := m["zone"].(map[string]any)["eras"].([]any)
	if m["zone"].(map[string]any)["name"] != "Europe/Oslo" || len(eras) < 4 {
		t.Fatalf("zone %v", m["zone"])
	}
	if len(m["permissions"].([]any)) < 30 || m["currentTermId"] == nil || m["enrolmentTermId"] == nil {
		t.Fatalf("session %v", m)
	}
	if a.one(`SELECT count(*) FROM klar_sessions WHERE token_hash=?`, hashToken(c.Value)) != 1 {
		t.Fatal("the table keeps the hash of the token")
	}
	if a.one(`SELECT count(*) FROM klar_sessions WHERE token_hash=?`, c.Value) != 0 {
		t.Fatal("the token itself must not be stored")
	}
}

func TestSessionOfTeacherAndGuardian(t *testing.T) {
	a := newApp(t, true)
	m := a.get("/api/session", a.ingrid()).json()
	if m["staffId"] == nil || m["homeroomGroupId"] == nil || m["guardianId"] != nil {
		t.Fatalf("teacher session %v", m)
	}
	g := a.get("/api/session", a.kari()).json()
	if g["guardianId"] == nil || g["staffId"] != nil || len(g["permissions"].([]any)) != 2 {
		t.Fatalf("guardian session %v", g)
	}
}

func TestBadCredentialsAndThrottle(t *testing.T) {
	a := newApp(t, true)
	bad := map[string]string{"email": demoEmail("Astrid Lund"), "password": "wrong"}
	for i := 0; i < 5; i++ {
		r := a.do("POST", "/api/session", bad, opts{key: "-"})
		if r.status != 401 || r.json()["code"] != "badCredentials" {
			t.Fatalf("attempt %d: %d %s", i, r.status, r.body)
		}
	}
	if r := a.do("POST", "/api/session", bad, opts{key: "-"}); r.status != 429 || r.json()["code"] != "tooManyAttempts" {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if r := a.do("POST", "/api/session", map[string]string{"email": "nobody@x.example", "password": "x"}, opts{key: "-"}); r.status != 401 {
		t.Fatalf("unknown address: %d", r.status)
	}
	if r := a.do("POST", "/api/session", map[string]string{"email": "", "password": ""}, opts{key: "-"}); r.status != 422 || len(r.json()["fields"].(map[string]any)) != 2 {
		t.Fatalf("both fields at once: %s", r.body)
	}
}

func TestSignOutEndsSession(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	if r := a.do("DELETE", "/api/session", nil, opts{cookie: c}); r.status != 204 {
		t.Fatalf("%d", r.status)
	}
	if r := a.get("/api/session", c); r.status != 401 || r.json()["code"] != "unauthenticated" {
		t.Fatalf("%d %s", r.status, r.body)
	}
}

func TestDeactivatedUserCannotSignInAndSessionsStop(t *testing.T) {
	a := newApp(t, true)
	if r := a.do("POST", "/api/session", map[string]string{"email": demoEmail("Signe Vik"), "password": demoSecret(roleTeacher, 3)}, opts{key: "-"}); r.status != 401 {
		t.Fatalf("deactivated user signed in: %d", r.status)
	}
	c := a.ingrid()
	a.store.db.Exec(`UPDATE users SET active=0 WHERE email=?`, demoEmail("Ingrid Solberg"))
	if r := a.get("/api/session", c); r.status != 401 {
		t.Fatalf("a deactivated user's session still works: %d", r.status)
	}
}

func TestSessionExpires(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	a.srv.now = func() time.Time { return testNow.Add(13 * time.Hour) }
	if r := a.get("/api/session", c); r.status != 401 {
		t.Fatalf("expired session: %d", r.status)
	}
	a.admin() // signing in deletes expired rows
	if n := a.one(`SELECT count(*) FROM klar_sessions WHERE expires_at < ?`, formatMoment(a.srv.now())); n != 0 {
		t.Fatalf("%d expired sessions remain", n)
	}
}

func TestDemoUsersAndSwitch(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	users := a.do("GET", "/api/demo-users", nil, opts{}).json()
	_ = users
	r := a.do("GET", "/api/demo-users", nil, opts{})
	if r.status != 200 || strings.Contains(string(r.body), "campus-") || strings.Contains(string(r.body), "pbkdf2") || !strings.Contains(string(r.body), "Kari Haugen") || strings.Contains(string(r.body), "Signe") {
		t.Fatalf("demo users: %s", r.body)
	}
	if r := a.do("POST", "/api/demo-session", map[string]string{"email": "system@solbakken.example"}, opts{cookie: c, key: "-"}); r.status != 404 {
		t.Fatalf("an address that is not a demo user: %d", r.status)
	}
	if a.get("/api/session", c).status != 200 {
		t.Fatal("the old session must stay after a refused switch")
	}
	sw := a.do("POST", "/api/demo-session", map[string]string{"email": demoEmail("Kari Haugen")}, opts{cookie: c, key: "-"})
	if sw.status != 200 || sw.json()["role"] != roleGuardian || len(sw.cookies) == 0 {
		t.Fatalf("%d %s", sw.status, sw.body)
	}
	if a.get("/api/session", c).status != 401 {
		t.Fatal("the old cookie must stop working")
	}
	if a.get("/api/session", sw.cookies[0].Value).json()["role"] != roleGuardian {
		t.Fatal("the new cookie is the guardian's")
	}
	if a.one(`SELECT count(*) FROM klar_audit WHERE action='auth.switch'`) != 1 {
		t.Fatal("auth.switch is audited")
	}
	if r := a.do("POST", "/api/demo-session", map[string]string{"email": demoEmail("Kari Haugen")}, opts{key: "-"}); r.status != 401 {
		t.Fatalf("a switch needs a session: %d", r.status)
	}
}

func TestDemoRoutesAbsentWithoutDemo(t *testing.T) {
	a := newApp(t, false)
	if r := a.get("/api/demo-users", ""); r.status != 404 {
		t.Fatalf("demo-users: %d", r.status)
	}
	if r := a.do("POST", "/api/demo-session", map[string]string{"email": "x"}, opts{key: "-"}); r.status != 404 {
		t.Fatalf("demo-session: %d", r.status)
	}
	if a.get("/api/session", a.admin()).json()["demo"] != false {
		t.Fatal("demo is false without --demo")
	}
}

func TestIdempotencyReplayReuseAndMissing(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	body := map[string]string{"locale": "nb", "mode": "dark", "density": "compact"}
	r1 := a.do("PUT", "/api/preferences", body, opts{cookie: c, key: "same"})
	r2 := a.do("PUT", "/api/preferences", body, opts{cookie: c, key: "same"})
	if r1.status != 200 || r2.status != 200 || string(r1.body) != string(r2.body) || r2.header.Get("Idempotent-Replay") != "true" || r1.header.Get("Idempotent-Replay") != "" {
		t.Fatalf("replay: %d %d %s", r1.status, r2.status, r2.header)
	}
	if n := a.one(`SELECT count(*) FROM klar_audit WHERE action='preferences.update'`); n != 1 {
		t.Fatalf("a replay writes nothing: %d audit rows", n)
	}
	other := map[string]string{"locale": "en", "mode": "dark", "density": "compact"}
	if r := a.do("PUT", "/api/preferences", other, opts{cookie: c, key: "same"}); r.status != 422 || r.json()["code"] != "idempotencyKeyReused" {
		t.Fatalf("reuse: %d %s", r.status, r.body)
	}
	if r := a.do("PUT", "/api/preferences", body, opts{cookie: c, key: "-"}); r.status != 400 || r.json()["code"] != "idempotencyKeyRequired" {
		t.Fatalf("missing: %d %s", r.status, r.body)
	}
	if r := a.do("PUT", "/api/preferences", body, opts{cookie: c, key: strings.Repeat("k", 121)}); r.status != 400 {
		t.Fatalf("a key of 121 characters: %d", r.status)
	}
}

func TestFailedWriteStoresNothingAndKeyCanBeReused(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	before := a.count("klar_idempotency")
	r := a.do("PUT", "/api/preferences", map[string]string{"locale": "xx", "mode": "dark", "density": "compact"}, opts{cookie: c, key: "retry"})
	if r.status != 422 || r.json()["fields"].(map[string]any)["locale"] == nil {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if a.count("klar_idempotency") != before {
		t.Fatal("a failed request must store nothing")
	}
	if r = a.do("PUT", "/api/preferences", map[string]string{"locale": "nb", "mode": "dark", "density": "compact"}, opts{cookie: c, key: "retry"}); r.status != 200 {
		t.Fatalf("the corrected request with the same key: %d %s", r.status, r.body)
	}
}

func TestWriteNeedsJSONAndKnownFields(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	if r := a.do("PUT", "/api/preferences", "x", opts{cookie: c, ctype: "text/plain"}); r.status != 415 || r.json()["code"] != "unsupportedMedia" {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if r := a.do("PUT", "/api/preferences", `{"locale":"nb","mode":"dark","density":"compact","extra":1}`, opts{cookie: c}); r.status != 400 || r.json()["code"] != "badRequest" {
		t.Fatalf("unknown field: %d %s", r.status, r.body)
	}
	if r := a.do("PUT", "/api/preferences", `{not json`, opts{cookie: c}); r.status != 400 {
		t.Fatalf("unreadable JSON: %d", r.status)
	}
	big := `{"locale":"` + strings.Repeat("x", maxBody) + `"}`
	if r := a.do("PUT", "/api/preferences", big, opts{cookie: c}); r.status != 413 {
		t.Fatalf("a body over 1 MiB: %d", r.status)
	}
}

func TestCrossOriginWriteRefused(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	body := map[string]string{"locale": "nb", "mode": "dark", "density": "compact"}
	if r := a.do("PUT", "/api/preferences", body, opts{cookie: c, origin: "http://evil.example"}); r.status != 403 {
		t.Fatalf("%d", r.status)
	}
	if r := a.do("PUT", "/api/preferences", body, opts{cookie: c, origin: "http://example.com"}); r.status != 200 {
		t.Fatalf("same origin: %d", r.status)
	}
}

func TestPreferencesRoundTrip(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	if a.get("/api/session", c).json()["preferences"] != nil {
		t.Fatal("no preferences yet")
	}
	a.do("PUT", "/api/preferences", map[string]string{"locale": "nb", "mode": "system", "density": "comfortable"}, opts{cookie: c})
	p := a.get("/api/session", c).json()["preferences"].(map[string]any)
	if p["locale"] != "nb" || p["mode"] != "system" || p["density"] != "comfortable" {
		t.Fatalf("%v", p)
	}
	// the stored language is the one of every request, whatever the browser says
	if r := a.do("GET", "/api/students/999999", nil, opts{cookie: c, lang: "en"}); r.header.Get("Content-Language") != "nb" {
		t.Errorf("the answer is in %q: %s", r.header.Get("Content-Language"), r.body)
	}
	if a.get("/api/session", a.registrar()).json()["preferences"] != nil {
		t.Error("somebody else got them")
	}
}

func TestEveryRouteNeedsItsPermission(t *testing.T) {
	a := newApp(t, true)
	cookies := map[string]string{roleAdministrator: a.admin(), roleRegistrar: a.registrar(), roleTeacher: a.ingrid(), roleGuardian: a.kari()}
	for _, r := range a.routes() {
		path := strings.NewReplacer("{id}", "1", "{tile}", "students").Replace(r.pattern)
		if r.permission == permPublic {
			continue
		}
		if got := a.do(r.method, path, `{}`, opts{}).status; got != 401 {
			t.Errorf("%s %s without a session: %d", r.method, r.pattern, got)
		}
		if r.permission == permSession {
			continue
		}
		for role, cookie := range cookies {
			if (&User{Role: role}).Can(r.permission) {
				continue
			}
			before := a.count("klar_audit")
			if got := a.do(r.method, path, `{}`, opts{cookie: cookie}); got.status != 403 || got.json()["code"] != "forbidden" {
				t.Errorf("%s %s as %s: %d", r.method, r.pattern, role, got.status)
			}
			if a.count("klar_audit") != before {
				t.Errorf("%s %s as %s wrote an audit row", r.method, r.pattern, role)
			}
		}
	}
}

func TestQueryRoutesWriteNothing(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	for _, r := range a.routes() {
		if r.kind != "query" {
			continue
		}
		before := map[string]int{}
		for _, tb := range tables(a) {
			before[tb] = a.count(tb)
		}
		if got := a.do(r.method, r.pattern, `{}`, opts{cookie: c, key: "-"}); got.status >= 500 {
			t.Errorf("%s: %d", r.pattern, got.status)
		}
		for tb, n := range before {
			if a.count(tb) != n {
				t.Errorf("%s changed %s", r.pattern, tb)
			}
		}
	}
}

func TestRouteTableKindsAreKnown(t *testing.T) {
	a := newApp(t, true)
	if len(a.routes()) < 15 {
		t.Fatalf("only %d routes", len(a.routes()))
	}
	for _, r := range a.routes() {
		if r.permission == "" {
			t.Errorf("%s %s has no permission", r.method, r.pattern)
		}
		if r.permission != permPublic && r.permission != permSession && len(permissions[r.permission]) == 0 {
			t.Errorf("%s %s names unknown permission %s", r.method, r.pattern, r.permission)
		}
		if r.method != "GET" && r.kind == "read" {
			t.Errorf("%s %s is a read", r.method, r.pattern)
		}
	}
}

func TestServerMessagesAreNorwegian(t *testing.T) {
	a := newApp(t, true)
	en := a.do("POST", "/api/session", map[string]string{"email": "", "password": ""}, opts{key: "-"})
	nb := a.do("POST", "/api/session", map[string]string{"email": "", "password": ""}, opts{key: "-", lang: "nb"})
	if en.json()["message"] == nb.json()["message"] || en.json()["fields"].(map[string]any)["email"] == nb.json()["fields"].(map[string]any)["email"] {
		t.Fatalf("en %s / nb %s", en.body, nb.body)
	}
	if g := a.do("GET", "/api/students", nil, opts{cookie: a.kari(), lang: "nb"}); !strings.Contains(g.json()["message"].(string), "Rollen") {
		t.Fatalf("forbidden in Norwegian: %s", g.body)
	}
}

func TestAuditRowsForSessionEvents(t *testing.T) {
	a := newApp(t, true)
	a.do("POST", "/api/session", map[string]string{"email": demoEmail("Astrid Lund"), "password": "wrong"}, opts{key: "-"})
	c := a.admin()
	a.do("DELETE", "/api/session", nil, opts{cookie: c})
	for _, action := range []string{"auth.failed", "auth.login", "auth.logout"} {
		if a.one(`SELECT count(*) FROM klar_audit WHERE action=? AND at>=?`, action, formatMoment(testNow)) < 1 {
			t.Errorf("no audit row %s", action)
		}
	}
}

func TestChangesFeed(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	first := a.get("/api/changes?since=0", c).json()
	latest := first["latest"].(float64)
	if latest < 1 {
		t.Fatalf("%v", first)
	}
	a.do("PUT", "/api/preferences", map[string]string{"locale": "nb", "mode": "dark", "density": "compact"}, opts{cookie: c})
	next := a.get(fmt.Sprintf("/api/changes?since=%d", int64(latest)), c).json()
	if next["latest"].(float64) <= latest || len(next["entities"].([]any)) != 1 {
		t.Fatalf("%v", next)
	}
	if r := a.get("/api/changes?since=abc", c); r.status != 422 {
		t.Fatalf("%d", r.status)
	}
}

func TestMomentsAreMillis(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	if _, ok := a.get("/api/session", c).json()["nowMs"].(float64); !ok {
		t.Fatal("nowMs is a number")
	}
	id := a.studentID("S-20001")
	trail := a.get(fmt.Sprintf("/api/students/%d", id), c).json()["trail"].([]any)
	for _, row := range trail {
		if _, ok := row.(map[string]any)["at"].(float64); !ok {
			t.Fatalf("audit at is not a number: %v", row)
		}
	}
}
