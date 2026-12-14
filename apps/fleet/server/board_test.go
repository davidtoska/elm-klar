package main

import (
	"fmt"
	"testing"
)

// The route board moves a card by changing the route's status with the version it saw.
func TestRouteBoardMoveIsVersionChecked(t *testing.T) {
	d := dispatcher(t)
	vehicles := d.get("/api/vehicles?status=available&depot=1&sort=capacity&dir=desc&size=1")
	expect(t, vehicles, 200)
	v := vehicles.body["items"].([]any)[0].(map[string]any)
	created := d.write("POST", "/api/routes", map[string]any{"depotId": 1, "driverId": 1, "vehicleId": num(v["id"]), "plannedOn": "2026-12-19"})
	expect(t, created, 201)
	id := num(created.body["id"])
	path := fmt.Sprintf("/api/routes/%d/status", id)
	if num(created.body["version"]) != 1 {
		t.Fatalf("new route version: %v", created.body["version"])
	}
	// a stale version is a conflict and changes nothing
	expect(t, d.write("PUT", path, map[string]any{"status": "planned", "version": 7}), 409)
	moved := d.write("PUT", path, map[string]any{"status": "planned", "version": 1})
	expect(t, moved, 200)
	if num(moved.body["version"]) != 2 || moved.body["status"] != "planned" {
		t.Fatalf("moved: %v", moved.body)
	}
	// the same version again is now stale
	expect(t, d.write("PUT", path, map[string]any{"status": "draft", "version": 1}), 409)
	// an impossible move is a conflict too, a sound one passes with the new version
	expect(t, d.write("PUT", path, map[string]any{"status": "completed", "version": 2}), 409)
	expect(t, d.write("PUT", path, map[string]any{"status": "draft", "version": 2}), 200)
	// a driver may not plan a route
	driver := as(t, "driver@fleet.test", "driver-2026")
	expect(t, driver.write("PUT", path, map[string]any{"status": "planned", "version": 3}), 403)
	// an idempotent repeat answers the stored reply
	keyed := d.send("PUT", path, map[string]any{"status": "planned", "version": 3}, "board-key-1")
	expect(t, keyed, 200)
	again := d.send("PUT", path, map[string]any{"status": "planned", "version": 3}, "board-key-1")
	expect(t, again, 200)
	if again.header.Get("Idempotent-Replay") != "true" {
		t.Fatal("repeat was not a replay")
	}
	// the board lists one day and depot, and the move is in the audit log
	list := d.get("/api/routes?day=2026-12-19&depot=1&size=200")
	expect(t, list, 200)
	if num(list.body["total"]) < 1 {
		t.Fatal("board list is empty")
	}
	log := manager(t).get(fmt.Sprintf("/api/audit?entity=route&size=50&q=%s", created.body["code"]))
	expect(t, log, 200)
	if num(log.body["total"]) < 3 {
		t.Fatalf("audit rows: %v", log.body["total"])
	}
}

func TestExceptionQueueAndAuditAccess(t *testing.T) {
	d := dispatcher(t)
	open := d.get("/api/exceptions?status=open&size=5&sort=created&dir=desc")
	expect(t, open, 200)
	items := open.body["items"].([]any)
	if len(items) == 0 {
		t.Fatal("no open exceptions in the seed")
	}
	id := num(items[0].(map[string]any)["id"])
	path := fmt.Sprintf("/api/exceptions/%d/resolve", id)
	bad := d.write("POST", path, map[string]string{"resolution": "  "})
	expect(t, bad, 422)
	if fieldsOf(bad)["resolution"] == "" {
		t.Fatal("no message on the resolution field")
	}
	expect(t, as(t, "driver@fleet.test", "driver-2026").write("POST", path, map[string]string{"resolution": "x"}), 403)
	expect(t, d.write("POST", path, map[string]string{"resolution": "Redelivered"}), 200)
	expect(t, d.write("POST", path, map[string]string{"resolution": "Again"}), 409)
	expect(t, d.get("/api/audit"), 403)
	audit := manager(t).get("/api/audit?entity=exception&action=resolve&size=5")
	expect(t, audit, 200)
	if num(audit.body["total"]) < 1 {
		t.Fatal("resolve left no audit row")
	}
}
