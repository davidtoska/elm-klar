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

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type app struct {
	t     *testing.T
	store *Store
	h     http.Handler
	n     int
}

type reply struct {
	Status int
	Header http.Header
	Raw    []byte
}

func (r reply) into(t *testing.T, v any) {
	t.Helper()
	if err := json.Unmarshal(r.Raw, v); err != nil {
		t.Fatalf("not JSON (%d): %s", r.Status, r.Raw)
	}
}

func (r reply) obj(t *testing.T) map[string]any {
	t.Helper()
	var m map[string]any
	r.into(t, &m)
	return m
}

const (
	sessionCookie  = "tracker_session"
	idempotencyKey = "Idempotency-Key"
)

func init() { klar.PasswordRounds = 1000 }

// problemBody is the error body as the client reads it, with the member a conflict adds (Problem.Extra).
type problemBody struct {
	Code          string            `json:"code"`
	Message       string            `json:"message"`
	Fields        map[string]string `json:"fields"`
	Current       any               `json:"current"`
	ChangedFields []string          `json:"changedFields"`
	Matches       int               `json:"matches"`
}

// The seed is built once per binary and size into a template file; each test gets a copy.
var (
	templateMu   sync.Mutex
	templateDir  string
	templateOnce = map[int]*sync.Once{}
	templatePath = map[int]string{}
	templateErr  = map[int]error{}
)

func TestMain(m *testing.M) {
	code := m.Run()
	if templateDir != "" {
		for i := 0; i < 5; i++ { // Windows keeps files locked for a moment
			if os.RemoveAll(templateDir) == nil {
				break
			}
		}
	}
	os.Exit(code)
}

// seededTemplate returns the path of a checkpointed database seeded with the given number of issues.
func seededTemplate(issues int) (string, error) {
	templateMu.Lock()
	if templateDir == "" {
		dir, err := os.MkdirTemp("", "tracker-seed-")
		if err != nil {
			templateMu.Unlock()
			return "", err
		}
		templateDir = dir
	}
	once, ok := templateOnce[issues]
	if !ok {
		once = &sync.Once{}
		templateOnce[issues] = once
	}
	dir := templateDir
	templateMu.Unlock()
	once.Do(func() {
		path := filepath.Join(dir, fmt.Sprintf("seed-%d.sqlite", issues))
		srv, err := newServer(path, "", true)
		if err == nil {
			err = srv.store.seed(seedConfig{Issues: issues})
		}
		if err == nil {
			_, err = srv.store.db.Exec(`PRAGMA wal_checkpoint(TRUNCATE)`)
		}
		if srv != nil {
			srv.app.Close()
		}
		templateMu.Lock()
		templatePath[issues], templateErr[issues] = path, err
		templateMu.Unlock()
	})
	templateMu.Lock()
	defer templateMu.Unlock()
	return templatePath[issues], templateErr[issues]
}

func copyFile(from, to string) error {
	in, err := os.Open(from)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.Create(to)
	if err != nil {
		return err
	}
	if _, err = io.Copy(out, in); err != nil {
		out.Close()
		return err
	}
	return out.Close()
}

// newApp opens a private copy of the seeded database with the given number of issues.
func newApp(t *testing.T, issues int) *app {
	t.Helper()
	template, err := seededTemplate(issues)
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "test.sqlite")
	if err = copyFile(template, path); err != nil {
		t.Fatal(err)
	}
	srv, err := newServer(path, t.TempDir(), true)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		// Every change says what it did: klar's own row, "request.write", is a handler that forgot to.
		var forgot string
		if srv.store.db.QueryRow(`SELECT summary FROM klar_audit WHERE action='request.write' LIMIT 1`).Scan(&forgot) == nil {
			t.Errorf("%s wrote no audit row of its own", forgot)
		}
		untranslated(t, srv)
		srv.app.Close()
	})
	return &app{t: t, store: srv.store, h: srv}
}

// untranslated fails for an audit sentence that a Norwegian reader would get in English (audit_text.go).
func untranslated(t *testing.T, srv *Server) {
	rows, err := srv.store.db.Query(`SELECT DISTINCT entity,summary FROM klar_audit`)
	if err != nil {
		t.Error(err)
		return
	}
	defer rows.Close()
	shown := 0
	for rows.Next() && shown < 10 {
		var entity, summary string
		if err = rows.Scan(&entity, &summary); err != nil {
			t.Error(err)
			return
		}
		if _, ok := auditNb(entity, summary); !ok {
			shown++
			t.Errorf("the audit sentence %q of %q has no Norwegian (sentenceRules)", summary, entity)
		}
	}
}

// newFreshApp seeds a database of its own, for a test about the seed itself.
func newFreshApp(t *testing.T, issues int) *app {
	t.Helper()
	srv, err := newServer(filepath.Join(t.TempDir(), "test.sqlite"), t.TempDir(), true)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { srv.app.Close() })
	if err = srv.store.seed(seedConfig{Issues: issues}); err != nil {
		t.Fatal(err)
	}
	return &app{t: t, store: srv.store, h: srv}
}

func (a *app) login(email, password string) string {
	a.t.Helper()
	body, _ := json.Marshal(map[string]string{"email": email, "password": password})
	r := httptest.NewRequest("POST", "/api/session", bytes.NewReader(body))
	r.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	for _, c := range w.Result().Cookies() {
		if c.Name == sessionCookie {
			return c.Value
		}
	}
	a.t.Fatalf("sign-in of %s failed: %d %s", email, w.Code, w.Body.String())
	return ""
}

func (a *app) admin() string  { return a.login("ada@northwind.test", "tracker-admin-1") }
func (a *app) member() string { return a.login("mia@northwind.test", "tracker-member-1") }
func (a *app) viewer() string { return a.login("vera@northwind.test", "tracker-viewer-1") }

func (a *app) get(token, path string) reply {
	r := httptest.NewRequest("GET", path, nil)
	if token != "" {
		r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	}
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	return reply{w.Code, w.Header(), w.Body.Bytes()}
}

// send writes with a fresh Idempotency-Key.
func (a *app) send(token, method, path string, body any) reply {
	a.n++
	return a.sendKey(token, method, path, fmt.Sprintf("test-key-%d", a.n), body)
}

func (a *app) sendKey(token, method, path, key string, body any) reply {
	var rd *bytes.Reader
	if body == nil {
		rd = bytes.NewReader(nil)
	} else {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	}
	r := httptest.NewRequest(method, path, rd)
	r.Header.Set("Content-Type", "application/json")
	if key != "" {
		r.Header.Set(idempotencyKey, key)
	}
	if token != "" {
		r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	}
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	return reply{w.Code, w.Header(), w.Body.Bytes()}
}

func (a *app) count(query string, args ...any) int {
	a.t.Helper()
	var n int
	if err := a.store.db.QueryRow(query, args...).Scan(&n); err != nil {
		a.t.Fatal(err)
	}
	return n
}

func expect(t *testing.T, r reply, status int) {
	t.Helper()
	if r.Status != status {
		t.Fatalf("status %d, want %d: %s", r.Status, status, r.Raw)
	}
}

type issueList struct {
	Items []IssueRow `json:"items"`
	Total int        `json:"total"`
	Page  int        `json:"page"`
	Size  int        `json:"pageSize"`
}

// openStore opens (and migrates) a database for a test and returns its Store. The server that
// klar made stays behind it; the test closes the Store's database.
func openStore(path string) (*Store, error) {
	srv, err := newServer(path, "", false)
	if err != nil {
		return nil, err
	}
	return srv.store, nil
}
