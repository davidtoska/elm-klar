package main

import "testing"

// TestNotificationsOwnOnly: the list and the read mark touch only the signed-in user's rows; an
// exception opens a notification for the dispatchers of its depot and nobody else.
func TestNotificationsOwnOnly(t *testing.T) {
	app := newServer(t)
	dana, bjorn := app.dispatcher(), app.as("bjorn@fleet.test", "fleet-dispatcher-2")
	danaID := app.one("SELECT id FROM users WHERE email='dana@fleet.test'")
	bjornID := app.one("SELECT id FROM users WHERE email='bjorn@fleet.test'")

	list := dana.get("/api/notifications?limit=100")
	expect(t, list, 200)
	items := list.body["items"].([]any)
	if len(items) == 0 || num(list.body["unread"]) < 3 {
		t.Fatalf("Dana's list: %d items, %v unread", len(items), list.body["unread"])
	}
	for _, it := range items {
		id := int64(it.(map[string]any)["id"].(float64))
		if owner := app.one("SELECT user_id FROM notifications WHERE id=?", id); owner != danaID {
			t.Fatalf("notification %d belongs to user %d", id, owner)
		}
	}
	// Bjørn marks Dana's ids: nothing changes for Dana
	first := int64(items[0].(map[string]any)["id"].(float64))
	app.store.db.Exec("UPDATE notifications SET read_at=NULL WHERE id=?", first)
	unread := app.one("SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL", danaID)
	expect(t, bjorn.write("POST", "/api/notifications/read", map[string]any{"ids": []int64{first}}), 200)
	if app.one("SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL", danaID) != unread {
		t.Fatal("Bjørn marked Dana's notification")
	}
	r := dana.write("POST", "/api/notifications/read", map[string]any{"ids": []int64{first}})
	expect(t, r, 200)
	if num(r.body["unread"]) != unread-1 {
		t.Fatalf("unread after one read: %v, want %d", r.body["unread"], unread-1)
	}
	expect(t, dana.write("POST", "/api/notifications/read", map[string]any{"all": true}), 200)
	if app.one("SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL", danaID) != 0 {
		t.Fatal("all did not mark everything read")
	}
	if app.client().get("/api/notifications").status != 401 {
		t.Fatal("signed out may list")
	}

	// an exception at OSL: Dana (OSL, KRS) is told, Bjørn (BGO, SVG) is not
	danaBefore := app.one("SELECT COUNT(*) FROM notifications WHERE user_id=?", danaID)
	bjornBefore := app.one("SELECT COUNT(*) FROM notifications WHERE user_id=?", bjornID)
	route := app.one("SELECT r.id FROM routes r JOIN depots d ON d.id=r.depot_id WHERE d.code='OSL' AND r.status='published' LIMIT 1")
	if _, opened, err := openException(app.store.db, "vehicleBreakdown", excRefs{RouteID: route}, testNow); err != nil || !opened {
		t.Fatalf("open exception: %v %v", opened, err)
	}
	if app.one("SELECT COUNT(*) FROM notifications WHERE user_id=?", danaID) != danaBefore+1 {
		t.Error("Dana was not told")
	}
	if app.one("SELECT COUNT(*) FROM notifications WHERE user_id=?", bjornID) != bjornBefore {
		t.Error("Bjørn was told about another depot")
	}
	// the feed names the entity
	latest := num(dana.get("/api/changes").body["latest"])
	app.store.db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail) VALUES(?,1,'x','a','order',1,'s','{}')`, stamp(testNow))
	if err := notifyUsers(app.store.db, []int64{danaID}, notifyImport, "import", 99, "Import done", "", testNow); err != nil {
		t.Fatal(err)
	}
	feed := dana.get("/api/changes?since=" + itoa(latest))
	found := false
	for _, e := range feed.body["entities"].([]any) {
		found = found || e == "notification"
	}
	if !found {
		t.Errorf("the feed does not name notification: %s", feed.raw)
	}
}
