package main

import (
	"database/sql"
	"encoding/json"
	"math/rand/v2"
	"path/filepath"
	"strings"
	"testing"
	"time"
	"unicode/utf8"

	"klar-pulse/public"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func TestHealthAndNoV1(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	w := x.do(req{method: "GET", path: "/api/health"})
	expect(t, w, 200)
	m := asMap(t, w)
	if m["app"] != "pulse" || m["status"] != "ok" || int(m["schema"].(float64)) != len(migrations) {
		t.Fatalf("health: %v", m)
	}
	for _, p := range []string{"/api/v1/session", "/api/v1/logs", "/api/nope"} {
		w = x.do(req{as: "admin", method: "GET", path: p})
		expect(t, w, 404)
		if asMap(t, w)["code"] != "notFound" {
			t.Fatalf("%s: %s", p, w.Body.String())
		}
	}
}

func TestMigrateTwice(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	if v := x.store.schemaVersion(); v != len(migrations) {
		t.Fatalf("schema %d, want %d", v, len(migrations))
	}
	before := x.count("schema_migrations")
	x.s.app.Close()
	again, err := newServer(x.path, public.Files, true, func() time.Time { return testNow })
	if err != nil {
		t.Fatal(err)
	}
	defer again.app.Close()
	x.store = again.store
	if after := x.count("schema_migrations"); after != before || before != len(migrations) {
		t.Fatalf("migration rows %d then %d", before, after)
	}
}

// seedChecksum fingerprints the rows of the foundation area, password hashes included.
func seedChecksum(t *testing.T, x *testServer) string {
	t.Helper()
	var out string
	for _, q := range []string{
		`SELECT COALESCE(group_concat(id||email||name||role||title||time_zone||active||(password_hash<>'')||created_at,'|'),'') FROM (SELECT * FROM users ORDER BY id)`,
		`SELECT COALESCE(group_concat(key||name||color_hex,'|'),'') FROM (SELECT * FROM teams ORDER BY id)`,
		`SELECT COALESCE(group_concat(team_id||'-'||user_id||'-'||is_lead,'|'),'') FROM (SELECT * FROM team_members ORDER BY team_id,user_id)`,
		`SELECT COALESCE(group_concat(list||json,'|'),'') FROM (SELECT * FROM saved_views ORDER BY list)`,
	} {
		var s string
		if err := x.store.db.QueryRow(q).Scan(&s); err != nil {
			t.Fatal(err)
		}
		out += s + "\n"
	}
	return out
}

func TestSeedDeterministic(t *testing.T) {
	t.Parallel()
	counts := func() map[string]int {
		x := newTestServer(t)
		m := map[string]int{}
		for _, tbl := range []string{"users", "teams", "team_members", "saved_views", "preferences"} {
			m[tbl] = x.count(tbl)
		}
		m["sum"] = len(seedChecksum(t, x))
		return m
	}
	a, b := counts(), counts()
	for k := range a {
		if a[k] != b[k] {
			t.Fatalf("%s differs: %d and %d", k, a[k], b[k])
		}
	}
	// A second database seeded from nothing gives the same rows as the template.
	dir := t.TempDir()
	one, err := openStore(filepath.Join(dir, "a.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer one.db.Close()
	if err = seedDemo(one, testNow, smallSeed); err != nil {
		t.Fatal(err)
	}
	first := seedChecksum(t, &testServer{t: t, store: one})
	if err = seedDemo(one, testNow, smallSeed); err != nil { // does nothing when the area has rows
		t.Fatal(err)
	}
	if again := seedChecksum(t, &testServer{t: t, store: one}); again != first {
		t.Fatal("a second seedDemo changed rows")
	}
	if tmpl := seedChecksum(t, newTestServer(t)); tmpl != first {
		t.Fatal("two seeds of the same day differ")
	}
}

func TestSeedEdgeCases(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	if n := x.count("users"); n != smallSeed.users {
		t.Fatalf("%d users", n)
	}
	if n := x.count("teams"); n != 6 {
		t.Fatalf("%d teams", n)
	}
	for _, role := range []string{roleAdmin, roleLead, roleEngineer, roleComms, roleViewer} {
		var n int
		_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM users WHERE role=?`, role).Scan(&n)
		if n < 2 {
			t.Errorf("role %s has %d users", role, n)
		}
	}
	var long, apostrophe, norwegian, inactive, bare, hashed int
	rows, err := x.store.db.Query(`SELECT name,title,active,password_hash FROM users`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	for rows.Next() {
		var name, title, hash string
		var active bool
		if err = rows.Scan(&name, &title, &active, &hash); err != nil {
			t.Fatal(err)
		}
		if utf8.RuneCountInString(name) == 120 {
			long++
		}
		if name == "Siobhán O'Neill" {
			apostrophe++
		}
		if name == "Jonas Økland" {
			norwegian++
		}
		if !active && name == "Henrik Dahl" {
			inactive++
		}
		if title == "" {
			bare++
		}
		if hash != "" {
			hashed++
		}
	}
	if long != 1 || apostrophe != 1 || norwegian != 1 || inactive != 1 || bare < 1 || hashed != 6 {
		t.Fatalf("edge cases: long %d apostrophe %d norwegian %d inactive %d bare %d hashed %d", long, apostrophe, norwegian, inactive, bare, hashed)
	}
	if n := x.count("saved_views"); n != 3 {
		t.Fatalf("%d shared view rows", n)
	}
}

func TestSeedAreasFillLater(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	if _, err := x.store.db.Exec(`CREATE TABLE later(x INTEGER)`); err != nil {
		t.Fatal(err)
	}
	saved := seedAreas
	t.Cleanup(func() { seedAreas = saved })
	seedAreas = append(append([]seedArea{}, saved...), seedArea{99, "later", "later", func(tx *sql.Tx, _ *rand.Rand, _ time.Time, _ seedSize) error {
		_, err := tx.Exec(`INSERT INTO later VALUES(1)`)
		return err
	}})
	users := x.count("users")
	for i := 0; i < 2; i++ {
		if err := seedDemo(x.store, testNow, smallSeed); err != nil {
			t.Fatal(err)
		}
	}
	if x.count("later") != 1 || x.count("users") != users {
		t.Fatalf("later %d, users %d (was %d)", x.count("later"), x.count("users"), users)
	}
}

func TestClockFlag(t *testing.T) {
	now, err := clockFor("2026-12-13T12:00:00Z", true, false)
	if err != nil {
		t.Fatal(err)
	}
	if d := now().Sub(testNow); d < -time.Minute || d > time.Minute {
		t.Fatalf("clock is %v", now())
	}
	if _, err = clockFor("2026-12-13T12:00:00Z", false, false); err == nil {
		t.Error("--clock without --demo must be refused")
	}
	if _, err = clockFor("tomorrow", true, false); err == nil {
		t.Error("a bad value must be refused")
	}
	if _, err = clockFor("2026-12-13T12:00:00Z", true, true); err == nil {
		t.Error("--clock with --simulate must be refused")
	}
}

func TestSessionCarriesNow(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	w := x.get("engineer", "/api/session")
	expect(t, w, 200)
	var s struct {
		User        User     `json:"user"`
		Permissions []string `json:"permissions"`
		Preferences struct {
			Density string `json:"density"`
		} `json:"preferences"`
		Demo  bool  `json:"demo"`
		Now   int64 `json:"now"`
		Zone  zoneInfo
		Teams []teamRow `json:"teams"`
	}
	decodeBody(t, w, &s)
	has := func(p string) bool {
		for _, q := range s.Permissions {
			if q == p {
				return true
			}
		}
		return false
	}
	if s.Now != testNow.UnixMilli() || !s.Demo {
		t.Fatalf("now %d demo %v", s.Now, s.Demo)
	}
	if !has("incident.respond") || has("audit.read") || len(s.Permissions) != 26 {
		t.Fatalf("permissions %d: %v", len(s.Permissions), s.Permissions)
	}
	if s.User.Name != "Aisha Rahman" || len(s.User.Teams) != 1 || s.User.Teams[0].Key != "payments" || s.Preferences.Density != "compact" {
		t.Fatalf("user %+v prefs %+v", s.User, s.Preferences)
	}
	if len(s.Teams) != 6 || s.Zone.Name != "Europe/Oslo" || len(s.Zone.Offsets) < 3 {
		t.Fatalf("teams %d zone %+v", len(s.Teams), s.Zone)
	}
	if len(permissions) != 36 {
		t.Fatalf("%d permissions in the table", len(permissions))
	}
}

func TestSignOutAndDeactivated(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	tok := x.login("engineer")
	expect(t, x.do(req{token: tok, method: "GET", path: "/api/session"}), 200)
	expect(t, x.do(req{token: tok, method: "DELETE", path: "/api/session"}), 204)
	expect(t, x.do(req{token: tok, method: "GET", path: "/api/session"}), 401)
}

func TestDeactivatedSessionEnds(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	expect(t, x.get("comms", "/api/session"), 200)
	if _, err := x.store.db.Exec(`UPDATE users SET active=0 WHERE role='comms' AND password_hash<>''`); err != nil {
		t.Fatal(err)
	}
	expect(t, x.get("comms", "/api/session"), 401)
}

func TestSignInThrottle(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	bad := map[string]string{"email": "aisha.rahman@brygga.example", "password": "wrong"}
	for i := 0; i < 5; i++ {
		w := x.do(req{method: "POST", path: "/api/session", body: bad, key: "-"})
		expect(t, w, 401)
		if asMap(t, w)["code"] != "badCredentials" {
			t.Fatal(w.Body.String())
		}
	}
	w := x.do(req{method: "POST", path: "/api/session", body: bad, key: "-"})
	expect(t, w, 429)
	if asMap(t, w)["code"] != "tooManyAttempts" {
		t.Fatal(w.Body.String())
	}
	// A failed attempt is audited without a person.
	var n int
	_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM klar_audit WHERE action='auth.failed' AND user_id IS NULL`).Scan(&n)
	if n != 5 {
		t.Fatalf("%d failed sign-ins audited", n)
	}
}

func TestSecurityHeaders(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	for _, p := range []string{"/", "/services/x", "/api/health", "/api/audit", "/api/v1/x"} {
		w := x.do(req{method: "GET", path: p})
		for _, h := range []string{"X-Content-Type-Options", "Referrer-Policy", "X-Frame-Options", "Cross-Origin-Opener-Policy", "Permissions-Policy", "Content-Security-Policy"} {
			if w.Header().Get(h) == "" {
				t.Errorf("%s lacks %s", p, h)
			}
		}
		if strings.HasPrefix(p, "/api") && w.Header().Get("Cache-Control") != "no-store" {
			t.Errorf("%s: %q", p, w.Header().Get("Cache-Control"))
		}
	}
	if w := x.do(req{method: "GET", path: "/"}); !strings.Contains(w.Body.String(), "/boot.js") || w.Code != 200 {
		t.Errorf("index.html: %d", w.Code)
	}
	w := x.do(req{as: "engineer", method: "PUT", path: "/api/preferences", body: map[string]string{"locale": "en", "mode": "dark", "density": "normal"}, origin: "http://evil.example"})
	expect(t, w, 403)
}

func TestEveryWriteNeedsItsPermission(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	roles := []string{"admin", "lead", "engineer", "comms", "viewer"}
	for _, r := range x.s.routeTable() {
		if r.permission == klar.Public {
			continue
		}
		if r.permission == "" {
			t.Errorf("%s %s has no permission", r.method, r.pattern)
		}
		if r.permission == signedIn {
			expect(t, x.do(req{method: r.method, path: walkPath(r.pattern), body: "{}"}), 401)
			continue
		}
		for _, role := range roles {
			if x.permitted(role, r.permission) {
				continue
			}
			before := x.rowCounts()
			w := x.do(req{as: role, method: r.method, path: walkPath(r.pattern), body: "{}"})
			if w.Code != 403 {
				t.Errorf("%s %s as %s: %d", r.method, r.pattern, role, w.Code)
			}
			if r.kind != "read" && before != x.rowCounts() {
				t.Errorf("%s %s as %s wrote rows", r.method, r.pattern, role)
			}
		}
	}
}

func (x *testServer) permitted(role, permission string) bool {
	for _, p := range permissions[permission] {
		if p == role {
			return true
		}
	}
	return false
}

func (x *testServer) rowCounts() string {
	var sb strings.Builder
	for _, tbl := range []string{"users", "klar_sessions", "preferences", "klar_idempotency", "klar_audit", "saved_views", "teams", "postmortems", "action_items"} {
		sb.WriteString(tbl + ":" + itoa(x.count(tbl)) + " ")
	}
	return sb.String()
}

func itoa(n int) string { b, _ := json.Marshal(n); return string(b) }

func TestEveryRouteIsHit(t *testing.T) {
	t.Parallel()
	for _, r := range newTestServer(t).s.routeTable() {
		x := newTestServer(t)
		if r.pattern == "/api/notifications/{id}/dismiss" { // only a person's own notification is found
			if _, err := x.store.db.Exec(`UPDATE notifications SET user_id=(SELECT id FROM users WHERE email=?) WHERE id=1`, demoLogin["admin"][0]); err != nil {
				t.Fatal(err)
			}
		}
		w := x.do(req{as: "admin", method: r.method, path: walkPath(r.pattern), body: bodyFor(r), key: "walk"})
		if w.Code == 404 || w.Code == 405 || w.Code >= 500 {
			t.Errorf("%s %s: %d %s", r.method, r.pattern, w.Code, w.Body.String())
		}
	}
	if routes := newTestServer(t).s.routeTable(); routes[0].pattern != "/api/health" {
		t.Error("route table moved")
	}
}

func bodyFor(r route) any {
	switch r.pattern {
	case "/api/preferences":
		return map[string]string{"locale": "en", "mode": "light", "density": "normal"}
	case "/api/profile":
		return map[string]any{"name": "Ingrid Solberg", "timeZone": "Europe/Oslo", "version": 1}
	case "/api/session":
		return map[string]string{"email": "x@y.z", "password": "x"}
	case "/api/demo-session":
		return map[string]string{"email": "marcus.lindqvist@brygga.example"}
	case "/api/saved-views/{list}":
		return []any{}
	}
	return nil
}

func TestQueryRoutesWriteNothing(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	x.login("admin") // signing in writes a session and an audit row; do it before counting
	for _, r := range x.s.routeTable() {
		if r.kind != "query" {
			continue
		}
		if r.permission == klar.Public || r.pattern == "/api/demo-session" {
			continue // the sign-in and the demo switch write their session and audit rows
		}
		before := x.rowCounts()
		x.do(req{as: "admin", method: r.method, path: r.pattern, body: "{}", key: "-"})
		if before != x.rowCounts() {
			t.Errorf("%s changed rows", r.pattern)
		}
	}
}

func TestIdempotencyReplay(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	body := map[string]string{"locale": "nb", "mode": "dark", "density": "normal"}
	first := x.do(req{as: "engineer", method: "PUT", path: "/api/preferences", body: body, key: "k1"})
	expect(t, first, 200)
	audits := x.count("klar_audit")
	second := x.do(req{as: "engineer", method: "PUT", path: "/api/preferences", body: body, key: "k1"})
	expect(t, second, 200)
	if second.Header().Get("Idempotent-Replay") != "true" || second.Body.String() != first.Body.String() || x.count("klar_audit") != audits {
		t.Fatalf("replay: %q, audit %d to %d", second.Header().Get("Idempotent-Replay"), audits, x.count("klar_audit"))
	}
}

func TestIdempotencyReuse(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	a := map[string]string{"locale": "nb", "mode": "dark", "density": "normal"}
	b := map[string]string{"locale": "en", "mode": "dark", "density": "normal"}
	expect(t, x.do(req{as: "engineer", method: "PUT", path: "/api/preferences", body: a, key: "k2"}), 200)
	w := x.do(req{as: "engineer", method: "PUT", path: "/api/preferences", body: b, key: "k2"})
	expect(t, w, 422)
	if asMap(t, w)["code"] != "idempotencyKeyReused" {
		t.Fatal(w.Body.String())
	}
}

func TestIdempotencyMissing(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	body := map[string]string{"locale": "nb", "mode": "dark", "density": "normal"}
	w := x.do(req{as: "engineer", method: "PUT", path: "/api/preferences", body: body, key: "-"})
	expect(t, w, 400)
	if asMap(t, w)["code"] != "idempotencyKeyRequired" {
		t.Fatal(w.Body.String())
	}
	expect(t, x.do(req{as: "engineer", method: "PUT", path: "/api/preferences", body: body, contentType: "text/plain"}), 415)
	// A failed request stores nothing, so the same key can be used after the fix.
	before := x.count("klar_idempotency")
	bad := map[string]string{"locale": "fr", "mode": "dark", "density": "normal"}
	w = x.do(req{as: "engineer", method: "PUT", path: "/api/preferences", body: bad, key: "k3"})
	expect(t, w, 422)
	if x.count("klar_idempotency") != before || asMap(t, w)["fields"].(map[string]any)["locale"] == nil {
		t.Fatalf("a failed write stored %d rows: %s", x.count("klar_idempotency")-before, w.Body.String())
	}
	expect(t, x.do(req{as: "engineer", method: "PUT", path: "/api/preferences", body: body, key: "k3"}), 200)
	expect(t, x.do(req{as: "engineer", method: "PUT", path: "/api/preferences", body: `{"locale":"en","mode":"dark","density":"normal","theme":"x"}`}), 400)
}

// walkPath fills the placeholders of a route pattern with values that exist in the small seed.
func walkPath(pattern string) string {
	return strings.NewReplacer("{list}", "logs", "{key}", "payments", "{name}", "errorRate", "{id}", "1", "{number}", "1000").Replace(pattern)
}
