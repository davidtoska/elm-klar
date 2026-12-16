package main

import (
	"fmt"
	"testing"
)

// TestBoardColumns: the board's five columns hold the day's routes by status, the depot's bay count
// comes with it, board B's unassigned list is the day's new orders and each open route lists its
// pending orders.
func TestBoardColumns(t *testing.T) {
	app := newServer(t)
	d := app.dispatcher()
	r := d.get("/api/board/" + todayDay + "?depot=1")
	expect(t, r, 200)
	if num(r.body["loadingBays"]) != app.one("SELECT loading_bays FROM depots WHERE id=1") {
		t.Fatalf("bays %v", r.body["loadingBays"])
	}
	columns := r.body["columns"].([]any)
	want := []string{"draft", "published", "loading", "out", "completed"}
	if len(columns) != len(want) {
		t.Fatalf("columns %d", len(columns))
	}
	total := 0
	for i, c := range columns {
		m := c.(map[string]any)
		if m["status"] != want[i] {
			t.Fatalf("column %d is %v", i, m["status"])
		}
		routes := m["routes"].([]any)
		if int64(len(routes)) != app.one("SELECT COUNT(*) FROM routes WHERE depot_id=1 AND planned_on=? AND status=?", todayDay, want[i]) {
			t.Fatalf("%s holds %d", want[i], len(routes))
		}
		total += len(routes)
		for _, x := range routes {
			rm := x.(map[string]any)
			if rm["status"] != want[i] || num(rm["stopsTotal"]) < num(rm["stopsDone"]) {
				t.Fatalf("card %v", rm)
			}
		}
	}
	if total == 0 {
		t.Fatal("no routes today")
	}
	if got := int64(len(r.body["unassigned"].([]any))); got != app.one("SELECT COUNT(*) FROM orders WHERE depot_id=1 AND due_on=? AND status='new'", todayDay) {
		t.Fatalf("unassigned %d", got)
	}
	open := r.body["open"].([]any)
	if int64(len(open)) != app.one("SELECT COUNT(*) FROM routes WHERE depot_id=1 AND planned_on=? AND status IN ('draft','published','loading','out')", todayDay) {
		t.Fatalf("open routes %d", len(open))
	}
	for _, x := range open {
		m := x.(map[string]any)
		id := num(m["id"])
		if int64(len(m["orders"].([]any))) != app.one("SELECT COUNT(*) FROM stops WHERE route_id=? AND status='pending'", id) {
			t.Fatalf("route %v lists %d orders", m["code"], len(m["orders"].([]any)))
		}
	}
	expect(t, d.get("/api/board/x?depot=1"), 422)
}

// TestBoardRefusedMoveLeavesState: a move the server refuses (all bays used, a shift that is not
// confirmed) changes nothing, and neither does an order the route's vehicle cannot carry.
func TestBoardRefusedMoveLeavesState(t *testing.T) {
	app := newServer(t)
	d := app.dispatcher()
	expect(t, app.status(d, app.routeID("OSL-"+todayTag+"-08"), "loading"), 200)
	snap := func(id int64) string {
		return fmt.Sprint(app.one("SELECT version FROM routes WHERE id=?", id), app.one("SELECT COUNT(*) FROM routes WHERE id=? AND status='published'", id),
			app.one("SELECT COUNT(*) FROM orders WHERE route_id=? AND status='planned'", id), app.one("SELECT COUNT(*) FROM klar_audit WHERE entity='route'"))
	}
	pub := app.routeID("OSL-" + todayTag + "-11")
	before := snap(pub)
	r := app.status(d, pub, "loading")
	expect(t, r, 409)
	if r.body["code"] != "baysFull" {
		t.Fatalf("code %v", r.body["code"])
	}
	if snap(pub) != before {
		t.Fatalf("state changed: %s then %s", before, snap(pub))
	}
	b := d.get("/api/board/" + todayDay + "?depot=1")
	expect(t, b, 200)
	found := false
	for _, c := range b.body["columns"].([]any) {
		if c.(map[string]any)["status"] != "published" {
			continue
		}
		for _, x := range c.(map[string]any)["routes"].([]any) {
			found = found || num(x.(map[string]any)["id"]) == pub
		}
	}
	if !found {
		t.Fatal("the refused route left the Published column")
	}
	// a chilled order on a published route whose van is not cooled: refused, stops unchanged
	van := app.routeID("OSL-" + todayTag + "-11")
	app.exec("UPDATE vehicles SET cooled=0 WHERE id=(SELECT vehicle_id FROM routes WHERE id=?)", van)
	order := app.one("SELECT id FROM orders WHERE depot_id=1 AND due_on=? AND status='new' AND service='delivery' ORDER BY id LIMIT 1", todayDay)
	app.exec("UPDATE orders SET cooled=1 WHERE id=?", order)
	stops := app.one("SELECT COUNT(*) FROM stops WHERE route_id=?", van)
	r = d.write("POST", fmt.Sprintf("/api/routes/%d/stops/insert", van), map[string]any{"version": app.version(van), "orderId": order})
	if r.status < 400 {
		t.Fatalf("a chilled order went on an uncooled van: %s", r.raw)
	}
	if app.one("SELECT COUNT(*) FROM stops WHERE route_id=?", van) != stops || app.orderStatus(order) != "new" {
		t.Fatal("the refused insert changed the route")
	}
}

// TestBoardInsertAndUndo: an unassigned order goes onto a route at its best position and comes off again.
func TestBoardInsertAndUndo(t *testing.T) {
	app := newServer(t)
	d := app.dispatcher()
	route := app.routeID("OSL-" + todayTag + "-12")
	order := app.todayOrder("delivery")
	before := app.one("SELECT COUNT(*) FROM stops WHERE route_id=?", route)
	r := d.write("POST", fmt.Sprintf("/api/routes/%d/stops/insert", route), map[string]any{"version": app.version(route), "orderId": order})
	expect(t, r, 200)
	if num(r.body["position"]) < 1 || app.one("SELECT COUNT(*) FROM stops WHERE route_id=?", route) != before+1 {
		t.Fatalf("insert %v", r.body)
	}
	expect(t, d.write("POST", fmt.Sprintf("/api/routes/%d/stops/remove", route), map[string]any{"version": app.version(route), "orderId": order}), 200)
	if app.one("SELECT COUNT(*) FROM stops WHERE route_id=?", route) != before || app.orderStatus(order) != "new" {
		t.Fatal("undo did not restore the route")
	}
	app.noBreaks()
}
