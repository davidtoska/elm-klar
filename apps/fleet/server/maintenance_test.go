package main

import (
	"encoding/json"
	"fmt"
	"testing"
)

const planToday = "2026-12-13"

func planList(t *testing.T, r reply) []planRow {
	t.Helper()
	expect(t, r, 200)
	var l []planRow
	if err := json.Unmarshal(r.raw, &l); err != nil {
		t.Fatal(err)
	}
	return l
}

func TestPlanDueFromLastDone(t *testing.T) {
	app := newServer(t)
	m := app.withRole("mechanic")
	// the seeded EL 10001 is first in the Due list, overdue by 12 days, and says why
	due := planList(t, m.get("/api/maintenance/due"))
	if len(due) == 0 || due[0].Plate != "EL 10001" || !due[0].Overdue || due[0].DueInDays == nil || *due[0].DueInDays > -12 {
		t.Fatalf("first due plan: %+v", due)
	}
	if due[0].Reason == "" {
		t.Fatalf("no reason: %+v", due[0])
	}
	// an interval plan counts from the last completed work, by time and by distance
	body := map[string]any{"vehicleId": due[0].VehicleID, "title": "Brake check", "kind": "service", "basis": "interval", "everyDays": 90, "everyKm": 10000,
		"leadDays": 14, "lastDoneOn": addDays(planToday, -100), "lastDoneKm": 500}
	r := m.write("POST", "/api/maintenance/plans", body)
	expect(t, r, 201)
	if r.body["nextDueOn"] != addDays(planToday, -10) || num(r.body["nextDueKm"]) != 10500 || r.body["overdue"] != true {
		t.Fatalf("created: %s", r.raw)
	}
	// without a last-done day a new plan counts from today
	delete(body, "lastDoneOn")
	delete(body, "lastDoneKm")
	r = m.write("POST", "/api/maintenance/plans", body)
	expect(t, r, 201)
	if r.body["nextDueOn"] != addDays(planToday, 90) || r.body["overdue"] != false {
		t.Fatalf("fresh: %s", r.raw)
	}
	// both rules are named on the field, and a viewer cannot write
	body["everyDays"], body["everyKm"] = nil, nil
	r = m.write("POST", "/api/maintenance/plans", body)
	expect(t, r, 422)
	if _, ok := fieldsOf(r)["everyDays"]; !ok {
		t.Fatalf("everyDays not named: %s", r.raw)
	}
	expect(t, app.withRole("viewer").write("POST", "/api/maintenance/plans", body), 403)
	tiles := m.get("/api/maintenance/tiles")
	expect(t, tiles, 200)
	if num(tiles.body["overdue"]) < 1 {
		t.Fatalf("tiles: %s", tiles.raw)
	}
}

func TestServiceDoneLateMovesNextDue(t *testing.T) {
	app := newServer(t)
	m := app.withRole("mechanic")
	today := planToday
	due := planList(t, m.get("/api/maintenance/due"))
	p := due[0]
	path := fmt.Sprintf("/api/maintenance/plans/%d", p.ID)
	edit := map[string]any{"version": p.Version, "title": p.Title, "kind": p.Kind, "basis": "interval", "everyDays": *p.EveryDays, "everyKm": *p.EveryKm,
		"leadDays": p.LeadDays, "lastDoneOn": today, "lastDoneKm": p.OdometerKm}
	// done late (today, 12 days after it fell due): the next one is a full interval from today
	r := m.write("PUT", path, edit)
	expect(t, r, 200)
	if r.body["nextDueOn"] != addDays(today, *p.EveryDays) || num(r.body["nextDueKm"]) != int64(p.OdometerKm+*p.EveryKm) || r.body["overdue"] != false {
		t.Fatalf("late: %s", r.raw)
	}
	// done early (ten days ago would be before the last one: a day in the past of the last done is
	// still taken as given): the next one moves earlier
	edit["version"], edit["lastDoneOn"] = num(r.body["version"]), addDays(today, -10)
	r = m.write("PUT", path, edit)
	expect(t, r, 200)
	if r.body["nextDueOn"] != addDays(today, *p.EveryDays-10) {
		t.Fatalf("early: %s", r.raw)
	}
	// the old version is a conflict
	expect(t, m.write("PUT", path, edit), 409)
}

func TestCalendarPlanDatesValidated(t *testing.T) {
	app := newServer(t)
	m := app.withRole("mechanic")
	today := planToday
	v := planList(t, m.get("/api/maintenance/due"))[0].VehicleID
	d1, d2, d3 := addDays(today, 30), addDays(today, 395), addDays(today, 760)
	body := func(dates []string) map[string]any {
		return map[string]any{"vehicleId": v, "title": "Tyre change", "kind": "tyres", "basis": "calendar", "rrule": "FREQ=YEARLY", "startOn": today,
			"leadDays": 14, "dates": dates}
	}
	for name, dates := range map[string][]string{"empty": {}, "descending": {d2, d1}, "duplicate": {d1, d1}, "before start": {addDays(today, -5), d1}, "not a date": {"soon"}} {
		r := m.write("POST", "/api/maintenance/plans", body(dates))
		expect(t, r, 422)
		if _, ok := fieldsOf(r)["dates"]; !ok {
			t.Fatalf("%s: dates not named: %s", name, r.raw)
		}
	}
	many := []string{}
	for i := 0; i < 61; i++ {
		many = append(many, addDays(today, 1+i))
	}
	expect(t, m.write("POST", "/api/maintenance/plans", body(many)), 422)
	noRule := body([]string{d1})
	noRule["rrule"] = ""
	r := m.write("POST", "/api/maintenance/plans", noRule)
	expect(t, r, 422)
	if _, ok := fieldsOf(r)["rrule"]; !ok {
		t.Fatalf("rrule not named: %s", r.raw)
	}
	r = m.write("POST", "/api/maintenance/plans", body([]string{d1, d2, d3}))
	expect(t, r, 201)
	if r.body["nextDueOn"] != d1 || num(r.body["datesLeft"]) != 3 {
		t.Fatalf("created: %s", r.raw)
	}
}
