package main

import (
	"fmt"
	"testing"
)

// Route start and close-out (D1).

const kariRoute = "OSL-" + todayTag + "-08" // Kari's route of today, published

func (a *testApp) kari() *client { return a.as("kari@fleet.test", "fleet-driver-2") }

func (a *testApp) routeKm(code string) int {
	return int(a.one("SELECT v.odometer_km FROM vehicles v JOIN routes r ON r.vehicle_id=v.id WHERE r.code=?", code))
}

func (a *testApp) check(c *client, km int, more map[string]any) reply {
	body := map[string]any{"odometerKm": km, "items": checkItems}
	for k, v := range more {
		body[k] = v
	}
	return c.write("POST", "/api/my/route/check", body)
}

// allRecorded makes every open stop of a route delivered, so that only the close-out is left.
func (a *testApp) allRecorded(route int64) {
	a.exec("UPDATE stops SET status='delivered',arrived_at=eta_at,completed_at=eta_at,parcels_done=(SELECT parcels FROM orders WHERE id=order_id),cod_collected_minor=(SELECT cod_minor FROM orders WHERE id=order_id) WHERE route_id=? AND status IN ('pending','arrived')", route)
	a.exec("UPDATE routes SET stops_done=stops_total WHERE id=?", route)
}

func (a *testApp) closeout(c *client, route int64, body map[string]any) reply {
	return c.write("POST", fmt.Sprintf("/api/routes/%d/closeout", route), body)
}

func TestStartNeedsVehicleCheck(t *testing.T) {
	app := newServer(t)
	kari, route := app.kari(), app.routeID(kariRoute)
	expect(t, app.status(app.dispatcher(), route, "loading"), 200)
	r := app.status(kari, route, "out")
	expect(t, r, 409)
	if r.body["code"] != "checkMissing" {
		t.Fatalf("code %v", r.body["code"])
	}
	if s := kari.get("/api/my/route"); s.body["route"].(map[string]any)["checkState"] != "missing" {
		t.Fatalf("sheet %v", s.body["route"])
	}
	km := app.routeKm(kariRoute)
	// every rule of the form answers on its own field
	for _, bad := range []struct {
		field string
		km    int
		more  map[string]any
	}{
		{"odometerKm", km - 1, nil},
		{"odometerKm", km + 90000, nil},
		{"items", km, map[string]any{"items": []string{"lights"}}},
		{"items", km, map[string]any{"items": []string{"wings"}, "defects": "x", "severity": "minor"}},
		{"severity", km, map[string]any{"defects": "Cracked mirror"}},
		{"defects", km, map[string]any{"severity": "unsafe"}},
	} {
		r := app.check(kari, bad.km, bad.more)
		expect(t, r, 422)
		if fieldsOf(r)[bad.field] == "" {
			t.Fatalf("want a message on %s, got %v", bad.field, fieldsOf(r))
		}
	}
	// a clean check of yesterday does not count
	expect(t, app.check(kari, km+3, nil), 201)
	app.exec("UPDATE vehicle_checks SET at='2026-12-12T08:00:00Z' WHERE route_id=?", route)
	expect(t, app.status(kari, route, "out"), 409)
	expect(t, app.check(kari, km+3, nil), 201)
	expect(t, app.status(kari, route, "out"), 200)
	expect(t, app.check(kari, km+3, nil), 409) // it has left
	app.noBreaks()
}

func TestDefectOpensWorkOrder(t *testing.T) {
	app := newServer(t)
	kari, route := app.kari(), app.routeID(kariRoute)
	vehicle := app.one("SELECT vehicle_id FROM routes WHERE id=?", route)
	km := app.routeKm(kariRoute)
	orders := "SELECT COUNT(*) FROM work_orders WHERE kind='repair' AND status='open' AND vehicle_id=? AND due_on=?"
	expect(t, app.check(kari, km, map[string]any{"items": []string{"lights"}, "defects": "Left mirror is loose", "severity": "minor"}), 201)
	if app.one(orders, vehicle, addDays(todayDay, 7)) != 1 {
		t.Fatal("a minor defect opened no work order")
	}
	r := app.check(kari, km, map[string]any{"defects": "Brakes pull to the left", "severity": "unsafe"})
	expect(t, r, 201)
	if r.body["state"] != "unsafe" || r.body["check"].(map[string]any)["workOrderNumber"] == "" {
		t.Fatalf("answer %v", r.body)
	}
	if app.one(orders, vehicle, todayDay) != 1 || app.one("SELECT COUNT(*) FROM vehicles WHERE id=? AND status='workshop'", vehicle) != 1 {
		t.Fatal("no repair order due today, or the vehicle is still in service")
	}
	if app.one("SELECT COUNT(*) FROM exceptions WHERE kind='vehicleBreakdown' AND status='open' AND severity='high' AND route_id=? AND note LIKE 'Brakes%'", route) != 1 {
		t.Fatal("no breakdown for dispatch")
	}
	expect(t, app.check(kari, km, nil), 409) // the vehicle is in the workshop: no second, cleaner check
	app.exec("UPDATE routes SET status='loading' WHERE id=?", route)
	r = app.status(kari, route, "out")
	expect(t, r, 409)
	if r.body["code"] != "checkMissing" {
		t.Fatalf("code %v", r.body["code"])
	}
	// another vehicle needs a check of its own, and then the route leaves
	other := app.one("SELECT id FROM vehicles v WHERE depot_id=1 AND id<>? LIMIT 1", vehicle)
	app.exec("UPDATE routes SET vehicle_id=? WHERE id=?", other, route)
	expect(t, app.status(kari, route, "out"), 409)
	expect(t, app.check(kari, app.routeKm(kariRoute), nil), 201)
	expect(t, app.status(kari, route, "out"), 200)
}

func TestCloseoutCashDifference(t *testing.T) {
	app := newServer(t)
	ola, route := app.driver(), app.routeID(demoRoute)
	path := fmt.Sprintf("/api/routes/%d/closeout", route)
	expect(t, app.closeout(ola, route, map[string]any{"odometerKm": 1}), 409) // stops are open
	// one stop fails, so its parcels come back; the others are delivered with the cash
	failed := app.one("SELECT id FROM stops WHERE route_id=? AND status='pending' ORDER BY seq DESC LIMIT 1", route)
	app.exec("UPDATE orders SET parcels=3,service='delivery',cod_minor=0 WHERE id=(SELECT order_id FROM stops WHERE id=?)", failed)
	app.allRecorded(route)
	app.exec("UPDATE stops SET status='failed',parcels_done=0,failure_reason='nobodyHome',cod_collected_minor=0 WHERE id=?", failed)
	r := ola.get(path)
	expect(t, r, 200)
	expected, start := int(num(r.body["codExpectedMinor"])), int(num(r.body["startKm"]))
	if expected < 125000 || len(r.body["returns"].([]any)) != 1 {
		t.Fatalf("expected %d, returns %v", expected, r.body["returns"])
	}
	order := app.one("SELECT order_id FROM stops WHERE id=?", failed)
	r = app.status(ola, route, "completed")
	expect(t, r, 409)
	if r.body["code"] != "closeoutMissing" {
		t.Fatalf("code %v", r.body["code"])
	}
	body := func(km, cash int, note string, back ...int64) map[string]any {
		if back == nil {
			back = []int64{}
		}
		return map[string]any{"odometerKm": km, "codHandedMinor": cash, "note": note, "returnedOrderIds": back}
	}
	for field, bad := range map[string]map[string]any{
		"odometerKm":       body(start-1, expected, "", order),
		"note":             body(start+80, expected-5000, "", order),
		"codHandedMinor":   {"odometerKm": start + 80, "returnedOrderIds": []int64{order}},
		"returnedOrderIds": body(start+80, expected, "", order, 999999),
	} {
		r := app.closeout(ola, route, bad)
		expect(t, r, 422)
		if fieldsOf(r)[field] == "" {
			t.Fatalf("want a message on %s, got %v", field, fieldsOf(r))
		}
	}
	expect(t, app.closeout(ola, route, body(start+80, expected, "")), 422) // a missing parcel needs a note
	r = app.closeout(ola, route, body(start+80, expected-5000, "Gave change for a torn note", order))
	expect(t, r, 201)
	if got := r.body["closeout"].(map[string]any); num(got["returnedParcels"]) != 3 || num(got["missingParcels"]) != 0 {
		t.Fatalf("close-out %v", got)
	}
	if app.one("SELECT COUNT(*) FROM exceptions WHERE kind='cashDifference' AND status='open' AND route_id=?", route) != 1 {
		t.Fatal("no exception for the cash")
	}
	if app.one("SELECT actual_km_x10 FROM routes WHERE id=?", route) != 800 || app.routeKm(demoRoute) != start+80 {
		t.Fatalf("driven %d, odometer %d", app.one("SELECT actual_km_x10 FROM routes WHERE id=?", route), app.routeKm(demoRoute))
	}
	expect(t, app.closeout(ola, route, body(start+80, expected, "", order)), 409) // once
	expect(t, app.status(ola, route, "completed"), 200)
	if app.routeKm(demoRoute) != start+80 {
		t.Fatal("completing added the kilometres a second time")
	}
}

func TestCloseoutPermissions(t *testing.T) {
	app := newServer(t)
	route := app.routeID(demoRoute)
	app.allRecorded(route)
	path := fmt.Sprintf("/api/routes/%d/closeout", route)
	expect(t, app.kari().get(path), 404)
	expect(t, app.withRole("mechanic").get(path), 403)
	expect(t, app.withRole("viewer").get(path), 200)
	km := int(num(app.driver().get(path).body["startKm"])) + 40
	cash := num(app.driver().get(path).body["codExpectedMinor"])
	body := map[string]any{"odometerKm": km, "codHandedMinor": cash, "returnedOrderIds": []int64{}, "note": "Noted"}
	expect(t, app.closeout(app.kari(), route, body), 404)
	expect(t, app.closeout(app.withRole("viewer"), route, body), 403)
	expect(t, app.closeout(app.withRole("mechanic"), route, body), 403)
	expect(t, app.closeout(app.as("bjorn@fleet.test", "fleet-dispatcher-2"), route, body), 403)
	for _, role := range []string{"viewer", "mechanic"} {
		expect(t, app.withRole(role).get("/api/my/route/check"), 403)
		expect(t, app.check(app.withRole(role), km, nil), 403)
	}
	expect(t, app.check(app.dispatcher(), km, nil), 404) // a dispatcher has no route of the day
	// but may check a route of the depot for a driver without a phone
	loading := app.routeID("OSL-" + todayTag + "-06")
	at := fmt.Sprintf("/api/routes/%d/check", loading)
	check := map[string]any{"odometerKm": app.routeKm("OSL-" + todayTag + "-06"), "items": checkItems}
	for role, status := range map[string]int{"viewer": 403, "mechanic": 403, "driver": 404} {
		expect(t, app.withRole(role).get(at), status)
		expect(t, app.withRole(role).write("POST", at, check), status)
	}
	expect(t, app.as("bjorn@fleet.test", "fleet-dispatcher-2").write("POST", at, check), 403)
	expect(t, app.dispatcher().write("POST", at, check), 201)
	expect(t, app.status(app.dispatcher(), loading, "out"), 200)
	expect(t, app.closeout(app.dispatcher(), route, body), 201)
}

func TestSeededCloseoutsAgree(t *testing.T) {
	app := newServer(t)
	if n := app.one("SELECT COUNT(*) FROM routes r WHERE status IN ('out','completed') AND NOT EXISTS(SELECT 1 FROM vehicle_checks c WHERE c.route_id=r.id AND c.vehicle_id=r.vehicle_id)"); n != 0 {
		t.Fatalf("%d routes left without a check", n)
	}
	if n := app.one("SELECT COUNT(*) FROM routes r WHERE (status='completed')<>EXISTS(SELECT 1 FROM route_closeouts c WHERE c.route_id=r.id)"); n != 0 {
		t.Fatalf("%d routes disagree with their close-out", n)
	}
	if n := app.one("SELECT COUNT(*) FROM route_closeouts c JOIN routes r ON r.id=c.route_id JOIN vehicles v ON v.id=r.vehicle_id WHERE c.odometer_km>v.odometer_km"); n != 0 {
		t.Fatalf("%d close-outs above the vehicle's odometer", n)
	}
}
