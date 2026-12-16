package main

import (
	"encoding/json"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestSecurityHeaders(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "h.sqlite"), "", true, "")
	os.WriteFile(filepath.Join(h.app.assets, "index.html"), []byte("<html></html>"), 0o644)
	want := []string{"X-Content-Type-Options", "Referrer-Policy", "X-Frame-Options", "Cross-Origin-Opener-Policy", "Permissions-Policy", "Content-Security-Policy"}
	for _, target := range []string{"/", "/api/health", "/api/session", "/nope", "/calendar/v3/users/me/calendarList"} {
		_, hdr := h.plain(target)
		for _, name := range want {
			if hdr.Get(name) == "" {
				t.Errorf("%s lacks %s", target, name)
			}
		}
		if csp := hdr.Get("Content-Security-Policy"); !strings.Contains(csp, "script-src 'self'") || !strings.Contains(csp, "frame-ancestors 'none'") {
			t.Errorf("%s: policy %q", target, csp)
		}
	}
	_, hdr := h.plain("/api/health")
	if hdr.Get("Cache-Control") != "no-store" {
		t.Error("API answers are no-store")
	}
	_, hdr = h.plain("/")
	if hdr.Get("Cache-Control") != "no-cache" {
		t.Error("static files are no-cache")
	}
}

func TestBootJsServedUnderPrefix(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "b.sqlite"), "/calendar-app", true, "")
	for name, text := range map[string]string{"index.html": "<html>", "main.js": "var Elm;", "boot.js": "Elm.Main.init({});", "print.css": "@page{}"} {
		if err := os.WriteFile(filepath.Join(h.app.assets, name), []byte(text), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	for _, name := range []string{"main.js", "boot.js", "print.css"} {
		status, hdr := h.plain("/" + name)
		if status != 200 || hdr.Get("Content-Security-Policy") == "" {
			t.Errorf("%s: status %d", name, status)
		}
	}
	if status, _ := h.plain("/server/store.go"); status == 200 {
		t.Error("only the listed files are served")
	}
	index, err := os.ReadFile(filepath.Join("..", "index.html"))
	if err != nil {
		t.Fatal(err)
	}
	text := string(index)
	if strings.Contains(text, "Elm.Main.init") || !strings.Contains(text, `src="boot.js"`) || !strings.Contains(text, `src="main.js"`) {
		t.Error("index.html loads main.js and boot.js and has no inline script")
	}
	if strings.Index(text, "main.js") > strings.Index(text, "boot.js") {
		t.Error("main.js loads before boot.js")
	}
}

func TestSignInThrottle(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "t.sqlite"), "", true, "")
	clock := time.Date(2026, 12, 15, 9, 0, 0, 0, time.UTC)
	h.app.now = func() time.Time { return clock }
	bad := object{"email": "ada@example.com", "password": "wrong-password"}
	for i := 0; i < throttlePerEmail; i++ {
		h.call("POST", "/auth/login", "", bad, 401)
	}
	_, resp := h.call("POST", "/auth/login", "", bad, 429)
	if resp.Header.Get("Retry-After") != "60" {
		t.Errorf("Retry-After %q", resp.Header.Get("Retry-After"))
	}
	// Another address is not throttled; the demo sign-in is not a password attempt.
	h.call("POST", "/auth/login", "", object{"email": "bob@example.com", "password": "wrong-password"}, 401)
	h.call("POST", "/auth/demo", "", object{"email": "ada@example.com"}, 200)
	clock = clock.Add(61 * time.Second)
	h.call("POST", "/auth/login", "", bad, 401)
}

func TestSessionAndPreferences(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "s.sqlite"), "", true, "")
	h.app.now = func() time.Time { return time.Date(2026, 12, 19, 10, 0, 0, 0, time.UTC) } // a Saturday
	h.call("GET", "/api/session", "", nil, 401)
	cookie := h.login("cleo@example.com")
	session, _ := h.call("GET", "/api/session", cookie, nil, 200)
	if session["role"] != "employee" || session["demoWeek"] != "2027-01-04" {
		t.Fatalf("session: %v", session)
	}
	if user := session["user"].(object); user["email"] != "cleo@example.com" {
		t.Fatalf("user: %v", user)
	}
	perms := session["permissions"].([]any)
	if len(perms) == 0 || len(session["zones"].(object)) < 4 {
		t.Fatalf("permissions or zones missing: %v", session)
	}
	settings := session["settings"].(object)
	if settings["version"].(float64) != 1 || settings["slotMinutes"].(float64) != 30 {
		t.Fatalf("defaults: %v", settings)
	}
	put := func(method, path string, body any, key string, status int) object {
		t.Helper()
		raw, _ := jsonText(body)
		code, out, _ := h.send(method, path, cookie, jsonKey(key), raw)
		if code != status {
			t.Fatalf("%s %s: %d %v, want %d", method, path, code, out, status)
		}
		return out
	}
	prefs := put("PUT", "/api/preferences", object{"locale": "nb", "mode": "dark"}, "p1", 200)
	if prefs["locale"] != "nb" || prefs["mode"] != "dark" {
		t.Fatalf("prefs: %v", prefs)
	}
	put("PUT", "/api/preferences", object{"mode": "sepia"}, "p2", 422)
	put("PUT", "/api/preferences", object{"colour": "red"}, "p3", 400)
	// A new sign-in sees the choices.
	again := h.login("cleo@example.com")
	session, _ = h.call("GET", "/api/session", again, nil, 200)
	if got := session["preferences"].(object); got["locale"] != "nb" || got["mode"] != "dark" {
		t.Fatalf("not kept: %v", got)
	}
	put("PUT", "/api/settings", object{"slotMinutes": 15}, "s0", 422) // version missing
	out := put("PUT", "/api/settings", object{"version": 1, "slotMinutes": 15, "zone": "America/New_York", "defaultMinutes": 45}, "s1", 200)
	if out["version"].(float64) != 2 || out["zone"] != "America/New_York" {
		t.Fatalf("settings: %v", out)
	}
	conflict := put("PUT", "/api/settings", object{"version": 1, "slotMinutes": 60}, "s2", 409)
	if conflict["code"] != "conflict" || conflict["current"] == nil {
		t.Fatalf("conflict: %v", conflict)
	}
	bad := put("PUT", "/api/settings", object{"version": 2, "zone": "Mars/Base", "defaultMinutes": 4, "weekStart": 9}, "s3", 422)
	fields := bad["fields"].(object)
	if fields["zone"] == nil || fields["defaultMinutes"] == nil || fields["weekStart"] == nil {
		t.Fatalf("fields: %v", bad)
	}
	// Preferences survive a settings write and the other way round.
	session, _ = h.call("GET", "/api/session", cookie, nil, 200)
	if session["preferences"].(object)["mode"] != "dark" || session["settings"].(object)["slotMinutes"].(float64) != 15 {
		t.Fatalf("lost: %v", session)
	}
	// Another user has their own.
	other := h.login("bob@example.com")
	session, _ = h.call("GET", "/api/session", other, nil, 200)
	if len(session["preferences"].(object)) != 0 {
		t.Fatalf("shared preferences: %v", session)
	}
	// Permissions.
	table, _ := h.call("GET", "/api/permissions", cookie, nil, 200)
	if table["table"].(object)["calendar.read"] == nil || len(table["mine"].([]any)) != len(perms) {
		t.Fatalf("table: %v", table)
	}
	// Saved views.
	got, _ := h.call("GET", "/api/saved-views/events", cookie, nil, 200)
	if len(got["views"].([]any)) != 0 {
		t.Fatalf("views: %v", got)
	}
	put("PUT", "/api/saved-views/events", object{"views": []any{object{"name": "Mine"}}}, "v1", 200)
	got, _ = h.call("GET", "/api/saved-views/events", cookie, nil, 200)
	if len(got["views"].([]any)) != 1 {
		t.Fatalf("views: %v", got)
	}
	put("PUT", "/api/saved-views/events", object{"views": "text"}, "v2", 422)
	put("PUT", "/api/saved-views/Bad_Name", object{"views": []any{}}, "v3", 404)
	big := []any{object{"name": strings.Repeat("x", 70000)}}
	put("PUT", "/api/saved-views/events", object{"views": big}, "v4", 413)
	// Audit rows exist for the writes, and a legacy calendar write gets one too.
	before := h.count("SELECT COUNT(*) FROM audit_log WHERE user_id='cleo@example.com'")
	h.call("POST", primaryEvents(), cookie, eventBody("Audited"), 200)
	if h.count("SELECT COUNT(*) FROM audit_log WHERE user_id='cleo@example.com'") != before+1 {
		t.Error("a legacy calendar write writes one audit row")
	}
}

func jsonText(v any) (string, error) {
	raw, err := json.Marshal(v)
	return string(raw), err
}

// plain is a GET whose answer need not be JSON (static files).
func (h *testHost) plain(path string) (int, http.Header) {
	h.t.Helper()
	resp, err := http.Get(h.server.URL + h.prefix + path)
	if err != nil {
		h.t.Fatal(err)
	}
	resp.Body.Close()
	return resp.StatusCode, resp.Header
}

// Hashing hundreds of seeded users at the production cost would take minutes (COMMON 1.5).
func init() { klar.PasswordRounds = 1000 }
