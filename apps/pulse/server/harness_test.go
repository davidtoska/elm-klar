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
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"klar-pulse/public"
)

func init() { pbkdf2Rounds = 1000 }

// testNow is the fixed clock of every test (plan 3.4).
var testNow = time.Date(2026, 12, 13, 12, 0, 0, 0, time.UTC)

var (
	templateDB  string
	templateDir string
)

// TestMain builds the small-seed database once per test process; every test copies that file.
func TestMain(m *testing.M) {
	dir, err := os.MkdirTemp("", "pulse-test-")
	if err != nil {
		panic(err)
	}
	templateDir = dir
	templateDB = filepath.Join(dir, "template.sqlite")
	store, err := openStore(templateDB)
	if err == nil {
		err = seedDemo(store, testNow, smallSeed)
	}
	if err == nil {
		_, err = store.db.Exec(`PRAGMA wal_checkpoint(TRUNCATE)`)
	}
	if err != nil {
		panic(err)
	}
	store.db.Close()
	code := m.Run()
	for i := 0; i < 5; i++ { // Windows keeps files locked for a moment
		if os.RemoveAll(dir) == nil {
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	os.Exit(code)
}

// The demo users by role.
var demoLogin = map[string][2]string{
	"admin":    {"ingrid.solberg@brygga.example", "pulse-admin-1"},
	"lead":     {"marcus.lindqvist@brygga.example", "pulse-lead-1"},
	"engineer": {"aisha.rahman@brygga.example", "pulse-engineer-1"},
	"comms":    {"emma.nygard@brygga.example", "pulse-comms-1"},
	"viewer":   {"thomas.berg@brygga.example", "pulse-viewer-1"},
}

type testServer struct {
	t       *testing.T
	s       *Server
	store   *Store
	cookies map[string]string
	keys    atomic.Int64
}

func newTestServer(t *testing.T) *testServer {
	t.Helper()
	return newTestServerWith(t, true)
}

func newTestServerWith(t *testing.T, demo bool) *testServer {
	t.Helper()
	data, err := os.ReadFile(templateDB)
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "pulse.sqlite")
	if err = os.WriteFile(path, data, 0o600); err != nil {
		t.Fatal(err)
	}
	store, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.db.Close() })
	s := newServer(store, public.Files, demo, func() time.Time { return testNow })
	return &testServer{t: t, s: s, store: store, cookies: map[string]string{}}
}

// req describes one request. key "" makes a fresh Idempotency-Key, "-" sends none.
type req struct {
	as, method, path string
	body             any
	key, lang        string
	contentType      string
	origin           string
	token            string
}

func (x *testServer) do(r req) *httptest.ResponseRecorder {
	x.t.Helper()
	var reader io.Reader
	switch b := r.body.(type) {
	case nil:
	case string:
		reader = strings.NewReader(b)
	default:
		raw, err := json.Marshal(b)
		if err != nil {
			x.t.Fatal(err)
		}
		reader = bytes.NewReader(raw)
	}
	hr := httptest.NewRequest(r.method, r.path, reader)
	if reader != nil {
		ct := r.contentType
		if ct == "" {
			ct = "application/json"
		}
		hr.Header.Set("Content-Type", ct)
	}
	if r.method != "GET" && r.key != "-" {
		key := r.key
		if key == "" {
			key = fmt.Sprintf("test-%d", x.keys.Add(1))
		}
		hr.Header.Set("Idempotency-Key", key)
	}
	if r.lang != "" {
		hr.Header.Set("Accept-Language", r.lang)
	}
	if r.origin != "" {
		hr.Header.Set("Origin", r.origin)
	}
	if r.token != "" {
		hr.AddCookie(&http.Cookie{Name: sessionCookie, Value: r.token})
	} else if r.as != "" {
		hr.AddCookie(&http.Cookie{Name: sessionCookie, Value: x.login(r.as)})
	}
	w := httptest.NewRecorder()
	x.s.ServeHTTP(w, hr)
	return w
}

// login signs the demo user of a role in (once) and returns the session token.
func (x *testServer) login(role string) string {
	x.t.Helper()
	if tok, ok := x.cookies[role]; ok {
		return tok
	}
	cred, ok := demoLogin[role]
	if !ok {
		x.t.Fatalf("no demo user for role %q", role)
	}
	w := x.do(req{method: "POST", path: "/api/session", body: map[string]string{"email": cred[0], "password": cred[1]}, key: "-"})
	if w.Code != 200 {
		x.t.Fatalf("sign-in as %s: %d %s", role, w.Code, w.Body.String())
	}
	for _, c := range w.Result().Cookies() {
		if c.Name == sessionCookie {
			x.cookies[role] = c.Value
			return c.Value
		}
	}
	x.t.Fatal("no session cookie")
	return ""
}

func (x *testServer) get(role, path string) *httptest.ResponseRecorder {
	x.t.Helper()
	return x.do(req{as: role, method: "GET", path: path})
}

func (x *testServer) send(role, method, path string, body any) *httptest.ResponseRecorder {
	x.t.Helper()
	return x.do(req{as: role, method: method, path: path, body: body})
}

func decodeBody(t *testing.T, w *httptest.ResponseRecorder, into any) {
	t.Helper()
	if err := json.Unmarshal(w.Body.Bytes(), into); err != nil {
		t.Fatalf("not JSON: %v: %s", err, w.Body.String())
	}
}

func asMap(t *testing.T, w *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var m map[string]any
	decodeBody(t, w, &m)
	return m
}

func expect(t *testing.T, w *httptest.ResponseRecorder, status int) {
	t.Helper()
	if w.Code != status {
		t.Fatalf("status %d, want %d: %s", w.Code, status, w.Body.String())
	}
}

func (x *testServer) count(table string) int {
	x.t.Helper()
	var n int
	if err := x.store.db.QueryRow(`SELECT COUNT(*) FROM ` + table).Scan(&n); err != nil {
		x.t.Fatal(err)
	}
	return n
}
