package main

import (
	"bytes"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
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

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The tests run against a real server, a real SQLite file and the real seed.
var testClock = time.Date(2026, 12, 1, 10, 0, 0, 0, time.UTC)

func testNow() time.Time { return testClock }

func init() { klar.PasswordRounds = 1000 } // fast tests; production uses 600 000

const (
	sessionCookie     = "people_session"
	idempotencyHeader = "Idempotency-Key"
	kindRead          = "read"
	publicRoute       = klar.Public
)

// route is one row of the route table, as the tests that walk it read it. klar's own
// routes for the signed-in user (permission "session") count as directory.view, the
// permission every role keeps; the sign-in takes no Idempotency-Key.
type route struct {
	kind, method, pattern, perm string
	noKey                       bool
}

func testRoutes(s *Server) []route {
	var out []route
	for _, r := range s.app.Routes() {
		perm := r.Permission
		if perm == klar.SignedIn {
			perm = "directory.view"
		}
		out = append(out, route{r.Kind, r.Method, r.Pattern, perm, r.Kind == "query"})
	}
	return out
}

// openDB opens (and migrates) a database file the way the server does, with no seed. The
// caller closes the returned handle.
func openDB(path string) (*sql.DB, error) {
	s, err := newServer(path, "", func() time.Time { return testClock }, false, nil)
	if err != nil {
		return nil, err
	}
	return s.db, nil
}

// migrate brings the database a test built by hand up to date: the handle it holds sees
// the result.
func migrate(db *sql.DB) error {
	var path string
	if err := db.QueryRow(`SELECT file FROM pragma_database_list WHERE name='main'`).Scan(&path); err != nil {
		return err
	}
	s, err := newServer(path, "", func() time.Time { return testClock }, false, nil)
	if err != nil {
		return err
	}
	return s.app.Close()
}

// pathFor fills the {id} placeholders of a pattern.
func pathFor(pattern string, id int64) string {
	return strings.ReplaceAll(pattern, "{id}", fmt.Sprint(id))
}

func verifyPassword(password, hash string) bool { return klar.CheckPassword(password, hash) }

func tokenHash(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func TestMain(m *testing.M) {
	code := m.Run()
	removeFull()
	os.Exit(code)
}

// preferences is a whole save of what klar-go keeps, as Settings.encodePreferences writes it.
type preferences struct {
	Locale  string `json:"locale"`
	Mode    string `json:"mode"`
	Density string `json:"density"`
}

// allNotices are the notices of employees: those in the bell of an account, and those that
// wait for one.
const allNotices = `(SELECT u.employee_id,n.kind,n.params,n.entity,n.entity_id,n.read_at FROM klar_notifications n JOIN users u ON u.id=n.user_id
	UNION ALL SELECT employee_id,kind,params,entity,entity_id,read_at FROM notifications_waiting)`

// client keeps the session cookie by hand, so a test can also inspect it.
type client struct {
	t      *testing.T
	base   string
	cookie *http.Cookie
}

var keyCounter atomic.Int64

// newTestServer starts a server with demo routes on, over a fresh database.
func newTestServer(t *testing.T, n int) (*Server, *httptest.Server) {
	return newTestServerDemo(t, n, true)
}

func newTestServerDemo(t *testing.T, n int, demo bool) (*Server, *httptest.Server) {
	t.Helper()
	public := t.TempDir()
	if err := os.WriteFile(filepath.Join(public, "index.html"), []byte("<!doctype html><title>People</title>"), 0o644); err != nil {
		t.Fatal(err)
	}
	s, err := newServer(filepath.Join(t.TempDir(), "people.sqlite"), public, func() time.Time { return testClock }, demo,
		func(db *sql.DB) error { return seedDemo(db, testClock, seedSize{employees: n}) })
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.app.Close() })
	ts := httptest.NewServer(s)
	t.Cleanup(ts.Close)
	return s, ts
}

// serverOn serves a database that is there already.
func serverOn(t *testing.T, path string) (*Server, *httptest.Server) {
	t.Helper()
	s, err := newServer(path, "", testNow, false, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.app.Close() })
	ts := httptest.NewServer(s)
	t.Cleanup(ts.Close)
	return s, ts
}

type reply struct {
	status int
	body   map[string]any
	header http.Header
	raw    []byte
}

func (c *client) send(method, path string, body any, key string) reply {
	c.t.Helper()
	return c.sendWith(method, path, body, key, nil)
}

func (c *client) sendWith(method, path string, body any, key string, headers map[string]string) reply {
	c.t.Helper()
	var reader io.Reader
	if body != nil {
		raw, _ := json.Marshal(body)
		reader = bytes.NewReader(raw)
	}
	r, _ := http.NewRequest(method, c.base+path, reader)
	if body != nil || method == "POST" || method == "PUT" { // klar wants a media type on every change with a body
		r.Header.Set("Content-Type", "application/json")
	}
	if c.cookie != nil {
		r.AddCookie(c.cookie)
	}
	if key != "" {
		r.Header.Set(idempotencyHeader, key)
	}
	for k, v := range headers {
		r.Header.Set(k, v)
	}
	resp, err := http.DefaultClient.Do(r)
	if err != nil {
		c.t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	out := reply{status: resp.StatusCode, header: resp.Header, raw: raw}
	if len(bytes.TrimSpace(raw)) > 0 {
		if err := json.Unmarshal(raw, &out.body); err != nil {
			// A list answer or a plain text body: leave body nil.
			out.body = nil
		}
	}
	return out
}

func (c *client) get(path string) reply { return c.send("GET", path, nil, "") }
func (c *client) write(method, path string, body any) reply {
	return c.send(method, path, body, fmt.Sprintf("k-%d", keyCounter.Add(1)))
}

// signInRaw signs in and keeps the cookie the server set, if any.
func (c *client) signInRaw(email, password string) reply {
	body := map[string]string{"email": email, "password": password}
	raw, _ := json.Marshal(body)
	r, _ := http.NewRequest("POST", c.base+"/api/session", bytes.NewReader(raw))
	r.Header.Set("Content-Type", "application/json")
	resp, err := http.DefaultClient.Do(r)
	if err != nil {
		c.t.Fatal(err)
	}
	defer resp.Body.Close()
	out := reply{status: resp.StatusCode, header: resp.Header}
	out.raw, _ = io.ReadAll(resp.Body)
	_ = json.Unmarshal(out.raw, &out.body)
	for _, ck := range resp.Cookies() {
		if ck.Name == sessionCookie && ck.MaxAge >= 0 {
			c.cookie = ck
		}
	}
	return out
}

func signIn(t *testing.T, base, email, password string) *client {
	t.Helper()
	c := &client{t: t, base: base}
	r := c.signInRaw(email, password)
	if r.status != 200 || c.cookie == nil { // klar answers a sign-in 200, People's own was 201
		t.Fatalf("sign in %s: %d %v", email, r.status, r.body)
	}
	return c
}

type roles struct{ employee, manager, hr *client }

func signInRoles(t *testing.T, base string) roles {
	return roles{
		signIn(t, base, "employee@people.example", "people-employee-1"),
		signIn(t, base, "manager@people.example", "people-manager-1"),
		signIn(t, base, "hr@people.example", "people-hr-1"),
	}
}

func setup(t *testing.T) (*Server, roles) {
	s, ts := newTestServer(t, smallSeed.employees)
	return s, signInRoles(t, ts.URL)
}

func items(r reply) []map[string]any {
	out := []map[string]any{}
	for _, x := range r.body["items"].([]any) {
		out = append(out, x.(map[string]any))
	}
	return out
}

func fieldOf(r reply, name string) string {
	f, _ := r.body["fields"].(map[string]any)
	s, _ := f[name].(string)
	return s
}

func myEmployeeID(t *testing.T, c *client) int64 {
	r := c.get("/api/session")
	return int64(r.body["user"].(map[string]any)["employeeId"].(float64))
}

func validDept(name string) map[string]any {
	return map[string]any{"name": name, "costCenter": "CC900", "hrPartnerId": 23}
}

// atDate moves the server's clock to 10:00 UTC on a day, without a restart.
func atDate(s *Server, day string) {
	t, _ := time.Parse("2006-01-02", day)
	s.now = func() time.Time { return t.Add(10 * time.Hour) }
}

// as signs in one of the other demo users (payroll, auditor, director, newhire).
func (r roles) as(name string) *client {
	return signIn(r.employee.t, r.employee.base, name+"@people.example", "people-"+name+"-1")
}
