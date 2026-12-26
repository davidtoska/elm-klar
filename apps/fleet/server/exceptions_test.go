package main

import (
	"fmt"
	"testing"
)

func (a *testApp) exceptionOf(kind, where string) int64 {
	a.t.Helper()
	return a.one("SELECT e.id FROM exceptions e LEFT JOIN orders o ON o.id=e.order_id WHERE e.kind=? AND e.status<>'resolved' AND "+where+" ORDER BY e.id LIMIT 1", kind)
}

func (a *testApp) exceptionVersion(id int64) int {
	return int(a.one("SELECT version FROM exceptions WHERE id=?", id))
}

func (a *testApp) exceptionStatus(id int64) string {
	var s string
	if err := a.store.db.QueryRow("SELECT status FROM exceptions WHERE id=?", id).Scan(&s); err != nil {
		a.t.Fatal(err)
	}
	return s
}

func (a *testApp) resolve(c *client, id int64, body map[string]any) reply {
	body["version"] = a.exceptionVersion(id)
	return c.write("POST", fmt.Sprintf("/api/exceptions/%d/resolve", id), body)
}

func tomorrowOf(app *testApp) string { return nextDay(app.srv.today()) }

func TestResolveNewAttempt(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.exceptionOf("failedDelivery", "o.number='NF-100003'")
	order := app.orderIn("o.number='NF-100003'")
	attempts := app.one("SELECT attempts FROM orders WHERE id=?", order)
	messages := app.one("SELECT COUNT(*) FROM order_messages WHERE order_id=? AND template='failed'", order)

	// a window that is too short is a 422 on the field and changes nothing
	r := app.resolve(c, id, map[string]any{"resolution": "newAttempt", "dueOn": tomorrowOf(app), "windowFromMin": 480, "windowToMin": 490})
	expect(t, r, 422)
	if app.exceptionStatus(id) != "open" || app.orderStatus(order) != "failed" {
		t.Fatal("a refused resolution changed something")
	}

	r = app.resolve(c, id, map[string]any{"resolution": "newAttempt", "dueOn": tomorrowOf(app), "windowFromMin": 480, "windowToMin": 720})
	expect(t, r, 200)
	if r.body["status"] != "resolved" || r.body["resolution"] != "newAttempt" {
		t.Fatalf("answer: %v %v", r.body["status"], r.body["resolution"])
	}
	if app.orderStatus(order) != "new" || app.one("SELECT attempts FROM orders WHERE id=?", order) != attempts+1 {
		t.Fatalf("order %s attempts %d", app.orderStatus(order), app.one("SELECT attempts FROM orders WHERE id=?", order))
	}
	if app.one("SELECT COUNT(*) FROM order_messages WHERE order_id=? AND template='failed'", order) != messages+1 {
		t.Fatal("no message for the recipient")
	}
	expect(t, app.resolve(c, id, map[string]any{"resolution": "newAttempt", "dueOn": tomorrowOf(app), "windowFromMin": 480, "windowToMin": 720}), 409)

	// a dispatcher of another depot gets the depot message
	other := app.one("SELECT id FROM exceptions WHERE depot_id=1 AND status<>'resolved' AND id<>? LIMIT 1", id)
	bjorn := app.as("bjorn@fleet.test", "fleet-dispatcher-2")
	r = app.resolve(bjorn, other, map[string]any{"resolution": "returnToSender"})
	expect(t, r, 403)
}

func TestThirdFailureOffersReturnOnly(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.exceptionOf("failedDelivery", "o.number='NF-100006'")
	r := c.get(fmt.Sprintf("/api/exceptions/%d", id))
	expect(t, r, 200)
	var got = map[string]map[string]any{}
	for _, o := range r.body["resolutions"].([]any) {
		m := o.(map[string]any)
		got[m["code"].(string)] = m
	}
	if got["newAttempt"]["enabled"] != false || got["newAttempt"]["reason"] == "" || got["returnToSender"]["enabled"] != true {
		t.Fatalf("options: %v", got)
	}
	if r.body["defaultResolution"] != "returnToSender" {
		t.Fatalf("default %v", r.body["defaultResolution"])
	}
	r = app.resolve(c, id, map[string]any{"resolution": "newAttempt", "dueOn": tomorrowOf(app), "windowFromMin": 480, "windowToMin": 720})
	expect(t, r, 409)
	if r.body["code"] != "maxAttempts" {
		t.Fatalf("code %v", r.body["code"])
	}
}

func TestResolveReturn(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.exceptionOf("failedDelivery", "o.number='NF-100006'")
	order := app.orderIn("o.number='NF-100006'")
	expect(t, app.resolve(c, id, map[string]any{"resolution": "returnToSender", "note": "Customer closed"}), 200)
	if app.orderStatus(order) != "returned" || app.exceptionStatus(id) != "resolved" {
		t.Fatalf("order %s exception %s", app.orderStatus(order), app.exceptionStatus(id))
	}
	if app.one("SELECT COUNT(*) FROM order_events WHERE order_id=? AND kind='returned'", order) != 1 {
		t.Fatal("no event")
	}
}

func TestResolveHoldNeedsNote(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.exceptionOf("failedDelivery", "o.number='NF-100003'")
	r := app.resolve(c, id, map[string]any{"resolution": "hold"})
	expect(t, r, 422)
	if fieldsOf(r)["note"] == "" {
		t.Fatalf("fields %v", fieldsOf(r))
	}
	expect(t, app.resolve(c, id, map[string]any{"resolution": "hold", "note": "Wait for the customer"}), 200)
	if app.orderStatus(app.orderIn("o.number='NF-100003'")) != "on_hold" {
		t.Fatal("not on hold")
	}
}

func TestResolveMoveStopChecksTarget(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.exceptionOf("lateRisk", "1=1")
	stop := app.one("SELECT stop_id FROM exceptions WHERE id=?", id)
	route := app.one("SELECT route_id FROM exceptions WHERE id=?", id)

	// a route of another day or depot cannot take the stop; nothing changes
	foreign := app.one("SELECT id FROM routes WHERE id<>? AND (planned_on<>(SELECT planned_on FROM routes WHERE id=?) OR depot_id<>(SELECT depot_id FROM routes WHERE id=?)) LIMIT 1", route, route, route)
	r := app.resolve(c, id, map[string]any{"resolution": "moveStop", "routeId": foreign})
	if r.status < 400 {
		t.Fatalf("a foreign route took the stop: %d", r.status)
	}
	expect(t, app.resolve(c, id, map[string]any{"resolution": "moveStop"}), 422)
	if app.exceptionStatus(id) != "open" || app.one("SELECT route_id FROM stops WHERE id=?", stop) != route {
		t.Fatal("a refused move changed something")
	}

	// a route of the same depot and day: either it takes the stop, or the rule is named
	same := app.one(`SELECT id FROM routes WHERE id<>? AND status IN ('draft','published','loading') AND planned_on=(SELECT planned_on FROM routes WHERE id=?)
		AND depot_id=(SELECT depot_id FROM routes WHERE id=?) LIMIT 1`, route, route, route)
	r = app.resolve(c, id, map[string]any{"resolution": "moveStop", "routeId": same})
	switch r.status {
	case 200:
		if app.one("SELECT COUNT(*) FROM stops WHERE route_id=? AND order_id=(SELECT order_id FROM exceptions WHERE id=?) AND status IN ('pending','arrived')", same, id) != 1 || app.exceptionStatus(id) != "resolved" {
			t.Fatal("moved, but not recorded")
		}
	case 409:
		if app.exceptionStatus(id) != "open" || app.one("SELECT route_id FROM stops WHERE id=?", stop) != route {
			t.Fatal("refused, but changed")
		}
	default:
		t.Fatalf("status %d: %s", r.status, r.raw)
	}
}

func TestResolveReassign(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	id := app.exceptionOf("vehicleBreakdown", "1=1")
	if app.one("SELECT COUNT(*) FROM exceptions WHERE id=? AND route_id IS NOT NULL", id) == 0 {
		t.Fatal("a breakdown without a route")
	}
	d := c.get(fmt.Sprintf("/api/exceptions/%d", id))
	expect(t, d, 200)
	route := app.one("SELECT route_id FROM exceptions WHERE id=?", id)
	// the same vehicle is refused
	same := app.one("SELECT vehicle_id FROM routes WHERE id=?", route)
	expect(t, app.resolve(c, id, map[string]any{"resolution": "reassign", "vehicleId": same}), 422)
	expect(t, app.resolve(c, id, map[string]any{"resolution": "reassign"}), 422)
	var free int64
	for _, v := range d.body["vehicles"].([]any) {
		m := v.(map[string]any)
		if m["free"] == true {
			free = num(m["id"])
			break
		}
	}
	if free == 0 {
		t.Skip("no free vehicle in the small seed")
	}
	r := app.resolve(c, id, map[string]any{"resolution": "reassign", "vehicleId": free})
	if r.status != 200 && r.status != 409 {
		t.Fatalf("status %d: %s", r.status, r.raw)
	}
	if r.status == 200 && app.one("SELECT vehicle_id FROM routes WHERE id=?", route) != free {
		t.Fatal("vehicle not changed")
	}
	if app.one("SELECT COUNT(*) FROM routes r JOIN shifts s ON s.id=r.shift_id WHERE r.id=? AND s.vehicle_id IS NOT r.vehicle_id", route) != 0 {
		t.Fatal("the shift of the route has another vehicle")
	}
}

func TestInformRecipientWritesMessage(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.exceptionOf("lateRisk", "1=1")
	order := app.one("SELECT order_id FROM exceptions WHERE id=?", id)
	d := c.get(fmt.Sprintf("/api/exceptions/%d", id))
	expect(t, d, 200)
	if m, _ := d.body["message"].(string); len(m) < 10 {
		t.Fatalf("no preview: %v", d.body["message"])
	}
	before := app.one("SELECT COUNT(*) FROM order_messages WHERE order_id=? AND template='delayed'", order)
	expect(t, app.resolve(c, id, map[string]any{"resolution": "informRecipient"}), 200)
	if app.one("SELECT COUNT(*) FROM order_messages WHERE order_id=? AND template='delayed'", order) != before+1 {
		t.Fatal("no message")
	}
	if app.exceptionStatus(id) != "resolved" {
		t.Fatal("not resolved")
	}
}

func TestResolutionMustFitKind(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.exceptionOf("lateRisk", "1=1")
	r := app.resolve(c, id, map[string]any{"resolution": "newAttempt", "dueOn": tomorrowOf(app), "windowFromMin": 480, "windowToMin": 720})
	expect(t, r, 422)
	if fieldsOf(r)["resolution"] == "" {
		t.Fatalf("fields %v", fieldsOf(r))
	}
	expect(t, app.resolve(c, id, map[string]any{"resolution": "bogus"}), 422)
	// a stale version is a conflict
	stale := c.write("POST", fmt.Sprintf("/api/exceptions/%d/resolve", id), map[string]any{"version": 99, "resolution": "informRecipient"})
	expect(t, stale, 409)
	// notes: a note is required for noted and credit
	mp := app.exceptionOf("missingProof", "1=1")
	m := app.manager()
	expect(t, app.resolve(m, mp, map[string]any{"resolution": "noted"}), 422)
	expect(t, app.resolve(m, mp, map[string]any{"resolution": "noted", "note": "Checked with the customer"}), 200)
}

func TestAcknowledgeAllSkipsHigh(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	high := app.one("SELECT id FROM exceptions WHERE status='open' AND severity='high' AND depot_id=1 LIMIT 1")
	low := app.exceptionOf("missingProof", "1=1")
	mine := app.one("SELECT id FROM exceptions WHERE status='open' AND severity='medium' AND depot_id=1 LIMIT 1")
	r := c.write("POST", "/api/exceptions/acknowledge", map[string]any{"ids": []int64{high, low, mine}})
	expect(t, r, 200)
	if num(r.body["acknowledged"]) < 1 {
		t.Fatalf("body %v", r.body)
	}
	if app.exceptionStatus(high) != "open" {
		t.Fatal("a high severity exception was acknowledged in bulk")
	}
	if app.exceptionStatus(mine) != "acknowledged" {
		t.Fatalf("medium: %s", app.exceptionStatus(mine))
	}
	if app.one("SELECT assigned_to FROM exceptions WHERE id=?", mine) != app.one("SELECT id FROM users WHERE email='dana@fleet.test'") {
		t.Fatal("not assigned to the person who acknowledged")
	}
	// one high exception can be acknowledged by itself
	expect(t, c.write("POST", fmt.Sprintf("/api/exceptions/%d/acknowledge", high), map[string]any{"version": app.exceptionVersion(high)}), 200)
	expect(t, c.write("POST", "/api/exceptions/acknowledge", map[string]any{"ids": []int64{}}), 422)
}

func TestExceptionListFiltersAndExport(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	r := c.get("/api/exceptions?status=open,acknowledged&depot=mine&sort=due")
	expect(t, r, 200)
	items := r.body["items"].([]any)
	if len(items) == 0 {
		t.Fatal("empty queue")
	}
	last := float64(0)
	for _, it := range items {
		due := it.(map[string]any)["dueAt"].(float64)
		if due < last {
			t.Fatal("not sorted by due")
		}
		last = due
	}
	expect(t, c.get("/api/exceptions?kind=bogus"), 422)
	expect(t, c.get("/api/exceptions?assigned=me&severity=high"), 200)
	csv := c.get("/api/exceptions/export.csv?status=open")
	expect(t, csv, 200)
	if len(csv.raw) < 50 {
		t.Fatal("empty file")
	}
	own := app.driver().get("/api/exceptions")
	expect(t, own, 200)
	if all := app.manager().get("/api/exceptions"); num(own.body["total"]) >= num(all.body["total"]) {
		t.Fatal("a driver sees every exception")
	}
	expect(t, app.driver().get(fmt.Sprintf("/api/exceptions/%d", app.exceptionOf("missingProof", "1=1"))), 404)
}

func TestLateRiskResolvesItself(t *testing.T) {
	app := newServer(t)
	id := app.exceptionOf("lateRisk", "1=1")
	stop := app.one("SELECT stop_id FROM exceptions WHERE id=?", id)
	if err := resolveLateRisk(app.store.db, stop, "resequence", testNow); err != nil {
		t.Fatal(err)
	}
	if app.exceptionStatus(id) != "resolved" {
		t.Fatal("not resolved")
	}
}

func TestResolveReassignDriver(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	id := app.exceptionOf("driverAbsent", "1=1")
	// a spare driver of the depot with no shift: nothing in the engine depends on a shift the route would take over
	app.exec("INSERT INTO drivers(employee_no,name,depot_id,licence,licence_expires_on,cold_chain,active) SELECT 'E-SPARE','Spare Driver',depot_id,'C1','2031-01-01',1,1 FROM exceptions WHERE id=?", id)
	d := c.get(fmt.Sprintf("/api/exceptions/%d", id))
	expect(t, d, 200)
	route := app.one("SELECT route_id FROM exceptions WHERE id=?", id)
	// the engine may refuse a driver whose shift breaks a rule of the route (the rule is named): take the first it accepts
	var free int64
	for _, v := range d.body["drivers"].([]any) {
		m := v.(map[string]any)
		if m["free"] != true {
			continue
		}
		r := app.resolve(c, id, map[string]any{"resolution": "reassign", "driverId": num(m["id"])})
		if r.status == 200 {
			free = num(m["id"])
			break
		}
		expect(t, r, 409)
		if app.exceptionStatus(id) == "resolved" || app.one("SELECT driver_id FROM routes WHERE id=?", route) == num(m["id"]) {
			t.Fatal("a refused reassign changed something")
		}
	}
	if free == 0 {
		t.Skip("no free driver the engine accepts in the small seed")
	}
	if app.one("SELECT driver_id FROM routes WHERE id=?", route) != free || app.exceptionStatus(id) != "resolved" {
		t.Fatal("driver not changed")
	}
	if app.one("SELECT COUNT(*) FROM stops WHERE route_id=? AND status='pending' AND driver_id<>?", route, free) != 0 {
		t.Fatal("pending stops keep the old driver")
	}
}

func TestResolveCancelRoute(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	id := app.exceptionOf("vehicleUnavailable", "1=1")
	route := app.one("SELECT route_id FROM exceptions WHERE id=?", id)
	status := app.one("SELECT CASE status WHEN 'draft' THEN 1 WHEN 'published' THEN 1 ELSE 0 END FROM routes WHERE id=?", route)
	r := app.resolve(c, id, map[string]any{"resolution": "cancelRoute"})
	if status == 1 {
		expect(t, r, 200)
		if app.one("SELECT COUNT(*) FROM routes WHERE id=? AND status='cancelled'", route) != 1 {
			t.Fatal("route not cancelled")
		}
	} else {
		expect(t, r, 409)
		if app.exceptionStatus(id) == "resolved" {
			t.Fatal("resolved by a refused cancel")
		}
	}
}
