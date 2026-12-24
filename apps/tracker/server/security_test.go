package main

import (
	"bytes"
	"crypto/pbkdf2"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func (a *app) srv() *Server { return a.h.(*Server) }

// call sends any request with optional headers and returns the reply.
func (a *app) call(token, method, path string, body any, headers map[string]string) reply {
	a.n++
	var rd io.Reader = bytes.NewReader(nil)
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	}
	r := httptest.NewRequest(method, path, rd)
	if method != "GET" {
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set(idempotencyKey, "sec-"+t8(a.n))
	}
	for k, v := range headers {
		r.Header.Set(k, v)
	}
	if token != "" {
		r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	}
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	return reply{w.Code, w.Header(), w.Body.Bytes()}
}

func t8(n int) string {
	return strings.Repeat("k", 3) + string(rune('a'+n%26)) + string(rune('a'+n/26%26))
}

func TestSecurityHeaders(t *testing.T) {
	a := newApp(t, 50)
	want := []string{"X-Content-Type-Options", "Referrer-Policy", "X-Frame-Options", "Cross-Origin-Opener-Policy", "Permissions-Policy", "Content-Security-Policy"}
	for name, r := range map[string]reply{
		"page":  a.call("", "GET", "/", nil, nil),
		"api":   a.call(a.admin(), "GET", "/api/issues", nil, nil),
		"error": a.call("", "GET", "/api/issues", nil, nil),
	} {
		for _, h := range want {
			if r.Header.Get(h) == "" {
				t.Errorf("%s answer lacks %s", name, h)
			}
		}
	}
	if a.call("", "GET", "/api/health", nil, nil).Header.Get("Cache-Control") != "no-store" {
		t.Error("API answers are no-store")
	}
	if a.call("", "GET", "/favicon.ico", nil, nil).Header.Get("Cache-Control") != "no-cache" {
		t.Error("static files are no-cache")
	}
	for _, c := range func() []*http.Cookie {
		w := httptest.NewRecorder()
		b, _ := json.Marshal(map[string]string{"email": "ada@northwind.test", "password": "tracker-admin-1"})
		r := httptest.NewRequest("POST", "/api/session", bytes.NewReader(b))
		r.Header.Set("Content-Type", "application/json")
		a.h.ServeHTTP(w, r)
		return w.Result().Cookies()
	}() {
		if c.Name == sessionCookie && (c.SameSite != http.SameSiteStrictMode || !c.HttpOnly) {
			t.Errorf("session cookie must be HttpOnly and SameSite=Strict: %v", c)
		}
	}
}

func TestNorwegianMessages(t *testing.T) {
	a := newApp(t, 100)
	admin, viewer := a.admin(), a.viewer()
	nb := map[string]string{"Accept-Language": "nb"}
	cases := []struct {
		area, method, path, token string
		body                      any
	}{
		{"issues", "POST", "/api/issues", admin, map[string]any{"projectId": 1}},
		{"issue_write", "PUT", "/api/issues/999999", admin, map[string]any{"version": 1}},
		{"comments", "POST", "/api/issues/1/comments", admin, map[string]any{"body": ""}},
		{"projects", "POST", "/api/projects", admin, map[string]any{}},
		{"sprints", "POST", "/api/sprints", admin, map[string]any{}},
		{"views", "POST", "/api/views", admin, map[string]any{}},
		{"workflow", "PUT", "/api/projects/1/workflow", admin, map[string]any{"statuses": []any{}}},
		{"issue_bulk", "POST", "/api/issues/bulk", admin, map[string]any{"ids": []int{}, "patch": map[string]any{}}},
		{"board", "GET", "/api/board", admin, nil},
		{"list", "GET", "/api/issues?bogus=1", admin, nil},
		{"perms", "POST", "/api/issues", viewer, map[string]any{"projectId": 1, "title": "x"}},
		{"auth", "POST", "/api/session", "", map[string]any{"email": "ada@northwind.test", "password": "wrong"}},
		{"session", "GET", "/api/issues", "", nil},
		{"unknown", "GET", "/api/nothing-here", admin, nil},
		{"users_admin", "POST", "/api/users", admin, map[string]any{}},
		{"links", "POST", "/api/issues/1/links", admin, map[string]any{}},
		{"sprints_cycle", "POST", "/api/sprints/999999/start", admin, nil},
		{"issue_patch", "PATCH", "/api/issues/999999", admin, map[string]any{"version": 1}},
		{"issue_trash", "POST", "/api/issues/999999/restore", admin, nil},
		{"labels", "POST", "/api/projects/1/labels", admin, map[string]any{}},
		{"board_move", "POST", "/api/board/move", admin, map[string]any{}},
		{"rank", "POST", "/api/issues/999999/rank", admin, map[string]any{}},
		{"views_update", "PUT", "/api/views/999999", admin, map[string]any{}},
	}
	for _, c := range cases {
		en := a.call(c.token, c.method, c.path, c.body, map[string]string{"Accept-Language": "en-GB,en;q=0.9"})
		no := a.call(c.token, c.method, c.path, c.body, nb)
		if en.Status < 400 || en.Status != no.Status {
			t.Errorf("%s: statuses %d and %d", c.area, en.Status, no.Status)
			continue
		}
		var pe, pn problemBody
		en.into(t, &pe)
		no.into(t, &pn)
		if pe.Code != pn.Code {
			t.Errorf("%s: the code is translated: %q and %q", c.area, pe.Code, pn.Code)
		}
		if pe.Message == pn.Message {
			t.Errorf("%s: the message is not Norwegian: %q", c.area, pn.Message)
		}
		for k, v := range pn.Fields {
			if v == pe.Fields[k] {
				t.Errorf("%s: field %s is not Norwegian: %q", c.area, k, v)
			}
		}
	}
	if m := a.call("", "POST", "/api/session", map[string]any{"email": "ada@northwind.test", "password": "wrong"}, nb).obj(t)["message"]; strings.Contains(m.(string), "email or password") {
		t.Fatal("a wrong-password answer with Accept-Language nb is English")
	}
}

func TestSignInThrottle(t *testing.T) {
	a := newApp(t, 50)
	clock := time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC)
	a.srv().now = func() time.Time { return clock }
	bad := map[string]any{"email": "mia@northwind.test", "password": "nope"}
	for i := 0; i < 5; i++ {
		expect(t, a.call("", "POST", "/api/session", bad, nil), 401)
	}
	expect(t, a.call("", "POST", "/api/session", bad, nil), 429)
	// Another server value has its own count.
	b := newApp(t, 50)
	expect(t, b.call("", "POST", "/api/session", bad, nil), 401)
	clock = clock.Add(61 * time.Second)
	expect(t, a.call("", "POST", "/api/session", bad, nil), 401)
	if n := a.count(`SELECT count(*) FROM klar_audit WHERE action='auth.failed'`); n != 6 {
		t.Fatalf("%d failed sign-in rows, want 6", n)
	}
}

func TestDeactivatedUserSessionEnds(t *testing.T) {
	a := newApp(t, 50)
	token := a.member()
	expect(t, a.call(token, "GET", "/api/session", nil, nil), 200)
	if _, err := a.store.db.Exec(`UPDATE users SET active=0 WHERE email='mia@northwind.test'`); err != nil {
		t.Fatal(err)
	}
	expect(t, a.call(token, "GET", "/api/session", nil, nil), 401)
}

func TestSessionExpiresWithTheClock(t *testing.T) {
	a := newApp(t, 50)
	token := a.member()
	later := realNow().Add(12*time.Hour + time.Minute)
	a.srv().now = func() time.Time { return later }
	expect(t, a.call(token, "GET", "/api/session", nil, nil), 401)
}

func TestAuditRowPerWrite(t *testing.T) {
	a := newApp(t, 50)
	token := a.admin()
	for i, w := range []struct {
		method, path string
		body         any
	}{
		{"POST", "/api/issues", map[string]any{"projectId": 1, "title": "Audited"}},
		{"POST", "/api/issues/1/comments", map[string]any{"body": "Noted"}},
		{"PUT", "/api/preferences", map[string]any{"mode": "dark"}},
	} {
		before := a.count(`SELECT count(*) FROM klar_audit`)
		key := "audit-key-" + string(rune('a'+i))
		expect(t, a.sendKey(token, w.method, w.path, key, w.body), map[string]int{"POST": 201, "PUT": 200}[w.method])
		if n := a.count(`SELECT count(*) FROM klar_audit WHERE idempotency_key=?`, key); n < 1 {
			t.Fatalf("%s %s wrote no audit row", w.method, w.path)
		}
		if a.count(`SELECT count(*) FROM klar_audit`) <= before {
			t.Fatalf("%s %s: the audit log did not grow", w.method, w.path)
		}
	}
	// The audit list shows the request of the last row (kept in its detail, see request).
	var list struct {
		Items []struct{ Method, Path, Action string } `json:"items"`
	}
	a.get(token, "/api/audit?pageSize=1").into(t, &list)
	if len(list.Items) != 1 || list.Items[0].Method != "PUT" || list.Items[0].Path != "/api/preferences" {
		t.Fatalf("the newest audit row: %+v", list.Items)
	}
}

// oldHash is the format before migration 6: "rounds$key hex" with the salt in its own column,
// used as the bytes of its own text.
func oldHash(password, salt string, rounds int) string {
	key, _ := pbkdf2.Key(sha256.New, password, []byte(salt), rounds, 32)
	return "1000$" + hex.EncodeToString(key)
}

func TestPasswordFormatMigrates(t *testing.T) {
	path := filepath.Join(t.TempDir(), "old.sqlite")
	db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(path))
	if err != nil {
		t.Fatal(err)
	}
	if _, err = db.Exec(`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)`); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 5; i++ {
		if _, err = db.Exec(migrations[i].SQL); err != nil {
			t.Fatalf("migration %d: %v", i+1, err)
		}
		if _, err = db.Exec(`INSERT INTO schema_migrations VALUES(?,?)`, i+1, "2026-01-01T00:00:00Z"); err != nil {
			t.Fatal(err)
		}
	}
	for _, q := range []string{
		`INSERT INTO workspaces VALUES(1,'Old Co')`,
		`INSERT INTO users(workspace,email,name,role,salt,password_hash) VALUES(1,'ada@northwind.test','Ada','admin','0f1e2d','` + oldHash("tracker-admin-1", "0f1e2d", 1000) + `')`,
		`INSERT INTO users(workspace,email,name,role) VALUES(1,'nopass@northwind.test','No Pass','member')`,
	} {
		if _, err = db.Exec(q); err != nil {
			t.Fatalf("%s: %v", q, err)
		}
	}
	db.Close()
	srv, err := newServer(path, t.TempDir(), true)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.app.Close()
	store := srv.store
	var stored, empty string
	if err = store.db.QueryRow(`SELECT password_hash FROM users WHERE email='ada@northwind.test'`).Scan(&stored); err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(stored, "pbkdf2$1000$") || len(strings.Split(stored, "$")) != 4 {
		t.Fatalf("format after migration 6: %q", stored)
	}
	if err = store.db.QueryRow(`SELECT password_hash FROM users WHERE email='nopass@northwind.test'`).Scan(&empty); err != nil || empty != "" {
		t.Fatalf("a user without a password keeps none: %q %v", empty, err)
	}
	post := func(password string) int {
		b, _ := json.Marshal(map[string]string{"email": "ada@northwind.test", "password": password})
		r := httptest.NewRequest("POST", "/api/session", bytes.NewReader(b))
		r.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		srv.ServeHTTP(w, r)
		return w.Code
	}
	if code := post("tracker-admin-1"); code != 200 {
		t.Fatalf("an old demo user cannot sign in after migration 6: %d", code)
	}
	if code := post("wrong"); code != 401 {
		t.Fatalf("wrong password: %d", code)
	}
	if !klar.CheckPassword("pw", hashPassword("pw")) || klar.CheckPassword("pw", "") || klar.CheckPassword("pw", "1000$aa") {
		t.Fatal("checkPassword on the new format")
	}
}

func TestClockFlag(t *testing.T) {
	good := "2026-12-16T10:00:00+01:00"
	o, err := parseFlags([]string{"--demo", "--clock", good}, io.Discard)
	if err != nil || !o.hasClock {
		t.Fatalf("a good clock was refused: %v", err)
	}
	started := realNow()
	given, _ := time.Parse(time.RFC3339, good)
	if d := clockFor(o, started)().Sub(given); d < 0 || d > time.Minute {
		t.Fatalf("the clock is %v from the given instant", d)
	}
	if _, err = parseFlags([]string{"--clock", good}, io.Discard); err == nil {
		t.Fatal("--clock without --demo must be refused")
	}
	if _, err = parseFlags([]string{"--demo", "--clock", "yesterday"}, io.Discard); err == nil {
		t.Fatal("a bad --clock value must be refused")
	}
	if _, err = parseFlags([]string{"--host", "0.0.0.0"}, io.Discard); err == nil {
		t.Fatal("a non-loopback host must be refused")
	}
	// The session answer carries today as the Oslo date of the clock.
	a := newApp(t, 50)
	a.srv().now = clockFor(o, started)
	if got := a.call(a.admin(), "GET", "/api/session", nil, nil).obj(t)["today"]; got != "2026-12-16" {
		t.Fatalf("today = %v", got)
	}
}

func TestDemoSessionSwitch(t *testing.T) {
	a := newApp(t, 50)
	token := a.admin()
	expect(t, a.call(token, "POST", "/api/demo-session", map[string]any{"email": "nobody@northwind.test"}, nil), 404)
	expect(t, a.call(token, "POST", "/api/demo-session", map[string]any{"email": "user01@northwind.test"}, nil), 404) // seeded, but not a demo user
	expect(t, a.call(token, "GET", "/api/session", nil, nil), 200)                                                    // the old session stays
	expect(t, a.call("", "POST", "/api/demo-session", map[string]any{"email": "vera@northwind.test"}, nil), 401)
	w := httptest.NewRecorder()
	b, _ := json.Marshal(map[string]any{"email": "vera@northwind.test"})
	r := httptest.NewRequest("POST", "/api/demo-session", bytes.NewReader(b))
	r.Header.Set("Content-Type", "application/json")
	r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	a.h.ServeHTTP(w, r)
	if w.Code != 200 {
		t.Fatalf("switch: %d %s", w.Code, w.Body.String())
	}
	var fresh string
	for _, c := range w.Result().Cookies() {
		if c.Name == sessionCookie {
			fresh = c.Value
		}
	}
	var body map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &body)
	if body["user"].(map[string]any)["role"] != "viewer" {
		t.Fatalf("the switch answer is not the viewer's: %v", body["user"])
	}
	expect(t, a.call(token, "GET", "/api/session", nil, nil), 401) // the old cookie stops working
	expect(t, a.call(fresh, "GET", "/api/session", nil, nil), 200)
	if n := a.count(`SELECT count(*) FROM klar_audit WHERE action='auth.switch'`); n != 1 {
		t.Fatalf("%d auth.switch rows", n)
	}
	// Without --demo the route does not exist.
	var file string
	if err := a.store.db.QueryRow(`SELECT file FROM pragma_database_list WHERE name='main'`).Scan(&file); err != nil {
		t.Fatal(err)
	}
	plain, err := newServer(file, t.TempDir(), false)
	if err != nil {
		t.Fatal(err)
	}
	defer plain.app.Close()
	r = httptest.NewRequest("POST", "/api/demo-session", bytes.NewReader(b))
	r.Header.Set("Content-Type", "application/json")
	r.AddCookie(&http.Cookie{Name: sessionCookie, Value: fresh})
	w = httptest.NewRecorder()
	plain.ServeHTTP(w, r)
	if w.Code != 404 {
		t.Fatalf("without --demo: %d", w.Code)
	}
}

func TestStoredLocaleSpeaksWithoutHeader(t *testing.T) {
	a := newApp(t, 50)
	token := a.member()
	expect(t, a.send(token, "PUT", "/api/preferences", map[string]any{"locale": "nb"}), 200)
	r := a.send(token, "POST", "/api/issues", map[string]any{"projectId": 1})
	expect(t, r, 422)
	if m := r.obj(t)["message"]; m != "Noen felt må rettes." {
		t.Fatalf("the stored locale was not used: %v", m)
	}
}

// A browser sends its own Accept-Language with every request; the language chosen in Settings wins over it.
func TestStoredLanguageWinsOverTheBrowsers(t *testing.T) {
	a := newApp(t, 20)
	mia := a.member()
	browser := map[string]string{"Accept-Language": "en-GB,en;q=0.9"}
	message := func() string {
		r := a.call(mia, "POST", "/api/issues", map[string]any{"title": "x"}, browser)
		expect(t, r, 422)
		return fieldsOf(t, r)["projectId"]
	}
	if got := message(); got != "Choose a project." {
		t.Fatalf("nothing stored: %q", got)
	}
	expect(t, a.send(mia, "PUT", "/api/preferences", map[string]any{"locale": "nb"}), 200)
	if got := message(); got != "Velg et prosjekt." {
		t.Fatalf("Norwegian stored: %q", got)
	}
}
