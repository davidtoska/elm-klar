package main

import (
	"fmt"
	"strings"
	"testing"
)

// newDriverID makes a driver of depot 1 with a licence and answers its id.
func newDriverID(t *testing.T, app *testApp, licence string) int64 {
	t.Helper()
	body := map[string]any{"employeeNo": "T" + fmt.Sprint(app.count("drivers")+1), "name": "Test Driver " + licence, "phone": "+47 900 11 222", "depotId": 1,
		"licence": licence, "licenceExpiresOn": "2030-01-01", "coldChain": false, "contractMinWeek": 2250, "hourlyMinor": 22000}
	r := app.manager().write("POST", "/api/drivers", body)
	expect(t, r, 201)
	return num(r.body["id"])
}

// insertRoute puts a route of the driver on a day in a status, with no stops.
func insertRoute(t *testing.T, app *testApp, driver int64, day, status, code string) int64 {
	t.Helper()
	res, err := app.store.db.Exec(`INSERT INTO routes(code,depot_id,planned_on,driver_id,status,created_at,updated_at) VALUES(?,1,?,?,?,'2026-12-01T00:00:00Z','2026-12-01T00:00:00Z')`,
		code, day, driver, status)
	if err != nil {
		t.Fatal(err)
	}
	id, _ := res.LastInsertId()
	return id
}

func TestAbsenceImpact(t *testing.T) {
	app := newServer(t)
	d := newDriverID(t, app, "C1")
	tomorrow, later := addDays(todayDay, 1), addDays(todayDay, 3)
	insertRoute(t, app, d, tomorrow, "published", "OSL-TST-01")
	insertRoute(t, app, d, later, "draft", "OSL-TST-02")
	insertRoute(t, app, d, addDays(todayDay, 20), "published", "OSL-TST-03")
	for _, day := range []string{tomorrow, later} {
		if _, err := app.store.db.Exec(`INSERT INTO shifts(driver_id,depot_id,starts_at,ends_at,status,created_at,updated_at) VALUES(?,1,?,?,'planned','x','x')`,
			d, stamp(localInstant(day, 420)), stamp(localInstant(day, 930))); err != nil {
			t.Fatal(err)
		}
	}
	c := app.dispatcher()
	r := c.get(fmt.Sprintf("/api/absences/impact?driver=%d&from=%s&to=%s", d, tomorrow, later))
	expect(t, r, 200)
	shifts, routes := r.body["shifts"].([]any), r.body["routes"].([]any)
	if len(shifts) != 2 || len(routes) != 2 {
		t.Fatalf("impact: %s", r.raw)
	}
	first := routes[0].(map[string]any)
	if first["code"] != "OSL-TST-01" || first["effect"] != "exception" || routes[1].(map[string]any)["effect"] != "unassign" {
		t.Fatalf("effects: %s", r.raw)
	}
	// a bad range is a 422 on the field
	bad := c.get(fmt.Sprintf("/api/absences/impact?driver=%d&from=%s&to=%s", d, later, tomorrow))
	expect(t, bad, 422)
	if _, ok := fieldsOf(bad)["toOn"]; !ok {
		t.Fatalf("toOn not named: %s", bad.raw)
	}
	// the list for a range answers the absence once it is entered
	expect(t, c.write("POST", "/api/absences", map[string]any{"driverId": d, "fromOn": tomorrow, "toOn": later, "kind": "sick", "note": ""}), 201)
	list := c.get(fmt.Sprintf("/api/absences?from=%s&to=%s&driver=%d", tomorrow, later, d))
	expect(t, list, 200)
	if len(list.body["items"].([]any)) != 1 {
		t.Fatalf("list: %s", list.raw)
	}
	expect(t, c.get(fmt.Sprintf("/api/absences?from=%s&to=%s", tomorrow, addDays(tomorrow, 60))), 422)
}

func TestAbsenceOpensDriverAbsent(t *testing.T) {
	app := newServer(t)
	d := newDriverID(t, app, "B")
	tomorrow := addDays(todayDay, 1)
	published := insertRoute(t, app, d, tomorrow, "published", "OSL-TST-11")
	draft := insertRoute(t, app, d, addDays(tomorrow, 1), "draft", "OSL-TST-12")
	if _, err := app.store.db.Exec(`INSERT INTO shifts(driver_id,depot_id,starts_at,ends_at,status,created_at,updated_at) VALUES(?,1,?,?,'confirmed','x','x')`,
		d, stamp(localInstant(tomorrow, 420)), stamp(localInstant(tomorrow, 930))); err != nil {
		t.Fatal(err)
	}
	c := app.dispatcher()
	r := c.write("POST", "/api/absences", map[string]any{"driverId": d, "fromOn": tomorrow, "toOn": addDays(tomorrow, 1), "kind": "sick", "note": "Called in"})
	expect(t, r, 201)
	if num(r.body["cancelledShifts"]) != 1 || len(r.body["exceptions"].([]any)) != 1 || len(r.body["unassignedRoutes"].([]any)) != 1 {
		t.Fatalf("answer: %s", r.raw)
	}
	var n int
	if err := app.store.db.QueryRow("SELECT COUNT(*) FROM exceptions WHERE kind='driverAbsent' AND route_id=? AND driver_id=? AND status='open' AND severity='high'", published, d).Scan(&n); err != nil || n != 1 {
		t.Fatalf("driverAbsent exceptions: %d (%v)", n, err)
	}
	var status string
	if err := app.store.db.QueryRow("SELECT status FROM shifts WHERE driver_id=?", d).Scan(&status); err != nil || status != "cancelled" {
		t.Fatalf("shift %q (%v)", status, err)
	}
	var driver *int64
	if err := app.store.db.QueryRow("SELECT driver_id FROM routes WHERE id=?", draft).Scan(&driver); err != nil || driver != nil {
		t.Fatalf("draft route still has driver %v (%v)", driver, err)
	}
	// the queue shows it
	q := c.get("/api/exceptions?kind=driverAbsent&pageSize=100")
	expect(t, q, 200)
	if !strings.Contains(string(q.raw), "driverAbsent") {
		t.Fatalf("the queue does not list it: %s", q.raw)
	}
	// the same days again clash
	expect(t, c.write("POST", "/api/absences", map[string]any{"driverId": d, "fromOn": tomorrow, "toOn": tomorrow, "kind": "vacation"}), 422)
	// a viewer cannot enter one, and removing it works
	expect(t, app.withRole("viewer").write("POST", "/api/absences", map[string]any{"driverId": d, "fromOn": tomorrow, "toOn": tomorrow, "kind": "sick"}), 403)
	id := num(r.body["absence"].(map[string]any)["id"])
	expect(t, c.write("DELETE", fmt.Sprintf("/api/absences/%d", id), nil), 200)
	expect(t, c.write("DELETE", fmt.Sprintf("/api/absences/%d", id), nil), 404)
}

func TestDriverHoursSummary(t *testing.T) {
	app := newServer(t)
	b := newDriverID(t, app, "B")
	c1 := newDriverID(t, app, "C1")
	today := todayDay
	monday := mondayOf(today)
	// this week: two shifts of 8 hours with a 30 minute break each (450 + 450 minutes)
	// the four weeks before: 4 x 480 minutes, so the average is 480
	add := func(day string) {
		if _, err := app.store.db.Exec(`INSERT INTO shifts(driver_id,depot_id,starts_at,ends_at,break_min,status,created_at,updated_at) VALUES(?,1,?,?,30,'planned','x','x')`,
			c1, stamp(localInstant(day, 420)), stamp(localInstant(day, 960))); err != nil { // 07:00-16:00 = 540 - 30 = 510
			t.Fatal(err)
		}
	}
	add(monday)
	add(addDays(monday, 1))
	for w := 1; w <= 4; w++ {
		add(addDays(monday, -7*w))
	}
	// a cancelled shift does not count
	if _, err := app.store.db.Exec(`INSERT INTO shifts(driver_id,depot_id,starts_at,ends_at,break_min,status,created_at,updated_at) VALUES(?,1,?,?,0,'cancelled','x','x')`,
		c1, stamp(localInstant(addDays(monday, 2), 420)), stamp(localInstant(addDays(monday, 2), 960))); err != nil {
		t.Fatal(err)
	}
	rt := insertRoute(t, app, c1, monday, "completed", "OSL-TST-21")
	if _, err := app.store.db.Exec("UPDATE routes SET planned_drive_min=300 WHERE id=?", rt); err != nil {
		t.Fatal(err)
	}
	r := app.dispatcher().get(fmt.Sprintf("/api/drivers/%d", c1))
	expect(t, r, 200)
	h := r.body["hours"].(map[string]any)
	if num(h["weekMin"]) != 1020 || num(h["avg4Min"]) != 510 || num(h["contractMin"]) != 2250 || num(h["driveWeekMin"]) != 300 || num(h["driveLimitMin"]) != 3360 {
		t.Fatalf("hours: %s", r.raw)
	}
	if r.body["subject"] != true || r.body["licenceDays"] == nil {
		t.Fatalf("detail: %s", r.raw)
	}
	// a driver with a B licence is not subject to the driving-time rules
	rb := app.dispatcher().get(fmt.Sprintf("/api/drivers/%d", b))
	expect(t, rb, 200)
	if rb.body["subject"] != false || num(rb.body["hours"].(map[string]any)["weekMin"]) != 0 {
		t.Fatalf("B driver: %s", rb.raw)
	}
}

func TestDriverFormRoundTrip(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	id := newDriverID(t, app, "C")
	d := m.get(fmt.Sprintf("/api/drivers/%d", id))
	expect(t, d, 200)
	body := map[string]any{"version": d.body["version"], "employeeNo": d.body["employeeNo"], "name": "Renamed Driver", "phone": "900 11 223", "depotId": 1,
		"licence": "CE", "licenceExpiresOn": "2031-02-03", "coldChain": true, "contractMinWeek": 2000, "hourlyMinor": 25000}
	u := m.write("PUT", fmt.Sprintf("/api/drivers/%d", id), body)
	expect(t, u, 200)
	if u.body["name"] != "Renamed Driver" || u.body["licence"] != "CE" || num(u.body["version"]) != 2 {
		t.Fatalf("updated: %s", u.raw)
	}
	// the stale version is a conflict that carries the current record
	stale := m.write("PUT", fmt.Sprintf("/api/drivers/%d", id), body)
	expect(t, stale, 409)
	// a duplicate employee number and a bad phone land on their fields
	body["version"], body["employeeNo"], body["phone"] = 2, "1001", "12"
	bad := m.write("PUT", fmt.Sprintf("/api/drivers/%d", id), body)
	expect(t, bad, 422)
	if f := fieldsOf(bad); f["employeeNo"] == "" || f["phone"] == "" {
		t.Fatalf("fields: %s", bad.raw)
	}
	// a dispatcher cannot write drivers
	expect(t, app.dispatcher().write("POST", "/api/drivers", body), 403)
	// a driver with an open route cannot be deactivated; without one it can
	insertRoute(t, app, id, addDays(todayDay, 2), "draft", "OSL-TST-31")
	expect(t, m.write("POST", fmt.Sprintf("/api/drivers/%d/deactivate", id), map[string]any{"version": 2}), 409)
	if _, err := app.store.db.Exec("UPDATE routes SET status='completed' WHERE code='OSL-TST-31'"); err != nil {
		t.Fatal(err)
	}
	off := m.write("POST", fmt.Sprintf("/api/drivers/%d/deactivate", id), map[string]any{"version": 2})
	expect(t, off, 200)
	if off.body["active"] != false {
		t.Fatalf("deactivated: %s", off.raw)
	}
	// the list filters and exports
	l := m.get("/api/drivers?licence=CE&status=inactive&q=Renamed")
	expect(t, l, 200)
	if len(l.body["items"].([]any)) != 1 {
		t.Fatalf("list: %s", l.raw)
	}
	csv := m.get("/api/drivers/export.csv?q=Renamed")
	expect(t, csv, 200)
}
