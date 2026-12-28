package main

import (
	"encoding/json"
	"fmt"
	"path/filepath"
	"strings"
	"testing"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// What klar-go keeps for each person: the preferences and the bell.

// Migration 19 moves everything a client could read, and keeps the notices nobody can get yet.
func TestMigration19MovesPreferencesAndNotifications(t *testing.T) {
	path := filepath.Join(t.TempDir(), "v18.sqlite")
	stub := &Server{now: testNow}
	old, err := klar.Open(klar.Config[*User]{Name: "people", Database: path, Migrations: migrations[:18], LoadUser: stub.loadUser, Credentials: stub.credentials, Session: func(c *klar.Ctx[*User]) (any, error) { return nil, nil }})
	if err != nil {
		t.Fatal(err)
	}
	exec := func(query string, args ...any) {
		t.Helper()
		if _, err := old.DB().Exec(query, args...); err != nil {
			t.Fatal(err)
		}
	}
	exec(`INSERT INTO departments(id,name) VALUES(1,'D')`)
	for id := 1; id <= 5; id++ {
		exec(`INSERT INTO employees(id,number,first_name,last_name,email,title,department_id,status,location,employment_type,hire_date,updated_at) VALUES(?,?,?,'B',?,'T',1,'active','Oslo','permanent','2020-01-01','x')`,
			id, fmt.Sprint("E", id), fmt.Sprint("P", id), fmt.Sprintf("p%d@b.example", id))
	}
	// The user ids are not the employee ids: 11 is employee 1, and employee 5 has no account.
	for id := 1; id <= 4; id++ {
		exec(`INSERT INTO users(id,employee_id,email,role,password_hash) VALUES(?,?,?,'hr',?)`, id+10, id, fmt.Sprintf("p%d@b.example", id), hashPassword("migrate-pass"))
	}
	exec(`INSERT INTO preferences(user_id,json) VALUES(11,'{"locale":"nb","mode":"dark"}'),(12,'{"locale":'),(13,'{}'),(14,'["nb"]')`)
	// The demo data was written newest first, so the ids run against the time.
	exec(`INSERT INTO notifications(id,employee_id,kind,params,entity,entity_id,created_at,read_at,dismissed_at) VALUES
		(1,1,'leave.approved','{"type":"vacation","by":"Henrik"}','leave',4,'2026-11-04T08:00:00Z',NULL,NULL),
		(2,1,'leave.waiting','{"type"','leave',3,'2026-11-03T08:00:00Z',NULL,NULL),
		(3,1,'work.anniversary','{"years":6}','employee',1,'2026-11-02T08:00:00Z','2026-11-02T09:00:00Z',NULL),
		(4,1,'leave.rejected','{}','leave',1,'2026-11-01T08:00:00Z',NULL,'2026-11-01T09:00:00Z'),
		(5,2,'leave.comment','{"by":"Maja"}','leave',9,'2026-11-05T08:00:00Z',NULL,NULL),
		(6,5,'document.added','{"title":"Contract"}','document',5,'2026-11-06T08:00:00Z',NULL,NULL)`)
	if err := old.Close(); err != nil {
		t.Fatal(err)
	}

	s, ts := serverOn(t, path)
	for id := 1; id <= 4; id++ {
		c := signIn(t, ts.URL, fmt.Sprintf("p%d@b.example", id), "migrate-pass")
		got, _ := json.Marshal(c.get("/api/me").body["preferences"])
		want := "null"
		if id == 1 {
			want = `{"locale":"nb","mode":"dark"}`
		}
		if string(got) != want {
			t.Errorf("preferences of %d: %s, want %s", id, got, want)
		}
	}
	bell := signIn(t, ts.URL, "p1@b.example", "migrate-pass").get("/api/notifications")
	list := items(bell)
	if len(list) != 3 || bell.body["unread"] != 2.0 {
		t.Fatalf("the bell: %s", bell.raw)
	}
	for i, kind := range []string{"leave.approved", "leave.waiting", "work.anniversary"} {
		if list[i]["kind"] != kind || list[i]["unread"] != (i < 2) {
			t.Errorf("row %d: %v, want %s", i, list[i], kind)
		}
	}
	if p := list[0]["params"].(map[string]any); p["by"] != "Henrik" || list[0]["entity"] != "leave" || list[0]["entityId"] != 4.0 || list[0]["at"] != 1793779200000.0 {
		t.Errorf("the newest: %v", list[0])
	}
	if p := list[1]["params"].(map[string]any); len(p) != 0 {
		t.Errorf("broken params: %v", p)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_notifications WHERE user_id=11 AND kind='leave.rejected' AND dismissed_at='2026-11-01T09:00:00Z'`); n != 1 {
		t.Error("the dismissed notice is gone")
	}
	if n := count(s.db, `SELECT COUNT(*) FROM notifications_waiting WHERE employee_id=5 AND kind='document.added'`); n != 1 || count(s.db, `SELECT COUNT(*) FROM notifications_waiting`) != 1 {
		t.Error("the notice to the employee without an account is not kept")
	}
	if n := count(s.db, `SELECT COUNT(*) FROM sqlite_master WHERE name IN ('preferences','notifications')`); n != 0 {
		t.Errorf("%d old tables are left", n)
	}
}

// A notice to somebody without an account is in the bell the day they get one, with its own time
// and, when it had been read, still read.
func TestNoticesWaitForTheAccount(t *testing.T) {
	s, ts := newTestServer(t, 60)
	admin := signIn(t, ts.URL, "admin@people.example", "people-admin-1")
	id := int64(items(admin.get("/api/employee-options?withoutAccount=1&q=a"))[0]["id"].(float64))
	for i, at := range []string{"2026-10-01T08:00:00Z", "2026-10-02T08:00:00Z", "2026-10-03T08:00:00Z"} {
		if err := notify(s.db, id, "leave.approved", map[string]any{"by": "Henrik"}, "leave", int64(i+1), at); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := s.db.Exec(`UPDATE notifications_waiting SET read_at='2026-10-01T09:00:00Z' WHERE employee_id=? AND entity_id=1`, id); err != nil {
		t.Fatal(err)
	}
	made := admin.write("POST", "/api/users", map[string]any{"employeeId": id, "role": "employee"})
	if made.status != 201 {
		t.Fatalf("create: %d %s", made.status, made.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM notifications_waiting WHERE employee_id=?`, id); n != 0 {
		t.Errorf("%d notices still wait", n)
	}
	c := signIn(t, ts.URL, made.body["user"].(map[string]any)["email"].(string), made.body["temporaryPassword"].(string))
	// The bell and the preferences are closed until the one-time password is replaced.
	for _, call := range [][2]string{{"GET", "/api/notifications"}, {"POST", "/api/notifications/read"}, {"POST", "/api/notifications/dismiss"}, {"PUT", "/api/preferences"}} {
		var body any
		if call[0] != "GET" {
			body = map[string]any{}
		}
		if got := c.write(call[0], call[1], body); got.status != 403 || got.body["code"] != "choosePassword" {
			t.Fatalf("%v before the password is chosen: %d %s", call, got.status, got.raw)
		}
	}
	if got := c.write("PUT", "/api/me/password", map[string]any{"password": "correct horse"}); got.status != 204 {
		t.Fatalf("choose: %d %s", got.status, got.raw)
	}
	bell := signIn(t, ts.URL, made.body["user"].(map[string]any)["email"].(string), "correct horse").get("/api/notifications")
	list := items(bell)
	if len(list) != 3 || bell.body["unread"] != 2.0 {
		t.Fatalf("the bell of the new account: %s", bell.raw)
	}
	for i, want := range []struct {
		entity, at float64
		unread     bool
	}{{3, 1791014400000, true}, {2, 1790928000000, true}, {1, 1790841600000, false}} {
		if list[i]["entityId"] != want.entity || list[i]["at"] != want.at || list[i]["unread"] != want.unread {
			t.Errorf("row %d: %v, want %v", i, list[i], want)
		}
	}
	// From now on a notice goes straight to the bell.
	if err := notify(s.db, id, "leave.approved", nil, "leave", 4, s.stamp()); err != nil {
		t.Fatal(err)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM notifications_waiting WHERE employee_id=?`, id); n != 0 {
		t.Errorf("%d notices wait for somebody with an account", n)
	}
}

// The stored language wins over the header in every text the server writes: a field, a problem
// with a table entry, the audit log and its search.
func TestTheStoredLanguageIsTheReaders(t *testing.T) {
	_, r := setup(t)
	english := map[string]string{"Accept-Language": "en"}
	texts := func(headers map[string]string) string {
		t.Helper()
		missing := r.hr.sendWith("GET", "/api/employees/99999", nil, "", headers)
		field := r.hr.sendWith("GET", "/api/changes?since=-1", nil, "", headers)
		log := r.hr.sendWith("GET", "/api/audit?action=auth.login&q=Kari", nil, "", headers)
		return fmt.Sprint(missing.body["message"], "|", fieldOf(field, "since"), "|", items(log)[0]["summary"], "|", missing.header.Get("Content-Language"))
	}
	const inEnglish, inNorwegian = "The employee was not found.|Must be a whole number.|Kari Moen signed in|en", "Den ansatte ble ikke funnet.|Må være et heltall.|Kari Moen logget inn|nb"
	if got := texts(english); got != inEnglish {
		t.Fatalf("nothing stored: %s", got)
	}
	if got := r.hr.write("PUT", "/api/preferences", map[string]any{"locale": "nb"}); got.status != 200 {
		t.Fatalf("store: %d %s", got.status, got.raw)
	}
	if got := texts(english); got != inNorwegian {
		t.Fatalf("Norwegian stored, English asked: %s", got)
	}
	if got := r.hr.sendWith("GET", "/api/audit?q=logget", nil, "", english); got.body["total"].(float64) == 0 {
		t.Error("the search of the log reads English to a Norwegian reader")
	}
	r.hr.write("PUT", "/api/preferences", map[string]any{"locale": "en"})
	if got := texts(map[string]string{"Accept-Language": "nb"}); got != inEnglish {
		t.Fatalf("English stored, Norwegian asked: %s", got)
	}
}

// A refusal names the permission in the reader's language, never its key.
func TestARefusalNamesThePermission(t *testing.T) {
	_, r := setup(t)
	for header, want := range map[string]string{"en": `It needs the permission "See the audit log".`, "nb": `Det krever tillatelsen «Se revisjonsloggen».`} {
		got := r.employee.sendWith("GET", "/api/audit", nil, "", map[string]string{"Accept-Language": header})
		if text := fmt.Sprint(got.body["message"]); got.status != 403 || !strings.HasSuffix(text, want) || got.body["permission"] != "audit.view" {
			t.Errorf("%s: %d %s", header, got.status, got.raw)
		}
	}
}

// Somebody who never chose has no preferences, so the client keeps the browser's.
func TestPreferencesAreNullUntilChosen(t *testing.T) {
	_, r := setup(t)
	for _, path := range []string{"/api/me", "/api/session"} {
		got := r.employee.get(path)
		if value, there := got.body["preferences"]; !there || value != nil {
			t.Errorf("%s: %v", path, value)
		}
	}
	if got := r.employee.write("PUT", "/api/preferences", map[string]any{"mode": "dark"}); got.status != 200 || len(got.body) != 1 {
		t.Fatalf("a part: %d %s", got.status, got.raw)
	}
	if got := r.employee.get("/api/me").body["preferences"].(map[string]any); len(got) != 1 || got["mode"] != "dark" {
		t.Errorf("stored: %v", got)
	}
	if got := r.manager.get("/api/me").body["preferences"]; got != nil {
		t.Errorf("another person has %v", got)
	}
}

// The numbers of the bell are in every answer about changes, also when nothing has happened since,
// so a mark in one window reaches the other.
func TestChangesCarryTheBell(t *testing.T) {
	s, r := setup(t)
	if _, err := s.db.Exec(`DELETE FROM klar_notifications`); err != nil {
		t.Fatal(err)
	}
	me := myEmployeeID(t, r.employee)
	for i := int64(1); i <= 2; i++ {
		if err := notify(s.db, me, "leave.approved", nil, "leave", i, s.stamp()); err != nil {
			t.Fatal(err)
		}
	}
	other := signIn(t, r.employee.base, "employee@people.example", "people-employee-1")
	latest := func() string {
		return fmt.Sprintf("/api/changes?since=%v", r.employee.get("/api/changes").body["latest"])
	}
	path := latest()
	first := r.employee.get(path)
	if first.body["unread"] != 2.0 || first.body["newestNotification"] == 0.0 {
		t.Fatalf("before: %s", first.raw)
	}
	newest := first.body["newestNotification"]
	if got := other.write("POST", "/api/notifications/dismiss", map[string]any{"ids": []any{newest}}); got.status != 200 {
		t.Fatalf("dismiss: %d %s", got.status, got.raw)
	}
	after := r.employee.get(path)
	if after.body["unread"] != 1.0 || after.body["newestNotification"] == newest || len(after.body["entities"].([]any)) != 0 {
		t.Errorf("after a dismissal elsewhere: %s", after.raw)
	}
	// Preferences and views are nobody else's business: no page asks again for them.
	r.employee.write("PUT", "/api/preferences", map[string]any{"mode": "dark"})
	r.employee.write("PUT", "/api/saved-views?list=leave", []any{map[string]any{"name": "Mine"}})
	if got := r.employee.get(path); len(got.body["entities"].([]any)) != 0 || got.body["latest"] == after.body["latest"] {
		t.Errorf("after preferences and views: %s", got.raw)
	}
}

func TestPersonalWritesInTheLog(t *testing.T) {
	_, r := setup(t)
	r.employee.write("PUT", "/api/preferences", map[string]any{"mode": "dark"})
	r.employee.write("PUT", "/api/preferences", map[string]any{"mode": "dark"}) // changes nothing
	r.employee.write("PUT", "/api/saved-views?list=directory", []any{map[string]any{"name": "Mine"}})
	nb := map[string]string{"Accept-Language": "nb"}
	for action, want := range map[string][2]string{
		"preferences.update": {"Preferences changed", "Endret innstillinger"},
		"savedViews.update":  {"Saved views changed: directory", "Endret lagrede visninger: ansatte"},
	} {
		entity := strings.TrimSuffix(action, ".update")
		path := "/api/audit?action=" + action + "&entity=" + entity
		en, no := items(r.hr.get(path)), items(r.hr.sendWith("GET", path, nil, "", nb))
		if len(en) != 1 || en[0]["summary"] != want[0] || no[0]["summary"] != want[1] || en[0]["actor"] != "Maja Lunde" {
			t.Errorf("%s: %v %v", action, en, no)
		}
	}
}
