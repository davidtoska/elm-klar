package main

import (
	"fmt"
	"strings"
	"testing"
)

func (a *testApp) note(c *client, entity string, id int64, body string) reply {
	return c.write("POST", "/api/notes", map[string]any{"entity": entity, "id": id, "body": body})
}

// A note on an exception tells the person it is assigned to; the writer is not told of the own one.
func TestNoteNotifiesAssignee(t *testing.T) {
	app := newServer(t)
	dana, mats := app.dispatcher(), app.manager()
	danaID := app.one("SELECT id FROM users WHERE email='dana@fleet.test'")
	route := app.one("SELECT r.id FROM routes r JOIN depots d ON d.id=r.depot_id WHERE d.code='OSL' AND r.status='published' LIMIT 1")
	id, _, err := openException(app.store.db, "vehicleBreakdown", excRefs{RouteID: route}, testNow)
	if err != nil {
		t.Fatal(err)
	}
	told := func() int64 {
		return app.one("SELECT COUNT(*) FROM klar_notifications WHERE user_id=? AND kind='note' AND entity='exception' AND entity_id=?", danaID, id)
	}
	expect(t, app.note(mats, "exception", id, "Nobody has it yet"), 201)
	if told() != 0 {
		t.Fatal("told about an exception that is not hers")
	}
	expect(t, dana.write("POST", fmt.Sprintf("/api/exceptions/%d/acknowledge", id), map[string]any{"version": app.exceptionVersion(id)}), 200)
	expect(t, app.note(dana, "exception", id, "I am on it"), 201)
	if told() != 0 {
		t.Fatal("told about the own note")
	}
	r := app.note(mats, "exception", id, "  The tow truck comes at **14:00**.\n")
	expect(t, r, 201)
	if told() != 1 {
		t.Fatal("the assignee was not told")
	}
	items := r.body["items"].([]any)
	last := items[len(items)-1].(map[string]any)
	if len(items) != 3 || last["body"] != "The tow truck comes at **14:00**." || last["author"] != "Mats Manager" {
		t.Fatalf("notes %v", items)
	}
	if app.one("SELECT COUNT(*) FROM klar_audit WHERE action='exception.note' AND entity='exception' AND entity_id=?", id) != 3 {
		t.Error("the audit log has not the three notes")
	}
	first := num(items[0].(map[string]any)["id"])
	reply := func(entity string, record int64) reply {
		return mats.write("POST", "/api/notes", map[string]any{"entity": entity, "id": record, "body": "Dana has it now", "replyTo": first})
	}
	expect(t, reply("order", app.one("SELECT id FROM orders LIMIT 1")), 422)
	r = reply("exception", id)
	expect(t, r, 201)
	if a := r.body["items"].([]any); num(a[3].(map[string]any)["replyTo"]) != first || told() != 1 {
		t.Fatalf("the answer to the first note: %v", a[3])
	}
	if n := len(dana.get(fmt.Sprintf("/api/notes?entity=exception&id=%d", id)).body["items"].([]any)); n != 4 {
		t.Errorf("%d notes read back", n)
	}
}

func TestNotesRolesAndRules(t *testing.T) {
	app := newServer(t)
	order := app.one("SELECT o.id FROM orders o JOIN depots d ON d.id=o.depot_id WHERE d.code='OSL' LIMIT 1")
	path := fmt.Sprintf("/api/notes?entity=order&id=%d", order)
	for role, want := range map[string][2]int{"admin": {200, 201}, "manager": {200, 201}, "dispatcher": {200, 201}, "viewer": {200, 403}, "mechanic": {403, 403}} {
		c := app.withRole(role)
		if r := c.get(path); r.status != want[0] {
			t.Errorf("%s: read answers %d", role, r.status)
		}
		if r := app.note(c, "order", order, "Ring twice"); r.status != want[1] {
			t.Errorf("%s: write answers %d", role, r.status)
		}
	}
	// a driver reads the notes of the orders on the own route and of no other, and writes none
	d := app.driver()
	own := app.one("SELECT driver_id FROM users WHERE email='ola@fleet.test'")
	mine := num(d.get("/api/orders?window=all").body["items"].([]any)[0].(map[string]any)["id"])
	other := app.one("SELECT s.order_id FROM stops s JOIN routes r ON r.id=s.route_id WHERE r.driver_id<>? AND r.status IN ('out','completed') LIMIT 1", own)
	expect(t, d.get(fmt.Sprintf("/api/notes?entity=order&id=%d", mine)), 200)
	expect(t, d.get(fmt.Sprintf("/api/notes?entity=order&id=%d", other)), 404)
	expect(t, app.note(d, "order", mine, "x"), 403)
	// a dispatcher of another depot
	expect(t, app.note(app.as("bjorn@fleet.test", "fleet-dispatcher-2"), "order", order, "x"), 403)

	m := app.manager()
	expect(t, app.note(m, "order", order, "  \n "), 422)
	expect(t, app.note(m, "order", order, strings.Repeat("æ", 2001)), 422)
	expect(t, app.note(m, "order", order, strings.Repeat("æ", 2000)), 201)
	expect(t, app.note(m, "vehicle", 1, "x"), 422)
	expect(t, app.note(m, "order", 99999999, "x"), 404)
	expect(t, m.get("/api/notes?entity=order&id=zero"), 404)
}

// The counts of the days are the items that touch them, and the plans and orders of the tables.
func TestMaintenanceCalendar(t *testing.T) {
	app := newServer(t)
	m := app.withRole("mechanic")
	r := m.get("/api/maintenance/calendar?from=2026-12-01&to=2027-01-31")
	expect(t, r, 200)
	due, shop := map[string]int64{}, map[string]map[string]bool{}
	var plans, orders int64
	for _, x := range r.body["items"].([]any) {
		item := x.(map[string]any)
		from, to := item["fromOn"].(string), item["toOn"].(string)
		if item["kind"] == "plan" {
			plans++
			due[from]++
			if from != to || (item["status"] == "overdue") != (from < todayDay) {
				t.Errorf("plan %v", item)
			}
			continue
		}
		orders++
		for day := from; day <= to; day = nextDay(day) {
			if shop[day] == nil {
				shop[day] = map[string]bool{}
			}
			shop[day][item["plate"].(string)] = true
		}
	}
	var dues int64
	for _, x := range r.body["days"].([]any) {
		d := x.(map[string]any)
		day := d["day"].(string)
		dues += num(d["due"])
		if num(d["due"]) != due[day] || int(num(d["workshop"])) != len(shop[day]) {
			t.Errorf("%s: %v, the items say %d and %d", day, d, due[day], len(shop[day]))
		}
	}
	if plans == 0 || orders == 0 || dues != plans {
		t.Fatalf("%d plans on %d marks, %d orders", plans, dues, orders)
	}
	if want := app.one("SELECT COUNT(*) FROM maintenance_plans p JOIN vehicles v ON v.id=p.vehicle_id WHERE p.active=1 AND v.status<>'retired' AND p.next_due_on BETWEEN '2026-12-01' AND '2027-01-31'"); want != plans {
		t.Errorf("%d plans, the table has %d", plans, want)
	}
	// today's workshop count is the tile's
	if today, tile := int64(len(shop[todayDay])), num(m.get("/api/maintenance/tiles").body["inWorkshop"]); today < tile {
		t.Errorf("%d vehicles in the workshop today, the tile says %d", today, tile)
	}

	for role, want := range map[string]int{"admin": 200, "manager": 200, "dispatcher": 200, "viewer": 200, "driver": 403} {
		if got := app.withRole(role).get("/api/maintenance/calendar?from=2026-12-01&to=2026-12-31").status; got != want {
			t.Errorf("%s: %d", role, got)
		}
	}
	for _, q := range []string{"", "?from=2026-12-01", "?from=2026-12-31&to=2026-12-01", "?from=2026-01-01&to=2026-12-31", "?from=2026-13-01&to=2026-13-02"} {
		expect(t, m.get("/api/maintenance/calendar"+q), 422)
	}
}
