package main

import (
	"fmt"
	"testing"
)

func (a *testApp) publishedRoute() (route, vehicle int64, day string) {
	a.t.Helper()
	if err := a.store.db.QueryRow("SELECT id,vehicle_id,planned_on FROM routes WHERE status='published' AND vehicle_id IS NOT NULL ORDER BY id LIMIT 1").
		Scan(&route, &vehicle, &day); err != nil {
		a.t.Fatal(err)
	}
	return
}

func woBody(vehicle int64, lines ...map[string]any) map[string]any {
	ls := []any{}
	for _, l := range lines {
		ls = append(ls, l)
	}
	return map[string]any{"vehicleId": vehicle, "kind": "repair", "title": "Brakes", "dueOn": "2026-12-20", "workshop": "Fjord Auto Service", "lines": ls}
}

func line(d string, qty, unit int) map[string]any {
	return map[string]any{"description": d, "qtyX100": qty, "unitMinor": unit}
}

func TestWorkOrderLineTotals(t *testing.T) {
	app := newServer(t)
	m := app.withRole("mechanic")
	_, vehicle, _ := app.publishedRoute()
	r := m.write("POST", "/api/work-orders", woBody(vehicle, line("Labour, workshop hours", 150, 95000), line("Brake pads", 200, 15001)))
	expect(t, r, 201)
	// 1.5 h x 950.00 = 1425.00; 2 x 150.01 = 300.02
	if num(r.body["labourMinor"]) != 142500 || num(r.body["partsMinor"]) != 30002 || num(r.body["totalMinor"]) != 172502 {
		t.Fatalf("totals: %s", r.raw)
	}
	if r.body["status"] != "open" || r.body["number"] == "" {
		t.Fatalf("created: %s", r.raw)
	}
	// a line's problems land on its row
	bad := woBody(vehicle, line("Fine", 100, 100), line("", 0, -1))
	r = m.write("POST", "/api/work-orders", bad)
	expect(t, r, 422)
	f := fieldsOf(r)
	for _, k := range []string{"lines.1.description", "lines.1.qtyX100", "lines.1.unitMinor"} {
		if _, ok := f[k]; !ok {
			t.Fatalf("%s not named: %s", k, r.raw)
		}
	}
	if _, ok := f["lines.0.description"]; ok {
		t.Fatalf("row 0 is fine: %s", r.raw)
	}
	expect(t, app.withRole("viewer").write("POST", "/api/work-orders", woBody(vehicle)), 403)
}

func TestWorkOrderBlocksVehicle(t *testing.T) {
	app := newServer(t)
	m := app.withRole("mechanic")
	route, vehicle, day := app.publishedRoute()
	r := m.write("POST", "/api/work-orders", woBody(vehicle))
	expect(t, r, 201)
	id := num(r.body["id"])
	path := fmt.Sprintf("/api/work-orders/%d/status", id)
	// scheduling needs the days, and the end cannot precede the start
	expect(t, m.write("POST", path, map[string]any{"version": num(r.body["version"]), "status": "scheduled"}), 422)
	rr := m.write("POST", path, map[string]any{"version": num(r.body["version"]), "status": "scheduled", "fromOn": addDays(day, 1), "toOn": day})
	expect(t, rr, 422)
	if _, ok := fieldsOf(rr)["toOn"]; !ok {
		t.Fatalf("toOn not named: %s", rr.raw)
	}
	rr = m.write("POST", path, map[string]any{"version": num(r.body["version"]), "status": "scheduled", "fromOn": day, "toOn": day})
	expect(t, rr, 200)
	// the planner now refuses the vehicle on those days
	in, err := loadPlanInput(app.store.db, route)
	if err != nil {
		t.Fatal(err)
	}
	if codes(computeSchedule(in))["vehicleUnavailable"] != 1 {
		t.Fatal("scheduled order does not block the vehicle")
	}
	// a cancelled order frees it again
	rr = m.write("POST", path, map[string]any{"version": num(rr.body["version"]), "status": "cancelled"})
	expect(t, rr, 200)
	in, _ = loadPlanInput(app.store.db, route)
	if codes(computeSchedule(in))["vehicleUnavailable"] != 0 {
		t.Fatal("cancelled order still blocks")
	}
	// a closed order cannot go on
	expect(t, m.write("POST", path, map[string]any{"version": num(rr.body["version"]), "status": "in_progress"}), 409)
}

func TestWorkOrderOpensVehicleUnavailable(t *testing.T) {
	app := newServer(t)
	m := app.withRole("mechanic")
	route, vehicle, day := app.publishedRoute()
	r := m.write("POST", "/api/work-orders", woBody(vehicle))
	expect(t, r, 201)
	path := fmt.Sprintf("/api/work-orders/%d/status", num(r.body["id"]))
	rr := m.write("POST", path, map[string]any{"version": num(r.body["version"]), "status": "scheduled", "fromOn": day, "toOn": day})
	expect(t, rr, 200)
	opened, _ := rr.body["opened"].([]any)
	if len(opened) != 1 {
		t.Fatalf("exceptions opened: %s", rr.raw)
	}
	if n := app.one("SELECT COUNT(*) FROM exceptions WHERE kind='vehicleUnavailable' AND route_id=? AND vehicle_id=? AND status<>'resolved'", route, vehicle); n != 1 {
		t.Fatalf("exceptions in the table: %d", n)
	}
	// a second order over the same day does not open a second exception for the same route
	r2 := m.write("POST", "/api/work-orders", woBody(vehicle))
	expect(t, r2, 201)
	expect(t, m.write("POST", fmt.Sprintf("/api/work-orders/%d/status", num(r2.body["id"])),
		map[string]any{"version": num(r2.body["version"]), "status": "scheduled", "fromOn": day, "toOn": day}), 200)
	if n := app.one("SELECT COUNT(*) FROM exceptions WHERE kind='vehicleUnavailable' AND route_id=? AND status<>'resolved'", route); n != 1 {
		t.Fatalf("duplicate exceptions: %d", n)
	}
}

func TestWorkOrderDoneMovesPlan(t *testing.T) {
	app := newServer(t)
	m := app.withRole("mechanic")
	due := planList(t, m.get("/api/maintenance/due"))
	p := due[0]
	body := woBody(p.VehicleID, line("Labour, service", 100, 95000))
	body["kind"], body["planId"], body["title"] = "planned", p.ID, p.Title
	r := m.write("POST", "/api/work-orders", body)
	expect(t, r, 201)
	path := fmt.Sprintf("/api/work-orders/%d/status", num(r.body["id"]))
	v := num(r.body["version"])
	expect(t, m.write("POST", path, map[string]any{"version": v, "status": "done", "odometerKm": p.OdometerKm}), 409) // open cannot jump to done
	rr := m.write("POST", path, map[string]any{"version": v, "status": "scheduled", "fromOn": planToday, "toOn": planToday})
	expect(t, rr, 200)
	rr = m.write("POST", path, map[string]any{"version": num(rr.body["version"]), "status": "in_progress"})
	expect(t, rr, 200)
	if s := app.one("SELECT COUNT(*) FROM vehicles WHERE id=? AND status='workshop'", p.VehicleID); s != 1 {
		t.Fatal("vehicle not in the workshop while in progress")
	}
	v = num(rr.body["version"])
	// an odometer below the vehicle's is refused on its field
	rr = m.write("POST", path, map[string]any{"version": v, "status": "done", "odometerKm": p.OdometerKm - 1})
	expect(t, rr, 422)
	if _, ok := fieldsOf(rr)["odometerKm"]; !ok {
		t.Fatalf("odometerKm not named: %s", rr.raw)
	}
	km := p.OdometerKm + 120
	rr = m.write("POST", path, map[string]any{"version": v, "status": "done", "odometerKm": km})
	expect(t, rr, 200)
	if rr.body["status"] != "done" || rr.body["completedAt"] == nil {
		t.Fatalf("done: %s", rr.raw)
	}
	got := planList(t, m.get(fmt.Sprintf("/api/maintenance/plans?vehicle=%d", p.VehicleID)))
	for _, q := range got {
		if q.ID != p.ID {
			continue
		}
		if q.LastDoneOn == nil || *q.LastDoneOn != planToday || q.LastDoneKm == nil || *q.LastDoneKm != km || q.Overdue {
			t.Fatalf("plan after done: %+v", q)
		}
		if p.EveryDays != nil && (q.NextDueOn == nil || *q.NextDueOn != addDays(planToday, *p.EveryDays)) {
			t.Fatalf("next due: %+v", q)
		}
		return
	}
	t.Fatal("plan not listed")
}

func TestWorkOrderList(t *testing.T) {
	app := newServer(t)
	m := app.withRole("mechanic")
	r := m.get("/api/work-orders?filter=active&sort=due&dir=asc")
	expect(t, r, 200)
	items, _ := r.body["items"].([]any)
	if len(items) == 0 {
		t.Fatalf("no active orders: %s", r.raw)
	}
	for _, it := range items {
		if s := it.(map[string]any)["status"]; s == "done" || s == "cancelled" {
			t.Fatalf("closed order in active: %s", r.raw)
		}
	}
	id := num(items[0].(map[string]any)["id"])
	d := m.get(fmt.Sprintf("/api/work-orders/%d", id))
	expect(t, d, 200)
	if _, ok := d.body["lines"].([]any); !ok {
		t.Fatalf("detail: %s", d.raw)
	}
	expect(t, m.get("/api/work-orders?status=bogus"), 422)
	expect(t, m.get("/api/work-orders/999999"), 404)
}
