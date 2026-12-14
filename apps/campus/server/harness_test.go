package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func init() { pbkdf2Rounds = 1000 }

var testNow = time.Date(2026, 12, 14, 10, 20, 0, 0, schoolZone)

type testApp struct {
	t     *testing.T
	store *Store
	srv   *Server
	keys  int
}

// newApp makes a server on a temp database seeded with the small seed at the fixed clock.
func newApp(t *testing.T, demo bool) *testApp {
	t.Helper()
	store, err := openStore(filepath.Join(t.TempDir(), "campus.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.db.Close() })
	if err = seedDemo(store, schoolToday(testNow), smallSeed); err != nil {
		t.Fatal(err)
	}
	return &testApp{t: t, store: store, srv: newServer(store, func() time.Time { return testNow }, demo, "")}
}

type reply struct {
	status  int
	header  http.Header
	body    []byte
	cookies []*http.Cookie
}

func (r reply) json() map[string]any {
	var m map[string]any
	_ = json.Unmarshal(r.body, &m)
	return m
}

func (r reply) items() []any {
	items, _ := r.json()["items"].([]any)
	return items
}

type opts struct {
	cookie string
	key    string // "" picks a fresh key for a change; "-" sends none
	lang   string
	origin string
	ctype  string
}

func (a *testApp) do(method, path string, body any, o opts) reply {
	a.t.Helper()
	var buf []byte
	switch b := body.(type) {
	case nil:
	case string:
		buf = []byte(b)
	default:
		buf, _ = json.Marshal(b)
	}
	req := httptest.NewRequest(method, path, bytes.NewReader(buf))
	if method != "GET" {
		ct := o.ctype
		if ct == "" {
			ct = "application/json"
		}
		req.Header.Set("Content-Type", ct)
		key := o.key
		if key == "" {
			a.keys++
			key = "k" + strings.Repeat("x", a.keys%5) + string(rune('a'+a.keys%26)) + time.Duration(a.keys).String()
		}
		if key != "-" {
			req.Header.Set("Idempotency-Key", key)
		}
	}
	if o.cookie != "" {
		req.AddCookie(&http.Cookie{Name: sessionCookie, Value: o.cookie})
	}
	if o.lang != "" {
		req.Header.Set("Accept-Language", o.lang)
	}
	if o.origin != "" {
		req.Header.Set("Origin", o.origin)
	}
	rec := httptest.NewRecorder()
	a.srv.ServeHTTP(rec, req)
	res := rec.Result()
	return reply{status: res.StatusCode, header: res.Header, body: rec.Body.Bytes(), cookies: res.Cookies()}
}

func (a *testApp) get(path, cookie string) reply { return a.do("GET", path, nil, opts{cookie: cookie}) }

// login signs in as a demo user and returns the cookie value.
func (a *testApp) login(name, role string, n int) string {
	a.t.Helper()
	r := a.do("POST", "/api/session", map[string]string{"email": demoEmail(name), "password": demoSecret(role, n)}, opts{})
	if r.status != 200 || len(r.cookies) == 0 {
		a.t.Fatalf("sign-in of %s: %d %s", name, r.status, r.body)
	}
	return r.cookies[0].Value
}

func (a *testApp) admin() string     { return a.login("Astrid Lund", roleAdministrator, 1) }
func (a *testApp) registrar() string { return a.login("Marte Nygård", roleRegistrar, 1) }
func (a *testApp) ingrid() string    { return a.login("Ingrid Solberg", roleTeacher, 1) }
func (a *testApp) kari() string      { return a.login("Kari Haugen", roleGuardian, 1) }

func (a *testApp) count(table string) int {
	var n int
	if err := a.store.db.QueryRow("SELECT count(*) FROM " + table).Scan(&n); err != nil {
		a.t.Fatal(err)
	}
	return n
}

func (a *testApp) one(query string, args ...any) int64 {
	var n int64
	if err := a.store.db.QueryRow(query, args...).Scan(&n); err != nil {
		a.t.Fatalf("%s: %v", query, err)
	}
	return n
}

func (a *testApp) studentID(number string) int64 {
	return a.one(`SELECT id FROM students WHERE number=?`, number)
}

func tables(a *testApp) []string {
	rows, err := a.store.db.Query(`SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name`)
	if err != nil {
		a.t.Fatal(err)
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var n string
		_ = rows.Scan(&n)
		out = append(out, n)
	}
	return out
}
