package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The clock of every test: Sunday 2026-12-13 10:30 Europe/Oslo (09:30 UTC); the seed's today is the date.
var (
	anchor  = time.Date(2026, 12, 13, 0, 0, 0, 0, time.UTC)
	testNow = time.Date(2026, 12, 13, 9, 30, 0, 0, time.UTC)
)

var (
	templateDir  string
	templateFile string
	keyCounter   atomic.Int64
)

func init() { klar.PasswordRounds = 1000 }

const (
	idempotencyHeader = "Idempotency-Key"
	sessionCookie     = "fleet_session"
)

func testClock() time.Time { return testNow }

// openStore opens (and migrates) the database file as the server does, on the test clock.
func openStore(path string) (*Store, error) {
	s, err := openServer(path, "", testClock, true)
	if err != nil {
		return nil, err
	}
	return s.store, nil
}

// openUpTo opens the database with only the first n migrations: a database as an older build left it.
func openUpTo(t *testing.T, path string, n int) *klar.App[*user] {
	t.Helper()
	app, err := klar.Open(klar.Config[*user]{Name: "fleet", Database: path, Migrations: migrations[:n], LoadUser: loadUser, Credentials: credentials,
		Session: func(*klar.Ctx[*user]) (any, error) { return nil, nil }})
	if err != nil {
		t.Fatal(err)
	}
	return app
}

func checkPassword(hash, password string) bool { return klar.CheckPassword(password, hash) }

func hashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

const (
	kindRead   = "read"
	kindWrite  = "write"
	kindQuery  = "query"
	kindUpload = "upload"
)

// route is one row of the route table, as the tests that walk it read it; pattern is
// "METHOD /path".
type route struct{ kind, pattern, permission string }

func (rt route) method() string { return strings.SplitN(rt.pattern, " ", 2)[0] }

// routes lists the application's own routes: klar's session and health routes and the
// demo routes are not in it.
func (a *testApp) routes() []route {
	var out []route
	for _, r := range a.srv.app.Routes() {
		if r.Permission == klar.Public || r.Pattern == "/api/session" || r.Pattern == "/api/demo-session" {
			continue
		}
		out = append(out, route{r.Kind, r.Method + " " + r.Pattern, r.Permission})
	}
	return out
}

// TestMain migrates and seeds once per test process into a file in a temp directory,
// checkpoints and closes it. newServer(t) copies that file for each test.
func TestMain(m *testing.M) {
	dir, err := os.MkdirTemp("", "fleet-test")
	if err != nil {
		panic(err)
	}
	templateDir, templateFile = dir, filepath.Join(dir, "template.sqlite")
	store, err := openStore(templateFile)
	if err != nil {
		panic(err)
	}
	if err := seedDemo(store, anchor, "small"); err != nil {
		panic(err)
	}
	if _, err := store.db.Exec("PRAGMA wal_checkpoint(TRUNCATE)"); err != nil {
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

// testApp is one server over its own copy of the seeded database.
type testApp struct {
	t     *testing.T
	srv   *Server
	store *Store
	url   string
	file  string
}

func startApp(t *testing.T, file string, demo bool) *testApp {
	t.Helper()
	srv, err := openServer(file, t.TempDir(), testClock, demo)
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(srv.app)
	t.Cleanup(func() {
		ts.Close()
		// klar writes this row for a change whose handler wrote none: a person would read a code and an address
		var n int
		var which string
		if err := srv.store.db.QueryRow("SELECT COUNT(*),COALESCE(MAX(summary),'') FROM klar_audit WHERE action='request.write' AND instr(summary,'/api/_test/')=0").Scan(&n, &which); err == nil && n > 0 {
			t.Errorf("%d changes without an audit row of their own, such as %s", n, which)
		}
		srv.app.Close()
	})
	return &testApp{t: t, srv: srv, store: srv.store, url: ts.URL, file: file}
}

// newServer copies the seeded file into t.TempDir() and serves it.
func newServer(t *testing.T) *testApp { return newServerDemo(t, true) }

// newServerDemo is newServer with --demo on or off.
func newServerDemo(t *testing.T, demo bool) *testApp {
	t.Helper()
	data, err := os.ReadFile(templateFile)
	if err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(t.TempDir(), "fleet.sqlite")
	if err := os.WriteFile(file, data, 0o600); err != nil {
		t.Fatal(err)
	}
	return startApp(t, file, demo)
}

// newEmptyServer is for the few tests that need no data: migrated, not seeded.
func newEmptyServer(t *testing.T) *testApp {
	t.Helper()
	return startApp(t, filepath.Join(t.TempDir(), "fleet.sqlite"), true)
}

type client struct {
	app *testApp
	jar *cookiejar.Jar
}

type reply struct {
	status int
	header http.Header
	body   map[string]any
	raw    []byte
}

func (a *testApp) client() *client {
	jar, _ := cookiejar.New(nil)
	return &client{app: a, jar: jar}
}

func (c *client) do(req *http.Request) reply {
	c.app.t.Helper()
	res, err := (&http.Client{Jar: c.jar}).Do(req)
	if err != nil {
		c.app.t.Fatal(err)
	}
	defer res.Body.Close()
	raw, _ := io.ReadAll(res.Body)
	out := reply{status: res.StatusCode, header: res.Header, raw: raw}
	_ = json.Unmarshal(raw, &out.body)
	return out
}

// send sends a JSON body (or raw bytes) with an optional Idempotency-Key and extra headers.
func (c *client) send(method, path string, body any, key string, headers ...string) reply {
	c.app.t.Helper()
	var data []byte
	if raw, ok := body.([]byte); ok {
		data = raw
	} else if body != nil {
		data, _ = json.Marshal(body)
	}
	req, _ := http.NewRequest(method, c.app.url+path, bytes.NewReader(data))
	if method != "GET" {
		req.Header.Set("Content-Type", "application/json")
	}
	if key != "" {
		req.Header.Set(idempotencyHeader, key)
	}
	for i := 0; i+1 < len(headers); i += 2 {
		req.Header.Set(headers[i], headers[i+1])
	}
	return c.do(req)
}

func (c *client) get(path string) reply { return c.send("GET", path, nil, "") }

func (c *client) write(method, path string, body any) reply {
	return c.send(method, path, body, fmt.Sprintf("test-%d", keyCounter.Add(1)))
}

// upload sends one file part as multipart/form-data under a key.
func (c *client) upload(path, key, filename string, data []byte) reply {
	c.app.t.Helper()
	var buf bytes.Buffer
	w := multipart.NewWriter(&buf)
	part, _ := w.CreateFormFile("file", filename)
	_, _ = part.Write(data)
	_ = w.Close()
	req, _ := http.NewRequest("POST", c.app.url+path, &buf)
	req.Header.Set("Content-Type", w.FormDataContentType())
	if key != "" {
		req.Header.Set(idempotencyHeader, key)
	}
	return c.do(req)
}

func (c *client) login(email, password string) {
	c.app.t.Helper()
	r := c.send("POST", "/api/session", map[string]string{"email": email, "password": password}, "")
	if r.status != 200 {
		c.app.t.Fatalf("sign-in %s: %d %s", email, r.status, r.raw)
	}
}

func (a *testApp) as(email, password string) *client {
	c := a.client()
	c.login(email, password)
	return c
}

func (a *testApp) dispatcher() *client { return a.as("dana@fleet.test", "fleet-dispatcher-1") }
func (a *testApp) manager() *client    { return a.as("manager@fleet.test", "fleet-manager-1") }
func (a *testApp) driver() *client     { return a.as("ola@fleet.test", "fleet-driver-1") }

// roleLogin is the demo user of each role (plan section 2).
var roleLogin = map[string][2]string{
	"admin":      {"admin@fleet.test", "fleet-admin-1"},
	"manager":    {"manager@fleet.test", "fleet-manager-1"},
	"dispatcher": {"dana@fleet.test", "fleet-dispatcher-1"},
	"mechanic":   {"mona@fleet.test", "fleet-mechanic-1"},
	"driver":     {"ola@fleet.test", "fleet-driver-1"},
	"viewer":     {"viewer@fleet.test", "fleet-viewer-1"},
}

// withRole signs in as the demo user of a role.
func (a *testApp) withRole(role string) *client {
	a.t.Helper()
	l, ok := roleLogin[role]
	if !ok {
		a.t.Fatalf("no demo user for role %s", role)
	}
	return a.as(l[0], l[1])
}

func (a *testApp) count(table string) int {
	var n int
	if err := a.store.db.QueryRow("SELECT COUNT(*) FROM " + table).Scan(&n); err != nil {
		a.t.Fatal(err)
	}
	return n
}

func expect(t *testing.T, r reply, status int) {
	t.Helper()
	if r.status != status {
		t.Fatalf("want status %d, got %d: %s", status, r.status, r.raw)
	}
}

// fieldsOf reads the flat Problem's fields object.
func fieldsOf(r reply) map[string]string {
	out := map[string]string{}
	if m, ok := r.body["fields"].(map[string]any); ok {
		for k, v := range m {
			out[k], _ = v.(string)
		}
	}
	return out
}

func num(v any) int64 { return int64(v.(float64)) }

// registerTestRoutes adds the test-only routes of the foundation tests. They write to
// `meta` (key/value) so a test can count what a write stored.
func registerTestRoutes(s *Server) {
	s.write("POST /api/_test/note", "order.write", func(c *Ctx) (any, error) {
		var in struct {
			Text string `json:"text"`
			Fail bool   `json:"fail"`
		}
		if err := c.decode(&in); err != nil {
			return nil, err
		}
		if _, err := c.db.Exec("INSERT INTO meta(key,value) VALUES(?,?)", fmt.Sprintf("note-%d", metaKeys.Add(1)), in.Text); err != nil {
			return nil, err
		}
		if in.Fail {
			return nil, fieldProblem("text", "Text is not accepted.", "Teksten godtas ikke.")
		}
		c.audit("note.create", "note", 1, "Added a note", map[string]any{"changes": []map[string]any{{"field": "text", "from": nil, "to": in.Text}}})
		return map[string]any{"text": in.Text}, nil
	})
	s.write("POST /api/_test/quiet", "order.write", func(c *Ctx) (any, error) {
		return map[string]any{"ok": true}, nil
	})
	s.write("POST /api/_test/depot", "order.write", func(c *Ctx) (any, error) {
		var in struct {
			DepotID int64 `json:"depotId"`
		}
		if err := c.decode(&in); err != nil {
			return nil, err
		}
		if err := c.requireDepot(in.DepotID); err != nil {
			return nil, err
		}
		return map[string]any{"ok": true}, nil
	})
	s.query("POST /api/_test/check", "order.read", func(c *Ctx) (any, error) {
		return map[string]any{"matches": 3}, nil
	})
	s.upload("POST /api/_test/file", "pod.upload", 64<<10, func(c *Ctx) (any, error) {
		parts := c.Parts()
		if len(parts) != 1 {
			return nil, fieldProblem("file", "Send one file.", "Send én fil.")
		}
		if _, err := c.db.Exec("INSERT INTO meta(key,value) VALUES(?,?)", fmt.Sprintf("file-%d", metaKeys.Add(1)), parts[0].Filename); err != nil {
			return nil, err
		}
		c.audit("file.upload", "file", 1, "Uploaded "+parts[0].Filename, nil)
		return map[string]any{"name": parts[0].Filename, "size": len(parts[0].Body)}, nil
	})
}

// addKristiansand adds the depot the small seed does not have and gives Dana her second depot
// row, for the tests of the depot message (Dana dispatches for Oslo and Kristiansand).
func addKristiansand(t *testing.T, app *testApp) {
	t.Helper()
	res, err := app.store.db.Exec("INSERT INTO depots(code,name,city) VALUES('KRS','Kristiansand South','Kristiansand')")
	if err != nil {
		t.Fatal(err)
	}
	id, _ := res.LastInsertId()
	if _, err := app.store.db.Exec("INSERT INTO user_depots(user_id,depot_id) SELECT id,? FROM users WHERE email='dana@fleet.test'", id); err != nil {
		t.Fatal(err)
	}
}

// metaKeys numbers the meta rows the test handlers write: time.Now() can repeat on Windows.
var metaKeys atomic.Int64
