package main

import (
	"path/filepath"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Migration 20 moves what each person keeps into klar-go's tables: everything a client could read,
// and every notice, in the order of their times, with its organisation and what was read.
func TestMigration20MovesPreferencesViewsAndNotifications(t *testing.T) {
	path := filepath.Join(t.TempDir(), "v19.sqlite")
	old, err := klar.Open(klar.Config[*User]{Name: "console", Database: path, Migrations: migrations[:19], LoadUser: loadUser, Credentials: credentials,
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
	for i, d := range demoAccounts[:4] {
		exec(`INSERT INTO users(id,kind,staff_role,email,name,password_hash,active,created_at) VALUES(?,'staff',?,?,?,?,1,'2026-01-01T00:00:00Z')`, i+1, d.Role, d.Email, d.Name, klar.HashPassword(d.Password))
	}
	exec(`INSERT INTO preferences(user_id,json) VALUES(1,'{"locale":"nb","mode":"dark"}'),(2,'{"locale":'),(3,'{}'),(4,'["nb"]')`)
	const mine = `[{"name":"Overdue NO","rule":{"all":[]}}]`
	exec(`INSERT INTO saved_views(user_id,list,json) VALUES(1,'tenants',?),(1,'deliveries','[{'),(2,'tenants','[]'),(2,'deliveries','null'),(3,'invoices',?)`, mine, mine)
	// The seed wrote the newest first, so the ids do not follow the times.
	exec(`INSERT INTO notifications(id,user_id,kind,params,entity,entity_id,tenant_id,at,read_at) VALUES
 (1,1,'quotaReached','{"name":"API calls","reason":"80"}','tenant',7,7,'2026-12-05T08:00:00Z',NULL),
 (2,1,'invitationAccepted','{"name":"Kari"}','',NULL,NULL,'2026-12-04T08:00:00Z','2026-12-04T09:00:00Z'),
 (3,1,'keyExpiring','{"name":','apiKey',12,7,'2026-12-03T08:00:00Z',NULL),
 (4,1,'keyExpiring','[1]','apiKey',13,NULL,'2026-12-03T08:00:00Z',NULL),
 (9,2,'invitationAccepted','{}','',NULL,NULL,'2026-12-01T08:00:00Z',NULL)`)
	if err := old.Close(); err != nil {
		t.Fatal(err)
	}

	ts := serverOn(t, path, testConfig(true))
	clients := []*client{}
	for i, d := range demoAccounts[:4] {
		c := ts.as(d.Email)
		clients = append(clients, c)
		prefs, _ := c.get("/api/session").obj(t)["preferences"].(map[string]any)
		if i == 0 && (len(prefs) != 2 || prefs["locale"] != "nb" || prefs["mode"] != "dark") || i > 0 && prefs != nil {
			t.Errorf("%s: preferences %v", d.Email, prefs)
		}
	}
	if n := ts.count("klar_preferences"); n != 1 {
		t.Errorf("%d rows of preferences, want the one that could be read", n)
	}

	views := func(c *client, list string) any { return c.get("/api/saved-views/" + list).obj(t)["views"] }
	if got, _ := views(clients[0], "tenants").([]any); len(got) != 1 || got[0].(map[string]any)["name"] != "Overdue NO" {
		t.Errorf("tenants: %v", got)
	}
	if got, saved := views(clients[1], "tenants").([]any); !saved || len(got) != 0 {
		t.Errorf("a list saved empty is %v", got)
	}
	if a, b := views(clients[0], "deliveries"), views(clients[1], "deliveries"); a != nil || b != nil {
		t.Errorf("rows nobody could read are %v and %v", a, b)
	}
	// No page reads the views of that list, but the row is not lost.
	if n := ts.one(`SELECT COUNT(*) FROM klar_saved_views WHERE user_id=3 AND list='invoices' AND views=?`, mine); n != 1 {
		t.Errorf("%d rows for the unknown list", n)
	}

	inbox := clients[0].get("/api/notifications")
	items := inbox.items(t)
	if len(items) != 4 || inbox.obj(t)["unread"] != 3.0 {
		t.Fatalf("the inbox: %s", inbox.body)
	}
	for i, want := range []struct {
		kind     string
		entityID float64
		unread   bool
		params   int
	}{{"quotaReached", 7, true, 3}, {"invitationAccepted", 0, false, 1}, {"keyExpiring", 13, true, 0}, {"keyExpiring", 12, true, 1}} {
		params, _ := items[i]["params"].(map[string]any)
		if items[i]["kind"] != want.kind || items[i]["entityId"] != want.entityID || items[i]["unread"] != want.unread || len(params) != want.params {
			t.Errorf("row %d is %v, want %+v", i, items[i], want)
		}
	}
	newest := items[0]["params"].(map[string]any)
	if newest["tenantId"] != 7.0 || newest["reason"] != "80" || items[0]["at"] != float64(time.Date(2026, 12, 5, 8, 0, 0, 0, time.UTC).UnixMilli()) {
		t.Errorf("the newest: %v", items[0])
	}
	if got := clients[1].get("/api/notifications").items(t); len(got) != 1 {
		t.Errorf("the other person: %v", got)
	}
	if n := ts.one(`SELECT COUNT(*) FROM sqlite_master WHERE name IN ('preferences','saved_views','notifications')`); n != 0 {
		t.Errorf("%d old tables are left", n)
	}
}
