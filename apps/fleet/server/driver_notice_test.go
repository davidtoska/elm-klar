package main

import (
	"fmt"
	"testing"
)

// The driver's notices, the reported problem and the rescue (D2).

const olaRoute = "OSL-" + todayTag + "-01"

func (a *testApp) problem(c *client, route int64, kind, note string) reply {
	return c.write("POST", fmt.Sprintf("/api/routes/%d/problem", route), map[string]any{"kind": kind, "note": note})
}

func (a *testApp) breakdownOf(route int64) int64 {
	return a.one("SELECT id FROM exceptions WHERE kind='vehicleBreakdown' AND status<>'resolved' AND route_id=?", route)
}

func TestProblemOpensBreakdown(t *testing.T) {
	app := newServer(t)
	ola, dana, route := app.driver(), app.dispatcher(), app.routeID(olaRoute)
	mine := func(kind, note string) reply {
		return ola.write("POST", "/api/my/route/problem", map[string]any{"kind": kind, "note": note})
	}
	if r := mine("", ""); r.status != 422 || fieldsOf(r)["kind"] == "" {
		t.Fatalf("no kind: %d %v", r.status, r.body)
	}
	if r := mine("cannotContinue", " "); r.status != 422 || fieldsOf(r)["note"] == "" {
		t.Fatalf("no note: %d %v", r.status, r.body)
	}
	for role, status := range map[string]int{"viewer": 403, "mechanic": 403} {
		expect(t, app.problem(app.withRole(role), route, "breakdown", ""), status)
		expect(t, app.withRole(role).write("POST", "/api/my/route/problem", map[string]any{"kind": "breakdown"}), status)
		expect(t, app.withRole(role).write("POST", "/api/my/route/seen", map[string]any{"version": 1}), status)
	}
	expect(t, app.problem(app.kari(), route, "breakdown", ""), 404) // another driver's route
	expect(t, app.problem(app.as("bjorn@fleet.test", "fleet-dispatcher-2"), route, "breakdown", ""), 403)
	expect(t, app.problem(dana, app.routeID(kariRoute), "breakdown", ""), 409) // not out

	r := mine("breakdown", "Smoke from the engine")
	expect(t, r, 201)
	if app.one("SELECT COUNT(*) FROM exceptions WHERE kind='vehicleBreakdown' AND severity='high' AND route_id=? AND note='Breakdown: Smoke from the engine'", route) != 1 {
		t.Fatal("no breakdown with the driver's words")
	}
	sheet := ola.get("/api/my/route").body["route"].(map[string]any)
	if sheet["problem"] != r.body["exception"] {
		t.Fatalf("the run sheet says %v, the answer %v", sheet["problem"], r.body["exception"])
	}
	// a second report adds to the same exception
	expect(t, app.problem(dana, route, "accident", "Police called"), 201)
	if app.one("SELECT COUNT(*) FROM exceptions WHERE kind='vehicleBreakdown' AND status='open' AND route_id=?", route) != 1 {
		t.Fatal("two breakdowns for one route")
	}
}

func TestResolveRescue(t *testing.T) {
	app := newServer(t)
	dana, route := app.dispatcher(), app.routeID(olaRoute)
	expect(t, app.problem(dana, route, "breakdown", ""), 201)
	id := app.breakdownOf(route)
	d := dana.get(fmt.Sprintf("/api/exceptions/%d", id))
	expect(t, d, 200)
	var orders []int64
	for _, s := range d.body["remaining"].([]any) {
		orders = append(orders, num(s.(map[string]any)["orderId"]))
	}
	if len(orders) < 3 {
		t.Fatalf("remaining stops %v", orders)
	}
	resolve := func(c *client, moves ...map[string]any) reply {
		return app.resolve(c, id, map[string]any{"resolution": "rescue", "moves": moves})
	}
	second, third := app.routeID("OSL-"+todayTag+"-02"), app.routeID("OSL-"+todayTag+"-07")
	move := func(to int64, ids ...int64) map[string]any { return map[string]any{"routeId": to, "orderIds": ids} }

	expect(t, resolve(app.withRole("viewer"), move(second, orders...)), 403)
	expect(t, resolve(app.withRole("mechanic"), move(second, orders...)), 403)
	expect(t, resolve(app.driver(), move(second, orders...)), 403)
	if r := resolve(dana, move(second, orders[1:]...)); r.status != 422 || fieldsOf(r)["moves"] == "" {
		t.Fatalf("a stop without a route: %d %v", r.status, r.body)
	}
	if r := resolve(dana, move(second, orders...), move(third, orders[0])); r.status != 422 {
		t.Fatalf("a stop on two routes: %d", r.status)
	}
	expect(t, resolve(dana, move(route, orders...)), 422)
	// a target with too little room refuses the whole rescue with the rule, and nothing has moved
	app.exec("UPDATE vehicles SET capacity_g=1000 WHERE id=(SELECT vehicle_id FROM routes WHERE id=?)", second)
	r := resolve(dana, move(third, orders[0]), move(second, orders[1:]...))
	expect(t, r, 409)
	if left := app.one("SELECT COUNT(*) FROM stops WHERE route_id=? AND status='pending'", route); left != int64(len(orders)) {
		t.Fatalf("%d of %d stops left after a refusal", left, len(orders))
	}
	app.exec("UPDATE vehicles SET capacity_g=9000000,capacity_l=90000,cooled=1,tail_lift=1 WHERE id IN (SELECT vehicle_id FROM routes WHERE id IN (?,?))", second, third)
	r = resolve(dana, move(third, orders[0]), move(second, orders[1:]...))
	expect(t, r, 200)
	if r.body["status"] != "resolved" || r.body["resolution"] != "rescue" {
		t.Fatalf("exception %v %v", r.body["status"], r.body["resolution"])
	}
	for i, o := range orders {
		want := second
		if i == 0 {
			want = third
		}
		if app.one("SELECT route_id FROM orders WHERE id=?", o) != want || app.one("SELECT COUNT(*) FROM stops WHERE order_id=? AND status='pending' AND route_id=?", o, want) != 1 {
			t.Fatalf("order %d is not pending on route %d", o, want)
		}
	}
	if app.one("SELECT COUNT(*) FROM stops WHERE route_id=? AND status='pending'", route) != 0 {
		t.Fatal("stops left on the broken route")
	}
	// a stop that nobody can take comes back: the order is new again, with its next attempt
	expect(t, app.problem(dana, second, "accident", ""), 201)
	id = app.breakdownOf(second)
	var back []int64
	for _, s := range dana.get(fmt.Sprintf("/api/exceptions/%d", id)).body["remaining"].([]any) {
		back = append(back, num(s.(map[string]any)["orderId"]))
	}
	attempts := app.one("SELECT attempts FROM orders WHERE id=?", back[0])
	expect(t, resolve(dana, move(0, back...)), 200)
	if app.one("SELECT COUNT(*) FROM orders WHERE id=? AND status='new' AND route_id IS NULL AND attempts=?", back[0], attempts+1) != 1 {
		t.Fatal("the order did not come back")
	}
	second = third
	orders = append(orders[:1:1], orders[0])
	// the plain split still refuses goods that are not on board
	expect(t, dana.write("POST", fmt.Sprintf("/api/routes/%d/split", second), map[string]any{"version": app.one("SELECT version FROM routes WHERE id=?", second), "orderIds": orders[1:2], "toRouteId": app.routeID("OSL-" + todayTag + "-01")}), 422)
}

func TestDriverSeesRouteChanges(t *testing.T) {
	app := newServer(t)
	ola, dana, route := app.driver(), app.dispatcher(), app.routeID(olaRoute)
	changes := func() []any { return ola.get("/api/my/route").body["route"].(map[string]any)["changes"].([]any) }
	if n := len(changes()); n != 0 {
		t.Fatalf("%d changes before any", n)
	}
	detail := func() map[string]any { return dana.get(fmt.Sprintf("/api/routes/%d", route)).body }
	d := detail()
	var ids []int64
	for _, s := range d["stops"].([]any) {
		if s.(map[string]any)["status"] != "skipped" {
			ids = append(ids, num(s.(map[string]any)["orderId"]))
		}
	}
	n := len(ids)
	put := func(ids []int64) {
		expect(t, dana.write("PUT", fmt.Sprintf("/api/routes/%d/stops", route), map[string]any{"version": num(detail()["version"]), "orderIds": ids}), 200)
	}
	app.exec("UPDATE orders SET window_from_min=0,window_to_min=1439 WHERE route_id=?", route)
	swapped := append(append([]int64{}, ids[:n-2]...), ids[n-1], ids[n-2])
	put(swapped)
	got := changes()
	if len(got) != 1 || got[0].(map[string]any)["kind"] != "moved" {
		t.Fatalf("changes %v", got)
	}
	if len(detail()["unseen"].([]any)) != 1 {
		t.Fatal("dispatch does not see that the driver has not seen it")
	}
	put(ids) // changed back: nothing to tell
	if len(changes()) != 0 {
		t.Fatalf("changes after changing back %v", changes())
	}
	put(swapped[:n-1])
	got = changes()
	if len(got) != 1 || got[0].(map[string]any)["kind"] != "removed" {
		t.Fatalf("changes %v", got)
	}
	version := num(ola.get("/api/my/route").body["route"].(map[string]any)["version"])
	expect(t, ola.write("POST", "/api/my/route/seen", map[string]any{"version": version - 1}), 409)
	expect(t, dana.write("POST", "/api/my/route/seen", map[string]any{"version": version}), 403)
	expect(t, ola.write("POST", "/api/my/route/seen", map[string]any{"version": version}), 200)
	if len(changes()) != 0 || len(detail()["unseen"].([]any)) != 0 {
		t.Fatal("still unseen after Seen")
	}
	if app.one("SELECT driver_seen_version FROM routes WHERE id=?", route) != version {
		t.Fatal("driver_seen_version is not the version that was seen")
	}
}
