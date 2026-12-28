package main

import (
	"path/filepath"
	"testing"
	"time"

	"klar-pulse/public"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Migration 15 moves what each person keeps into klar-go's tables: everything a client could read, and
// every notice with its finished sentence and with what was read and dismissed. The seed's shared views,
// which belonged to nobody, are left out.
func TestMigration15MovesPreferencesViewsAndNotifications(t *testing.T) {
	t.Parallel()
	path := filepath.Join(t.TempDir(), "v14.sqlite")
	old, err := klar.Open(klar.Config[*User]{Name: "pulse", Database: path, Migrations: migrations[:14], LoadUser: loadUser, Credentials: credentials,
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
	// The tables checked their JSON, so broken text needs the check off; it is one connection's setting.
	old.DB().SetMaxOpenConns(1)
	exec(`PRAGMA ignore_check_constraints=ON`)
	for i, email := range []string{"one@pulse.example", "two@pulse.example", "three@pulse.example", "four@pulse.example"} {
		exec(`INSERT INTO users(id,email,name,role,password_hash,created_at) VALUES(?,?,?,'engineer',?,'2026-01-01T00:00:00Z')`, i+1, email, email, klar.HashPassword("migrate-pass"))
	}
	exec(`INSERT INTO preferences(user_id,json) VALUES(1,'{"locale":"nb","mode":"dark","density":"compact"}'),(2,'{"locale":'),(3,'{}'),(4,'["nb"]')`)
	const mine = `[{"v":1,"name":"Mine","rule":{"type":"group","combinator":"all","not":false,"children":[]}}]`
	// The old client skipped the elements it could not read, one by one.
	const mixed = `[{"name":"no rule"},{"v":1,"name":"First","rule":{"type":"group"}},7,"text",null,{"v":2,"name":"Newer","rule":{}},{"name":" ","rule":{}},{"name":"Second","rule":{"type":"group"},"note":"æ \"q\""}]`
	const kept = `[{"v":1,"name":"First","rule":{"type":"group"}},{"name":"Second","rule":{"type":"group"},"note":"æ \"q\""}]`
	exec(`INSERT INTO saved_views(user_id,list,json,updated_at) VALUES(NULL,'logs','[{"name":"Errors and fatal","locked":true}]',''),(NULL,'incidents','[]',''),
 (1,'logs',?,''),(1,'deploys','[]',''),(1,'incidents','[{',''),(2,'logs','null',''),(3,'logs',?,'')`, mine, mixed)
	// 7 is older than 3: a part of the seed that was added later wrote it.
	exec(`INSERT INTO notifications(id,user_id,kind,title,body,entity,entity_id,at,read_at,dismissed_at) VALUES
 (3,1,'page','You are being paged: INC-1012','Checkout is slow','incident','1012','2026-12-02T08:00:00Z',NULL,NULL),
 (5,1,'error.regressed','Regressed: "quoted" title','','error','14','2026-12-03T08:00:00Z','2026-12-03T09:00:00Z',NULL),
 (6,1,'page','You are being paged: INC-1013','Gone','incident','1013','2026-12-04T08:00:00Z','2026-12-04T08:30:00Z','2026-12-04T09:00:00Z'),
 (7,1,'postmortem.review','Gjennomgang ønskes: INC-1004','Betalinger','postmortem','9','2026-12-01T08:00:00Z',NULL,NULL),
 (8,2,'page','You are being paged: INC-1012','Checkout is slow','','','2026-12-02T08:00:00Z',NULL,NULL)`)
	if err := old.Close(); err != nil {
		t.Fatal(err)
	}

	s, err := newServer(path, public.Files, false, func() time.Time { return testNow })
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.app.Close() })
	x := &testServer{t: t, s: s, store: s.store, path: path, cookies: map[string]string{}}
	signIn := func(email string) map[string]any {
		w := x.do(req{method: "POST", path: "/api/session", body: map[string]string{"email": email, "password": "migrate-pass"}, key: "-"})
		expect(t, w, 200)
		for _, c := range w.Result().Cookies() {
			if c.Name == sessionCookie {
				x.cookies[email] = c.Value
			}
		}
		return asMap(t, w)
	}
	get := func(email, path string) map[string]any {
		w := x.do(req{token: x.cookies[email], method: "GET", path: path})
		expect(t, w, 200)
		return asMap(t, w)
	}

	if prefs, _ := signIn("one@pulse.example")["preferences"].(map[string]any); prefs["locale"] != "nb" || prefs["mode"] != "dark" || prefs["density"] != "compact" {
		t.Errorf("preferences: %v", prefs)
	}
	for _, email := range []string{"two@pulse.example", "three@pulse.example", "four@pulse.example"} {
		if prefs := signIn(email)["preferences"]; prefs != nil {
			t.Errorf("%s: %v", email, prefs)
		}
	}
	if n := x.count("klar_preferences"); n != 1 {
		t.Errorf("%d rows of preferences, want the one that could be read", n)
	}

	if got, _ := get("one@pulse.example", "/api/saved-views/logs")["views"].([]any); len(got) != 1 || got[0].(map[string]any)["name"] != "Mine" {
		t.Errorf("logs: %v", got)
	}
	if got, saved := get("one@pulse.example", "/api/saved-views/deploys")["views"].([]any); !saved || len(got) != 0 {
		t.Errorf("a list saved empty is %v", got)
	}
	for email, list := range map[string]string{"one@pulse.example": "incidents", "two@pulse.example": "logs"} {
		if got := get(email, "/api/saved-views/"+list)["views"]; got != nil {
			t.Errorf("a row nobody could read is %v", got)
		}
	}
	if n := x.count("klar_saved_views"); n != 3 {
		t.Errorf("%d rows of views, want the three of a person that could be read", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM klar_saved_views WHERE user_id=1 AND list='logs' AND views=?`, mine); n != 1 {
		t.Error("a list that could be read is not as it was")
	}
	if n := x.scalar(`SELECT COUNT(*) FROM klar_saved_views WHERE user_id=3 AND list='logs' AND views=?`, kept); n != 1 {
		t.Error("a list with elements nobody could read has not kept the others in their order")
	}

	inbox := get("one@pulse.example", "/api/notifications")
	items := inbox["items"].([]any)
	if len(items) != 3 || inbox["unread"] != 2.0 {
		t.Fatalf("the inbox: %v", inbox)
	}
	for i, want := range []struct {
		kind, title, body, entity string
		entityID                  float64
		at                        string
		unread                    bool
	}{
		{"error.regressed", `Regressed: "quoted" title`, "", "error", 14, "2026-12-03T08:00:00Z", false},
		{"page", "You are being paged: INC-1012", "Checkout is slow", "incident", 1012, "2026-12-02T08:00:00Z", true},
		{"postmortem.review", "Gjennomgang ønskes: INC-1004", "Betalinger", "postmortem", 9, "2026-12-01T08:00:00Z", true},
	} {
		n := items[i].(map[string]any)
		params := n["params"].(map[string]any)
		if n["kind"] != want.kind || params["title"] != want.title || params["body"] != want.body || n["entity"] != want.entity || n["entityId"] != want.entityID || n["at"] != float64(stampMillis(want.at)) || n["unread"] != want.unread {
			t.Errorf("row %d is %v, want %+v", i, n, want)
		}
	}
	if n := x.scalar(`SELECT COUNT(*) FROM klar_notifications WHERE user_id=1 AND read_at='2026-12-04T08:30:00Z' AND dismissed_at='2026-12-04T09:00:00Z'`); n != 1 {
		t.Errorf("%d rows of the dismissed notice", n)
	}
	if other := get("two@pulse.example", "/api/notifications"); len(other["items"].([]any)) != 1 || other["items"].([]any)[0].(map[string]any)["entityId"] != 0.0 {
		t.Errorf("a notice about nothing: %v", other)
	}
	for _, table := range []string{"preferences", "saved_views", "notifications"} {
		if n := x.scalar(`SELECT COUNT(*) FROM sqlite_master WHERE name=?`, table); n != 0 {
			t.Errorf("the table %s is still there", table)
		}
	}
	checkForeignKeys(t, x)
}

func checkForeignKeys(t *testing.T, x *testServer) {
	t.Helper()
	rows, err := x.store.db.Query(`PRAGMA foreign_key_check`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	if rows.Next() {
		t.Error("the migration broke a foreign key")
	}
}
