package main

import (
	"fmt"
	"strings"
	"testing"
)

func weekBody(depot int64, from, to string) map[string]any {
	return map[string]any{"depotId": depot, "fromWeek": from, "toWeek": to}
}

// Two drivers with a shift each day copied four weeks ahead: one is absent on a day, one has a
// shift in the way, and one shift breaks the rest rule. Each is reported with its rule.
func TestCopyWeekReportsSkipped(t *testing.T) {
	app := newServer(t)
	dana := app.dispatcher()
	from, to := mondayOf(addDays(todayDay, 60)), addDays(mondayOf(addDays(todayDay, 60)), 7)
	a, b := newDriverID(t, app, "B"), newDriverID(t, app, "B")
	for n := 0; n < 3; n++ {
		expect(t, dana.write("POST", "/api/shifts", shiftBody(a, addDays(from, n), 360, 840)), 201)
		expect(t, dana.write("POST", "/api/shifts", shiftBody(b, addDays(from, n), 420, 900)), 201)
	}
	cancelled := app.one("SELECT id FROM shifts WHERE driver_id=? ORDER BY starts_at DESC LIMIT 1", b)
	expect(t, dana.write("POST", fmt.Sprintf("/api/shifts/%d/status", cancelled), map[string]any{"version": 1, "status": "cancelled"}), 200)
	expect(t, app.withRole("manager").write("POST", "/api/absences", map[string]any{"driverId": a, "fromOn": to, "toOn": to, "kind": "vacation", "note": ""}), 201)
	expect(t, dana.write("POST", "/api/shifts", shiftBody(b, to, 600, 1080)), 201)             // the first copy of b overlaps this one
	expect(t, dana.write("POST", "/api/shifts", shiftBody(a, addDays(to, 1), 900, 1260)), 201) // both later ones of a end within its rest
	before := app.count("shifts")

	r := dana.write("POST", "/api/shifts/copy-week", weekBody(1, from, to))
	expect(t, r, 200)
	skipped := r.body["skipped"].([]any)
	if num(r.body["created"]) != 1 || len(skipped) != 4 || app.count("shifts") != before+1 {
		t.Fatalf("created %v, skipped %v", r.body["created"], skipped)
	}
	reasons := map[string]string{}
	for _, one := range skipped {
		row := one.(map[string]any)
		reasons[fmt.Sprint(num(row["driverId"]), row["day"])] = row["reason"].(string)
	}
	for key, want := range map[string]string{
		fmt.Sprint(a, to): "absent", fmt.Sprint(a, addDays(to, 1)): "rest", fmt.Sprint(b, to): "already has a shift", fmt.Sprint(a, addDays(to, 2)): "rest",
	} {
		if !strings.Contains(reasons[key], want) {
			t.Errorf("%s: %q does not say %q", key, reasons[key], want)
		}
	}
	// the same wall clock, planned, and in the week asked for
	if app.one("SELECT COUNT(*) FROM shifts WHERE driver_id=? AND status='planned' AND starts_at=?", b, stamp(localInstant(addDays(to, 1), 420))) != 1 {
		t.Error("the copy is not at the same local time")
	}
}

func TestCopyWeekRulesAndRoles(t *testing.T) {
	app := newServer(t)
	this := mondayOf(todayDay)
	next := addDays(this, 7)
	for _, body := range []map[string]any{weekBody(0, this, next), weekBody(1, addDays(this, 1), next), weekBody(1, this, this), weekBody(1, this, addDays(this, -7))} {
		expect(t, app.dispatcher().write("POST", "/api/shifts/copy-week", body), 422)
	}
	for role, status := range map[string]int{"admin": 200, "manager": 200, "dispatcher": 200, "mechanic": 403, "viewer": 403, "driver": 403} {
		expect(t, app.withRole(role).write("POST", "/api/shifts/copy-week", weekBody(1, this, addDays(this, 21))), status)
	}
	expect(t, app.as("bjorn@fleet.test", "fleet-dispatcher-2").write("POST", "/api/shifts/copy-week", weekBody(1, this, next)), 403)
}

func TestShiftCover(t *testing.T) {
	app := newServer(t)
	r := app.dispatcher().get("/api/shifts?depot=1&from=2026-12-07&to=2026-12-20")
	expect(t, r, 200)
	cover := r.body["cover"].([]any)
	if len(cover) != 14 {
		t.Fatalf("%d days", len(cover))
	}
	for _, one := range cover {
		row := one.(map[string]any)
		day := row["day"].(string)
		shifts := app.one("SELECT COUNT(*) FROM shifts WHERE depot_id=1 AND status<>'cancelled' AND starts_at>=? AND starts_at<?", stamp(localInstant(day, 0)), stamp(localInstant(addDays(day, 1), 0)))
		routes := app.one("SELECT COUNT(*) FROM routes WHERE depot_id=1 AND status<>'cancelled' AND planned_on=?", day)
		if num(row["shifts"]) != shifts || num(row["routes"]) != routes || num(row["covered"]) > routes {
			t.Errorf("%s: %v, the tables say %d shifts and %d routes", day, row, shifts, routes)
		}
	}
	if app.dispatcher().get("/api/shifts?from=2026-12-07&to=2026-12-07").body["cover"] != nil {
		t.Error("cover without a depot")
	}
}

// A strict change of vehicle is refused for a draft as well, and leaves the route as it was.
func TestRouteUpdateStrict(t *testing.T) {
	app := newServer(t)
	dana := app.dispatcher()
	route := app.one(`SELECT r.id FROM routes r JOIN vehicles v ON v.id=r.vehicle_id WHERE r.status IN ('draft','published') AND r.depot_id=1 AND v.cooled=1 AND r.hard_violations=0
		AND EXISTS(SELECT 1 FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.route_id=r.id AND o.cooled=1) ORDER BY r.id LIMIT 1`)
	if route == 0 {
		t.Fatal("no planned route with chilled goods in the seed")
	}
	warm := app.one("SELECT id FROM vehicles WHERE depot_id=1 AND cooled=0 AND status='in_service' ORDER BY capacity_g DESC LIMIT 1")
	was, version := app.one("SELECT vehicle_id FROM routes WHERE id=?", route), app.one("SELECT version FROM routes WHERE id=?", route)
	if _, err := app.store.db.Exec("UPDATE routes SET status='draft' WHERE id=?", route); err != nil {
		t.Fatal(err)
	}
	path := fmt.Sprintf("/api/routes/%d", route)
	r := dana.write("PUT", path, map[string]any{"version": version, "vehicleId": warm, "strict": true})
	expect(t, r, 409)
	if !strings.Contains(string(r.raw), "coldChain") || app.one("SELECT vehicle_id FROM routes WHERE id=?", route) != was {
		t.Fatalf("refused with %s", r.raw)
	}
	expect(t, dana.write("PUT", path, map[string]any{"version": version, "vehicleId": warm}), 200) // the planner may still draft it
}
