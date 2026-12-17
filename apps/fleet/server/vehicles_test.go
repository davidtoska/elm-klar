package main

import (
	"fmt"
	"testing"
)

func vehicleBody(plate string) map[string]any {
	return map[string]any{"plate": plate, "depotId": 1, "kind": "van", "model": "Test van", "capacityG": 1200000, "capacityL": 9000, "minLicence": "B",
		"cooled": false, "tailLift": false, "rangeKm": nil, "odometerKm": 1000, "kmMinor": 450, "dayMinor": 90000}
}

func TestVehicleCreateUpdateRules(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	r := m.write("POST", "/api/vehicles", vehicleBody("ZZ 90001"))
	expect(t, r, 201)
	id := num(r.body["id"])
	if r.body["regulated"] != false || r.body["status"] != "in_service" {
		t.Fatalf("created: %s", r.raw)
	}
	// the plate is unique, capacities are above zero, an electric van needs its range
	dup := m.write("POST", "/api/vehicles", vehicleBody("ZZ 90001"))
	expect(t, dup, 422)
	if _, ok := fieldsOf(dup)["plate"]; !ok {
		t.Fatalf("plate not named: %s", dup.raw)
	}
	bad := vehicleBody("ZZ 90002")
	bad["capacityG"], bad["kind"] = 0, "electric_van"
	r = m.write("POST", "/api/vehicles", bad)
	expect(t, r, 422)
	if f := fieldsOf(r); f["capacityG"] == "" || f["rangeKm"] == "" {
		t.Fatalf("fields: %s", r.raw)
	}
	// an edit needs the version, and the odometer never goes down
	path := fmt.Sprintf("/api/vehicles/%d", id)
	edit := vehicleBody("ZZ 90001")
	edit["version"], edit["odometerKm"] = 1, 900
	r = m.write("PUT", path, edit)
	expect(t, r, 422)
	if _, ok := fieldsOf(r)["odometerKm"]; !ok {
		t.Fatalf("odometerKm not named: %s", r.raw)
	}
	edit["odometerKm"], edit["kind"] = 1500, "truck"
	r = m.write("PUT", path, edit)
	expect(t, r, 200)
	if r.body["regulated"] != true || num(r.body["version"]) != 2 || num(r.body["odometerKm"]) != 1500 {
		t.Fatalf("updated: %s", r.raw)
	}
	// the old version is a conflict
	expect(t, m.write("PUT", path, edit), 409)
	// a viewer reads but cannot write
	v := app.withRole("viewer")
	expect(t, v.get(path), 200)
	expect(t, v.write("PUT", path, edit), 403)
	expect(t, v.write("POST", "/api/vehicles", vehicleBody("ZZ 90003")), 403)
	expect(t, app.driver().get(path), 403)
}

func TestVehicleRetireRefusedWithRoutes(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	r := m.write("POST", "/api/vehicles", vehicleBody("ZZ 91001"))
	expect(t, r, 201)
	id := num(r.body["id"])
	route := insertRoute(t, app, 1, addDays(todayDay, 2), "published", "OSL-TST-91")
	app.exec("UPDATE routes SET vehicle_id=? WHERE id=?", id, route)
	path := fmt.Sprintf("/api/vehicles/%d/retire", id)
	refused := m.write("POST", path, map[string]any{"version": 1})
	expect(t, refused, 409)
	if refused.body["code"] != "hasFutureRoutes" {
		t.Fatalf("refusal: %s", refused.raw)
	}
	// a completed route in the past does not hold it
	app.exec("UPDATE routes SET status='completed', planned_on=? WHERE id=?", addDays(todayDay, -3), route)
	done := m.write("POST", path, map[string]any{"version": 1})
	expect(t, done, 200)
	if done.body["status"] != "retired" {
		t.Fatalf("retired: %s", done.raw)
	}
	expect(t, m.write("POST", path, map[string]any{"version": 2}), 409)
}

func TestVehicleUse(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	r := m.write("POST", "/api/vehicles", vehicleBody("ZZ 92001"))
	expect(t, r, 201)
	id := num(r.body["id"])
	monday := mondayOf(todayDay)
	last := addDays(monday, -7)
	// last week: two routes, 100 km and 50 km, loads 50 % and 100 % of 1 200 kg; this week: none
	for i, spec := range [][3]int{{1000, 600000, 0}, {500, 1200000, 0}} {
		route := insertRoute(t, app, 1, addDays(last, i), "completed", fmt.Sprintf("OSL-TST-92%d", i))
		app.exec("UPDATE routes SET vehicle_id=?, planned_km_x10=?, peak_g=? WHERE id=?", id, spec[0], spec[1], route)
	}
	// a cancelled work order does not count; a done one over three days of last week does
	app.exec(`INSERT INTO work_orders(number,vehicle_id,kind,title,status,due_on,from_on,to_on,created_at,updated_at) VALUES('WO-T1',?,'repair','Brakes','done',?,?,?,'x','x')`,
		id, last, last, addDays(last, 2))
	app.exec(`INSERT INTO work_orders(number,vehicle_id,kind,title,status,due_on,from_on,to_on,created_at,updated_at) VALUES('WO-T2',?,'repair','Tyres','cancelled',?,?,?,'x','x')`,
		id, last, addDays(last, 4), addDays(last, 5))
	u := m.get(fmt.Sprintf("/api/vehicles/%d/use?from=%s&to=%s", id, last, addDays(monday, 6)))
	expect(t, u, 200)
	weeks := u.body["weeks"].([]any)
	if len(weeks) != 2 {
		t.Fatalf("weeks: %s", u.raw)
	}
	w0, w1 := weeks[0].(map[string]any), weeks[1].(map[string]any)
	if w0["weekStart"] != last || num(w0["km"]) != 150 || num(w0["loadPct"]) != 75 || num(w0["routes"]) != 2 || num(w0["workshopDays"]) != 3 {
		t.Fatalf("last week: %v", w0)
	}
	if num(w1["km"]) != 0 || num(w1["workshopDays"]) != 0 || num(w1["loadPct"]) != 0 {
		t.Fatalf("this week: %v", w1)
	}
	// a bad range is a 422 on the field, an unknown vehicle 404
	bad := m.get(fmt.Sprintf("/api/vehicles/%d/use?from=%s&to=%s", id, monday, last))
	expect(t, bad, 422)
	if _, ok := fieldsOf(bad)["to"]; !ok {
		t.Fatalf("to not named: %s", bad.raw)
	}
	expect(t, m.get("/api/vehicles/999999/use"), 404)
	// the default is eight weeks
	def := m.get(fmt.Sprintf("/api/vehicles/%d/use", id))
	expect(t, def, 200)
	if n := len(def.body["weeks"].([]any)); n != 8 && n != 9 {
		t.Fatalf("default weeks: %d", n)
	}
}
