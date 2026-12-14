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
	"sync/atomic"
	"testing"
	"time"
)

// The tests run against a real server, a real SQLite file and the real seed.
var testClock = time.Date(2026, 12, 1, 10, 0, 0, 0, time.UTC)

func init() { pbkdf2Rounds = 1000 } // fast tests; production uses 100 000

func TestMain(m *testing.M) { os.Exit(m.Run()) }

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
	db, err := openDB(filepath.Join(t.TempDir(), "people.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	if err := seedDemo(db, testClock, seedSize{employees: n}); err != nil {
		t.Fatal(err)
	}
	public := t.TempDir()
	if err := os.WriteFile(filepath.Join(public, "index.html"), []byte("<!doctype html><title>People</title>"), 0o644); err != nil {
		t.Fatal(err)
	}
	s := newServer(db, public, func() time.Time { return testClock }, demo)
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
	if body != nil {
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
	if r.status != 201 || c.cookie == nil {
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

func validEmployee(email string) map[string]any {
	return map[string]any{
		"firstName": "Test", "lastName": "Person", "email": email, "phone": "+47 400 00 000", "title": "Engineer", "departmentId": 5,
		"managerId": 0, "status": "active", "location": "Oslo", "employmentType": "permanent", "hireDate": "2026-12-01", "birthDate": "1990-05-04",
		"address": "Storgata 1", "salary": 700000, "currency": "NOK", "bonusPercent": 5, "emergencyName": "Kari Person", "emergencyPhone": "+47 900 00 000",
		"emergencyRelation": "Spouse", "version": 0,
	}
}
