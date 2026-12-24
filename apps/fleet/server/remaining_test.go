package main

import (
	"fmt"
	"testing"
	"time"
)

// Writes that no other test reached (F33, found by the coverage run).

func TestAssignException(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	id := app.one("SELECT id FROM exceptions WHERE depot_id=1 AND status='open' ORDER BY id LIMIT 1")
	path := fmt.Sprintf("/api/exceptions/%d/assign", id)
	user := func(email string) int64 { return app.one("SELECT id FROM users WHERE email=?", email) }
	body := func(email string) map[string]any {
		return map[string]any{"version": app.exceptionVersion(id), "userId": user(email)}
	}
	expect(t, m.write("POST", path, body("dana@fleet.test")), 200)
	if app.one("SELECT assigned_to FROM exceptions WHERE id=?", id) != user("dana@fleet.test") {
		t.Fatal("not assigned")
	}
	expect(t, m.write("POST", path, body("viewer@fleet.test")), 422) // may not resolve
	stale := body("dana@fleet.test")
	stale["version"] = app.exceptionVersion(id) - 1
	expect(t, m.write("POST", path, stale), 409)
	expect(t, app.as("bjorn@fleet.test", "fleet-dispatcher-2").write("POST", path, body("dana@fleet.test")), 403)
	for _, role := range []string{"viewer", "mechanic", "driver"} {
		expect(t, app.withRole(role).write("POST", path, body("dana@fleet.test")), 403)
	}
	done := app.one("SELECT id FROM exceptions WHERE status='resolved' LIMIT 1")
	expect(t, m.write("POST", fmt.Sprintf("/api/exceptions/%d/assign", done), map[string]any{"version": app.exceptionVersion(done), "userId": user("dana@fleet.test")}), 409)
}

func TestResolveResequenceNeedsTheEstimateInTime(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	stop := app.one("SELECT s.id FROM stops s JOIN routes r ON r.id=s.route_id WHERE r.status='published' AND s.status='pending' ORDER BY s.id DESC LIMIT 1")
	id, _, err := openException(app.store.db, "lateRisk", excRefs{OrderID: app.one("SELECT order_id FROM stops WHERE id=?", stop), StopID: stop}, testNow)
	if err != nil {
		t.Fatal(err)
	}
	var day string
	if err := app.store.db.QueryRow("SELECT r.planned_on FROM routes r JOIN stops s ON s.route_id=r.id WHERE s.id=?", stop).Scan(&day); err != nil {
		t.Fatal(err)
	}
	set := func(min int) {
		if _, err := app.store.db.Exec("UPDATE stops SET eta_at=? WHERE id=?", stamp(localInstant(day, min)), stop); err != nil {
			t.Fatal(err)
		}
	}
	set(1430)
	r := app.resolve(c, id, map[string]any{"resolution": "resequence"})
	expect(t, r, 409)
	if r.body["code"] != "stillLate" || app.exceptionStatus(id) == "resolved" {
		t.Fatalf("a late stop: %s", r.raw)
	}
	set(1)
	expect(t, app.resolve(c, id, map[string]any{"resolution": "resequence"}), 200)
}

func TestResolveCreditWritesTheOrder(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	order := app.orderIn("o.status='delivered' AND o.route_id IS NOT NULL")
	id, _, err := openException(app.store.db, "missingProof", excRefs{OrderID: order}, testNow)
	if err != nil {
		t.Fatal(err)
	}
	r := app.resolve(c, id, map[string]any{"resolution": "credit"})
	expect(t, r, 422)
	if f := fieldsOf(r); f["note"] == "" || f["amountMinor"] == "" {
		t.Fatalf("fields %v", f)
	}
	expect(t, app.resolve(c, id, map[string]any{"resolution": "credit", "note": "Half the price", "amountMinor": 12505}), 200)
	if app.one("SELECT COUNT(*) FROM order_events WHERE order_id=? AND kind='credit' AND detail LIKE 'Credit 125.05%'", order) != 1 {
		t.Error("the order has no credit in its tracking")
	}
}

func TestWorkOrderEdit(t *testing.T) {
	app := newServer(t)
	m := app.withRole("mechanic")
	_, vehicle, day := app.publishedRoute()
	made := m.write("POST", "/api/work-orders", woBody(vehicle, line("Brake pads", 100, 5000)))
	expect(t, made, 201)
	path := fmt.Sprintf("/api/work-orders/%d", num(made.body["id"]))
	body := woBody(vehicle, line("Labour, workshop hours", 200, 90000))
	body["version"] = num(made.body["version"])
	body["title"] = "Brakes, front"
	r := m.write("PUT", path, body)
	expect(t, r, 200)
	if r.body["title"] != "Brakes, front" || num(r.body["labourMinor"]) != 180000 || num(r.body["partsMinor"]) != 0 {
		t.Fatalf("edited: %s", r.raw)
	}
	expect(t, m.write("PUT", path, body), 409) // the old version
	body["version"] = num(r.body["version"])
	expect(t, app.withRole("viewer").write("PUT", path, body), 403)
	expect(t, app.withRole("dispatcher").write("PUT", path, body), 403)
	body["title"] = ""
	expect(t, m.write("PUT", path, body), 422)

	// a scheduled order keeps its days, and new days over a published route open an exception
	expect(t, m.write("POST", path+"/status", map[string]any{"version": app.one("SELECT version FROM work_orders WHERE id=?", num(made.body["id"])), "status": "scheduled", "fromOn": "2027-03-01", "toOn": "2027-03-02"}), 200)
	body["title"], body["version"] = "Brakes", app.one("SELECT version FROM work_orders WHERE id=?", num(made.body["id"]))
	expect(t, m.write("PUT", path, body), 422)
	body["fromOn"], body["toOn"] = day, day
	r = m.write("PUT", path, body)
	expect(t, r, 200)
	if n, ok := r.body["opened"].([]any); !ok || len(n) == 0 {
		t.Errorf("no exception for the route of the day: %s", r.raw)
	}
	expect(t, m.write("POST", path+"/status", map[string]any{"version": num(r.body["version"]), "status": "cancelled"}), 200)
	body["version"] = app.one("SELECT version FROM work_orders WHERE id=?", num(made.body["id"]))
	expect(t, m.write("PUT", path, body), 409)
}

func TestDepartureStaysOnTheDay(t *testing.T) {
	app := newServer(t)
	d := app.manager()
	at := func(day string, min int) int64 { return localInstant(day, min).UnixMilli() }
	body := map[string]any{"depotId": 1, "plannedOn": tomorrowDay, "departsAt": at(tomorrowDay, 9*60+15)}
	r := d.write("POST", "/api/routes", body)
	expect(t, r, 201)
	var stored string
	if err := app.store.db.QueryRow("SELECT departs_at FROM routes WHERE id=?", num(r.body["id"])).Scan(&stored); err != nil {
		t.Fatal(err)
	}
	if got, _ := time.Parse(time.RFC3339, stored); got.In(osloZone()).Format("15:04") != "09:15" {
		t.Errorf("departs %s", stored)
	}
	body["departsAt"] = at(nextDay(tomorrowDay), 60)
	r = d.write("POST", "/api/routes", body)
	expect(t, r, 422)
	if fieldsOf(r)["departsAt"] == "" {
		t.Errorf("fields: %s", r.raw)
	}
}
