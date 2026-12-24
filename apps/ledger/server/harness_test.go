package main

import (
	"bytes"
	"crypto/pbkdf2"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The test calendar: today is 2026-12-13, so 2026-12 and 2026-11 are open, 2026-10 waits
// for close approval and everything up to 2026-09 is closed.
var testToday = time.Date(2026, 12, 13, 0, 0, 0, 0, time.UTC)

type harness struct {
	t      *testing.T
	store  *Store
	server *Server
	path   string
	tokens map[string]string
	keys   int64
}

func init() { klar.PasswordRounds = 1000 }

const (
	sessionCookie     = "ledger_session"
	idempotencyHeader = "Idempotency-Key"
	permNone          = klar.Public
	permAny           = klar.SignedIn
	kindRead          = "read"
)

// route is one row of the route table, as the tests that walk it read it.
type route struct{ kind, method, pattern, permission string }

func (s *Server) routeTable() []route {
	var out []route
	for _, r := range s.app.Routes() {
		out = append(out, route{r.Kind, r.Method, r.Pattern, r.Permission})
	}
	return out
}

// openStore opens (and migrates) the database of a path with a server on it.
func openStore(path string) (*Store, error) {
	s, err := newServer(path, "", true)
	if err != nil {
		return nil, err
	}
	return s.store, nil
}

func hashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// hashWith is a hash as the first version of the app made it: pbkdf2$rounds$salt$key.
func hashWith(password string, salt []byte, rounds int) string {
	key, err := pbkdf2.Key(sha256.New, password, salt, rounds, 32)
	if err != nil {
		panic(err)
	}
	return "pbkdf2$" + strconv.Itoa(rounds) + "$" + hex.EncodeToString(salt) + "$" + hex.EncodeToString(key)
}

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
	srv, err := newServer(path, t.TempDir(), true)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = srv.app.Close() })
	srv.now = func() time.Time { return testToday }
	return &harness{t: t, store: srv.store, server: srv, path: path, tokens: map[string]string{}}
}

type reply struct {
	status int
	body   map[string]any
	raw    string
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
	recordRoute(req)
	out := reply{status: rec.Code, header: rec.Header(), raw: rec.Body.String()}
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
	recordRoute(req)
	out := reply{status: rec.Code, header: rec.Header(), raw: rec.Body.String()}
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
