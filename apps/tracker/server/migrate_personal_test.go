package main

import (
	"fmt"
	"path/filepath"
	"testing"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Migration 16 moves the preferences into klar's table: every row that a client could read. A person
// without one gets null, so the browser's language and look hold.
func TestMigration16MovesPreferences(t *testing.T) {
	path := filepath.Join(t.TempDir(), "v15.sqlite")
	old, err := klar.Open(klar.Config[*Actor]{Name: "tracker", Database: path, Migrations: migrations[:15], LoadUser: loadUser, Credentials: credentials,
		Session: func(c *Ctx) (any, error) { return c.User, nil }})
	if err != nil {
		t.Fatal(err)
	}
	exec := func(query string, args ...any) {
		t.Helper()
		if _, err := old.DB().Exec(query, args...); err != nil {
			t.Fatal(err)
		}
	}
	exec(`INSERT INTO workspaces(id,name) VALUES(1,'Old Co')`)
	for id := 1; id <= 6; id++ {
		exec(`INSERT INTO users(id,workspace,email,name,role,password_hash) VALUES(?,1,?,?,'member',?)`, id, fmt.Sprintf("p%d@old.test", id), fmt.Sprintf("Person %d", id), hashPassword("migrate-pass"))
	}
	exec(`INSERT INTO preferences(user,json) VALUES(1,'{"locale":"nb","mode":"dark","density":"compact"}'),(2,'{"locale":'),(3,'{}'),(4,'["nb"]'),(5,'{"mode":"light","theme":"red"}')`)
	exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail) VALUES('2026-01-02T00:00:00Z',1,'Person 1','update','preferences',1,'Changed preferences','{"method":"PUT","path":"/api/preferences"}')`)
	if err := old.Close(); err != nil {
		t.Fatal(err)
	}

	srv, err := newServer(path, "", false)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.app.Close()
	a := &app{t: t, store: srv.store, h: srv}
	for query, want := range map[string]int{
		`SELECT count(*) FROM klar_preferences`:                               2,
		`SELECT count(*) FROM sqlite_master WHERE name='preferences'`:         0,
		`SELECT count(*) FROM users`:                                          6,
		`SELECT count(*) FROM klar_audit WHERE summary='Changed preferences'`: 1,
		`SELECT count(*) FROM schema_migrations WHERE version=16`:             1,
	} {
		if n := a.count(query); n != want {
			t.Errorf("%s: %d, want %d", query, n, want)
		}
	}
	for id, want := range map[int]string{
		1: `map[density:compact locale:nb mode:dark]`, 2: `<nil>`, 3: `<nil>`, 4: `<nil>`, 5: `map[mode:light]`, 6: `<nil>`,
	} {
		session := a.get(a.login(fmt.Sprintf("p%d@old.test", id), "migrate-pass"), "/api/session")
		expect(t, session, 200)
		if got := fmt.Sprint(session.obj(t)["preferences"]); got != want {
			t.Errorf("person %d has %s, want %s", id, got, want)
		}
	}
}

// Preferences are one person's own: null until the first choice, then a part at a time.
func TestPreferencesPerPerson(t *testing.T) {
	a := newApp(t, 20)
	mia, vera := a.member(), a.viewer()
	chosen := func(token string) string { return fmt.Sprint(a.get(token, "/api/session").obj(t)["preferences"]) }
	if got := chosen(mia); got != "<nil>" {
		t.Fatalf("nothing chosen yet: %s", got)
	}
	expect(t, a.send(mia, "PUT", "/api/preferences", map[string]any{"locale": "nb"}), 200)
	expect(t, a.send(mia, "PUT", "/api/preferences", map[string]any{"mode": "dark"}), 200)
	if got := chosen(mia); got != "map[locale:nb mode:dark]" {
		t.Fatalf("two parts became %s", got)
	}
	if got := chosen(vera); got != "<nil>" {
		t.Fatalf("somebody else's: %s", got)
	}
	before := a.count(`SELECT count(*) FROM klar_audit`)
	expect(t, a.send(mia, "PUT", "/api/preferences", map[string]any{"mode": "dark"}), 200)
	if n := a.count(`SELECT count(*) FROM klar_audit`); n != before {
		t.Fatalf("the same choice again wrote %d audit rows", n-before)
	}
	// The log tells the request, what changed and the sentence in the reader's language.
	r := httptestGet(a, a.admin(), "/api/audit?entity=preferences&pageSize=1", "nb")
	var list struct {
		Items []struct {
			Method, Path, Summary string
			Detail                struct{ Changes []klar.Change }
		}
		Total int
	}
	r.into(t, &list)
	if list.Total != 2 || list.Items[0].Method != "PUT" || list.Items[0].Path != "/api/preferences" || list.Items[0].Summary != "Endret innstillinger" ||
		fmt.Sprint(list.Items[0].Detail.Changes) != "[{mode  dark}]" {
		t.Fatalf("the log: %s", r.Raw)
	}
}
