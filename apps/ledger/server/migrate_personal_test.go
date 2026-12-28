package main

import (
	"path/filepath"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Migration 29 moves what each person keeps into klar-go's tables: everything a client could read,
// and every notice, with what was read and dismissed.
func TestMigration29MovesPreferencesViewsAndNotifications(t *testing.T) {
	path := filepath.Join(t.TempDir(), "v28.sqlite")
	old, err := klar.Open(klar.Config[*User]{Name: "ledger", Database: path, Migrations: migrations[:28], LoadUser: loadUserByID, Credentials: credentials,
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
	for id, email := range []string{"", "one@ledger.example", "two@ledger.example", "three@ledger.example", "four@ledger.example"} {
		if id > 0 {
			exec(`INSERT INTO users(id,email,name,role,password) VALUES(?,?,?,'accountant',?)`, id, email, email, hashPassword("migrate-pass"))
		}
	}
	exec(`INSERT INTO preferences(user_id,json) VALUES(1,'{"locale":"nb","mode":"dark"}'),(2,'{"locale":'),(3,'{}'),(4,'["nb"]')`)
	const mine = `[{"name":"Overdue NO","rule":{"all":[]}}]`
	exec(`INSERT INTO saved_views(user_id,list,json,updated_at) VALUES(1,'customers',?,''),(1,'invoices',?,''),(1,'bills','[]',''),(1,'journal','[{',''),(2,'customers','null','')`, mine, mine)
	exec(`INSERT INTO notifications(id,user_id,at,kind,title_code,params_json,entity,entity_id,read_at,dismissed_at) VALUES
 (3,1,'2026-12-01T08:00:00Z','bill.rejected','bill.rejected','{"number":"BL-1","amount":12500}','bill',12,NULL,NULL),
 (5,1,'2026-12-02T08:00:00Z','vat.filed','vat.filed','{"term":"T5"}','vat_return',2,'2026-12-02T09:00:00Z',NULL),
 (6,1,'2026-12-03T08:00:00Z','vat.filed','vat.filed','{"term":"T4"}','vat_return',1,NULL,'2026-12-03T09:00:00Z'),
 (9,1,'2026-12-04T08:00:00Z','invoice.paid','invoice.paid','{"number"','invoice',4,NULL,NULL),
 (10,2,'2026-12-05T08:00:00Z','invoice.paid','invoice.paid','{"number":"INV-2"}','invoice',5,NULL,NULL)`)
	if err := old.Close(); err != nil {
		t.Fatal(err)
	}

	srv, err := newServer(path, t.TempDir(), false)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.app.Close()
	srv.now = func() time.Time { return testToday }
	h := &harness{t: t, store: srv.store, server: srv, path: path, tokens: map[string]string{}}

	for email, locale := range map[string]string{"one@ledger.example": "nb", "two@ledger.example": "", "three@ledger.example": "", "four@ledger.example": ""} {
		r := h.login(email, "migrate-pass")
		if r.status != 200 || r.str("preferences", "locale") != locale || (locale == "") != (r.body["preferences"] == nil) {
			t.Errorf("%s: %d %v", email, r.status, r.body)
		}
	}
	one, two := h.tokens["one@ledger.example"], h.tokens["two@ledger.example"]
	if n := h.count(`SELECT COUNT(*) FROM klar_preferences`); n != 1 {
		t.Errorf("%d rows of preferences, want the one that could be read", n)
	}

	views := func(token, list string) any {
		return h.call(token, "GET", "/api/saved-views/"+list, nil, "").body["views"]
	}
	if got, _ := views(one, "customers").([]any); len(got) != 1 || got[0].(map[string]any)["name"] != "Overdue NO" {
		t.Errorf("customers: %v", got)
	}
	if got, saved := views(one, "bills").([]any); !saved || len(got) != 0 {
		t.Errorf("a list saved empty is %v", got)
	}
	if got := views(one, "journal"); got != nil {
		t.Errorf("a broken row is %v", got)
	}
	if got := views(two, "customers"); got != nil {
		t.Errorf("a row of null is %v", got)
	}
	// No client reads the views of the invoices, but the row is not lost.
	if n := h.count(`SELECT COUNT(*) FROM klar_saved_views WHERE user_id=1 AND list='invoices' AND views=?`, mine); n != 1 {
		t.Errorf("%d rows for the invoices", n)
	}

	inbox := h.call(one, "GET", "/api/notifications", nil, "")
	items := inbox.items()
	if len(items) != 3 || inbox.num("unread") != 2 {
		t.Fatalf("the inbox: %v", inbox.body)
	}
	for i, want := range []struct {
		id     float64
		unread bool
	}{{9, true}, {5, false}, {3, true}} {
		if items[i]["id"] != want.id || items[i]["unread"] != want.unread {
			t.Errorf("row %d is %v, want %v", i, items[i], want)
		}
	}
	if params, _ := items[0]["params"].(map[string]any); params == nil || len(params) != 0 {
		t.Errorf("broken params are %v", items[0]["params"])
	}
	oldest := items[2]
	params, _ := oldest["params"].(map[string]any)
	if oldest["kind"] != "bill.rejected" || oldest["entity"] != "bill" || oldest["entityId"] != 12.0 || oldest["at"] != float64(parseDay("2026-12-01").Add(8*time.Hour).UnixMilli()) ||
		params["number"] != "BL-1" || params["amount"] != 12500.0 {
		t.Errorf("the oldest: %v", oldest)
	}
	if n := h.count(`SELECT COUNT(*) FROM klar_notifications WHERE id=6 AND dismissed_at='2026-12-03T09:00:00Z'`); n != 1 {
		t.Error("the dismissed notice is gone")
	}
	if got := h.call(two, "GET", "/api/notifications", nil, ""); len(got.items()) != 1 {
		t.Errorf("the other person: %v", got.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM sqlite_master WHERE name IN ('preferences','saved_views','notifications')`); n != 0 {
		t.Errorf("%d old tables are left", n)
	}
}
