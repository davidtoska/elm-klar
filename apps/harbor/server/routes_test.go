package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func TestHealth(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	response, e := http.Get(server.URL + "/api/health")
	if e != nil {
		t.Fatal(e)
	}
	var body struct {
		Status, App string
		Schema      int
	}
	if e = json.Unmarshal([]byte(bodyText(t, response)), &body); e != nil || response.StatusCode != 200 {
		t.Fatalf("health: %d %v", response.StatusCode, e)
	}
	if body.Status != "ok" || body.App != "harbor" || body.Schema < 1 {
		t.Fatalf("unexpected health answer %+v", body)
	}
}

func TestSecurityHeaders(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	want := map[string]string{
		"X-Content-Type-Options":     "nosniff",
		"Referrer-Policy":            "same-origin",
		"X-Frame-Options":            "DENY",
		"Cross-Origin-Opener-Policy": "same-origin",
		"Permissions-Policy":         "camera=(), microphone=(), geolocation=()",
	}
	for _, path := range []string{"/", "/api/health", "/api/v1/orders", "/api/nothing-here"} {
		response, e := http.Get(server.URL + path)
		if e != nil {
			t.Fatal(e)
		}
		response.Body.Close()
		for name, value := range want {
			if response.Header.Get(name) != value {
				t.Errorf("%s: %s is %q", path, name, response.Header.Get(name))
			}
		}
		csp := response.Header.Get("Content-Security-Policy")
		for _, part := range []string{"default-src 'self'", "frame-ancestors 'none'", "base-uri 'none'", "form-action 'self'"} {
			if !strings.Contains(csp, part) {
				t.Errorf("%s: policy lacks %s", path, part)
			}
		}
		cache := response.Header.Get("Cache-Control")
		// The page is no-store too (klar-go): Back after sign-out shows nothing from a cache.
		if cache != "no-store" {
			t.Errorf("%s: Cache-Control is %q", path, cache)
		}
	}
}

func TestOriginMismatchRefused(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	send := func(origin string) (int, string) {
		request, _ := http.NewRequest("POST", server.URL+"/api/v1/session", bytes.NewBufferString(encoded(signInBody("morgan", "harbor"))))
		request.Header.Set("X-Harbor-Request", "1")
		request.Header.Set("Content-Type", "application/json")
		if origin != "" {
			request.Header.Set("Origin", origin)
		}
		response, e := http.DefaultClient.Do(request)
		if e != nil {
			t.Fatal(e)
		}
		text := bodyText(t, response)
		return response.StatusCode, text
	}
	if status, text := send("http://evil.example"); status != 403 || !strings.Contains(text, `"forbidden"`) {
		t.Fatalf("foreign origin: %d %s", status, text)
	}
	if status, _ := send(server.URL); status != 200 {
		t.Fatalf("own origin refused: %d", status)
	}
	if status, _ := send(""); status != 200 {
		t.Fatalf("no origin refused: %d", status)
	}
}

func TestUnknownApiPathIsJson404(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	for _, path := range []string{"/api/nothing", "/api/v1", "/api/v1/scope/harbor/morgan"} {
		response, e := http.Get(server.URL + path)
		if e != nil {
			t.Fatal(e)
		}
		text := bodyText(t, response)
		var p Problem
		if response.StatusCode != 404 || !strings.HasPrefix(response.Header.Get("Content-Type"), "application/json") || json.Unmarshal([]byte(text), &p) != nil || p.Code != "notFound" || p.Fields == nil {
			t.Fatalf("%s: %d %s", path, response.StatusCode, text)
		}
	}
}

// Every command a role does not hold is 403 before anything is written: no audit row, no stored
// outcome, no record. The other write routes need a session and nothing else.
func TestEveryWriteNeedsItsPermission(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	count := func() (n int) {
		// The test's own sign-ins are recorded, so they do not count.
		for _, table := range []string{"klar_audit WHERE action!='auth.login'", "klar_idempotency", "records"} {
			var c int
			if e := s.db.QueryRow(`SELECT count(*) FROM ` + table).Scan(&c); e != nil {
				t.Fatal(e)
			}
			n = n*100000 + c
		}
		return n
	}
	before := count()
	denied := 0
	for _, p := range personas {
		client := clientFor(t, server.URL, p.ID, "harbor")
		for permission, roles := range permissions {
			if contains(roles, p.Role) {
				continue
			}
			kind, action, _ := strings.Cut(permission, ".")
			path := "/api/v1/scope/harbor/" + p.ID + "/" + kind + "/someone/commands"
			if action == "create" {
				path = "/api/v1/scope/harbor/" + p.ID + "/" + kind
			}
			response := httpCall(t, client, "POST", server.URL+path, Command{ID: "denied-" + p.ID + "-" + permission, Action: action, Revision: 1, Fields: map[string]string{}})
			text := bodyText(t, response)
			if response.StatusCode != 403 || !strings.Contains(text, `"forbidden"`) {
				t.Fatalf("%s as %s: %d %s", permission, p.Role, response.StatusCode, text)
			}
			denied++
		}
	}
	if denied < 500 {
		t.Fatalf("only %d denied combinations were walked", denied)
	}
	if count() != before {
		t.Fatal("a refused command wrote a row")
	}
	// The table: no route without a permission; a session-bound write answers 401 without one.
	for _, rt := range s.app.Routes() {
		if rt.Permission == "" {
			t.Fatalf("%s %s has no permission", rt.Method, rt.Pattern)
		}
		if (rt.Kind != "write" && rt.Kind != "upload") || rt.Permission == klar.Public {
			continue
		}
		path := strings.NewReplacer("{kind}", "customers", "{id}", "x", "{org}", "harbor", "{actor}", "x").Replace(rt.Pattern)
		response := httpCall(t, http.DefaultClient, rt.Method, server.URL+path, Object{})
		response.Body.Close()
		if response.StatusCode != 401 {
			t.Errorf("%s %s without a session: %d", rt.Method, rt.Pattern, response.StatusCode)
		}
	}
}

// Error codes are lowerCamelCase, read from the source so a new snake_case code fails here.
func TestErrorCodesAreCamelCase(t *testing.T) {
	files, _ := filepath.Glob("*.go")
	pattern := regexp.MustCompile(`(?:fail\(\d+, |Code: )"([^"]*)"`)
	camel := regexp.MustCompile(`^[a-z][a-zA-Z0-9]*$`)
	found := 0
	for _, name := range files {
		if strings.HasSuffix(name, "_test.go") {
			continue
		}
		body, e := os.ReadFile(name)
		if e != nil {
			t.Fatal(e)
		}
		for _, m := range pattern.FindAllStringSubmatch(string(body), -1) {
			found++
			if !camel.MatchString(m[1]) {
				t.Errorf("%s: code %q is not camelCase", name, m[1])
			}
		}
	}
	if found < 30 {
		t.Fatalf("only %d codes found", found)
	}
	// A stale target and a reused key take their new status and name.
	s, _ := testStore(t)
	_, e := s.execute(actor("lin"), "purchases", "none", Command{ID: "short", Action: "x"})
	mustError(t, e, "validation")
}

func TestClockFlag(t *testing.T) {
	c, e := parseConfig([]string{"--demo", "--clock", "2026-12-13T09:00:00Z"}, io.Discard)
	if e != nil {
		t.Fatal(e)
	}
	saved := clock
	defer func() { clock = saved }()
	c.applyClock()
	if d := clock().Sub(time.Date(2026, 12, 13, 9, 0, 0, 0, time.UTC)); d < 0 || d > time.Minute {
		t.Fatalf("clock is %v from the flag", d)
	}
	for _, args := range [][]string{{"--demo", "--clock", "yesterday"}, {"--clock", "2026-12-13T09:00:00Z"}, {"--demo", "--host", "0.0.0.0"}, {"--addr", "127.0.0.1:1", "--demo"}} {
		if _, e = parseConfig(args, io.Discard); e == nil {
			t.Fatalf("%v was accepted", args)
		}
	}
	if c, e = parseConfig([]string{"--demo", "--port", "0"}, io.Discard); e != nil || c.port != 0 || c.public != "" {
		t.Fatalf("defaults: %+v %v", c, e)
	}
}

func TestStaleTargetConflictCarriesCurrent(t *testing.T) {
	s, _ := testStore(t)
	p := conflictWith(actor("morgan"), record(t, s, "harbor-customer-beacon"), "x").(*Problem)
	if p.Status != 409 || p.Code != "conflict" || p.Current == nil {
		t.Fatalf("%+v", p)
	}
}
