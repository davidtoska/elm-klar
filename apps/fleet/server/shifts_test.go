package main

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

// shiftBody is a shift of the driver on a day, from minute a to minute b of the local day.
func shiftBody(driver int64, day string, a, b int) map[string]any {
	return map[string]any{"driverId": driver, "startsAt": localInstant(day, a).UnixMilli(), "endsAt": localInstant(day, b).UnixMilli(), "kind": "regular", "breakMin": 30}
}

func TestShiftOverlapRefused(t *testing.T) {
	app := newServer(t)
	d := newDriverID(t, app, "B")
	day := addDays(todayDay, 30)
	c := app.dispatcher()
	r := c.write("POST", "/api/shifts", shiftBody(d, day, 360, 840))
	expect(t, r, 201)
	if num(r.body["driverId"]) != d || r.body["status"] != "planned" {
		t.Fatalf("created: %s", r.raw)
	}
	bad := c.write("POST", "/api/shifts", shiftBody(d, day, 600, 900))
	expect(t, bad, 422)
	if _, ok := fieldsOf(bad)["startsAt"]; !ok {
		t.Fatalf("startsAt not named: %s", bad.raw)
	}
	// ends before it starts, and longer than the limit
	expect(t, c.write("POST", "/api/shifts", shiftBody(d, addDays(day, 1), 840, 360)), 422)
	long := c.write("POST", "/api/shifts", shiftBody(d, addDays(day, 2), 300, 1200))
	expect(t, long, 422)
	if _, ok := fieldsOf(long)["endsAt"]; !ok {
		t.Fatalf("endsAt not named: %s", long.raw)
	}
	if app.count("shifts") != int(app.one("SELECT COUNT(*) FROM shifts")) {
		t.Fatal("count")
	}
}

func TestShiftRestRule(t *testing.T) {
	app := newServer(t)
	d := newDriverID(t, app, "B")
	day := addDays(todayDay, 30)
	c := app.dispatcher()
	expect(t, c.write("POST", "/api/shifts", shiftBody(d, day, 840, 1320)), 201) // ends 22:00
	bad := c.write("POST", "/api/shifts", shiftBody(d, addDays(day, 1), 360, 840))
	expect(t, bad, 422)
	if msg := fieldsOf(bad)["startsAt"]; !strings.Contains(msg, "rest") {
		t.Fatalf("rest rule not named: %s", bad.raw)
	}
	expect(t, c.write("POST", "/api/shifts", shiftBody(d, addDays(day, 1), 540, 1020)), 201) // 11 hours after
	// moving a shift to another driver is saved with the new driverId
	other := newDriverID(t, app, "B")
	id := app.one("SELECT id FROM shifts WHERE driver_id=? ORDER BY starts_at LIMIT 1", d)
	body := shiftBody(other, day, 840, 1320)
	body["version"] = 1
	r := c.write("PUT", fmt.Sprintf("/api/shifts/%d", id), body)
	expect(t, r, 200)
	if num(r.body["driverId"]) != other || num(r.body["version"]) != 2 {
		t.Fatalf("moved: %s", r.raw)
	}
	stale := c.write("PUT", fmt.Sprintf("/api/shifts/%d", id), body)
	expect(t, stale, 409)
}

func TestShiftWeekLimit(t *testing.T) {
	app := newServer(t)
	d := newDriverID(t, app, "B")
	monday := mondayOf(addDays(todayDay, 30))
	c := app.dispatcher()
	// 4 shifts of 12 hours less 30 minutes: 2 760 minutes; a fifth short one passes 2 880
	for i := 0; i < 4; i++ {
		expect(t, c.write("POST", "/api/shifts", shiftBody(d, addDays(monday, i), 360, 1080)), 201)
	}
	bad := c.write("POST", "/api/shifts", shiftBody(d, addDays(monday, 4), 360, 660))
	expect(t, bad, 422)
	if msg := fieldsOf(bad)["endsAt"]; !strings.Contains(msg, "week") {
		t.Fatalf("week rule not named: %s", bad.raw)
	}
}

func TestShiftAbsenceRefused(t *testing.T) {
	app := newServer(t)
	d := newDriverID(t, app, "B")
	day := addDays(todayDay, 30)
	c := app.dispatcher()
	expect(t, c.write("POST", "/api/absences", map[string]any{"driverId": d, "fromOn": day, "toOn": day, "kind": "sick"}), 201)
	bad := c.write("POST", "/api/shifts", shiftBody(d, day, 360, 840))
	expect(t, bad, 422)
	if _, ok := fieldsOf(bad)["driverId"]; !ok {
		t.Fatalf("driverId not named: %s", bad.raw)
	}
	expect(t, c.write("POST", "/api/shifts", shiftBody(d, addDays(day, 1), 360, 840)), 201)
	// a stray read: the list shows the absence-free day's shift
	r := c.get(fmt.Sprintf("/api/shifts?from=%s&to=%s&driver=%d", day, addDays(day, 1), d))
	expect(t, r, 200)
	if len(r.body["items"].([]any)) != 1 {
		t.Fatalf("list: %s", r.raw)
	}
}

func TestShiftVehicleRules(t *testing.T) {
	app := newServer(t)
	d := newDriverID(t, app, "B")
	e := newDriverID(t, app, "B")
	day := addDays(todayDay, 30)
	veh := app.one("SELECT id FROM vehicles WHERE status='in_service' AND min_licence='B' ORDER BY id LIMIT 1")
	c := app.dispatcher()
	body := shiftBody(d, day, 360, 840)
	body["vehicleId"] = veh
	expect(t, c.write("POST", "/api/shifts", body), 201)
	again := shiftBody(e, day, 420, 900)
	again["vehicleId"] = veh
	r := c.write("POST", "/api/shifts", again)
	expect(t, r, 422)
	if _, ok := fieldsOf(r)["vehicleId"]; !ok {
		t.Fatalf("vehicleId not named: %s", r.raw)
	}
	// the workshop
	if _, err := app.store.db.Exec(`INSERT INTO work_orders(number,vehicle_id,kind,title,status,due_on,from_on,to_on,created_at,updated_at) VALUES('WO-T1',?,'repair','Test','scheduled',?,?,?,'x','x')`,
		veh, addDays(day, 2), addDays(day, 2), addDays(day, 2)); err != nil {
		t.Fatal(err)
	}
	shop := shiftBody(e, addDays(day, 2), 420, 900)
	shop["vehicleId"] = veh
	expect(t, c.write("POST", "/api/shifts", shop), 422)
	// a licence that is too low
	truck := app.one("SELECT id FROM vehicles WHERE status='in_service' AND min_licence IN ('C','CE') ORDER BY id LIMIT 1")
	if truck > 0 {
		low := shiftBody(e, addDays(day, 3), 420, 900)
		low["vehicleId"] = truck
		expect(t, c.write("POST", "/api/shifts", low), 422)
	}
}

func TestConfirmRange(t *testing.T) {
	app := newServer(t)
	d := newDriverID(t, app, "B")
	day := addDays(todayDay, 30)
	c := app.dispatcher()
	for i := 0; i < 3; i++ {
		expect(t, c.write("POST", "/api/shifts", shiftBody(d, addDays(day, i*2), 360, 840)), 201)
	}
	r := c.write("POST", "/api/shifts/confirm", map[string]any{"depotId": 1, "from": day, "to": addDays(day, 2)})
	expect(t, r, 200)
	if num(r.body["confirmed"]) != 2 {
		t.Fatalf("confirmed: %s", r.raw)
	}
	if app.one("SELECT COUNT(*) FROM shifts WHERE driver_id=? AND status='confirmed'", d) != 2 {
		t.Fatal("two shifts should be confirmed")
	}
	// a shift that is cancelled cannot be changed; a confirmed one can go back to planned
	id := app.one("SELECT id FROM shifts WHERE driver_id=? ORDER BY starts_at LIMIT 1", d)
	back := c.write("POST", fmt.Sprintf("/api/shifts/%d/status", id), map[string]any{"status": "planned", "version": 2})
	expect(t, back, 200)
	expect(t, c.write("POST", fmt.Sprintf("/api/shifts/%d/status", id), map[string]any{"status": "worked", "version": 3}), 422)
	bad := c.write("POST", "/api/shifts/confirm", map[string]any{"depotId": 1, "from": day, "to": "nope"})
	expect(t, bad, 422)
	del := c.write("DELETE", fmt.Sprintf("/api/shifts/%d?version=3", id), nil)
	expect(t, del, 200)
}

// A shift with an open route keeps the route's driver and hours (fleet-g1-2); what still covers the
// route is saved, and once the route is cancelled the shift is free.
func TestShiftKeepsItsRoute(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	shift := app.one(`SELECT s.id FROM shifts s JOIN routes r ON r.shift_id=s.id WHERE r.status='published' AND r.planned_on>? AND r.departs_at<>'' AND r.depot_id=1
		AND r.departs_at>=s.starts_at AND r.planned_end_at<=s.ends_at ORDER BY r.id LIMIT 1`, todayDay)
	route := app.one("SELECT id FROM routes WHERE shift_id=?", shift)
	if route == 0 {
		t.Fatal("no published route on a shift after today")
	}
	var code, starts, ends, departs, back string
	if err := app.store.db.QueryRow("SELECT r.code,s.starts_at,s.ends_at,r.departs_at,r.planned_end_at FROM shifts s JOIN routes r ON r.shift_id=s.id WHERE s.id=?", shift).Scan(&code, &starts, &ends, &departs, &back); err != nil {
		t.Fatal(err)
	}
	driver := app.one("SELECT driver_id FROM shifts WHERE id=?", shift)
	vehicle := app.one("SELECT vehicle_id FROM shifts WHERE id=?", shift)
	put := func(driver, from, to int64) reply {
		return c.write("PUT", fmt.Sprintf("/api/shifts/%d", shift), map[string]any{"version": app.one("SELECT version FROM shifts WHERE id=?", shift),
			"driverId": driver, "vehicleId": vehicle, "startsAt": from, "endsAt": to, "kind": "regular", "breakMin": 30})
	}
	refused := func(r reply, field string) {
		t.Helper()
		expect(t, r, 422)
		if msg := fieldsOf(r)[field]; !strings.Contains(msg, code) {
			t.Fatalf("%s does not name %s: %s", field, code, r.raw)
		}
	}
	const hour = 3600000
	from, to := millis(starts), millis(ends)
	refused(put(driver, millis(departs)+hour, to), "startsAt")
	refused(put(driver, from, millis(back)-hour), "endsAt")
	refused(put(newDriverID(t, app, "C"), from, to), "driverId")
	if got := app.one("SELECT version FROM shifts WHERE id=?", shift); got != 1 {
		t.Fatalf("a refused change was written: version %d", got)
	}
	expect(t, put(driver, from, millis(back)), 200) // still covers the route
	// a shift that already leaves its route out may come nearer
	if _, err := app.store.db.Exec("UPDATE shifts SET starts_at=? WHERE id=?", stamp(time.UnixMilli(millis(departs)+2*hour)), shift); err != nil {
		t.Fatal(err)
	}
	expect(t, put(driver, millis(departs)+hour, to), 200)
	if _, err := app.store.db.Exec("UPDATE routes SET status='cancelled' WHERE id=?", route); err != nil {
		t.Fatal(err)
	}
	expect(t, put(driver, millis(departs)+2*hour, to), 200)
}

// A shift and the open route on it have the same vehicle (fleet-g2-1): the shift follows the route,
// a change of the shift alone is refused, and the route's vehicle is not free for anybody else.
func TestShiftFollowsTheVehicleOfItsRoute(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	day := addDays(todayDay, 30)
	van := func() int64 {
		n := app.count("vehicles") + 1
		id, err := app.store.db.Exec(`INSERT INTO vehicles(plate,depot_id,kind,min_licence,capacity_g,capacity_l,status,created_at,updated_at)
			SELECT 'ZZ '||?,1,kind,'B',capacity_g,capacity_l,'in_service',created_at,updated_at FROM vehicles WHERE min_licence='B' LIMIT 1`, n)
		if err != nil {
			t.Fatal(err)
		}
		v, _ := id.LastInsertId()
		return v
	}
	v1, v2, v3 := van(), van(), van()
	kari, ola := newDriverID(t, app, "B"), newDriverID(t, app, "B")
	shift := func(driver int64, vehicle any) int64 {
		body := shiftBody(driver, day, 360, 840)
		body["vehicleId"] = vehicle
		r := c.write("POST", "/api/shifts", body)
		expect(t, r, 201)
		return num(r.body["id"])
	}
	first, second := shift(kari, v1), shift(ola, v2)
	vehicleOf := func(id int64) int64 { return app.one("SELECT COALESCE(vehicle_id,0) FROM shifts WHERE id=?", id) }
	same := func(what string, id, want int64) {
		t.Helper()
		if got := vehicleOf(id); got != want {
			t.Fatalf("%s: vehicle %d, want %d", what, got, want)
		}
	}
	made := c.write("POST", "/api/routes", map[string]any{"depotId": 1, "plannedOn": day, "driverId": kari, "vehicleId": v3, "departsAt": localInstant(day, 420).UnixMilli()})
	expect(t, made, 201)
	route, code := app.one("SELECT MAX(id) FROM routes"), ""
	if err := app.store.db.QueryRow("SELECT code FROM routes WHERE id=?", route).Scan(&code); err != nil {
		t.Fatal(err)
	}
	same("a new route", first, v3)
	move := func(body map[string]any) reply {
		body["version"] = app.one("SELECT version FROM routes WHERE id=?", route)
		return c.write("PUT", fmt.Sprintf("/api/routes/%d", route), body)
	}
	version := app.one("SELECT version FROM shifts WHERE id=?", first)
	expect(t, move(map[string]any{"vehicleId": v1}), 200)
	same("the route moved", first, v1)
	if got := app.one("SELECT version FROM shifts WHERE id=?", first); got != version+1 {
		t.Fatalf("the version of the shift: %d", got)
	}
	if app.one("SELECT COUNT(*) FROM klar_audit WHERE entity='shift' AND entity_id=? AND summary LIKE '%'||?", first, code) == 0 {
		t.Fatal("the change of the shift is not in the audit log")
	}
	expect(t, move(map[string]any{"note": "a"}), 200)
	if got := app.one("SELECT version FROM shifts WHERE id=?", first); got != version+1 {
		t.Fatalf("the shift was written without a change: version %d", got)
	}

	put := func(id, driver int64, vehicle any, to int) reply {
		body := shiftBody(driver, day, 360, to)
		body["vehicleId"], body["version"] = vehicle, app.one("SELECT version FROM shifts WHERE id=?", id)
		return c.write("PUT", fmt.Sprintf("/api/shifts/%d", id), body)
	}
	refused := func(r reply) {
		t.Helper()
		expect(t, r, 422)
		if msg := fieldsOf(r)["vehicleId"]; !strings.Contains(msg, code) {
			t.Fatalf("vehicleId does not name %s: %s", code, r.raw)
		}
	}
	refused(put(first, kari, v3, 840))
	refused(put(first, kari, nil, 840))
	refused(put(second, ola, v1, 840))
	expect(t, put(first, kari, v1, 870), 200) // the rest of the shift can change

	// a shift from before the rule: the two differ, and only the route's vehicle is let through
	app.exec("UPDATE shifts SET vehicle_id=? WHERE id=?", v3, first)
	refused(put(second, ola, v1, 840)) // no shift has it, the route does
	refused(put(first, kari, nil, 870))
	expect(t, put(first, kari, v1, 870), 200)

	// the route takes the vehicle another shift was planned with
	expect(t, move(map[string]any{"vehicleId": v2}), 200)
	same("the route took it", first, v2)
	same("the shift it was taken from", second, 0)
	// with another driver it follows to that shift, and the shift it left does not hold it
	expect(t, move(map[string]any{"driverId": ola}), 200)
	same("the new driver", second, v2)
	same("the driver before", first, 0)
	expect(t, move(map[string]any{"vehicleId": nil}), 200)
	same("no vehicle", second, 0)
	expect(t, move(map[string]any{"vehicleId": v2}), 200)
	expect(t, c.write("POST", fmt.Sprintf("/api/routes/%d/status", route), map[string]any{"to": "cancelled", "version": app.one("SELECT version FROM routes WHERE id=?", route)}), 200)
	expect(t, put(second, ola, v3, 840), 200) // the route is gone, the shift is free
	expect(t, put(first, kari, v2, 870), 200)
}

// In the demo data every shift is planned with the vehicle of the open route on it.
func TestSeedShiftsHaveTheVehicleOfTheirRoute(t *testing.T) {
	app := newServer(t)
	if n := app.one(`SELECT COUNT(*) FROM routes r JOIN shifts s ON s.id=r.shift_id WHERE r.status NOT IN ('cancelled','completed') AND r.vehicle_id IS NOT s.vehicle_id`); n != 0 {
		t.Fatalf("%d open routes have another vehicle than their shift", n)
	}
}
