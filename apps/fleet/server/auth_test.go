package main

import (
	"bytes"
	"crypto/pbkdf2"
	"crypto/sha256"
	"encoding/csv"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestSecurityHeaders(t *testing.T) {
	t.Parallel()
	app := newServer(t)
	want := map[string]string{
		"X-Content-Type-Options":     "nosniff",
		"Referrer-Policy":            "same-origin",
		"X-Frame-Options":            "DENY",
		"Cross-Origin-Opener-Policy": "same-origin",
		"Permissions-Policy":         "camera=(), microphone=(), geolocation=()",
	}
	check := func(what string, h http.Header) {
		t.Helper()
		for k, v := range want {
			if h.Get(k) != v {
				t.Fatalf("%s: %s is %q, want %q", what, k, h.Get(k), v)
			}
		}
		csp := h.Get("Content-Security-Policy")
		for _, part := range []string{"default-src 'self'", "script-src 'self'", "style-src 'self' 'unsafe-inline'", "frame-ancestors 'none'", "base-uri 'none'", "form-action 'self'", "connect-src 'self'"} {
			if !strings.Contains(csp, part) {
				t.Fatalf("%s: CSP %q lacks %q", what, csp, part)
			}
		}
	}
	if err := os.WriteFile(filepath.Join(app.srv.public, "index.html"), []byte("<!doctype html>"), 0o600); err != nil {
		t.Fatal(err)
	}
	c := app.client()
	page, err := http.Get(app.url + "/")
	if err != nil {
		t.Fatal(err)
	}
	page.Body.Close()
	check("page", page.Header)
	if page.Header.Get("Cache-Control") != "no-store" { // klar sends a page with no-store, so Back after sign-out shows nothing
		t.Fatalf("static Cache-Control %q", page.Header.Get("Cache-Control"))
	}
	ok := c.get("/api/health")
	check("api answer", ok.header)
	if ok.header.Get("Cache-Control") != "no-store" {
		t.Fatalf("api Cache-Control %q", ok.header.Get("Cache-Control"))
	}
	bad := c.get("/api/orders")
	expect(t, bad, 401)
	check("error answer", bad.header)
}

func TestCrossOriginWriteRefused(t *testing.T) {
	t.Parallel()
	app := newServer(t)
	c := app.manager()
	r := c.send("PUT", "/api/preferences", map[string]string{"locale": "nb", "mode": "dark", "density": "normal"}, "origin-1", "Origin", "http://evil.example")
	expect(t, r, 403)
	same := c.send("PUT", "/api/preferences", map[string]string{"locale": "nb", "mode": "dark", "density": "normal"}, "origin-2", "Origin", app.url)
	expect(t, same, 200)
}

func TestHealth(t *testing.T) {
	t.Parallel()
	app := newEmptyServer(t)
	r := app.client().get("/api/health") // no session needed
	expect(t, r, 200)
	if r.body["status"] != "ok" || r.body["app"] != "fleet" || int(num(r.body["schema"])) != migrations[len(migrations)-1].Version {
		t.Fatalf("health: %s", r.raw)
	}
}

func TestSignInThrottle(t *testing.T) {
	t.Parallel()
	app := newServer(t)
	c := app.client()
	body := map[string]string{"email": "mona@fleet.test", "password": "wrong-password"}
	for i := 0; i < 5; i++ {
		expect(t, c.send("POST", "/api/session", body, ""), 401)
	}
	r := c.send("POST", "/api/session", body, "")
	expect(t, r, 429)
	if r.body["code"] != "tooManyAttempts" {
		t.Fatalf("code %v", r.body["code"])
	}
	// The right password is refused too while the address is locked; another address is free.
	expect(t, c.send("POST", "/api/session", map[string]string{"email": "mona@fleet.test", "password": "fleet-mechanic-1"}, ""), 429)
	expect(t, c.send("POST", "/api/session", map[string]string{"email": "viewer@fleet.test", "password": "fleet-viewer-1"}, ""), 200)
	// A minute later the lock is gone.
	app.srv.clock = func() time.Time { return testNow.Add(61 * time.Second) }
	expect(t, c.send("POST", "/api/session", map[string]string{"email": "mona@fleet.test", "password": "fleet-mechanic-1"}, ""), 200)
}

func TestSessionIsHashedStrictAndCarriesWhatTheClientNeeds(t *testing.T) {
	t.Parallel()
	app := newServer(t)
	r := app.client().send("POST", "/api/session", map[string]string{"email": "dana@fleet.test", "password": "fleet-dispatcher-1"}, "")
	expect(t, r, 200)
	cookie := r.header.Get("Set-Cookie")
	if !strings.Contains(cookie, "SameSite=Strict") || !strings.Contains(cookie, "HttpOnly") || !strings.Contains(cookie, "Max-Age=43200") {
		t.Fatalf("cookie %q", cookie)
	}
	token := strings.TrimPrefix(strings.SplitN(cookie, ";", 2)[0], sessionCookie+"=")
	var n int
	_ = app.store.db.QueryRow("SELECT COUNT(*) FROM klar_sessions WHERE token_hash=?", token).Scan(&n)
	if n != 0 {
		t.Fatal("the token is stored in clear")
	}
	_ = app.store.db.QueryRow("SELECT COUNT(*) FROM klar_sessions WHERE token_hash=?", hashToken(token)).Scan(&n)
	if n != 1 {
		t.Fatal("the hash of the token is not stored")
	}
	c := app.dispatcher()
	s := c.get("/api/session")
	expect(t, s, 200)
	perms, _ := s.body["permissions"].([]any)
	if len(perms) == 0 || s.body["role"] != "dispatcher" || s.body["demo"] != true {
		t.Fatalf("session: %s", s.raw)
	}
	if ids, _ := s.body["depotIds"].([]any); len(ids) != 1 {
		t.Fatalf("Dana dispatches for Oslo only in the small seed (KRS is not seeded): %s", s.raw)
	}
	zone, _ := s.body["zone"].(map[string]any)
	eras, _ := zone["eras"].([]any)
	if num(zone["offset"]) != 60 || len(eras) < 8 {
		t.Fatalf("zone %v", zone)
	}
	first := eras[0].(map[string]any)
	second := eras[1].(map[string]any)
	if num(first["start"]) <= num(second["start"]) {
		t.Fatal("eras must be latest first")
	}
	if num(s.body["now"]) != testNow.UnixMilli() {
		t.Fatalf("now %v", s.body["now"])
	}
	if s.body["preferences"] == nil {
		t.Fatal("preferences missing")
	}
	// Ola is a driver of driver 1.
	o := app.driver().get("/api/session")
	if num(o.body["driverId"]) != 1 {
		t.Fatalf("driverId %v", o.body["driverId"])
	}
}

func TestZoneFollowsDaylightSaving(t *testing.T) {
	t.Parallel()
	z := zoneFor(time.Date(2026, 12, 14, 10, 0, 0, 0, time.UTC))
	// 2026-03-29 01:00 UTC is the start of summer time (+120); 2026-10-25 01:00 UTC its end (+60).
	summer := time.Date(2026, 3, 29, 1, 0, 0, 0, time.UTC).Unix() / 60
	winter := time.Date(2026, 10, 25, 1, 0, 0, 0, time.UTC).Unix() / 60
	var gotSummer, gotWinter bool
	for _, e := range z.Eras {
		if int64(e.Start) == summer && e.Offset == 120 {
			gotSummer = true
		}
		if int64(e.Start) == winter && e.Offset == 60 {
			gotWinter = true
		}
	}
	if !gotSummer || !gotWinter {
		t.Fatalf("summer %v winter %v in %v", gotSummer, gotWinter, z.Eras)
	}
}

func TestDeactivatedUserLosesSession(t *testing.T) {
	t.Parallel()
	app := newServer(t)
	c := app.withRole("mechanic")
	expect(t, c.get("/api/session"), 200)
	if _, err := app.store.db.Exec("UPDATE users SET active=0 WHERE email='mona@fleet.test'"); err != nil {
		t.Fatal(err)
	}
	expect(t, c.get("/api/session"), 401)
	expect(t, c.get("/api/vehicles"), 401)
	expect(t, app.client().send("POST", "/api/session", map[string]string{"email": "mona@fleet.test", "password": "fleet-mechanic-1"}, ""), 401)
	// The seeded former employee and System cannot sign in at all.
	for _, email := range []string{"former@fleet.test", "system@fleet.test"} {
		expect(t, app.client().send("POST", "/api/session", map[string]string{"email": email, "password": "anything-at-all"}, ""), 401)
	}
}

func TestDemoUsersAndSwitch(t *testing.T) {
	t.Parallel()
	app := newServer(t)
	c := app.manager()
	list := c.get("/api/demo-users")
	expect(t, list, 200)
	var items []any
	if raw := bytes.TrimSpace(list.raw); len(raw) > 0 {
		items = decodeList(t, raw)
	}
	if len(items) != 8 {
		t.Fatalf("%d demo users, want 8: %s", len(items), list.raw)
	}
	if strings.Contains(string(list.raw), "password") || strings.Contains(string(list.raw), "former") || strings.Contains(string(list.raw), "system") {
		t.Fatalf("the list names a password, System or the former user: %s", list.raw)
	}
	// An address that is not a demo user is refused and the old session stays.
	expect(t, c.send("POST", "/api/demo-session", map[string]string{"email": "former@fleet.test"}, ""), 404)
	expect(t, c.send("POST", "/api/demo-session", map[string]string{"email": "nobody@fleet.test"}, ""), 404)
	if got := c.get("/api/session"); got.body["role"] != "manager" {
		t.Fatalf("old session lost: %s", got.raw)
	}
	before := app.count("klar_audit")
	r := c.send("POST", "/api/demo-session", map[string]string{"email": "viewer@fleet.test"}, "")
	expect(t, r, 200)
	if r.body["role"] != "viewer" {
		t.Fatalf("switch answered %s", r.raw)
	}
	var action string
	_ = app.store.db.QueryRow("SELECT action FROM klar_audit ORDER BY id DESC LIMIT 1").Scan(&action)
	if action != "auth.switch" || app.count("klar_audit") != before+1 {
		t.Fatalf("audit action %q", action)
	}
	// The cookie jar now holds the viewer's session; the manager's old one is gone.
	if got := c.get("/api/session"); got.body["role"] != "viewer" {
		t.Fatalf("session after switch: %s", got.raw)
	}
	expect(t, c.get("/api/audit"), 403)
	var n int
	_ = app.store.db.QueryRow("SELECT COUNT(*) FROM klar_sessions s JOIN users u ON u.id=s.user_id WHERE u.email='manager@fleet.test'").Scan(&n)
	if n != 0 {
		t.Fatal("the old session still exists")
	}
	// Signed out: no switch.
	expect(t, app.client().send("POST", "/api/demo-session", map[string]string{"email": "viewer@fleet.test"}, ""), 401)
}

func TestWithoutDemoThereIsNoDemoFacility(t *testing.T) {
	t.Parallel()
	app := newServerDemo(t, false)
	c := app.manager()
	expect(t, c.get("/api/demo-users"), 404)
	expect(t, c.send("POST", "/api/demo-session", map[string]string{"email": "viewer@fleet.test"}, ""), 404)
	if got := c.get("/api/session"); got.body["demo"] != false {
		t.Fatalf("demo flag: %s", got.raw)
	}
}

func TestPreferences(t *testing.T) {
	t.Parallel()
	app := newServer(t)
	c := app.withRole("viewer") // any signed-in user, even a read-only one
	good := map[string]string{"locale": "nb", "mode": "dark", "density": "compact"}
	expect(t, c.write("PUT", "/api/preferences", good), 200)
	s := c.get("/api/session")
	prefs, _ := s.body["preferences"].(map[string]any)
	if prefs["locale"] != "nb" || prefs["mode"] != "dark" || prefs["density"] != "compact" {
		t.Fatalf("preferences %v", s.body["preferences"])
	}
	// Only the nine tokens; a stray field is a 400; a bad token is 422 on its field.
	bad := c.write("PUT", "/api/preferences", map[string]string{"locale": "de", "mode": "dark", "density": "compact"})
	expect(t, bad, 422)
	if _, ok := fieldsOf(bad)["locale"]; !ok {
		t.Fatalf("fields %v", fieldsOf(bad))
	}
	expect(t, c.write("PUT", "/api/preferences", map[string]any{"locale": "nb", "mode": "dark", "density": "compact", "theme": "x"}), 400)
	expect(t, app.client().send("PUT", "/api/preferences", good, "k-1"), 401)
	// A key is needed, and the same key and body replay.
	expect(t, c.send("PUT", "/api/preferences", good, ""), 400)
	first := c.send("PUT", "/api/preferences", good, "prefs-replay")
	replay := c.send("PUT", "/api/preferences", good, "prefs-replay")
	if replay.header.Get("Idempotent-Replay") != "true" || first.status != replay.status {
		t.Fatalf("replay header %q", replay.header.Get("Idempotent-Replay"))
	}
	// The interface text keeps the preferences object and is capped at 2 KiB.
	expect(t, c.write("PUT", "/api/preferences/ui", map[string]string{"ui": `{"depot":1,"sidebar":"open"}`}), 200)
	s = c.get("/api/session")
	if s.body["ui"] != `{"depot":1,"sidebar":"open"}` {
		t.Fatalf("ui %v", s.body["ui"])
	}
	if p, _ := s.body["preferences"].(map[string]any); p["locale"] != "nb" {
		t.Fatalf("the ui write lost the preferences: %v", s.body["preferences"])
	}
	big := c.write("PUT", "/api/preferences/ui", map[string]string{"ui": strings.Repeat("x", 2049)})
	expect(t, big, 422)
	// Preferences follow the person to the next session.
	again := app.as("viewer@fleet.test", "fleet-viewer-1").get("/api/session")
	if p, _ := again.body["preferences"].(map[string]any); p["mode"] != "dark" {
		t.Fatalf("preferences after a new sign-in: %s", again.raw)
	}
}

func TestOwnPasswordChange(t *testing.T) {
	t.Parallel()
	app := newServer(t)
	c := app.withRole("mechanic")
	other := app.withRole("mechanic") // a second session of the same user
	expect(t, other.get("/api/session"), 200)
	wrong := c.write("PUT", "/api/session/password", map[string]string{"current": "not-the-one", "new": "a-new-password-1"})
	expect(t, wrong, 422)
	if _, ok := fieldsOf(wrong)["current"]; !ok {
		t.Fatalf("fields %v", fieldsOf(wrong))
	}
	short := c.write("PUT", "/api/session/password", map[string]string{"current": "fleet-mechanic-1", "new": "short"})
	expect(t, short, 422)
	if _, ok := fieldsOf(short)["new"]; !ok {
		t.Fatalf("fields %v", fieldsOf(short))
	}
	var stored string
	_ = app.store.db.QueryRow("SELECT password FROM users WHERE email='mona@fleet.test'").Scan(&stored)
	expect(t, c.write("PUT", "/api/session/password", map[string]string{"current": "fleet-mechanic-1", "new": "a-new-password-1"}), 200)
	var changed string
	_ = app.store.db.QueryRow("SELECT password FROM users WHERE email='mona@fleet.test'").Scan(&changed)
	if changed == stored || !strings.HasPrefix(changed, "pbkdf2$1000$") {
		t.Fatalf("the stored hash %q", changed)
	}
	expect(t, c.get("/api/session"), 200)     // this session stays
	expect(t, other.get("/api/session"), 401) // the other one ended
	expect(t, app.client().send("POST", "/api/session", map[string]string{"email": "mona@fleet.test", "password": "fleet-mechanic-1"}, ""), 401)
	expect(t, app.client().send("POST", "/api/session", map[string]string{"email": "mona@fleet.test", "password": "a-new-password-1"}, ""), 200)
}

func TestMessagesInNorwegian(t *testing.T) {
	t.Parallel()
	app := newServer(t)
	c := app.manager()
	nb := "Accept-Language"
	type probe struct {
		what string
		r    reply
	}
	en := func(r reply) string { return fmt.Sprint(r.body["message"]) }
	cases := []probe{
		{"not signed in", app.client().send("GET", "/api/orders", nil, "", nb, "nb")},
		{"sign-in fields", app.client().send("POST", "/api/session", map[string]string{"email": "", "password": ""}, "", nb, "nb-NO,nb;q=0.9")},
		{"wrong password", app.client().send("POST", "/api/session", map[string]string{"email": "viewer@fleet.test", "password": "nope"}, "", nb, "nb")},
		{"unknown path", c.send("GET", "/api/nothing", nil, "", nb, "nb")},
		{"unknown sort", c.send("GET", "/api/orders?sort=zzz", nil, "", nb, "nb")},
		{"forbidden", app.withRole("viewer").send("GET", "/api/audit", nil, "", nb, "nb")},
		{"missing key", c.send("PUT", "/api/preferences", map[string]string{"locale": "en", "mode": "dark", "density": "normal"}, "", nb, "nb")},
		{"bad token", c.send("PUT", "/api/preferences", map[string]string{"locale": "xx", "mode": "dark", "density": "normal"}, "nb-1", nb, "nb")},
		{"bad date", c.send("GET", "/api/orders?from=junk", nil, "", nb, "nb")},
	}
	for _, p := range cases {
		msg := en(p.r)
		if msg == "" || strings.Contains(msg, "Sign in to continue.") || strings.Contains(msg, "No such record.") ||
			strings.Contains(msg, "Some fields need attention.") || strings.Contains(msg, "Unknown sort key") || strings.Contains(msg, "Email or password is wrong.") ||
			strings.Contains(msg, "You need the permission") || strings.Contains(msg, "Send an Idempotency-Key") {
			t.Fatalf("%s: the message is not Norwegian: %q", p.what, msg)
		}
		for field, text := range fieldsOf(p.r) {
			if strings.HasPrefix(text, "Enter your") || strings.HasPrefix(text, "Use one of") || strings.HasPrefix(text, "Use a date") {
				t.Fatalf("%s: field %s is English: %q", p.what, field, text)
			}
		}
		if p.r.header.Get("Content-Language") != "nb" {
			t.Fatalf("%s: Content-Language %q", p.what, p.r.header.Get("Content-Language"))
		}
	}
	// Without the header, and with English, the messages are English.
	for _, lang := range []string{"", "en-GB,en;q=0.8", "de"} {
		r := app.client().send("GET", "/api/orders", nil, "", nb, lang)
		if r.body["message"] != "Sign in to continue." {
			t.Fatalf("Accept-Language %q gave %v", lang, r.body["message"])
		}
	}
	// one refused request per area of the application, every text of it in Norwegian
	d, a := app.dispatcher(), app.withRole("admin")
	for _, p := range []struct {
		who          *client
		method, path string
		body         any
	}{
		{d, "POST", "/api/orders", map[string]any{}}, {d, "POST", "/api/routes", map[string]any{}}, {d, "POST", "/api/customers", map[string]any{}},
		{c, "POST", "/api/vehicles", map[string]any{}}, {c, "POST", "/api/drivers", map[string]any{}}, {d, "POST", "/api/shifts", map[string]any{}},
		{d, "POST", "/api/absences", map[string]any{}}, {c, "POST", "/api/work-orders", map[string]any{}}, {a, "POST", "/api/users", map[string]any{}},
		{a, "PUT", "/api/session/password", map[string]any{}}, {d, "GET", "/api/imports/999", nil}, {d, "GET", "/api/exceptions/99999", nil},
		{d, "GET", "/api/plan/junk?depot=1", nil}, {c, "GET", "/api/reports/on-time?from=junk", nil}, {a, "GET", "/api/audit?from=junk", nil},
		{app.driver(), "POST", "/api/orders", map[string]any{}},
	} {
		key := ""
		if p.method != "GET" {
			key = "nb" + p.method + p.path
		}
		inNorwegian, inEnglish := p.who.send(p.method, p.path, p.body, key, nb, "nb"), p.who.send(p.method, p.path, p.body, key+"-en", nb, "en")
		if inNorwegian.status < 400 || inNorwegian.status >= 500 || en(inNorwegian) == en(inEnglish) || en(inNorwegian) == "" {
			t.Errorf("%s %s: %d %q against %q", p.method, p.path, inNorwegian.status, en(inNorwegian), en(inEnglish))
		}
		for field, text := range fieldsOf(inNorwegian) {
			if text == fieldsOf(inEnglish)[field] {
				t.Errorf("%s %s: the field %s says %q in both languages", p.method, p.path, field, text)
			}
		}
	}
	nbFields := app.client().send("POST", "/api/session", map[string]string{"email": "", "password": ""}, "", nb, "nb")
	if fieldsOf(nbFields)["email"] != "Skriv inn en e-postadresse." { // klar's wording
		t.Fatalf("fields %v", fieldsOf(nbFields))
	}
}

func TestDepotMessageInNorwegian(t *testing.T) {
	app := newServer(t)
	registerTestRoutes(app.srv)
	addKristiansand(t, app)
	var bgo int64
	_ = app.store.db.QueryRow("SELECT id FROM depots WHERE code='BGO'").Scan(&bgo)
	r := app.dispatcher().send("POST", "/api/_test/depot", map[string]any{"depotId": bgo}, "d-nb", "Accept-Language", "nb")
	expect(t, r, 403)
	if want := "Denne oppføringen tilhører depot Bergen. Du planlegger for Oslo, Kristiansand."; r.body["message"] != want {
		t.Fatalf("message %q", r.body["message"])
	}
}

func TestClockFlagPinsClock(t *testing.T) {
	t.Parallel()
	real := func() time.Time { return time.Date(2026, 12, 14, 22, 5, 0, 0, time.UTC) }
	// Without --demo the clock is the real one, and --clock is refused.
	if _, err := startClock(false, "2026-12-01T09:00:00+01:00", real); err == nil || !strings.Contains(err.Error(), "--demo") {
		t.Fatalf("--clock without --demo: %v", err)
	}
	if now, err := startClock(false, "", real); err != nil || !now().Equal(real()) {
		t.Fatalf("real clock: %v", err)
	}
	// A bad value is refused.
	for _, bad := range []string{"tomorrow", "2026-12-01", "2026-12-01 09:00"} {
		if _, err := startClock(true, bad, real); err == nil {
			t.Fatalf("%q accepted", bad)
		}
	}
	// The given instant, plus the time since the start.
	now, err := startClock(true, "2026-12-01T09:00:00+01:00", real)
	if err != nil {
		t.Fatal(err)
	}
	want := time.Date(2026, 12, 1, 8, 0, 0, 0, time.UTC)
	if d := now().Sub(want); d < 0 || d > time.Minute {
		t.Fatalf("clock %v, want within a minute of %v", now(), want)
	}
	time.Sleep(20 * time.Millisecond)
	if now().Sub(want) < 20*time.Millisecond {
		t.Fatal("the clock does not run")
	}
}

func TestDemoClockStartsAt1030Oslo(t *testing.T) {
	t.Parallel()
	for _, real := range []time.Time{
		time.Date(2026, 12, 14, 22, 5, 0, 0, time.UTC), // 23:05 in Oslo
		time.Date(2026, 12, 14, 3, 0, 0, 0, time.UTC),
		time.Date(2026, 7, 2, 9, 0, 0, 0, time.UTC), // summer time
	} {
		now, err := startClock(true, "", func() time.Time { return real })
		if err != nil {
			t.Fatal(err)
		}
		local := now().In(osloZone())
		day := real.In(osloZone())
		if local.Year() != day.Year() || local.YearDay() != day.YearDay() || local.Hour() != 10 || local.Minute() < 30 || local.Minute() > 31 {
			t.Fatalf("real %v gave %v", real, local)
		}
	}
}

func TestFlagsAreChecked(t *testing.T) {
	t.Parallel()
	ok := func(args ...string) error { _, err := parseOptions(args, io.Discard); return err }
	if err := ok("--demo", "--clock", "2026-12-14T10:30:00+01:00", "--port", "0", "--seed-size", "small", "--simulate", "--simulate-interval", "300ms"); err != nil {
		t.Fatal(err)
	}
	for name, args := range map[string][]string{
		"clock without demo": {"--clock", "2026-12-14T10:30:00+01:00"},
		"bad clock":          {"--demo", "--clock", "soon"},
		"non-loopback":       {"--host", "0.0.0.0"},
		"bad size":           {"--seed-size", "huge"},
		"bad interval":       {"--simulate-interval", "0s"},
	} {
		if err := ok(args...); err == nil {
			t.Fatalf("%s was accepted", name)
		}
	}
}

func TestRulesForEverySignedInUser(t *testing.T) {
	t.Parallel()
	app := newServer(t)
	expect(t, app.client().get("/api/rules"), 401)
	for _, role := range []string{"driver", "viewer", "mechanic"} {
		r := app.withRole(role).get("/api/rules")
		expect(t, r, 200)
		if num(r.body["maxShiftMin"]) != 780 || num(r.body["onTimeTargetPercent"]) != 95 || r.body["createdAt"] != nil {
			t.Fatalf("%s: %s", role, r.raw)
		}
	}
}

func TestMigrationFourKeepsOldUsers(t *testing.T) {
	t.Parallel()
	// The database as migration 3 left it, with a user in migration 1's shape; then migration 4.
	file := filepath.Join(t.TempDir(), "fleet.sqlite")
	old := openUpTo(t, file, 3)
	salt := []byte("0123456789abcdef")
	key, err := pbkdf2.Key(sha256.New, "old-password-1", salt, 60000, 32)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := old.DB().Exec("INSERT INTO users(email,name,role,salt,hash,created_at) VALUES('old@fleet.test','Old','dispatcher',?,?,'2026-01-01T00:00:00Z')", salt, key); err != nil {
		t.Fatal(err)
	}
	old.Close()
	app := openUpTo(t, file, 4)
	defer app.Close()
	var stored string
	var active int
	if err := app.DB().QueryRow("SELECT password,active FROM users WHERE email='old@fleet.test'").Scan(&stored, &active); err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(stored, "pbkdf2$60000$") || active != 1 || !checkPassword(stored, "old-password-1") || checkPassword(stored, "other") {
		t.Fatalf("converted hash %q active %d", stored, active)
	}
	if _, err := app.DB().Exec("SELECT token_hash FROM sessions"); err != nil {
		t.Fatal(err)
	}
}

func TestSeedUsers(t *testing.T) {
	t.Parallel()
	app := newServer(t)
	if app.count("users") != 10 {
		t.Fatalf("%d users, want 8 demo users + System + former", app.count("users"))
	}
	var nopass, inactive int
	_ = app.store.db.QueryRow("SELECT COUNT(*) FROM users WHERE password=''").Scan(&nopass)
	_ = app.store.db.QueryRow("SELECT COUNT(*) FROM users WHERE active=0").Scan(&inactive)
	if nopass != 2 || inactive != 1 {
		t.Fatalf("%d without password, %d inactive", nopass, inactive)
	}
	// Opening an older database again adds nothing twice.
	if err := app.store.seedExistingUsers(anchor); err != nil || app.count("users") != 10 {
		t.Fatalf("second ensure: %v, %d users", err, app.count("users"))
	}
}

func TestCSVWriterGuardsAndMarks(t *testing.T) {
	t.Parallel()
	app := newEmptyServer(t)
	out := app.srv.csvStart("orders", "nb", []string{"Nummer", "Referanse"})
	out.row("NF-100002", "=SUM(A1:A9)")
	out.row("NF-100001", "Åse's Blomster, \"Hage\"")
	out.row("NF-1", "+1", "-2", "@x", "\tt")
	file := out.finish()
	body := string(file.Body)
	if !strings.HasPrefix(body, "\xEF\xBB\xBF") {
		t.Fatal("no byte order mark")
	}
	if file.Type != "text/csv; charset=utf-8" {
		t.Fatalf("content type %q", file.Type)
	}
	if !strings.HasPrefix(file.Name, "fleet-orders-2026-12-13") {
		t.Fatalf("file name %q", file.Name)
	}
	reader := csv.NewReader(strings.NewReader(strings.TrimPrefix(body, "\xEF\xBB\xBF")))
	reader.FieldsPerRecord = -1
	rows, err := reader.ReadAll()
	if err != nil {
		t.Fatal(err)
	}
	if len(rows) < 3 || rows[1][1] != "'=SUM(A1:A9)" || rows[2][1] != "Åse's Blomster, \"Hage\"" {
		t.Fatalf("rows %q", rows)
	}
	if rows[3][1] != "'+1" || rows[3][2] != "'-2" || rows[3][3] != "'@x" || rows[3][4] != "'\tt" {
		t.Fatalf("guard %q", rows[3])
	}
	// The file is cut at the maximum, and says so.
	out = app.srv.csvStart("orders", "nb", []string{"A"})
	for i := 0; i < maxCSVRows+5; i++ {
		if !out.row("x") {
			break
		}
	}
	cut := string(out.finish().Body)
	if lines := strings.Count(cut, "\n"); lines != maxCSVRows+2 || !strings.Contains(cut, "Avkortet etter 100000 rader.") {
		t.Fatalf("%d lines", lines)
	}
}

func decodeList(t *testing.T, raw []byte) []any {
	t.Helper()
	var out []any
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatal(err)
	}
	return out
}

// The language a person saved wins over the browser's, in messages and in files.
func TestSavedLanguageWins(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	expect(t, c.write("PUT", "/api/preferences", map[string]string{"locale": "nb", "mode": "light", "density": "normal"}), 200)
	r := c.send("GET", "/api/orders/999999", nil, "", "Accept-Language", "en-US")
	if r.status != 404 || !strings.Contains(string(r.raw), "Fant ikke") || r.header.Get("Content-Language") != "nb" {
		t.Errorf("message: %d %s (%s)", r.status, r.raw, r.header.Get("Content-Language"))
	}
	if file := c.send("GET", "/api/orders/export.csv", nil, "", "Accept-Language", "en-US"); !strings.Contains(string(file.raw), "Leveringsdato") {
		t.Errorf("file: %.80s", file.raw)
	}
	other := app.manager().send("GET", "/api/orders/999999", nil, "", "Accept-Language", "nb-NO")
	if !strings.Contains(string(other.raw), "Fant ikke") {
		t.Errorf("without a saved language the browser's holds: %s", other.raw)
	}
}
