package main

import (
	"encoding/json"
	"path/filepath"
	"testing"
)

// TestNotificationsOwnOnly: the list and the read mark touch only the signed-in user's rows; an
// exception opens a notification for the dispatchers of its depot and nobody else.
func TestNotificationsOwnOnly(t *testing.T) {
	app := newServer(t)
	dana, bjorn := app.dispatcher(), app.as("bjorn@fleet.test", "fleet-dispatcher-2")
	danaID := app.one("SELECT id FROM users WHERE email='dana@fleet.test'")
	bjornID := app.one("SELECT id FROM users WHERE email='bjorn@fleet.test'")

	list := dana.get("/api/notifications")
	expect(t, list, 200)
	items := list.body["items"].([]any)
	if len(items) == 0 || num(list.body["unread"]) < 3 {
		t.Fatalf("Dana's list: %d items, %v unread", len(items), list.body["unread"])
	}
	for _, it := range items {
		id := int64(it.(map[string]any)["id"].(float64))
		if owner := app.one("SELECT user_id FROM klar_notifications WHERE id=?", id); owner != danaID {
			t.Fatalf("notification %d belongs to user %d", id, owner)
		}
	}
	// Bjørn marks Dana's ids: nothing changes for Dana
	first := int64(items[0].(map[string]any)["id"].(float64))
	app.store.db.Exec("UPDATE klar_notifications SET read_at=NULL WHERE id=?", first)
	unread := app.one("SELECT COUNT(*) FROM klar_notifications WHERE user_id=? AND read_at IS NULL", danaID)
	expect(t, bjorn.write("POST", "/api/notifications/read", map[string]any{"ids": []int64{first}}), 200)
	if app.one("SELECT COUNT(*) FROM klar_notifications WHERE user_id=? AND read_at IS NULL", danaID) != unread {
		t.Fatal("Bjørn marked Dana's notification")
	}
	r := dana.write("POST", "/api/notifications/read", map[string]any{"ids": []int64{first}})
	expect(t, r, 200)
	if num(r.body["unread"]) != unread-1 {
		t.Fatalf("unread after one read: %v, want %d", r.body["unread"], unread-1)
	}
	expect(t, bjorn.write("POST", "/api/notifications/dismiss", map[string]any{"ids": []int64{first}}), 200)
	if app.one("SELECT COUNT(*) FROM klar_notifications WHERE id=? AND dismissed_at IS NULL", first) != 1 {
		t.Fatal("Bjørn dismissed Dana's notification")
	}
	r = dana.write("POST", "/api/notifications/dismiss", map[string]any{"ids": []int64{first}})
	expect(t, r, 200)
	if left := r.body["items"].([]any); len(left) != len(items)-1 {
		t.Fatalf("%d are left after one of %d was dismissed", len(left), len(items))
	}
	var ids []int64
	for _, it := range items {
		ids = append(ids, num(it.(map[string]any)["id"]))
	}
	expect(t, dana.write("POST", "/api/notifications/read", map[string]any{"ids": ids}), 200)
	if app.one("SELECT COUNT(*) FROM klar_notifications WHERE user_id=? AND read_at IS NULL", danaID) != 0 {
		t.Fatal("the ids of the whole list did not mark everything read")
	}
	if app.client().get("/api/notifications").status != 401 {
		t.Fatal("signed out may list")
	}

	// an exception at OSL: Dana (OSL, KRS) is told, Bjørn (BGO, SVG) is not
	danaBefore := app.one("SELECT COUNT(*) FROM klar_notifications WHERE user_id=?", danaID)
	bjornBefore := app.one("SELECT COUNT(*) FROM klar_notifications WHERE user_id=?", bjornID)
	route := app.one("SELECT r.id FROM routes r JOIN depots d ON d.id=r.depot_id WHERE d.code='OSL' AND r.status='published' LIMIT 1")
	if _, opened, err := openException(app.store.db, "vehicleBreakdown", excRefs{RouteID: route}, testNow); err != nil || !opened {
		t.Fatalf("open exception: %v %v", opened, err)
	}
	if app.one("SELECT COUNT(*) FROM klar_notifications WHERE user_id=?", danaID) != danaBefore+1 {
		t.Error("Dana was not told")
	}
	if app.one("SELECT COUNT(*) FROM klar_notifications WHERE user_id=?", bjornID) != bjornBefore {
		t.Error("Bjørn was told about another depot")
	}
	// the same event again does not stack up while the first notice is unread
	again := func() int64 {
		if err := notifyUsers(app.store.db, []int64{danaID}, notifyImport, "import", 99, map[string]any{"file": "a.csv", "orders": 2}, testNow); err != nil {
			t.Fatal(err)
		}
		return app.one("SELECT COUNT(*) FROM klar_notifications WHERE user_id=? AND kind='import' AND entity_id=99", danaID)
	}
	if again() != 1 || again() != 1 {
		t.Error("an unread notice was repeated")
	}
	app.exec("UPDATE klar_notifications SET read_at='x' WHERE entity='import'")
	if again() != 2 {
		t.Error("a new event after the first was read was not told")
	}
}

// The seed writes the notices from the oldest on: the id is the order of the inbox.
func TestSeededNotificationsAreInOrder(t *testing.T) {
	app := newServer(t)
	if n := app.one("SELECT COUNT(*) FROM klar_notifications"); n < 12 {
		t.Fatalf("%d seeded notifications", n)
	}
	if n := app.one("SELECT COUNT(*) FROM klar_notifications a JOIN klar_notifications b ON b.id>a.id AND b.at<a.at"); n != 0 {
		t.Errorf("%d pairs are out of order", n)
	}
	items := app.dispatcher().get("/api/notifications").body["items"].([]any)
	for _, it := range items {
		n := it.(map[string]any)
		params := n["params"].(map[string]any)
		if n["kind"] == "exception" && (params["number"] == "" || params["code"] == "" || params["body"] != nil) {
			t.Errorf("the params of a new notice: %v", params)
		}
	}
}

// The poll says when to ask for the inbox: both numbers are in every answer, also when nothing was
// written since, and a mark in another session changes them.
func TestChangesFollowTheInbox(t *testing.T) {
	app := newServer(t)
	dana, elsewhere := app.dispatcher(), app.dispatcher()
	danaID := app.one("SELECT id FROM users WHERE email='dana@fleet.test'")
	poll := func(query string) (int64, int64) {
		t.Helper()
		r := dana.get("/api/changes" + query)
		if r.status != 200 || r.body["unread"] == nil || r.body["newestNotification"] == nil {
			t.Fatalf("changes%s: %d %s", query, r.status, r.raw)
		}
		return num(r.body["unread"]), num(r.body["newestNotification"])
	}
	since := func() string { return "?since=" + itoa(app.one("SELECT MAX(id) FROM klar_audit")) }
	before, _ := poll("")
	if err := notifyUsers(app.store.db, []int64{danaID}, notifyImport, "import", 99, map[string]any{"file": "a.csv", "orders": 2}, testNow); err != nil {
		t.Fatal(err)
	}
	unread, newest := poll(since())
	if unread != before+1 || newest != app.one("SELECT MAX(id) FROM klar_notifications WHERE user_id=?", danaID) {
		t.Fatalf("after a new notice: %d %d", unread, newest)
	}
	expect(t, elsewhere.write("POST", "/api/notifications/read", map[string]any{"ids": []int64{newest}}), 200)
	if n, same := poll(since()); n != before || same != newest {
		t.Errorf("after a mark in another session: %d %d", n, same)
	}
	expect(t, elsewhere.write("POST", "/api/notifications/dismiss", map[string]any{"ids": []int64{newest}}), 200)
	if n, older := poll("?since=0"); n != before || older >= newest {
		t.Errorf("after a dismissal: %d %d", n, older)
	}
}

// Migration 12 moves what each person keeps into klar-go's tables: everything a client could read,
// the interface text of a person without preferences too, and every notice, in the order they came.
func TestMigration12MovesPreferencesViewsAndNotifications(t *testing.T) {
	path := filepath.Join(t.TempDir(), "v11.sqlite")
	old := openUpTo(t, path, 11)
	exec := func(query string, args ...any) {
		t.Helper()
		if _, err := old.DB().Exec(query, args...); err != nil {
			t.Fatalf("%s: %v", query, err)
		}
	}
	for id := 1; id <= 4; id++ {
		exec("INSERT INTO users(id,email,name,role,password,created_at) VALUES(?,?,'P','dispatcher',?,'x')", id, itoa(int64(id))+"@fleet.test", hashPassword("migrate-pass"))
	}
	exec(`INSERT INTO preferences(user_id,json,ui) VALUES(1,'{"locale":"nb","mode":"dark","density":"compact"}','{"depot":2}'),(2,'{"locale":',''),(3,'{}','only ui'),(4,'["nb"]','')`)
	const mine = `[{"v":1,"name":"Late","rule":{}}]`
	// The old client skipped the elements it could not read, one by one.
	const mixed = `[{"name":"no rule"},{"v":1,"name":"First","rule":{"type":"group"}},7,"text",null,{"v":2,"name":"Newer","rule":{}},{"name":" ","rule":{}},{"name":"Second","rule":{"type":"group"},"note":"æ \"q\""}]`
	const kept = `[{"v":1,"name":"First","rule":{"type":"group"}},{"name":"Second","rule":{"type":"group"},"note":"æ \"q\""}]`
	exec("INSERT INTO saved_views(user_id,list,json,updated_at) VALUES(1,'orders',?,''),(1,'routes','[]',''),(1,'exceptions','[{',''),(2,'orders','null',''),(3,'orders',?,'')", mine, mixed)
	exec(`INSERT INTO notifications(id,user_id,kind,entity,entity_id,title,body,at,read_at) VALUES
		(3,1,'exception','exception',12,'E-1012 damaged','NF-1','2026-12-05T08:00:00Z',NULL),
		(5,1,'route','route',4,'Route OSL-1 is published','You have a new run sheet','2026-12-01T08:00:00Z','2026-12-01T09:00:00Z'),
		(6,1,'workOrder','workOrder',7,'Work order due: WO-7 "Brakes"','','2026-12-03T08:00:00Z',NULL),
		(9,2,'import','import',1,'Import a.csv is committed','2 orders','2026-12-02T08:00:00Z',NULL)`)
	old.Close()

	app := startApp(t, path, false)
	one, two, three := app.as("1@fleet.test", "migrate-pass"), app.as("2@fleet.test", "migrate-pass"), app.as("3@fleet.test", "migrate-pass")
	s := one.get("/api/session")
	if p, _ := s.body["preferences"].(map[string]any); p["locale"] != "nb" || p["density"] != "compact" || s.body["ui"] != `{"depot":2}` {
		t.Errorf("the first person: %s", s.raw)
	}
	if s = two.get("/api/session"); s.body["preferences"] != nil || s.body["ui"] != "" {
		t.Errorf("a broken row: %s", s.raw)
	}
	if s = three.get("/api/session"); s.body["preferences"] != nil || s.body["ui"] != "only ui" {
		t.Errorf("a person with only the interface text: %s", s.raw)
	}
	if n := app.count("klar_preferences"); n != 1 {
		t.Errorf("%d rows of preferences, want the one that could be read", n)
	}

	for list, want := range map[string]string{"orders": mine, "routes": "[]", "exceptions": "null"} {
		if got, _ := json.Marshal(one.get("/api/saved-views/" + list).body["views"]); string(got) != want && list != "orders" {
			t.Errorf("%s: %s", list, got)
		}
	}
	if app.one("SELECT COUNT(*) FROM klar_saved_views WHERE user_id=3 AND list='orders' AND views=?", kept) != 1 {
		t.Error("a list with elements nobody could read has not kept the others in their order")
	}
	if app.one("SELECT COUNT(*) FROM klar_saved_views WHERE user_id=1 AND list='orders' AND views=?", mine) != 1 || two.get("/api/saved-views/orders").body["views"] != nil {
		t.Error("the views of the orders are not as they were")
	}

	inbox := one.get("/api/notifications")
	items := inbox.body["items"].([]any)
	if len(items) != 3 || num(inbox.body["unread"]) != 2 {
		t.Fatalf("the inbox: %s", inbox.raw)
	}
	for i, want := range []struct {
		kind, title string
		entity      int64
		unread      bool
	}{{"exception", "E-1012 damaged", 12, true}, {"workOrder", `Work order due: WO-7 "Brakes"`, 7, true}, {"route", "Route OSL-1 is published", 4, false}} {
		got := items[i].(map[string]any)
		params := got["params"].(map[string]any)
		if got["kind"] != want.kind || params["title"] != want.title || params["body"] == nil || got["entity"] != want.kind || num(got["entityId"]) != want.entity || got["unread"] != want.unread {
			t.Errorf("notice %d is %v", i, got)
		}
	}
	if got := two.get("/api/notifications").body["items"].([]any); len(got) != 1 {
		t.Errorf("the other person: %v", got)
	}
	if n := app.one("SELECT COUNT(*) FROM sqlite_master WHERE name IN ('preferences','saved_views','notifications')"); n != 0 {
		t.Errorf("%d old tables are left", n)
	}
}
