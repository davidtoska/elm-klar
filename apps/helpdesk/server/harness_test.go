package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"
)

func init() { pbkdf2Rounds = 1000 }

var testNow = time.Date(2026, 12, 1, 12, 0, 0, 0, time.UTC)

type env struct {
	t     *testing.T
	store *Store
	ts    *httptest.Server
	s     *Server
}

func newEnv(t *testing.T) *env {
	t.Helper()
	store, err := openStore(filepath.Join(t.TempDir(), "test.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	if err = seedDemo(store, testNow, smallSeed); err != nil {
		t.Fatal(err)
	}
	s := newServer(store, t.TempDir(), true)
	s.now = func() time.Time { return testNow }
	ts := httptest.NewServer(s)
	t.Cleanup(func() { ts.Close(); store.db.Close() })
	return &env{t, store, ts, s}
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
	var p Problem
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
