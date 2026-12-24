package main

import (
	"fmt"
	"strings"
	"testing"
)

// The rows add up to the summary in every grouping, the summary does not move with the grouping,
// and the cost is what the tables give, to the øre.
func TestUtilisationReport(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	const period = "from=2026-06-01&to=2026-12-12"
	sums := []string{"routes", "stops", "kmX10", "loadG", "capacityG", "driveMin", "workMin", "shiftMin", "daysUsed", "daysOpen", "costMinor"}
	var cost, stops int64
	for _, group := range []string{"kind", "vehicle", "driver", "depot"} {
		r := m.get("/api/reports/utilisation?" + period + "&group=" + group)
		rows := reportRows(t, r)
		if len(rows) < 2 {
			t.Fatalf("%s: %d rows", group, len(rows))
		}
		total := r.body["summary"].(map[string]any)
		for _, field := range sums {
			var n int64
			for _, row := range rows {
				n += num(row[field])
			}
			if n != num(total[field]) {
				t.Errorf("%s: %s adds up to %d, the summary says %d", group, field, n, num(total[field]))
			}
		}
		if cost == 0 {
			cost, stops = num(total["costMinor"]), num(total["stops"])
		}
		if num(total["costMinor"]) != cost || num(total["stops"]) != stops {
			t.Errorf("%s: the headline moved to %v for %v stops", group, total["costMinor"], total["stops"])
		}
		for _, row := range rows {
			if num(row["daysUsed"]) > num(row["daysOpen"]) || num(row["loadG"]) > num(row["capacityG"]) {
				t.Errorf("%s %v: used %v of %v days, load %v of %v", group, row["label"], row["daysUsed"], row["daysOpen"], row["loadG"], row["capacityG"])
			}
		}
	}
	want := app.one(`SELECT SUM(v.day_minor+(v.km_minor*COALESCE(r.actual_km_x10,r.planned_km_x10)+5)/10+(COALESCE(d.hourly_minor,0)*(r.planned_drive_min+r.planned_service_min+r.planned_wait_min+r.planned_break_min)+30)/60)
		FROM routes r JOIN vehicles v ON v.id=r.vehicle_id LEFT JOIN drivers d ON d.id=r.driver_id WHERE r.planned_on BETWEEN '2026-06-01' AND '2026-12-12' AND r.status IN ('out','completed')`)
	if cost != want || cost == 0 {
		t.Fatalf("cost %d, the tables give %d", cost, want)
	}

	// the dashboard's cost per stop of this month is this report's
	month := m.get("/api/reports/utilisation?from=" + todayDay[:8] + "01&to=" + todayDay).body["summary"].(map[string]any)
	tile := m.get("/api/dashboard/manager").body
	if d := num(month["costPerStopMinor"]) - num(tile["costPerStopMinor"]); d < -1 || d > 1 {
		t.Errorf("the report says %v per stop, the dashboard %v", month["costPerStopMinor"], tile["costPerStopMinor"])
	}
}

func TestUtilisationRolesAndExport(t *testing.T) {
	app := newServer(t)
	for role, want := range map[string][2]int{"admin": {200, 200}, "manager": {200, 200}, "dispatcher": {200, 200}, "viewer": {200, 200}, "driver": {403, 403}, "mechanic": {403, 403}} {
		c := app.withRole(role)
		expect(t, c.get("/api/reports/utilisation"), want[0])
		if got := c.get("/api/reports/utilisation/export.csv").status; got != want[1] {
			t.Errorf("%s: export answers %d", role, got)
		}
	}
	m := app.manager()
	expect(t, m.get("/api/reports/utilisation?group=colour"), 422)
	expect(t, m.get("/api/reports/utilisation?from=2026-12-10&to=2026-12-01"), 422)
	rows := reportRows(t, m.get("/api/reports/utilisation?group=vehicle"))
	csv := string(m.get("/api/reports/utilisation/export.csv?group=vehicle").raw)
	if n := strings.Count(strings.TrimSpace(csv), "\n"); n != len(rows) {
		t.Fatalf("%d lines for %d rows", n, len(rows))
	}
	if !strings.Contains(csv, fmt.Sprint(rows[0]["label"])) {
		t.Fatalf("no plate in %s", csv)
	}
}
