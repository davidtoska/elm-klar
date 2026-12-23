package main

import (
	"database/sql"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestMigrateFreshAndAgain(t *testing.T) {
	path := filepath.Join(t.TempDir(), "fresh.sqlite")
	s, e := openStore(path)
	if e != nil {
		t.Fatal(e)
	}
	read := func(s *Store) (int, int, string) {
		var n, last int
		var applied string
		if e := s.db.QueryRow(`SELECT count(*),max(version),min(applied_at) FROM schema_migrations`).Scan(&n, &last, &applied); e != nil {
			t.Fatal(e)
		}
		return n, last, applied
	}
	n, last, applied := read(s)
	if n != len(migrationList) || last != migrationList[len(migrationList)-1].version {
		t.Fatalf("a fresh file has %d migrations, last %d", n, last)
	}
	var name string
	if e = s.db.QueryRow(`SELECT name FROM schema_migrations WHERE version=2`).Scan(&name); e != nil || name != "identity" {
		t.Fatalf("migration 2 is %q (%v)", name, e)
	}
	for _, table := range []string{"meta", "memberships", "klar_sessions", "klar_audit", "preferences"} {
		var c int
		if e = s.db.QueryRow(`SELECT count(*) FROM sqlite_master WHERE type='table' AND name=?`, table).Scan(&c); e != nil || c != 1 {
			t.Fatalf("table %s missing", table)
		}
	}
	s.db.Close()
	s, e = openStore(path)
	if e != nil {
		t.Fatal(e)
	}
	defer s.db.Close()
	if n2, last2, applied2 := read(s); n2 != n || last2 != last || applied2 != applied {
		t.Fatalf("opening again changed the migrations: %d %d %s", n2, last2, applied2)
	}
}

func TestRefusesLearningDatabase(t *testing.T) {
	path := filepath.Join(t.TempDir(), "harbor.sqlite")
	old, e := sql.Open("sqlite", path)
	if e != nil {
		t.Fatal(e)
	}
	if _, e = old.Exec(`CREATE TABLE migrations(version INTEGER PRIMARY KEY); INSERT INTO migrations VALUES(1); CREATE TABLE records(id TEXT PRIMARY KEY)`); e != nil {
		t.Fatal(e)
	}
	old.Close()
	s, e := openStore(path)
	if e == nil {
		s.db.Close()
		t.Fatal("the learning database was opened")
	}
	if !strings.Contains(e.Error(), "data/harbor-v2.sqlite") {
		t.Fatalf("the message does not name the new file: %v", e)
	}
	check, _ := sql.Open("sqlite", path)
	defer check.Close()
	var tables, columns int
	_ = check.QueryRow(`SELECT count(*) FROM sqlite_master WHERE type='table'`).Scan(&tables)
	_ = check.QueryRow(`SELECT count(*) FROM pragma_table_info('migrations')`).Scan(&columns)
	if tables != 2 || columns != 1 {
		t.Fatalf("the learning database was changed: %d tables, %d migration columns", tables, columns)
	}
}

func identityServer(t *testing.T, demo bool) (*Store, *httptest.Server) {
	t.Helper()
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", demo))
	t.Cleanup(server.Close)
	return s, server
}

func TestSignInWrongPasswordAndThrottle(t *testing.T) {
	_, server := identityServer(t, true)
	moment := time.Date(2026, 12, 13, 9, 0, 0, 0, time.UTC)
	saved := clock
	clock = func() time.Time { return moment }
	t.Cleanup(func() { clock = saved })
	try := func(email, password string) (int, string) {
		response := httpCall(t, http.DefaultClient, "POST", server.URL+"/api/v1/session", Object{"email": email, "password": password, "org": "harbor"})
		text := bodyText(t, response)
		return response.StatusCode, text
	}
	if status, text := try("morgan@harborsupply.example", "wrong"); status != 401 || !strings.Contains(text, `"badCredentials"`) {
		t.Fatalf("wrong password: %d %s", status, text)
	}
	unknown, unknownText := try("nobody@harborsupply.example", "wrong")
	if unknown != 401 || !strings.Contains(unknownText, `"badCredentials"`) {
		t.Fatalf("unknown address: %d %s", unknown, unknownText)
	}
	if status, text := try("morgan@harborsupply.example", ""); status != 422 || !strings.Contains(text, `"password"`) {
		t.Fatalf("empty password: %d %s", status, text)
	}
	for i := 0; i < 4; i++ {
		try("morgan@harborsupply.example", "wrong")
	}
	if status, text := try("MORGAN@harborsupply.example", "harbor-sales-1"); status != 429 || !strings.Contains(text, `"tooManyAttempts"`) {
		t.Fatalf("the fifth failure should have blocked even the right password: %d %s", status, text)
	}
	moment = moment.Add(61 * time.Second)
	if status, text := try("morgan@harborsupply.example", "harbor-sales-1"); status != 200 || !strings.Contains(text, `"sales.read"`) {
		t.Fatalf("after a minute: %d %s", status, text)
	}
	if status, _ := try("riley@beaconoffices.example", "harbor-sales-1"); status != 401 {
		t.Fatalf("another person's password: %d", status)
	}
}

func TestDeactivatedUserSessionStops(t *testing.T) {
	s, server := identityServer(t, true)
	morgan := clientFor(t, server.URL, "morgan", "harbor")
	response := httpCall(t, morgan, "GET", server.URL+"/api/v1/session", nil)
	if response.StatusCode != 200 {
		t.Fatal(bodyText(t, response))
	}
	response.Body.Close()
	if _, e := s.db.Exec(`UPDATE memberships SET active=0 WHERE org='harbor' AND actor='morgan'`); e != nil {
		t.Fatal(e)
	}
	response = httpCall(t, morgan, "GET", server.URL+"/api/v1/session", nil)
	if response.StatusCode != 401 {
		t.Fatalf("the session of a deactivated user still works: %d", response.StatusCode)
	}
	response.Body.Close()
	response = httpCall(t, http.DefaultClient, "POST", server.URL+"/api/v1/session", signInBody("morgan", "harbor"))
	if response.StatusCode != 401 {
		t.Fatalf("a deactivated user signed in: %d", response.StatusCode)
	}
	response.Body.Close()
}

func TestPreferencesTokens(t *testing.T) {
	_, server := identityServer(t, true)
	client := clientFor(t, server.URL, "morgan", "harbor")
	url := server.URL + "/api/v1/scope/harbor/morgan/preferences"
	read := func() map[string]string {
		response := httpCall(t, client, "GET", server.URL+"/api/v1/session", nil)
		var session struct {
			Preferences map[string]string `json:"preferences"`
		}
		if e := json.Unmarshal([]byte(bodyText(t, response)), &session); e != nil {
			t.Fatal(e)
		}
		return session.Preferences
	}
	if p := read(); p["locale"] != "en" || p["mode"] != "system" || p["density"] != "normal" {
		t.Fatalf("defaults: %v", p)
	}
	response := httpCall(t, client, "PUT", url, Object{"locale": "nb", "mode": "dark"})
	if response.StatusCode != 200 {
		t.Fatal(bodyText(t, response))
	}
	response.Body.Close()
	if p := read(); p["locale"] != "nb" || p["mode"] != "dark" || p["density"] != "normal" {
		t.Fatalf("saved: %v", p)
	}
	for _, body := range []Object{{"mode": "purple"}, {"locale": "sv"}, {"density": "tiny"}, {"theme": "ocean"}} {
		response = httpCall(t, client, "PUT", url, body)
		if text := bodyText(t, response); response.StatusCode != 422 || !strings.Contains(text, `"validation"`) {
			t.Fatalf("%v: %d %s", body, response.StatusCode, text)
		}
	}
	if p := read(); p["mode"] != "dark" {
		t.Fatalf("a refused value changed the stored preferences: %v", p)
	}
	other := clientFor(t, server.URL, "noor", "harbor")
	response = httpCall(t, other, "GET", server.URL+"/api/v1/session", nil)
	if text := bodyText(t, response); !strings.Contains(text, `"locale":"en"`) {
		t.Fatalf("preferences leaked between people: %s", text)
	}
}

func TestReadPermissionsByRole(t *testing.T) {
	_, server := identityServer(t, true)
	allowed := map[string]string{
		"orders":       "sales commercial procurement warehouse planner quality finance manager auditor customer",
		"purchases":    "procurement warehouse planner quality finance manager auditor supplier",
		"stock":        "sales commercial procurement warehouse planner quality finance manager auditor",
		"shipments":    "sales commercial procurement warehouse planner quality finance manager auditor customer",
		"invoices":     "sales commercial finance manager auditor customer",
		"returns":      "sales warehouse planner quality finance manager auditor customer",
		"memberships":  "admin",
		"audit-events": "manager auditor admin",
		"products":     "sales commercial procurement warehouse planner quality finance manager auditor admin customer supplier",
	}
	for _, p := range personas {
		client := clientFor(t, server.URL, p.ID, "harbor")
		for kind, list := range allowed {
			response := httpCall(t, client, "GET", server.URL+"/api/v1/scope/harbor/"+p.ID+"/"+kind, nil)
			text := bodyText(t, response)
			if contains(strings.Fields(list), p.Role) {
				if response.StatusCode != 200 {
					t.Errorf("%s may read %s: %d %s", p.Role, kind, response.StatusCode, text)
				}
			} else if response.StatusCode != 403 || !strings.Contains(text, `"forbidden"`) {
				t.Errorf("%s may not read %s: %d %s", p.Role, kind, response.StatusCode, text)
			}
		}
	}
	admin := clientFor(t, server.URL, "drew", "harbor")
	text := bodyText(t, httpCall(t, admin, "GET", server.URL+"/api/v1/session", nil))
	if !strings.Contains(text, `"admin.people"`) || strings.Contains(text, `"sales.read"`) {
		t.Fatalf("the admin's permission list: %s", text)
	}
	sales := bodyText(t, httpCall(t, clientFor(t, server.URL, "morgan", "harbor"), "GET", server.URL+"/api/v1/session", nil))
	if !strings.Contains(sales, `"requests.create"`) || strings.Contains(sales, `"admin.people"`) || !strings.Contains(sales, `"Europe/Oslo"`) {
		t.Fatalf("the sales permission list or zone: %s", sales)
	}
}

func TestDemoSwitchOnlyWithDemoFlag(t *testing.T) {
	_, plain := identityServer(t, false)
	response := httpCall(t, http.DefaultClient, "GET", plain.URL+"/api/v1/demo-users", nil)
	if response.StatusCode != 404 {
		t.Fatalf("demo-users without --demo: %d", response.StatusCode)
	}
	response.Body.Close()
	morgan := clientFor(t, plain.URL, "morgan", "harbor")
	response = httpCall(t, morgan, "POST", plain.URL+"/api/v1/demo-session", Object{"email": "noor@harborsupply.example"})
	if response.StatusCode != 404 {
		t.Fatalf("demo-session without --demo: %d", response.StatusCode)
	}
	response.Body.Close()

	s, server := identityServer(t, true)
	text := bodyText(t, httpCall(t, http.DefaultClient, "GET", server.URL+"/api/v1/demo-users", nil))
	if !strings.Contains(text, "noor@harborsupply.example") || strings.Contains(text, "harbor-") || !strings.Contains(text, "drew@cove.example") {
		t.Fatalf("demo users: %s", text)
	}
	client := clientFor(t, server.URL, "morgan", "harbor")
	for _, email := range []string{"nobody@harborsupply.example", "drew@cove.example", ""} {
		response = httpCall(t, client, "POST", server.URL+"/api/v1/demo-session", Object{"email": email})
		if response.StatusCode != 404 {
			t.Fatalf("%q was accepted: %d", email, response.StatusCode)
		}
		response.Body.Close()
	}
	response = httpCall(t, client, "GET", server.URL+"/api/v1/session", nil)
	if response.StatusCode != 200 {
		t.Fatalf("a refused switch ended the session: %d", response.StatusCode)
	}
	response.Body.Close()
	var old *http.Cookie
	for _, c := range client.Jar.Cookies(mustURL(t, server.URL)) {
		if c.Name == "harbor_session" {
			old = c
		}
	}
	response = httpCall(t, client, "POST", server.URL+"/api/v1/demo-session", Object{"email": "noor@harborsupply.example"})
	answer := bodyText(t, response)
	if response.StatusCode != 200 || !strings.Contains(answer, `"role":"commercial"`) || !strings.Contains(answer, `"permissions"`) {
		t.Fatalf("switch: %d %s", response.StatusCode, answer)
	}
	request, _ := http.NewRequest("GET", server.URL+"/api/v1/session", nil)
	request.AddCookie(old)
	stale, e := http.DefaultClient.Do(request)
	if e != nil {
		t.Fatal(e)
	}
	stale.Body.Close()
	if stale.StatusCode != 401 {
		t.Fatalf("the old cookie still works: %d", stale.StatusCode)
	}
	var n int
	if e = s.db.QueryRow(`SELECT count(*) FROM klar_audit WHERE action='auth.switch' AND json_extract(detail,'$.actor')='morgan'`).Scan(&n); e != nil || n != 1 {
		t.Fatalf("auth.switch audit rows: %d %v", n, e)
	}
}

// The words the server writes follow the language chosen in the app, not the browser's; only a
// person who has not chosen reads the browser's.
func TestActionLabelsFollowTheChosenLanguage(t *testing.T) {
	_, server := identityServer(t, true)
	client := clientFor(t, server.URL, "priya", "harbor")
	label := func(header string) string {
		request, _ := http.NewRequest("GET", server.URL+"/api/v1/scope/harbor/priya/invoices?page=1&pageSize=25", nil)
		request.Header.Set("Accept-Language", header)
		response, e := client.Do(request)
		if e != nil {
			t.Fatal(e)
		}
		var list struct {
			Create struct{ Label string } `json:"create"`
		}
		if e := json.Unmarshal([]byte(bodyText(t, response)), &list); e != nil {
			t.Fatal(e)
		}
		return list.Create.Label
	}
	if got := label("nb-NO"); got != "Registrer leverandørfaktura" {
		t.Fatalf("no choice, Norwegian browser: %q", got)
	}
	httpCall(t, client, "PUT", server.URL+"/api/v1/scope/harbor/priya/preferences", Object{"locale": "nb"}).Body.Close()
	if got := label("en-GB"); got != "Registrer leverandørfaktura" {
		t.Fatalf("Norwegian chosen, English browser: %q", got)
	}
	httpCall(t, client, "PUT", server.URL+"/api/v1/scope/harbor/priya/preferences", Object{"locale": "en"}).Body.Close()
	if got := label("nb-NO"); got != "Register supplier invoice" {
		t.Fatalf("English chosen, Norwegian browser: %q", got)
	}
}
