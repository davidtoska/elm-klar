package main

import (
	"bytes"
	"database/sql"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"
)

// Frame I (S4): migrations, health, headers, the route table, permissions, sessions.

func tableCounts(t *testing.T, db *sql.DB) map[string]int {
	t.Helper()
	rows, err := db.Query(`SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'`)
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for rows.Next() {
		var n string
		_ = rows.Scan(&n)
		names = append(names, n)
	}
	_ = rows.Close()
	out := map[string]int{}
	for _, n := range names {
		var c int
		if err := db.QueryRow(`SELECT COUNT(*) FROM "` + n + `"`).Scan(&c); err != nil {
			t.Fatal(err)
		}
		out[n] = c
	}
	return out
}

func TestMigrateFreshAndTwice(t *testing.T) {
	path := filepath.Join(t.TempDir(), "fresh.sqlite")
	store, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	var last, count int
	_ = store.db.QueryRow(`SELECT MAX(version),COUNT(*) FROM schema_migrations`).Scan(&last, &count)
	if last != migrations[len(migrations)-1].Version || count != len(migrations) {
		t.Fatalf("fresh database at version %d with %d rows", last, count)
	}
	if _, err := store.db.Exec(`SELECT token_hash,expires_at FROM klar_sessions LIMIT 1`); err != nil {
		t.Fatalf("sessions has no token_hash: %v", err)
	}
	before := tableCounts(t, store.db)
	_ = store.db.Close()
	again, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	defer again.db.Close()
	after := tableCounts(t, again.db)
	for name, n := range before {
		if after[name] != n {
			t.Fatalf("opening twice changed %s: %d to %d", name, n, after[name])
		}
	}
}

func TestMigrateFromVersion2ThenEveryListAnswers200(t *testing.T) {
	path := filepath.Join(t.TempDir(), "v2.sqlite")
	raw, err := sql.Open("sqlite", path+"?_pragma=foreign_keys(1)")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := raw.Exec(`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL)`); err != nil {
		t.Fatal(err)
	}
	for _, m := range migrations[:2] {
		if _, err := raw.Exec(m.SQL); err != nil {
			t.Fatal(err)
		}
		if _, err := raw.Exec(`INSERT INTO schema_migrations VALUES(?,?,?)`, m.Version, m.Name, "2026-12-01T00:00:00Z"); err != nil {
			t.Fatal(err)
		}
	}
	// Users as version 2 stored them: a separate salt and hash, and the role "viewer".
	salt := []byte("0123456789abcdef")
	legacy := hashWith("legacy-pass", salt, 100_000)
	key := legacy[strings.LastIndex(legacy, "$")+1:]
	for _, u := range []struct{ email, name, role string }{{"old.accountant@ledger.example", "Legacy Accountant", "controller"}, {"old.viewer@ledger.example", "Legacy Viewer", "viewer"}} {
		if _, err := raw.Exec(`INSERT INTO users(email,name,role,salt,hash) VALUES(?,?,?,?,unhex(?))`, u.email, u.name, u.role, salt, key); err != nil {
			t.Fatal(err)
		}
	}
	data, err := os.ReadFile("testdata/v2.sql")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := raw.Exec(string(data)); err != nil {
		t.Fatal(err)
	}
	_ = raw.Close()

	srv, err := newServer(path, t.TempDir(), true)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.app.Close()
	store := srv.store
	var role, password string
	if err := store.db.QueryRow(`SELECT role,password FROM users WHERE email='old.viewer@ledger.example'`).Scan(&role, &password); err != nil || role != "auditor" || !strings.HasPrefix(password, "pbkdf2$100000$") {
		t.Fatalf("viewer after migration: %q %q %v", role, password, err)
	}
	var version int
	_ = store.db.QueryRow(`SELECT version FROM accounts WHERE code='1920'`).Scan(&version)
	if version != 3 {
		t.Fatalf("account revision 3 became version %d", version)
	}
	srv.now = func() time.Time { return testToday }
	h := &harness{t: t, store: store, server: srv, path: path, tokens: map[string]string{}}
	if r := h.login("old.accountant@ledger.example", "legacy-pass"); r.status != 200 || r.str("user", "role") != "controller" {
		t.Fatalf("a v2 password does not sign in: %d %v", r.status, r.body)
	}
	token := h.tokens["old.accountant@ledger.example"]
	for _, path := range []string{"/api/accounts", "/api/accounts/tree", "/api/accounts/2", "/api/accounts/2/lines", "/api/accounts/tree?at=2026-12-31", "/api/journal", "/api/journal/1", "/api/customers", "/api/customers/1",
		"/api/invoices", "/api/invoices/1", "/api/bank/transactions", "/api/bank/accounts", "/api/bank/imports", "/api/periods", "/api/audit", "/api/search?q=bank", "/api/meta",
		"/api/reports/dashboard", "/api/reports/vat", "/api/reports/aged-receivables", "/api/reports/trial-balance"} {
		if r := h.call(token, "GET", path, nil, ""); r.status != 200 {
			t.Errorf("GET %s after migration: %d %v", path, r.status, r.body)
		}
	}
}

func TestHealth(t *testing.T) {
	h := newHarness(t, 25)
	r := h.call("", "GET", "/api/health", nil, "")
	if r.status != 200 || r.str("status") != "ok" || r.str("app") != "ledger" || int(r.num("schema")) != migrations[len(migrations)-1].Version {
		t.Fatalf("health: %d %v", r.status, r.body)
	}
}

func TestSecurityHeaders(t *testing.T) {
	h := newHarness(t, 25)
	want := []string{"X-Content-Type-Options", "Referrer-Policy", "X-Frame-Options", "Cross-Origin-Opener-Policy", "Permissions-Policy", "Content-Security-Policy"}
	for _, path := range []string{"/", "/api/health", "/api/accounts", "/api/nothing"} {
		r := h.call("", "GET", path, nil, "")
		for _, name := range want {
			if r.header.Get(name) == "" {
				t.Errorf("%s lacks %s", path, name)
			}
		}
	}
	if csp := h.call("", "GET", "/api/health", nil, "").header.Get("Content-Security-Policy"); !strings.Contains(csp, "frame-ancestors 'none'") || !strings.Contains(csp, "script-src 'self'") {
		t.Errorf("CSP: %s", csp)
	}
	// A change whose Origin is not the Host is refused; the same Origin passes.
	post := func(origin string) int {
		req := httptest.NewRequest("POST", "/api/session", bytes.NewReader([]byte(`{"email":"x@y.no","password":"p"}`)))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Origin", origin)
		rec := httptest.NewRecorder()
		h.server.ServeHTTP(rec, req)
		recordRoute(req)
		return rec.Code
	}
	if code := post("http://evil.example"); code != 403 {
		t.Errorf("foreign origin: %d", code)
	}
	if code := post("http://example.com"); code != 401 {
		t.Errorf("same origin: %d", code)
	}
}

func TestUnknownApiRouteIsJson404(t *testing.T) {
	h := newHarness(t, 25)
	for _, method := range []string{"GET", "POST", "DELETE"} {
		r := h.call("", method, "/api/no/such/route", nil, "none")
		if r.status != 404 || r.str("code") != "notFound" || !strings.HasPrefix(r.header.Get("Content-Type"), "application/json") {
			t.Errorf("%s: %d %v %s", method, r.status, r.body, r.header.Get("Content-Type"))
		}
		if _, ok := r.body["fields"]; !ok {
			t.Errorf("%s: the Problem has no fields", method)
		}
	}
}

func TestPermissionMatrix(t *testing.T) {
	if len(permissions) != 30 {
		t.Fatalf("%d permissions, want 30", len(permissions))
	}
	want := map[string]int{roleAdmin: 30, roleController: 26, roleAccountant: 21, roleSales: 6, roleAuditor: 7}
	for role, n := range want {
		got := len(permissionsOf(&User{Role: role}))
		if got != n {
			t.Errorf("%s holds %d permissions, want %d", role, got, n)
		}
	}
	h := newHarness(t, 25)
	for _, u := range demoUsers {
		if u.Inactive {
			continue
		}
		r := h.login(u.Email, u.Password)
		if r.status != 200 || r.str("user", "role") != u.Role {
			t.Fatalf("%s: %d %v", u.Email, r.status, r.body)
		}
		if got, _ := r.body["permissions"].([]any); len(got) != want[u.Role] {
			t.Errorf("%s: session lists %d permissions", u.Email, len(got))
		}
	}
	if r := h.login("rolf.former@ledger.example", "ledger-accountant-3"); r.status != 401 {
		t.Errorf("the deactivated demo user signed in: %d", r.status)
	}
}

// TestEveryRouteForEveryRole asks each route as each of the five roles: 403 for a role without its permission,
// anything else for one that holds it. The body is empty and the record is number 0, so no write goes through.
func TestEveryRouteForEveryRole(t *testing.T) {
	h := newHarness(t, 25)
	refused, passed := 0, 0
	for _, rt := range h.server.routeTable() {
		if rt.permission == permNone {
			continue
		}
		path := pathPart.ReplaceAllString(rt.pattern, "0")
		for _, role := range roles {
			var body any
			if rt.kind != kindRead {
				body = map[string]any{}
			}
			if rt.pattern == "/api/session" && rt.method == "DELETE" {
				continue // it would end the session of the role
			}
			r := h.call(h.as(role), rt.method, path, body, "")
			denied := r.status == 403 && r.str("code") == "forbidden"
			if allowed := rt.permission == permAny || roleHas(role, rt.permission); allowed == denied {
				t.Errorf("%s %s as %s: %d %v, allowed %v", rt.method, rt.pattern, role, r.status, r.body, allowed)
			} else if allowed {
				passed++
			} else {
				refused++
			}
			if r.status >= 500 || r.status == 401 {
				t.Errorf("%s %s as %s: %d %v", rt.method, rt.pattern, role, r.status, r.body)
			}
		}
	}
	t.Logf("%d allowed, %d refused", passed, refused)
}

var pathPart = regexp.MustCompile(`\{[^}]+\}`)

func TestEveryWriteNeedsItsPermission(t *testing.T) {
	h := newHarness(t, 25)
	checked := 0
	for _, rt := range h.server.routeTable() {
		if rt.permission == permNone || rt.permission == permAny {
			continue
		}
		var lacking string
		for _, role := range roles {
			if !roleHas(role, rt.permission) {
				lacking = role
				break
			}
		}
		if lacking == "" {
			continue
		}
		token := h.as(lacking)
		before := tableCounts(t, h.store.db)
		path := strings.ReplaceAll(rt.pattern, "{id}", "1")
		var body any
		if rt.kind != kindRead {
			body = map[string]any{}
		}
		r := h.call(token, rt.method, path, body, "")
		if r.status != 403 || r.str("code") != "forbidden" {
			t.Errorf("%s %s as %s: %d %v", rt.method, rt.pattern, lacking, r.status, r.body)
		}
		after := tableCounts(t, h.store.db)
		for name, n := range before {
			if after[name] != n {
				t.Errorf("%s %s as %s changed %s: %d to %d", rt.method, rt.pattern, lacking, name, n, after[name])
			}
		}
		checked++
	}
	if checked < 25 {
		t.Fatalf("only %d routes checked", checked)
	}
}

func TestSessionCookieAndExpiry(t *testing.T) {
	h := newHarness(t, 25)
	clock := testToday.Add(9 * time.Hour)
	h.server.now = func() time.Time { return clock }
	r := h.login("anna.accountant@ledger.example", "ledger-accountant-1")
	if r.status != 200 || r.body["demo"] != true {
		t.Fatalf("login: %d %v", r.status, r.body)
	}
	cookie := r.header.Get("Set-Cookie")
	for _, part := range []string{"ledger_session=", "HttpOnly", "SameSite=Strict", "Path=/", "Max-Age=43200"} {
		if !strings.Contains(cookie, part) {
			t.Errorf("cookie lacks %s: %s", part, cookie)
		}
	}
	token := h.tokens["anna.accountant@ledger.example"]
	var raw, hashed int
	_ = h.store.db.QueryRow(`SELECT COUNT(*) FROM klar_sessions WHERE token_hash=?`, token).Scan(&raw)
	_ = h.store.db.QueryRow(`SELECT COUNT(*) FROM klar_sessions WHERE token_hash=?`, hashToken(token)).Scan(&hashed)
	if raw != 0 || hashed != 1 {
		t.Fatalf("the table holds the token (%d) or lacks its hash (%d)", raw, hashed)
	}
	// The cookie is the only credential.
	req := httptest.NewRequest("GET", "/api/session", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	h.server.ServeHTTP(rec, req)
	recordRoute(req)
	if rec.Code != 401 {
		t.Errorf("a bearer token worked: %d", rec.Code)
	}
	if got := h.call(token, "GET", "/api/session", nil, ""); got.status != 200 {
		t.Fatalf("session: %d", got.status)
	}
	clock = clock.Add(11*time.Hour + 59*time.Minute)
	if got := h.call(token, "GET", "/api/session", nil, ""); got.status != 200 {
		t.Fatalf("session before 12 hours: %d", got.status)
	}
	clock = clock.Add(2 * time.Minute)
	if got := h.call(token, "GET", "/api/session", nil, ""); got.status != 401 {
		t.Fatalf("session after 12 hours: %d", got.status)
	}
	// An expired row is deleted at the next sign-in.
	if r := h.login("ola.accountant@ledger.example", "ledger-accountant-2"); r.status != 200 {
		t.Fatal("login after expiry")
	}
	_ = h.store.db.QueryRow(`SELECT COUNT(*) FROM klar_sessions WHERE token_hash=?`, hashToken(token)).Scan(&hashed)
	if hashed != 0 {
		t.Fatal("the expired session row is still there")
	}
}

func TestDeactivatedUserIsSignedOut(t *testing.T) {
	h := newHarness(t, 25)
	token := h.as("accountant")
	if got := h.call(token, "GET", "/api/session", nil, ""); got.status != 200 {
		t.Fatalf("before: %d", got.status)
	}
	if _, err := h.store.db.Exec(`UPDATE users SET active=0 WHERE email='anna.accountant@ledger.example'`); err != nil {
		t.Fatal(err)
	}
	if got := h.call(token, "GET", "/api/accounts", nil, ""); got.status != 401 {
		t.Fatalf("a deactivated user still reads: %d", got.status)
	}
	if r := h.login("anna.accountant@ledger.example", "ledger-accountant-1"); r.status != 401 {
		t.Fatalf("a deactivated user signed in: %d", r.status)
	}
}

func TestSignInThrottle(t *testing.T) {
	h := newHarness(t, 25)
	clock := testToday
	h.server.now = func() time.Time { return clock }
	email := "kari.controller@ledger.example"
	for i := 0; i < 5; i++ {
		if r := h.login(email, "wrong"); r.status != 401 {
			t.Fatalf("attempt %d: %d", i+1, r.status)
		}
	}
	if r := h.login(email, "ledger-controller-1"); r.status != 429 || r.str("code") != "tooManyAttempts" {
		t.Fatalf("sixth attempt: %d %v", r.status, r.body)
	}
	if r := h.login("jonas.controller@ledger.example", "ledger-controller-2"); r.status != 200 {
		t.Fatalf("another address: %d", r.status)
	}
	// klar-go's throttle runs on the real clock (KLAR-GO GAP), so the minute cannot be skipped here.
}

func TestDemoSwitch(t *testing.T) {
	h := newHarness(t, 25)
	list := h.call("", "GET", "/api/demo-users", nil, "")
	items := list.items()
	if list.status != 200 || len(items) != len(demoUsers) || items[0]["email"] == nil || items[0]["password"] != nil {
		t.Fatalf("demo users: %d %v", list.status, list.body)
	}
	anna := h.as("accountant")
	switchTo := func(token, email string) reply {
		return h.call(token, "POST", "/api/demo-session", map[string]string{"email": email}, "none")
	}
	if r := switchTo(anna, "someone@example.com"); r.status != 404 || r.str("code") != "notFound" {
		t.Fatalf("a stranger: %d %v", r.status, r.body)
	}
	if r := switchTo(anna, "rolf.former@ledger.example"); r.status != 404 {
		t.Fatalf("a deactivated demo user: %d", r.status)
	}
	if got := h.call(anna, "GET", "/api/session", nil, ""); got.status != 200 {
		t.Fatalf("a refused switch ended the session: %d", got.status)
	}
	if r := switchTo("", "vera.auditor@ledger.example"); r.status != 401 {
		t.Fatalf("a switch without a session: %d", r.status)
	}
	r := switchTo(anna, "vera.auditor@ledger.example")
	if r.status != 200 || r.str("user", "role") != "auditor" || r.str("user", "name") != "Vera Lund" {
		t.Fatalf("switch: %d %v", r.status, r.body)
	}
	if got := h.call(anna, "GET", "/api/session", nil, ""); got.status != 401 {
		t.Fatalf("the old cookie still works: %d", got.status)
	}
	var fresh string
	if raw := r.header.Get("Set-Cookie"); strings.HasPrefix(raw, "ledger_session=") {
		fresh = strings.TrimPrefix(strings.SplitN(raw, ";", 2)[0], "ledger_session=")
	}
	if got := h.call(fresh, "POST", "/api/journal", h.entryBody("2026-12-01", 100), ""); got.status != 403 {
		t.Fatalf("the new user may post: %d", got.status)
	}
	if got := h.call(fresh, "GET", "/api/accounts", nil, ""); got.status != 200 {
		t.Fatalf("the new user may not read: %d", got.status)
	}
	if n := h.count(`SELECT COUNT(*) FROM klar_audit WHERE action='auth.switch'`); n != 1 {
		t.Fatalf("%d auth.switch rows", n)
	}

	// Without --demo neither route exists.
	plain, err := newServer(h.path, t.TempDir(), false)
	if err != nil {
		t.Fatal(err)
	}
	defer plain.app.Close()
	h.server = plain
	h.server.now = func() time.Time { return testToday }
	for _, rt := range []struct{ method, path string }{{"GET", "/api/demo-users"}, {"POST", "/api/demo-session"}} {
		if got := h.call(fresh, rt.method, rt.path, map[string]string{"email": "vera.auditor@ledger.example"}, "none"); got.status != 404 {
			t.Errorf("%s %s without --demo: %d", rt.method, rt.path, got.status)
		}
	}
	if got := h.call(fresh, "GET", "/api/session", nil, ""); got.status != 200 || got.body["demo"] != false {
		t.Errorf("session without --demo: %d %v", got.status, got.body)
	}
}

// Migration 9 moves the audit trail of an existing database to klar_audit with every id,
// time and text, and drops the old session and idempotency tables.
func TestMigrationNineKeepsTheAuditTrail(t *testing.T) {
	path := filepath.Join(t.TempDir(), "v8.sqlite")
	raw, err := sql.Open("sqlite", path+"?_pragma=foreign_keys(1)")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := raw.Exec(`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL)`); err != nil {
		t.Fatal(err)
	}
	for _, m := range migrations[:8] {
		if _, err := raw.Exec(m.SQL); err != nil {
			t.Fatal(err)
		}
		if _, err := raw.Exec(`INSERT INTO schema_migrations VALUES(?,?,?)`, m.Version, m.Name, "2026-12-01T00:00:00Z"); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := raw.Exec(`INSERT INTO audit_log(id,at,user_id,user_name,action,entity,entity_id,detail,summary,idempotency_key) VALUES
(7,'2026-12-01T10:00:00.123456789Z',NULL,'system','seed','system',0,'Demo data created','',NULL),
(9,'2026-12-02T10:00:00Z',NULL,'Anna','journal.post','journal',41,'JE-000041','a summary','key-1')`); err != nil {
		t.Fatal(err)
	}
	_ = raw.Close()
	srv, err := newServer(path, t.TempDir(), true)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.app.Close()
	rows, err := srv.store.db.Query(`SELECT id,at,user_name,action,entity,entity_id,summary,detail,idempotency_key FROM klar_audit ORDER BY id`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var got []string
	for rows.Next() {
		var id, entityID int64
		var at, name, action, entity, summary, detail, key string
		if err := rows.Scan(&id, &at, &name, &action, &entity, &entityID, &summary, &detail, &key); err != nil {
			t.Fatal(err)
		}
		got = append(got, fmt.Sprint(id, "|", at, "|", name, "|", action, "|", entity, "|", entityID, "|", summary, "|", detail, "|", key))
	}
	want := []string{
		"7|2026-12-01T10:00:00.123456789Z|system|seed|system|0|Demo data created|{}|",
		`9|2026-12-02T10:00:00Z|Anna|journal.post|journal|41|a summary|{"detail":"JE-000041"}|key-1`,
	}
	if strings.Join(got, "\n") != strings.Join(want, "\n") {
		t.Fatalf("audit rows after migration 9:\n%s\nwant\n%s", strings.Join(got, "\n"), strings.Join(want, "\n"))
	}
	for _, gone := range []string{"audit_log", "sessions", "idempotency"} {
		if n := tableCounts(t, srv.store.db); n[gone] != 0 {
			t.Errorf("%s is still there", gone)
		}
		var found int
		_ = srv.store.db.QueryRow(`SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?`, gone).Scan(&found)
		if found != 0 {
			t.Errorf("table %s was not dropped", gone)
		}
	}
}
