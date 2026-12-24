package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

const idempotencyKey = "Idempotency-Key"

// openStore opens a database file the way the server does, and closes it with the test.
func openStore(t *testing.T, path string) *Store {
	t.Helper()
	s, err := newServer(path, realClock, false, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.app.Close() })
	return s.store
}

func init() { klar.PasswordRounds = 1000 }

var testNow = time.Date(2026, 12, 1, 12, 0, 0, 0, time.UTC)

type env struct {
	t      *testing.T
	store  *Store
	ts     *httptest.Server
	s      *Server
	public string
}

func newEnv(t *testing.T) *env {
	t.Helper()
	return seededEnv(t, &smallDesk)
}

// deskFile is a finished demo database of one size. The first test that wants it seeds it and
// the others open a copy, so a test pays for a file copy and not for the migrations and a seed.
type deskFile struct {
	size  seedSize
	once  sync.Once
	bytes []byte
}

var (
	smallDesk = deskFile{size: smallSeed}
	midDesk   = deskFile{size: midSeed}
)

func (d *deskFile) copyTo(t *testing.T, path string) {
	t.Helper()
	d.once.Do(func() {
		file := filepath.Join(t.TempDir(), "desk.sqlite")
		s, err := newServer(file, func() time.Time { return testNow }, true, nil)
		if err != nil {
			t.Fatal(err)
		}
		if err = seedDemo(s.store, testNow, d.size); err == nil {
			_, err = s.store.db.Exec("PRAGMA wal_checkpoint(TRUNCATE)")
		}
		s.app.Close()
		if err != nil {
			t.Fatal(err)
		}
		if d.bytes, err = os.ReadFile(file); err != nil {
			t.Fatal(err)
		}
	})
	if len(d.bytes) == 0 {
		t.Fatal("the demo database could not be made; an earlier test says why")
	}
	if err := os.WriteFile(path, d.bytes, 0o600); err != nil {
		t.Fatal(err)
	}
}

func seededEnv(t *testing.T, desk *deskFile) *env {
	t.Helper()
	public, file := t.TempDir(), filepath.Join(t.TempDir(), "test.sqlite")
	desk.copyTo(t, file)
	s, err := newServer(file, func() time.Time { return testNow }, true, os.DirFS(public))
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(s)
	t.Cleanup(func() { ts.Close(); s.app.Close() })
	return &env{t, s.store, ts, s, public}
}

type client struct {
	e    *env
	http *http.Client
	n    int
}

// as returns a client signed in with one of the demo users.
func (e *env) as(email, password string) *client {
	e.t.Helper()
	jar, _ := cookiejar.New(nil)
	c := &client{e: e, http: &http.Client{Jar: jar}}
	if status, body := c.do("POST", "/api/session", map[string]string{"email": email, "password": password}, ""); status != 200 {
		e.t.Fatalf("sign-in %s: %d %s", email, status, body)
	}
	return c
}
func (e *env) observer() *client {
	return e.as("observer@helpdesk.test", "helpdesk-observer-1")
}
func (e *env) editor() *client { return e.as("editor@helpdesk.test", "helpdesk-editor-1") }
func (e *env) agent() *client  { return e.as("agent@helpdesk.test", "helpdesk-agent-1") }
func (e *env) lead() *client   { return e.as("lead@helpdesk.test", "helpdesk-lead-1") }
func (e *env) admin() *client  { return e.as("admin@helpdesk.test", "helpdesk-admin-1") }

func (c *client) do(method, path string, body any, key string) (int, []byte) {
	c.e.t.Helper()
	var r io.Reader
	if body != nil {
		raw, _ := json.Marshal(body)
		r = bytes.NewReader(raw)
	}
	req, _ := http.NewRequest(method, c.e.ts.URL+path, r)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if key != "" {
		req.Header.Set(idempotencyKey, key)
	}
	res, err := c.http.Do(req)
	if err != nil {
		c.e.t.Fatal(err)
	}
	defer res.Body.Close()
	out, _ := io.ReadAll(res.Body)
	return res.StatusCode, out
}

// write sends a write with a fresh Idempotency-Key.
func (c *client) write(method, path string, body any) (int, []byte) {
	c.n++
	return c.do(method, path, body, fmt.Sprintf("test-%p-%d", c, c.n))
}

func (c *client) get(path string, into any) int {
	c.e.t.Helper()
	status, out := c.do("GET", path, nil, "")
	if into != nil && status == 200 {
		if err := json.Unmarshal(out, into); err != nil {
			c.e.t.Fatalf("%s: %v: %s", path, err, out)
		}
	}
	return status
}

func decodeInto(t *testing.T, raw []byte, into any) {
	t.Helper()
	if err := json.Unmarshal(raw, into); err != nil {
		t.Fatalf("%v: %s", err, raw)
	}
}

func count(t *testing.T, e *env, query string, args ...any) int {
	t.Helper()
	var n int
	if err := e.store.db.QueryRow(query, args...).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

func fieldsOf(t *testing.T, raw []byte) map[string]string {
	t.Helper()
	var p klar.Problem
	decodeInto(t, raw, &p)
	return p.Fields
}

// Page is the shape of every list answer, for decoding in tests.
type Page[T any] struct {
	Items    []T `json:"items"`
	Total    int `json:"total"`
	Page     int `json:"page"`
	PageSize int `json:"pageSize"`
}
