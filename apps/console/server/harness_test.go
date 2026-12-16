package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func init() { klar.PasswordRounds = 1000 }

// testToday is the seed's date; testNow is the server clock of every test.
var (
	testToday = time.Date(2026, 12, 13, 0, 0, 0, 0, time.UTC)
	testNow   = time.Date(2026, 12, 13, 12, 0, 0, 0, time.UTC)
)

var (
	seedOnce    sync.Once
	seedDir     string
	seedPath    string
	seedErr     error
	seedElapsed time.Duration
	runStarted  time.Time
)

// hitRecorder remembers every route pattern a test requested (TestEveryRouteIsHit).
type hitRecorder struct {
	mu sync.Mutex
	m  map[string]int
}

var hits = &hitRecorder{m: map[string]int{}}

func (h *hitRecorder) record(pattern string) {
	h.mu.Lock()
	h.m[pattern]++
	h.mu.Unlock()
}

func TestMain(m *testing.M) {
	runStarted = time.Now()
	code := m.Run()
	fmt.Printf("console: small seed %s, whole run %s\n", seedElapsed.Round(time.Millisecond), time.Since(runStarted).Round(time.Millisecond))
	if seedDir != "" {
		for i := 0; i < 5; i++ {
			if os.RemoveAll(seedDir) == nil {
				break
			}
			time.Sleep(100 * time.Millisecond)
		}
	}
	os.Exit(code)
}

// smallSeedFile builds the small seed once per process and returns the file.
func smallSeedFile(t testing.TB) string {
	seedOnce.Do(func() {
		dir, err := os.MkdirTemp("", "console-seed-")
		if err != nil {
			seedErr = err
			return
		}
		seedDir, seedPath = dir, filepath.Join(dir, "seed.sqlite")
		srv, err := newServer(seedPath, testConfig(true))
		if err != nil {
			seedErr = err
			return
		}
		started := time.Now()
		seedErr = seedDemo(srv.store, testToday, smallSeed)
		seedElapsed = time.Since(started)
		if _, err := srv.store.db.Exec(`PRAGMA wal_checkpoint(TRUNCATE)`); err != nil && seedErr == nil {
			seedErr = err
		}
		_ = srv.app.Close()
	})
	if seedErr != nil {
		t.Fatalf("seed: %v", seedErr)
	}
	return seedPath
}

type testServer struct {
	t     testing.TB
	srv   *Server
	store *Store
}

func testConfig(demo bool) config {
	return config{host: "127.0.0.1", demo: demo, pollMs: 10000, seedSize: "small"}
}

func serverOn(t testing.TB, path string, cfg config) *testServer {
	srv, err := newServer(path, cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = srv.app.Close() })
	srv.now = func() time.Time { return testNow }
	srv.hit = hits.record
	return &testServer{t: t, srv: srv, store: srv.store}
}

// newTestServer copies the seeded file and opens it, with --demo.
func newTestServer(t testing.TB) *testServer { return newTestServerCfg(t, testConfig(true)) }

func newTestServerCfg(t testing.TB, cfg config) *testServer {
	raw, err := os.ReadFile(smallSeedFile(t))
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "console.sqlite")
	if err := os.WriteFile(path, raw, 0600); err != nil {
		t.Fatal(err)
	}
	return serverOn(t, path, cfg)
}

// newEmptyServer gives a migrated database with no rows.
func newEmptyServer(t testing.TB) *testServer {
	return serverOn(t, filepath.Join(t.TempDir(), "empty.sqlite"), testConfig(true))
}

type result struct {
	code int
	body []byte
	hdr  http.Header
	cks  []*http.Cookie
}

func (r *result) obj(t testing.TB) map[string]any {
	var out map[string]any
	if err := json.Unmarshal(r.body, &out); err != nil {
		t.Fatalf("not a JSON object (%d): %s", r.code, r.body)
	}
	return out
}

func (r *result) items(t testing.TB) []map[string]any {
	out := []map[string]any{}
	for _, it := range r.obj(t)["items"].([]any) {
		out = append(out, it.(map[string]any))
	}
	return out
}

// client is one browser: a cookie and a language.
type client struct {
	t      testing.TB
	ts     *testServer
	cookie string
	lang   string
	n      int
}

func (ts *testServer) anon() *client { return &client{t: ts.t, ts: ts} }

func (ts *testServer) as(email string) *client {
	c := ts.anon()
	for _, d := range demoAccounts {
		if d.Email == email {
			r := c.send("POST", "/api/session", map[string]any{"email": email, "password": d.Password})
			if r.code != 200 {
				ts.t.Fatalf("sign in %s: %d %s", email, r.code, r.body)
			}
			return c
		}
	}
	ts.t.Fatalf("not a demo user: %s", email)
	return nil
}

// send does one request. A write gets a fresh Idempotency-Key unless the headers carry one.
func (c *client) send(method, path string, body any, headers ...string) *result {
	var rd io.Reader
	if body != nil {
		raw, _ := json.Marshal(body)
		rd = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, rd)
	if body != nil || method != "GET" {
		req.Header.Set("Content-Type", "application/json")
	}
	if method != "GET" && method != "POST" || method == "POST" && path != "/api/session" {
		c.n++
		req.Header.Set("Idempotency-Key", fmt.Sprintf("test-%d", c.n))
	}
	if c.cookie != "" {
		req.AddCookie(&http.Cookie{Name: sessionCookie, Value: c.cookie})
	}
	if c.lang != "" {
		req.Header.Set("Accept-Language", c.lang)
	}
	for i := 0; i+1 < len(headers); i += 2 {
		if headers[i+1] == "" {
			req.Header.Del(headers[i])
		} else {
			req.Header.Set(headers[i], headers[i+1])
		}
	}
	rec := httptest.NewRecorder()
	c.ts.srv.ServeHTTP(rec, req)
	res := rec.Result()
	out := &result{code: res.StatusCode, body: rec.Body.Bytes(), hdr: res.Header, cks: res.Cookies()}
	for _, ck := range out.cks {
		if ck.Name == sessionCookie {
			c.cookie = ck.Value
		}
	}
	return out
}

func (c *client) get(path string) *result { return c.send("GET", path, nil) }

func (ts *testServer) count(table string) int {
	var n int
	if err := ts.store.db.QueryRow("SELECT COUNT(*) FROM " + table).Scan(&n); err != nil {
		ts.t.Fatal(err)
	}
	return n
}

func (ts *testServer) one(query string, args ...any) int64 {
	var n int64
	if err := ts.store.db.QueryRow(query, args...).Scan(&n); err != nil {
		ts.t.Fatalf("%s: %v", query, err)
	}
	return n
}

func (ts *testServer) tenantID(slug string) int64 {
	return ts.one(`SELECT id FROM tenants WHERE slug=?`, slug)
}

// tables lists the tables of the schema except the migration bookkeeping.
func (ts *testServer) tables() []string {
	rows, err := ts.store.db.Query(`SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name`)
	if err != nil {
		ts.t.Fatal(err)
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

// snapshot is the row count of every table: a walking test compares two of them.
func (ts *testServer) snapshot() map[string]int {
	m := map[string]int{}
	for _, n := range ts.tables() {
		m[n] = ts.count(n)
	}
	return m
}

func sameSnapshot(t testing.TB, a, b map[string]int, what string) {
	for k, v := range a {
		if b[k] != v {
			t.Errorf("%s: table %s went from %d to %d rows", what, k, v, b[k])
		}
	}
}
