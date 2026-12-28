package main

import (
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"testing"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Migration 32 moves the preferences into klar-go's table: every row that a client could read. A
// person without one is asked nothing and gets null, so the browser's choice holds.
func TestMigration32MovesPreferences(t *testing.T) {
	t.Parallel()
	path := filepath.Join(t.TempDir(), "v31.sqlite")
	old, err := klar.Open(klar.Config[*User]{Name: "helpdesk", Database: path, Migrations: migrations[:31], LoadUser: loadUser, Credentials: credentials,
		Session: func(c *klar.Ctx[*User]) (any, error) { return c.User, nil }})
	if err != nil {
		t.Fatal(err)
	}
	exec := func(query string, args ...any) {
		t.Helper()
		if _, err := old.DB().Exec(query, args...); err != nil {
			t.Fatal(err)
		}
	}
	for id := 1; id <= 6; id++ {
		exec(`INSERT INTO users(id,email,name,role,role_name,password_hash,created_at) VALUES(?,?,?,'agent','agent',?,'2026-01-01T00:00:00Z')`,
			id, fmt.Sprintf("p%d@old.no", id), fmt.Sprintf("Person %d", id), klar.HashPassword("migrate-pass"))
	}
	exec(`INSERT INTO preferences(user_id,json) VALUES(1,'{"locale":"nb","mode":"dark","density":"compact"}'),(2,'{"locale":'),(3,'{}'),(4,'["nb"]'),(5,'{"mode":"light","colour":"red"}')`)
	// What stands beside the preferences must still be there afterwards.
	exec(`INSERT INTO notifications(user_id,kind,title,body,at) VALUES(1,'assigned','Mine','','2026-01-02T00:00:00Z')`)
	exec(`INSERT INTO saved_views(owner_id,name,key,params,created_at) VALUES(1,'Mine','v-old','status=open','2026-01-02T00:00:00Z')`)
	exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary) VALUES('2026-01-02T00:00:00Z',1,'Person 1','user.preferences','user',1,'nb dark compact')`)
	if err := old.Close(); err != nil {
		t.Fatal(err)
	}

	s, err := newServer(path, realClock, false, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer s.app.Close()
	number := func(query string) int {
		t.Helper()
		var n int
		if err := s.store.db.QueryRow(query).Scan(&n); err != nil {
			t.Fatalf("%s: %v", query, err)
		}
		return n
	}
	for query, want := range map[string]int{
		`SELECT COUNT(*) FROM klar_preferences`:                           2,
		`SELECT COUNT(*) FROM sqlite_master WHERE name='preferences'`:     0,
		`SELECT COUNT(*) FROM users`:                                      6,
		`SELECT COUNT(*) FROM notifications WHERE title='Mine'`:           1,
		`SELECT COUNT(*) FROM saved_views WHERE key='v-old'`:              1,
		`SELECT COUNT(*) FROM klar_audit WHERE action='user.preferences'`: 1,
		`SELECT COUNT(*) FROM schema_migrations WHERE version=32`:         1,
	} {
		if n := number(query); n != want {
			t.Errorf("%s: %d, want %d", query, n, want)
		}
	}
	// What each person gets: their own choice, or null.
	ts := httptest.NewServer(s)
	defer ts.Close()
	e := &env{t: t, store: s.store, ts: ts, s: s}
	for id, want := range map[int]string{
		1: `map[density:compact locale:nb mode:dark]`, 2: `map[]`, 3: `map[]`, 4: `map[]`, 5: `map[mode:light]`, 6: `map[]`,
	} {
		var session struct{ Preferences map[string]string }
		if status := e.as(fmt.Sprintf("p%d@old.no", id), "migrate-pass").get("/api/session", &session); status != 200 {
			t.Fatalf("person %d: %d", id, status)
		}
		if got := fmt.Sprint(session.Preferences); got != want || (want == `map[]`) != (session.Preferences == nil) {
			t.Errorf("person %d has %s, want %s", id, got, want)
		}
	}
}

// Preferences are one person's own: null until the first choice, then a part at a time, and the
// language of a refusal follows them, whatever the browser asks for.
func TestPreferences(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, lead := e.agent(), e.lead()
	chosen := func(c *client) map[string]string {
		t.Helper()
		var session struct{ Preferences map[string]string }
		if status := c.get("/api/session", &session); status != 200 {
			t.Fatalf("session: %d", status)
		}
		return session.Preferences
	}
	if p := chosen(agent); p != nil {
		t.Fatalf("nothing chosen yet: %v", p)
	}
	save := func(body map[string]any, want int) []byte {
		t.Helper()
		status, out := agent.write("PUT", "/api/preferences", body)
		if status != want {
			t.Fatalf("%v: %d %s", body, status, out)
		}
		return out
	}
	save(map[string]any{"locale": "nb"}, 200)
	save(map[string]any{"mode": "dark"}, 200)
	if got := fmt.Sprint(chosen(agent)); got != "map[locale:nb mode:dark]" {
		t.Fatalf("two parts became %s", got)
	}
	if p := chosen(lead); p != nil {
		t.Fatalf("somebody else's: %v", p)
	}
	if fields := fieldsOf(t, save(map[string]any{"density": "tiny"}, 422)); fields["density"] != "Velg en av: compact, normal, comfortable." {
		t.Fatalf("a wrong value: %v", fields)
	}
	save(map[string]any{"theme": "x"}, 400)
	// Nothing changed is no line in the log.
	before := count(t, e, `SELECT COUNT(*) FROM klar_audit`)
	save(map[string]any{"mode": "dark"}, 200)
	if n := count(t, e, `SELECT COUNT(*) FROM klar_audit`); n != before {
		t.Fatalf("the same choice again wrote %d audit rows", n-before)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='preferences.update' AND entity='preferences'`); n != 2 {
		t.Fatalf("%d audit rows, want 2", n)
	}
	h := jsonHeaders("stored-language")
	h["Accept-Language"] = "en-GB,en;q=0.9"
	if _, out := agent.raw("POST", "/api/views", []byte(`{"name":"","params":""}`), h); fieldsOf(t, out)["name"] != "Navnet må være 1 til 60 tegn." {
		t.Fatalf("the refusal is not in the stored language: %s", out)
	}
}
