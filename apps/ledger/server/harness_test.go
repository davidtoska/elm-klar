package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// The test calendar: today is 2026-12-13, so 2026-12 and 2026-11 are open, 2026-10 waits
// for close approval and everything up to 2026-09 is closed.
var testToday = time.Date(2026, 12, 13, 0, 0, 0, 0, time.UTC)

type harness struct {
	t      *testing.T
	store  *Store
	server *Server
	tokens map[string]string
	keys   int64
}

func init() { pbkdf2Rounds = 1000 }

// templates holds one seeded database file per volume, built once per test process and
// copied for each test (S5: the seed-once-and-copy harness).
var (
	templateMu  sync.Mutex
	templates   = map[int]string{}
	templateDir string
)

func TestMain(m *testing.M) {
	code := m.Run()
	if templateDir != "" {
		_ = os.RemoveAll(templateDir)
	}
	os.Exit(code)
}

func templateFor(t *testing.T, size seedSize) string {
	templateMu.Lock()
	defer templateMu.Unlock()
	key := size.scale
	if size.empty {
		key = -1
	}
	if p, ok := templates[key]; ok {
		return p
	}
	if templateDir == "" {
		dir, err := os.MkdirTemp("", "ledger-seed-")
		if err != nil {
			t.Fatal(err)
		}
		templateDir = dir
	}
	path := filepath.Join(templateDir, fmt.Sprintf("seed-%d.sqlite", key))
	store, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := seedDemo(store, testToday, size); err != nil {
		t.Fatal(err)
	}
	_, _ = store.db.Exec(`PRAGMA wal_checkpoint(TRUNCATE)`)
	_ = store.db.Close()
	templates[key] = path
	return path
}

// newHarness: every volume but the full one is the small seed.
func newHarness(t *testing.T, scale int) *harness {
	if scale != 1 {
		return newHarnessSized(t, smallSeed)
	}
	return newHarnessSized(t, fullSeed)
}

func newHarnessSized(t *testing.T, size seedSize) *harness {
	t.Helper()
	raw, err := os.ReadFile(templateFor(t, size))
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "ledger.sqlite")
	if err := os.WriteFile(path, raw, 0o600); err != nil {
		t.Fatal(err)
	}
	store, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.db.Close() })
	srv := newServer(store, t.TempDir(), true)
	srv.now = func() time.Time { return testToday }
	return &harness{t: t, store: store, server: srv, tokens: map[string]string{}}
}

type reply struct {
	status int
	body   map[string]any
	header http.Header
}

func (r reply) str(path ...string) string {
	var cur any = r.body
	for _, p := range path {
		m, _ := cur.(map[string]any)
		cur = m[p]
	}
	s, _ := cur.(string)
	return s
}

func (r reply) num(path ...string) float64 {
	var cur any = r.body
	for _, p := range path {
		m, _ := cur.(map[string]any)
		cur = m[p]
	}
	n, _ := cur.(float64)
	return n
}

func (r reply) field(name string) string {
	f, _ := r.body["fields"].(map[string]any)
	s, _ := f[name].(string)
	return s
}

func (r reply) items() []map[string]any {
	raw, _ := r.body["items"].([]any)
	out := make([]map[string]any, len(raw))
	for i, x := range raw {
		out[i], _ = x.(map[string]any)
	}
	return out
}

func (h *harness) login(email, password string) reply {
	raw, _ := json.Marshal(map[string]string{"email": email, "password": password})
	req := httptest.NewRequest("POST", "/api/session", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	h.server.ServeHTTP(rec, req)
	out := reply{status: rec.Code, header: rec.Header()}
	_ = json.Unmarshal(rec.Body.Bytes(), &out.body)
	for _, c := range rec.Result().Cookies() {
		if c.Name == sessionCookie {
			h.tokens[email] = c.Value
		}
	}
	return out
}

func (h *harness) as(role string) string {
	h.t.Helper()
	for _, u := range demoUsers {
		if u.Role == role {
			if _, ok := h.tokens[u.Email]; !ok {
				if r := h.login(u.Email, u.Password); r.status != 200 {
					h.t.Fatalf("login %s: %d %v", u.Email, r.status, r.body)
				}
			}
			return h.tokens[u.Email]
		}
	}
	h.t.Fatalf("no demo user with role %s", role)
	return ""
}

func (h *harness) call(token, method, path string, body any, key string) reply {
	h.t.Helper()
	var reader *bytes.Reader
	if body != nil {
		raw, _ := json.Marshal(body)
		reader = bytes.NewReader(raw)
	} else {
		reader = bytes.NewReader(nil)
	}
	req := httptest.NewRequest(method, path, reader)
	if method != "GET" {
		req.Header.Set("Content-Type", "application/json")
		if key == "" {
			key = fmt.Sprintf("test-%d", atomic.AddInt64(&h.keys, 1))
		}
		if key != "none" {
			req.Header.Set(idempotencyHeader, key)
		}
	}
	if token != "" {
		req.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	}
	rec := httptest.NewRecorder()
	h.server.ServeHTTP(rec, req)
	out := reply{status: rec.Code, header: rec.Header()}
	_ = json.Unmarshal(rec.Body.Bytes(), &out.body)
	return out
}

func (h *harness) get(role, path string) reply { return h.call(h.as(role), "GET", path, nil, "") }
func (h *harness) send(role, method, path string, body any) reply {
	return h.call(h.as(role), method, path, body, "")
}

func (h *harness) count(query string, args ...any) int {
	h.t.Helper()
	var n int
	if err := h.store.db.QueryRow(query, args...).Scan(&n); err != nil {
		h.t.Fatal(err)
	}
	return n
}

func (h *harness) accountID(code string) int64 {
	var id int64
	if err := h.store.db.QueryRow(`SELECT id FROM accounts WHERE code=?`, code).Scan(&id); err != nil {
		h.t.Fatal(err)
	}
	return id
}

func (h *harness) entryBody(date string, amount int64) map[string]any {
	return map[string]any{"date": date, "memo": "Test entry", "currency": "NOK", "lines": []map[string]any{
		{"accountId": h.accountID("6800"), "debit": amount}, {"accountId": h.accountID("1920"), "credit": amount}}}
}
