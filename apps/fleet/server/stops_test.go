package main

import (
	"bytes"
	"fmt"
	"strings"
	"testing"
)

// Execution tests of plan section 9 (F13): the driver's route, the stops, the proof files.

const demoRoute = "OSL-" + todayTag + "-01" // Ola's route, out, its next stop has proof, cash and the code 4821

// pngBytes is a small file that starts like a PNG; n makes two files differ.
func pngBytes(n int) []byte {
	return append([]byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n'}, []byte(fmt.Sprintf("picture %d", n))...)
}

// nextStop is the first stop of a route that is not recorded.
func (a *testApp) nextStop(code string) (id int64, version int) {
	a.t.Helper()
	id = a.one("SELECT id FROM stops WHERE route_id=? AND status IN ('pending','arrived') ORDER BY seq LIMIT 1", a.routeID(code))
	return id, int(a.one("SELECT version FROM stops WHERE id=?", id))
}

func (a *testApp) stopVersion(id int64) int {
	return int(a.one("SELECT version FROM stops WHERE id=?", id))
}

func (a *testApp) arrive(c *client, id int64) reply {
	return c.write("POST", fmt.Sprintf("/api/stops/%d/arrive", id), map[string]any{"version": a.stopVersion(id)})
}

func (a *testApp) complete(c *client, id int64, body map[string]any) reply {
	body["version"] = a.stopVersion(id)
	return c.write("POST", fmt.Sprintf("/api/stops/%d/complete", id), body)
}

func (a *testApp) addFile(c *client, id int64, n int) reply {
	return c.upload(fmt.Sprintf("/api/stops/%d/files", id), fmt.Sprintf("file-%d-%d", id, n), "door.png", pngBytes(n))
}

// plainNext makes the next stop of the route an ordinary one: no proof, no cash, no code, 3 parcels.
func (a *testApp) plainNext(code string) (stop, order int64) {
	a.t.Helper()
	stop, _ = a.nextStop(code)
	order = a.one("SELECT order_id FROM stops WHERE id=?", stop)
	a.exec("UPDATE orders SET pod_required=0,cod_minor=0,delivery_code=NULL,parcels=3,service='delivery' WHERE id=?", order)
	return stop, order
}

func TestMyRouteHasTheStopsAndNeverTheCode(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	r := ola.get("/api/my/route")
	expect(t, r, 200)
	route := r.body["route"].(map[string]any)
	if route["code"] != demoRoute || route["status"] != "out" {
		t.Fatalf("route %v", route)
	}
	stops := r.body["stops"].([]any)
	if len(stops) != 9 {
		t.Fatalf("%d stops", len(stops))
	}
	next := stops[3].(map[string]any)
	if next["status"] != "pending" || next["codeRequired"] != true || next["podRequired"] != true || num(next["codMinor"]) != 125000 {
		t.Fatalf("next stop %v", next)
	}
	// TestDriverNeverSeesCode: the digits and the field that would hold them are nowhere in the bytes
	for _, bad := range []string{"4821", "deliveryCode", "delivery_code"} {
		if bytes.Contains(r.raw, []byte(bad)) {
			t.Fatalf("the run sheet carries %q", bad)
		}
	}
	expect(t, app.manager().get("/api/my/route"), 404) // a manager has no route of their own
}

func TestStopSequenceEnforced(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	second := app.one("SELECT id FROM stops WHERE route_id=? AND status='pending' ORDER BY seq LIMIT 1 OFFSET 1", app.routeID(demoRoute))
	r := app.arrive(ola, second)
	expect(t, r, 409)
	if r.body["code"] != "outOfSequence" {
		t.Fatalf("code %v", r.body["code"])
	}
	first, _ := app.nextStop(demoRoute)
	expect(t, app.arrive(ola, first), 200)
	r = ola.write("POST", fmt.Sprintf("/api/stops/%d/arrive", first), map[string]any{"version": 1})
	expect(t, r, 409) // a stale version, and the stop is arrived anyway
	app.noBreaks()
}

func TestDeliverNeedsProofWhenRequired(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	id, _ := app.nextStop(demoRoute)
	expect(t, app.complete(ola, id, map[string]any{"outcome": "delivered"}), 409) // not arrived
	expect(t, app.arrive(ola, id), 200)
	body := map[string]any{"outcome": "delivered", "recipient": "Hanne Berg", "codCollectedMinor": 125000, "deliveryCode": "4821"}
	r := app.complete(ola, id, body)
	expect(t, r, 409)
	if r.body["code"] != "podRequired" {
		t.Fatalf("code %v", r.body["code"])
	}
	expect(t, app.addFile(ola, id, 1), 201)
	body["recipient"] = ""
	order := app.one("SELECT order_id FROM stops WHERE id=?", id)
	app.exec("UPDATE orders SET recipient_name='' WHERE id=?", order)
	expect(t, app.complete(ola, id, body), 409) // a photo is not enough without a name
	body["recipient"] = "Hanne Berg"
	r = app.complete(ola, id, body)
	expect(t, r, 200)
	if r.body["status"] != "delivered" || app.orderStatus(order) != "delivered" {
		t.Fatalf("stop %v, order %s", r.body["status"], app.orderStatus(order))
	}
	if app.one("SELECT COUNT(*) FROM order_messages WHERE order_id=? AND template='delivered'", order) != 1 {
		t.Fatal("the recipient was not told")
	}
	app.noBreaks()
}

func TestCashOnDeliveryMustMatch(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	id, _ := app.nextStop(demoRoute)
	expect(t, app.arrive(ola, id), 200)
	expect(t, app.addFile(ola, id, 1), 201)
	r := app.complete(ola, id, map[string]any{"outcome": "delivered", "recipient": "Hanne", "codCollectedMinor": 100000, "deliveryCode": "4821"})
	expect(t, r, 422)
	if fieldsOf(r)["codCollectedMinor"] == "" {
		t.Fatalf("fields %v", fieldsOf(r))
	}
	if status := app.one("SELECT status='arrived' FROM stops WHERE id=?", id); status != 1 {
		t.Fatal("a refused delivery changed the stop")
	}
}

func TestDeliveryCodeMustMatch(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	id, _ := app.nextStop(demoRoute)
	order := app.one("SELECT order_id FROM stops WHERE id=?", id)
	expect(t, app.arrive(ola, id), 200)
	expect(t, app.addFile(ola, id, 1), 201)
	body := map[string]any{"outcome": "delivered", "recipient": "Hanne", "codCollectedMinor": 125000, "deliveryCode": "0000"}
	r := app.complete(ola, id, body)
	expect(t, r, 422)
	if !strings.Contains(fieldsOf(r)["deliveryCode"], "does not match") {
		t.Fatalf("fields %v", fieldsOf(r))
	}
	if app.one("SELECT status='arrived' FROM stops WHERE id=?", id) != 1 {
		t.Fatal("the stop moved on a wrong code")
	}
	if n := app.one("SELECT COUNT(*) FROM order_events WHERE order_id=? AND kind='codeRefused'", order); n != 1 {
		t.Fatalf("%d codeRefused events", n)
	}
	body["deliveryCode"] = ""
	r = app.complete(ola, id, body)
	expect(t, r, 422) // no code at all is refused too, and writes no event
	if n := app.one("SELECT COUNT(*) FROM order_events WHERE order_id=? AND kind='codeRefused'", order); n != 1 {
		t.Fatalf("%d codeRefused events after an empty code", n)
	}
	body["deliveryCode"] = "4821"
	expect(t, app.complete(ola, id, body), 200)
	app.noBreaks()
}

func TestFailNeedsNoCodeAndOpensException(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	id, _ := app.nextStop(demoRoute) // the stop with a code: a failure needs none
	order := app.one("SELECT order_id FROM stops WHERE id=?", id)
	expect(t, app.arrive(ola, id), 200)
	r := app.complete(ola, id, map[string]any{"outcome": "failed"})
	expect(t, r, 422)
	if fieldsOf(r)["reason"] == "" {
		t.Fatalf("fields %v", fieldsOf(r))
	}
	r = app.complete(ola, id, map[string]any{"outcome": "failed", "reason": "nobodyHome"})
	expect(t, r, 200)
	if app.orderStatus(order) != "failed" {
		t.Fatalf("order %s", app.orderStatus(order))
	}
	if app.one("SELECT COUNT(*) FROM exceptions WHERE order_id=? AND status='open' AND kind='failedDelivery'", order) != 1 {
		t.Fatal("no failedDelivery exception")
	}
	if app.one("SELECT COUNT(*) FROM order_messages WHERE order_id=? AND template='failed'", order) != 1 {
		t.Fatal("the recipient was not told")
	}
	app.noBreaks()
}

func TestPartialOpensException(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	id, order := app.plainNext(demoRoute)
	expect(t, app.arrive(ola, id), 200)
	expect(t, app.complete(ola, id, map[string]any{"outcome": "partial", "reason": "damaged"}), 422) // how many?
	expect(t, app.complete(ola, id, map[string]any{"outcome": "partial", "reason": "damaged", "parcelsDone": 3}), 422)
	r := app.complete(ola, id, map[string]any{"outcome": "partial", "reason": "damaged", "parcelsDone": 2})
	expect(t, r, 200)
	if app.orderStatus(order) != "out" || r.body["status"] != "partial" {
		t.Fatalf("order %s stop %v", app.orderStatus(order), r.body["status"])
	}
	if app.one("SELECT COUNT(*) FROM exceptions WHERE order_id=? AND status='open' AND kind='damaged'", order) != 1 {
		t.Fatal("no damaged exception")
	}
	app.noBreaks()
}

func TestLateReasonRecorded(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	id, order := app.plainNext(demoRoute)
	app.exec("UPDATE orders SET window_from_min=420,window_to_min=480 WHERE id=?", order) // closes 08:00, the clock is 10:30
	expect(t, app.arrive(ola, id), 200)
	expect(t, app.complete(ola, id, map[string]any{"outcome": "delivered", "lateReason": "lunch"}), 422)
	r := app.complete(ola, id, map[string]any{"outcome": "delivered", "lateReason": "traffic"})
	expect(t, r, 200)
	var reason string
	var late, onTime int
	if err := app.store.db.QueryRow("SELECT late_reason,late_min,on_time FROM stops WHERE id=?", id).Scan(&reason, &late, &onTime); err != nil {
		t.Fatal(err)
	}
	if reason != "traffic" || late != 150 || onTime != 0 {
		t.Fatalf("reason %s late %d onTime %d", reason, late, onTime)
	}
	// without a reason the server writes previousStop
	id2, order2 := app.plainNext(demoRoute)
	app.exec("UPDATE orders SET window_from_min=420,window_to_min=480 WHERE id=?", order2)
	expect(t, app.arrive(ola, id2), 200)
	expect(t, app.complete(ola, id2, map[string]any{"outcome": "delivered"}), 200)
	var other string
	_ = app.store.db.QueryRow("SELECT late_reason FROM stops WHERE id=?", id2).Scan(&other)
	if other != "previousStop" {
		t.Fatalf("late reason %q", other)
	}
}

func TestLateRiskOpensOnce(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	last := app.one("SELECT order_id FROM stops WHERE route_id=? AND status='pending' ORDER BY seq DESC LIMIT 1", app.routeID(demoRoute))
	app.exec("UPDATE orders SET window_from_min=0,window_to_min=1 WHERE id=?", last)
	app.plainNext(demoRoute)
	id, _ := app.nextStop(demoRoute)
	expect(t, app.arrive(ola, id), 200)
	expect(t, app.complete(ola, id, map[string]any{"outcome": "delivered"}), 200)
	count := func() int64 {
		return app.one("SELECT COUNT(*) FROM exceptions WHERE order_id=? AND kind='lateRisk' AND status<>'resolved'", last)
	}
	if count() != 1 {
		t.Fatalf("%d lateRisk exceptions", count())
	}
	id2, _ := app.plainNext(demoRoute)
	expect(t, app.arrive(ola, id2), 200)
	expect(t, app.complete(ola, id2, map[string]any{"outcome": "delivered"}), 200)
	if count() != 1 {
		t.Fatalf("%d lateRisk exceptions after a second recording", count())
	}
}

func TestReprojectMovesEtas(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	route := app.routeID(demoRoute)
	app.exec("UPDATE stops SET eta_at='' WHERE route_id=? AND status='pending'", route)
	id, _ := app.plainNext(demoRoute)
	expect(t, app.arrive(ola, id), 200)
	expect(t, app.complete(ola, id, map[string]any{"outcome": "delivered"}), 200)
	rows, err := app.store.db.Query("SELECT eta_at FROM stops WHERE route_id=? AND status='pending' ORDER BY seq", route)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	previous, n := "", 0
	for rows.Next() {
		var eta string
		_ = rows.Scan(&eta)
		if eta == "" || eta < stamp(testNow) || eta < previous {
			t.Fatalf("estimate %q after %q (now %s)", eta, previous, stamp(testNow))
		}
		previous, n = eta, n+1
	}
	if n == 0 {
		t.Fatal("no stops left")
	}
}

func TestEtaMoveWritesOneMessage(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	route := app.routeID(demoRoute)
	app.exec("UPDATE stops SET planned_arrival_at='2026-12-13T06:00:00Z' WHERE route_id=? AND status='pending'", route) // planned 07:00
	watched := app.one("SELECT order_id FROM stops WHERE route_id=? AND status='pending' ORDER BY seq DESC LIMIT 1", route)
	delayed := func() int64 {
		return app.one("SELECT COUNT(*) FROM order_messages WHERE order_id=? AND template='delayed'", watched)
	}
	for i := 0; i < 2; i++ {
		id, _ := app.plainNext(demoRoute)
		expect(t, app.arrive(ola, id), 200)
		expect(t, app.complete(ola, id, map[string]any{"outcome": "delivered"}), 200)
		if delayed() != 1 {
			t.Fatalf("after recording %d: %d delayed messages", i+1, delayed())
		}
	}
}

func TestUploadRefusesWrongContent(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	id, _ := app.nextStop(demoRoute)
	r := ola.upload(fmt.Sprintf("/api/stops/%d/files", id), "k-text", "door.png", []byte("not a picture at all"))
	expect(t, r, 422) // the name says png, the bytes say otherwise
	if fieldsOf(r)["file"] == "" {
		t.Fatalf("fields %v", fieldsOf(r))
	}
	expect(t, ola.upload(fmt.Sprintf("/api/stops/%d/files", id), "k-pdf", "../note.pdf", []byte("%PDF-1.4 small")), 201)
	for n := 1; n <= 3; n++ {
		expect(t, app.addFile(ola, id, n), 201)
	}
	expect(t, app.addFile(ola, id, 4), 422) // at most four files
	if app.one("SELECT COUNT(*) FROM pod_files WHERE stop_id=?", id) != 4 {
		t.Fatal("not four files")
	}
	if app.one("SELECT COUNT(*) FROM pod_files WHERE stop_id=? AND filename='note.pdf' AND kind='document'", id) != 1 {
		t.Fatal("the name was not cleaned or the kind not read from the bytes")
	}
}

func TestUploadRefusesDuplicate(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	id, _ := app.nextStop(demoRoute)
	path := fmt.Sprintf("/api/stops/%d/files", id)
	first := ola.upload(path, "one", "a.png", pngBytes(7))
	expect(t, first, 201)
	r := ola.upload(path, "two", "b.png", pngBytes(7))
	expect(t, r, 409)
	if r.body["code"] != "duplicateFile" {
		t.Fatalf("code %v", r.body["code"])
	}
	replay := ola.upload(path, "one", "a.png", pngBytes(7))
	expect(t, replay, 201)
	if replay.header.Get("Idempotent-Replay") != "true" {
		t.Fatal("no replay")
	}
	expect(t, ola.upload(path, "one", "a.png", pngBytes(8)), 422) // another file under the same key
	if app.one("SELECT COUNT(*) FROM pod_files WHERE stop_id=?", id) != 1 {
		t.Fatal("not one row")
	}
}

func TestFileScopeForDriver(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	kari := app.as("kari@fleet.test", "fleet-driver-2")
	id, _ := app.nextStop(demoRoute)
	r := app.addFile(ola, id, 1)
	expect(t, r, 201)
	file := num(r.body["id"])
	shown := ola.get(fmt.Sprintf("/api/pod-files/%d/file", file))
	expect(t, shown, 200)
	if how := shown.header.Get("Content-Disposition"); !strings.HasPrefix(how, "inline") { // a proof opens in the browser
		t.Fatalf("the picture is sent as %q", how)
	}
	expect(t, kari.get(fmt.Sprintf("/api/pod-files/%d/file", file)), 404)
	expect(t, app.addFile(kari, id, 2), 404)
	expect(t, app.arrive(kari, id), 404)
	expect(t, kari.write("DELETE", fmt.Sprintf("/api/files/%d", file), nil), 404)
	// the driver may delete until the stop is recorded, and not afterwards: only a manager, which opens missingProof
	second := app.addFile(ola, id, 3)
	expect(t, second, 201)
	expect(t, ola.write("DELETE", fmt.Sprintf("/api/files/%d", num(second.body["id"])), nil), 204)
	expect(t, app.arrive(ola, id), 200)
	expect(t, app.complete(ola, id, map[string]any{"outcome": "failed", "reason": "noAccess"}), 200)
	expect(t, ola.write("DELETE", fmt.Sprintf("/api/files/%d", file), nil), 403)
	expect(t, app.manager().write("DELETE", fmt.Sprintf("/api/files/%d", file), nil), 204)
	order := app.one("SELECT order_id FROM stops WHERE id=?", id)
	if app.one("SELECT COUNT(*) FROM exceptions WHERE order_id=? AND kind='missingProof' AND status='open'", order) != 1 {
		t.Fatal("no missingProof exception")
	}
	if app.one("SELECT COUNT(*) FROM pod_blobs WHERE sha256 NOT IN (SELECT sha256 FROM pod_files) AND content_type='image/png' AND size<40") != 0 {
		t.Fatal("an orphan blob stayed")
	}
}

func TestRouteCompletionAddsOdometer(t *testing.T) { // the kilometres come from the close-out
	app := newServer(t)
	code := "OSL-" + todayTag + "-02"
	route := app.routeID(code)
	app.exec("UPDATE stops SET status='delivered',completed_at=arrived_at WHERE route_id=?", route)
	app.exec("UPDATE routes SET stops_done=stops_total WHERE id=?", route)
	before := app.one("SELECT v.odometer_km FROM vehicles v JOIN routes r ON r.vehicle_id=v.id WHERE r.id=?", route)
	km := (app.one("SELECT planned_km_x10 FROM routes WHERE id=?", route) + 5) / 10
	if err := ensureCloseout(app.store.db, route, stamp(testNow)); err != nil {
		t.Fatal(err)
	}
	r := app.manager().write("POST", fmt.Sprintf("/api/routes/%d/status", route), map[string]any{"to": "completed", "version": app.version(route)})
	expect(t, r, 200)
	after := app.one("SELECT v.odometer_km FROM vehicles v JOIN routes r ON r.vehicle_id=v.id WHERE r.id=?", route)
	if after-before != km || km == 0 {
		t.Fatalf("odometer %d -> %d, route %d km", before, after, km)
	}
}

func TestStatsFollowStops(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	id, _ := app.plainNext(demoRoute)
	var failedBefore int64 = app.one("SELECT failed FROM daily_stats WHERE day=? AND depot_id=1", todayDay)
	expect(t, app.arrive(ola, id), 200)
	expect(t, app.complete(ola, id, map[string]any{"outcome": "failed", "reason": "refused"}), 200)
	if after := app.one("SELECT failed FROM daily_stats WHERE day=? AND depot_id=1", todayDay); after != failedBefore+1 {
		t.Fatalf("failed %d -> %d", failedBefore, after)
	}
	app.noBreaks()
}

// A late risk is a warning about a stop that waits. When the driver reaches the stop it closes itself, whatever the
// outcome is, and when dispatch takes the stop off the route.
func TestLateRiskClosesWhenTheStopIsReached(t *testing.T) {
	for _, outcome := range []map[string]any{{"outcome": "delivered"}, {"outcome": "failed", "reason": "nobodyHome"}} {
		app := newServer(t)
		ola := app.driver()
		stop, order := app.plainNext(demoRoute)
		if _, opened, err := openException(app.store.db, "lateRisk", excRefs{OrderID: order, StopID: stop}, testNow); err != nil || !opened {
			t.Fatalf("opened %v, %v", opened, err)
		}
		expect(t, app.arrive(ola, stop), 200)
		expect(t, app.complete(ola, stop, outcome), 200)
		if n := app.one("SELECT COUNT(*) FROM exceptions WHERE stop_id=? AND kind='lateRisk' AND status='resolved' AND resolution='reached' AND resolved_by='System'", stop); n != 1 {
			t.Fatalf("%v: %d closed late risks", outcome["outcome"], n)
		}
		if broken := checkInvariants(app.store.db); len(broken) > 0 {
			t.Fatal(broken)
		}
	}
}

func TestLateRiskClosesWhenTheStopLeavesTheRoute(t *testing.T) {
	app := newServer(t)
	route := app.routeID(demoRoute)
	last := app.one("SELECT id FROM stops WHERE route_id=? AND status='pending' ORDER BY seq DESC LIMIT 1", route)
	order := app.one("SELECT order_id FROM stops WHERE id=?", last)
	if _, _, err := openException(app.store.db, "lateRisk", excRefs{OrderID: order, StopID: last}, testNow); err != nil {
		t.Fatal(err)
	}
	rows, err := app.store.db.Query("SELECT order_id FROM stops WHERE route_id=? AND status<>'skipped' AND id<>? ORDER BY seq", route, last)
	if err != nil {
		t.Fatal(err)
	}
	var keep []int64
	for rows.Next() {
		var id int64
		_ = rows.Scan(&id)
		keep = append(keep, id)
	}
	rows.Close()
	r := app.dispatcher().write("PUT", fmt.Sprintf("/api/routes/%d/stops", route), map[string]any{"version": app.one("SELECT version FROM routes WHERE id=?", route), "orderIds": keep})
	expect(t, r, 200)
	if app.one("SELECT COUNT(*) FROM exceptions WHERE stop_id=? AND kind='lateRisk' AND status<>'resolved'", last) != 0 {
		t.Fatal("the late risk of a stop that left the route is still open")
	}
}

func TestPickupAsksForTheParcelsCollected(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	stop, order := app.plainNext(demoRoute)
	app.exec("UPDATE orders SET service='pickup' WHERE id=?", order)
	expect(t, app.arrive(ola, stop), 200)
	for _, body := range []map[string]any{{"outcome": "delivered"}, {"outcome": "delivered", "parcelsDone": 0}, {"outcome": "delivered", "parcelsDone": 4}} {
		r := app.complete(ola, stop, body)
		expect(t, r, 422)
		if fieldsOf(r)["parcelsDone"] == "" {
			t.Fatalf("%v: fields %v", body, fieldsOf(r))
		}
	}
	expect(t, app.complete(ola, stop, map[string]any{"outcome": "delivered", "parcelsDone": 2}), 200)
	if app.one("SELECT parcels_done FROM stops WHERE id=?", stop) != 2 || app.orderStatus(order) != "delivered" {
		t.Fatal("the count was not kept")
	}
}
