package main

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

const (
	todayTag    = "261213"
	tomorrowTag = "261214"
	todayDay    = "2026-12-13"
	tomorrowDay = "2026-12-14"
)

func (a *testApp) routeID(code string) int64 {
	a.t.Helper()
	var id int64
	if err := a.store.db.QueryRow("SELECT id FROM routes WHERE code=?", code).Scan(&id); err != nil {
		a.t.Fatalf("route %s: %v", code, err)
	}
	return id
}

func (a *testApp) one(query string, args ...any) int64 {
	a.t.Helper()
	var n int64
	if err := a.store.db.QueryRow(query, args...).Scan(&n); err != nil {
		a.t.Fatalf("%s: %v", query, err)
	}
	return n
}

func (a *testApp) exec(query string, args ...any) {
	a.t.Helper()
	if _, err := a.store.db.Exec(query, args...); err != nil {
		a.t.Fatalf("%s: %v", query, err)
	}
}

func (a *testApp) version(routeID int64) int {
	return int(a.one("SELECT version FROM routes WHERE id=?", routeID))
}

func (a *testApp) noBreaks() {
	a.t.Helper()
	if broken := checkInvariants(a.store.db); len(broken) > 0 {
		a.t.Fatalf("invariants: %v", broken)
	}
}

// light returns n unplanned OSL orders for tomorrow that any van can take, lightest first.
func (a *testApp) light(n int) []int64 {
	a.t.Helper()
	rows, err := a.store.db.Query(`SELECT id FROM orders WHERE depot_id=1 AND due_on=? AND status='new' AND service='delivery' AND cooled=0 AND needs_tail_lift=0
		ORDER BY weight_g,volume_l,id LIMIT ?`, tomorrowDay, n)
	if err != nil {
		a.t.Fatal(err)
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		_ = rows.Scan(&id)
		out = append(out, id)
	}
	if len(out) < n {
		a.t.Fatalf("only %d light orders", len(out))
	}
	return out
}

func (a *testApp) number(orderID int64) string {
	var s string
	if err := a.store.db.QueryRow("SELECT number FROM orders WHERE id=?", orderID).Scan(&s); err != nil {
		a.t.Fatal(err)
	}
	return s
}

// freshRoute creates a draft for tomorrow in OSL with Fredrik Ledig (no shift, no route) on EL 10002.
func (a *testApp) freshRoute(c *client) int64 {
	a.t.Helper()
	r := c.write("POST", "/api/routes", map[string]any{
		"depotId": 1, "plannedOn": tomorrowDay,
		"driverId":  a.one("SELECT id FROM drivers WHERE employee_no='9001'"),
		"vehicleId": a.one("SELECT id FROM vehicles WHERE plate='EL 10002'"),
	})
	expect(a.t, r, 201)
	return num(r.body["id"])
}

func (a *testApp) setStops(c *client, route int64, orders ...int64) reply {
	return c.write("PUT", fmt.Sprintf("/api/routes/%d/stops", route), map[string]any{"version": a.version(route), "orderIds": orders})
}

func (a *testApp) status(c *client, route int64, to string) reply {
	return c.write("POST", fmt.Sprintf("/api/routes/%d/status", route), map[string]any{"version": a.version(route), "to": to})
}

func stopsOf(t *testing.T, a *testApp, route int64) []int64 {
	t.Helper()
	rows, err := a.store.db.Query("SELECT order_id FROM stops WHERE route_id=? AND status<>'skipped' ORDER BY seq", route)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		_ = rows.Scan(&id)
		out = append(out, id)
	}
	return out
}

func sameIDs(a, b []int64) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

func TestRouteCreateAndDeleteDraft(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.freshRoute(c)
	var code string
	_ = app.store.db.QueryRow("SELECT code FROM routes WHERE id=?", id).Scan(&code)
	if !strings.HasPrefix(code, "OSL-"+tomorrowTag+"-") {
		t.Fatalf("code %s", code)
	}
	expect(t, c.write("POST", "/api/routes", map[string]any{"depotId": 1, "plannedOn": "2026-12-01"}), 422)
	expect(t, c.write("POST", "/api/routes", map[string]any{"depotId": 99, "plannedOn": tomorrowDay}), 422)
	r := c.write("PUT", fmt.Sprintf("/api/routes/%d", id), map[string]any{"version": app.version(id), "note": "Early start", "vehicleId": nil})
	expect(t, r, 200)
	if r.body["note"] != "Early start" || r.body["vehicleId"] != nil {
		t.Fatalf("header %v %v", r.body["note"], r.body["vehicleId"])
	}
	one := app.light(1)[0]
	expect(t, app.setStops(c, id, one), 200)
	expect(t, c.write("DELETE", fmt.Sprintf("/api/routes/%d", id), nil), 409)
	expect(t, app.setStops(c, id), 200)
	expect(t, c.write("DELETE", fmt.Sprintf("/api/routes/%d", id), nil), 204)
	if app.one("SELECT COUNT(*) FROM routes WHERE id=?", id) != 0 {
		t.Fatal("the draft is still there")
	}
	app.noBreaks()
}

func TestRouteStopsReplaceSequence(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.freshRoute(c)
	o := app.light(3)
	r := app.setStops(c, id, o[0], o[1], o[2])
	expect(t, r, 200)
	if !sameIDs(stopsOf(t, app, id), o) {
		t.Fatalf("sequence %v want %v", stopsOf(t, app, id), o)
	}
	if app.one("SELECT COUNT(*) FROM orders WHERE route_id=? AND status='planned'", id) != 3 {
		t.Fatal("the orders are not planned")
	}
	if app.one("SELECT COUNT(*) FROM order_events WHERE kind='planned' AND order_id=?", o[0]) != 1 {
		t.Fatal("no planned event")
	}
	plan, _ := r.body["plan"].(map[string]any)
	if plan == nil || len(plan["stops"].([]any)) != 3 || r.body["stopsTotal"].(float64) != 3 {
		t.Fatalf("plan %v", r.body["plan"])
	}
	r = app.setStops(c, id, o[2], o[0])
	expect(t, r, 200)
	if !sameIDs(stopsOf(t, app, id), []int64{o[2], o[0]}) {
		t.Fatalf("sequence %v", stopsOf(t, app, id))
	}
	if app.one("SELECT COUNT(*) FROM orders WHERE id=? AND status='new' AND route_id IS NULL", o[1]) != 1 {
		t.Fatal("the removed order is not back to new")
	}
	if app.one("SELECT COUNT(*) FROM stops WHERE order_id=?", o[1]) != 0 {
		t.Fatal("the stop row of a draft is not deleted")
	}
	expect(t, app.setStops(c, id, o[2], o[2]), 422)
	app.noBreaks()
}

func TestRouteStopsRefusesForeignOrder(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.freshRoute(c)
	other := app.one("SELECT id FROM orders WHERE depot_id=2 AND status='new' ORDER BY id LIMIT 1")
	r := app.setStops(c, id, other)
	expect(t, r, 422)
	if !strings.Contains(fieldsOf(r)["orderIds"], app.number(other)) {
		t.Fatalf("message %q does not name the order", fieldsOf(r)["orderIds"])
	}
	wrongDay := app.one("SELECT id FROM orders WHERE depot_id=1 AND status='new' AND due_on<>? ORDER BY id LIMIT 1", tomorrowDay)
	expect(t, app.setStops(c, id, wrongDay), 422)
	onRoute := app.one("SELECT id FROM orders WHERE depot_id=1 AND status='planned' AND due_on=? LIMIT 1", tomorrowDay)
	r = app.setStops(c, id, onRoute)
	expect(t, r, 422)
	if !strings.Contains(fieldsOf(r)["orderIds"], app.number(onRoute)) {
		t.Fatalf("message %q", fieldsOf(r)["orderIds"])
	}
	expect(t, app.setStops(c, id, 999999), 422)
	if app.one("SELECT COUNT(*) FROM stops WHERE route_id=?", id) != 0 {
		t.Fatal("a refused write left stops")
	}
	app.noBreaks()
}

func TestStopInsertAndRemove(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.freshRoute(c)
	o := app.light(3)
	expect(t, app.setStops(c, id, o[0], o[1]), 200)
	r := c.write("POST", fmt.Sprintf("/api/routes/%d/stops/insert", id), map[string]any{"version": app.version(id), "orderId": o[2], "position": 1})
	expect(t, r, 200)
	if num(r.body["position"]) != 1 || r.body["addedMin"] == nil {
		t.Fatalf("answer %v", r.body)
	}
	if !sameIDs(stopsOf(t, app, id), []int64{o[2], o[0], o[1]}) {
		t.Fatalf("sequence %v", stopsOf(t, app, id))
	}
	expect(t, c.write("POST", fmt.Sprintf("/api/routes/%d/stops/insert", id), map[string]any{"version": app.version(id), "orderId": o[2], "position": 9}), 422)
	r = c.write("POST", fmt.Sprintf("/api/routes/%d/stops/remove", id), map[string]any{"version": app.version(id), "orderId": o[0]})
	expect(t, r, 200)
	if !sameIDs(stopsOf(t, app, id), []int64{o[2], o[1]}) {
		t.Fatalf("sequence %v", stopsOf(t, app, id))
	}
	expect(t, c.write("POST", fmt.Sprintf("/api/routes/%d/stops/remove", id), map[string]any{"version": app.version(id), "orderId": o[0]}), 422)
	app.noBreaks()
}

func TestSkipThenReplan(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	out := app.routeID("OSL-" + todayTag + "-01")
	draft := app.routeID("OSL-" + todayTag + "-12")
	pending := app.one("SELECT order_id FROM stops WHERE route_id=? AND status='pending' ORDER BY seq LIMIT 1 OFFSET 1", out)
	r := c.write("POST", fmt.Sprintf("/api/routes/%d/stops/remove", out), map[string]any{"version": app.version(out), "orderId": pending})
	expect(t, r, 200)
	if app.one("SELECT COUNT(*) FROM stops WHERE order_id=? AND status='skipped' AND attempt=1", pending) != 1 {
		t.Fatal("the stop is not skipped")
	}
	if app.one("SELECT COUNT(*) FROM orders WHERE id=? AND status='new' AND attempts=2 AND route_id IS NULL", pending) != 1 {
		t.Fatal("the order is not new with a new attempt")
	}
	app.noBreaks()
	r = c.write("POST", fmt.Sprintf("/api/routes/%d/stops/insert", draft), map[string]any{"version": app.version(draft), "orderId": pending})
	expect(t, r, 200)
	if app.one("SELECT COUNT(*) FROM stops WHERE order_id=? AND route_id=? AND attempt=2 AND status='pending'", pending, draft) != 1 {
		t.Fatal("no stop for the new attempt")
	}
	app.noBreaks()
}

// pickupOrDelivery makes one unplanned order due today with the service given and answers its id.
func (a *testApp) todayOrder(service string) int64 {
	id := a.light(1)[0]
	a.exec("UPDATE orders SET due_on=?,service=? WHERE id=?", todayDay, service, id)
	return id
}

func TestPickupJoinsRouteThatIsOut(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	out := app.routeID("OSL-" + todayTag + "-01")
	id := app.todayOrder("pickup")
	r := c.write("POST", fmt.Sprintf("/api/routes/%d/stops/insert", out), map[string]any{"version": app.version(out), "orderId": id})
	expect(t, r, 200)
	if app.one("SELECT COUNT(*) FROM orders WHERE id=? AND status='out' AND route_id=?", id, out) != 1 {
		t.Fatal("the pickup is not out on the route")
	}
	app.noBreaks()
}

func TestDeliveryRefusedAfterLoading(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	out := app.routeID("OSL-" + todayTag + "-01")
	id := app.todayOrder("delivery")
	r := c.write("POST", fmt.Sprintf("/api/routes/%d/stops/insert", out), map[string]any{"version": app.version(out), "orderId": id})
	expect(t, r, 422)
	if !strings.Contains(fieldsOf(r)["orderIds"], app.number(id)) {
		t.Fatalf("message %q", fieldsOf(r)["orderIds"])
	}
	if app.one("SELECT COUNT(*) FROM orders WHERE id=? AND status='new'", id) != 1 {
		t.Fatal("the order changed")
	}
	// a route that is still loading takes a delivery
	loading := app.routeID("OSL-" + todayTag + "-06")
	expect(t, c.write("POST", fmt.Sprintf("/api/routes/%d/stops/insert", loading), map[string]any{"version": app.version(loading), "orderId": id}), 200)
	if app.one("SELECT COUNT(*) FROM orders WHERE id=? AND status='dispatched'", id) != 1 {
		t.Fatal("the delivery is not dispatched on a loading route")
	}
	app.noBreaks()
}

func TestOrderLockedAfterDispatch(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	loading := app.routeID("OSL-" + todayTag + "-06")
	draft := app.routeID("OSL-" + todayTag + "-12")
	locked := app.one("SELECT order_id FROM stops WHERE route_id=? LIMIT 1", loading)
	r := c.write("POST", fmt.Sprintf("/api/routes/%d/stops/insert", draft), map[string]any{"version": app.version(draft), "orderId": locked})
	expect(t, r, 409)
	if r.body["code"] != "orderLocked" {
		t.Fatalf("code %v", r.body["code"])
	}
}

func TestPublishRefusedWhenNotFeasible(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.routeID("OSL-" + tomorrowTag + "-04")
	r := app.status(c, id, "published")
	expect(t, r, 409)
	if r.body["code"] != "notFeasible" || !strings.Contains(fmt.Sprint(r.body["message"]), "too much driving in a day") || !strings.Contains(fmt.Sprint(r.body["current"]), "dailyDriving") {
		t.Fatalf("answer %v", r.body)
	}
	if app.one("SELECT COUNT(*) FROM routes WHERE id=? AND status='draft'", id) != 1 {
		t.Fatal("the route changed")
	}
	// a draft with no driver cannot be published either
	expect(t, app.status(c, app.routeID("OSL-"+todayTag+"-12"), "published"), 409)
}

func TestLoadingRefusedWhenBaysFull(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	expect(t, app.status(c, app.routeID("OSL-"+todayTag+"-08"), "loading"), 200)
	if app.one("SELECT COUNT(*) FROM orders o JOIN routes r ON r.id=o.route_id WHERE r.code=? AND o.status<>'dispatched'", "OSL-"+todayTag+"-08") != 0 {
		t.Fatal("the orders of a loading route are not dispatched")
	}
	r := app.status(c, app.routeID("OSL-"+todayTag+"-11"), "loading")
	expect(t, r, 409)
	if r.body["code"] != "baysFull" {
		t.Fatalf("code %v", r.body["code"])
	}
	app.noBreaks()
}

func TestLoadingNeedsConfirmedShift(t *testing.T) {
	app := newServer(t)
	r := app.status(app.dispatcher(), app.routeID("OSL-"+todayTag+"-11"), "loading")
	expect(t, r, 409)
	if r.body["code"] != "shiftNotConfirmed" {
		t.Fatalf("code %v", r.body["code"])
	}
}

func TestCompleteRefusedWithOpenStops(t *testing.T) {
	app := newServer(t)
	out := app.routeID("OSL-" + todayTag + "-01")
	r := app.status(app.dispatcher(), out, "completed")
	expect(t, r, 409)
	if r.body["code"] != "stopsOpen" {
		t.Fatalf("code %v", r.body["code"])
	}
	// the driver of the route reaches the same rule; another driver sees nothing
	d := app.driver()
	r = app.status(d, out, "completed")
	expect(t, r, 409)
	expect(t, app.status(d, out, "loading"), 403)
	kari := app.as("kari@fleet.test", "fleet-driver-2")
	expect(t, app.status(kari, out, "completed"), 404)
}

func TestDispatcherMayStartRoute(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.routeID("OSL-" + todayTag + "-06")
	before := app.one("SELECT COUNT(*) FROM order_messages WHERE template='outForDelivery'")
	expect(t, app.status(c, id, "out"), 409) // the driver has not checked the vehicle
	if err := ensureCheck(app.store.db, id, stamp(testNow)); err != nil {
		t.Fatal(err)
	}
	r := app.status(c, id, "out")
	expect(t, r, 200)
	if r.body["status"] != "out" || r.body["startedAt"] == nil {
		t.Fatalf("answer %v %v", r.body["status"], r.body["startedAt"])
	}
	stops := app.one("SELECT COUNT(*) FROM stops WHERE route_id=?", id)
	if app.one("SELECT COUNT(*) FROM order_messages WHERE template='outForDelivery'")-before != stops {
		t.Fatalf("want %d outForDelivery messages", stops)
	}
	if app.one("SELECT COUNT(*) FROM orders WHERE route_id=? AND status<>'out'", id) != 0 {
		t.Fatal("orders are not out")
	}
	app.noBreaks()
	// a route of tomorrow cannot leave
	expect(t, app.status(c, app.routeID("OSL-"+tomorrowTag+"-01"), "out"), 409)
}

func TestRouteConflict(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.freshRoute(c)
	stale := app.version(id)
	expect(t, c.write("PUT", fmt.Sprintf("/api/routes/%d", id), map[string]any{"version": stale, "note": "one"}), 200)
	r := c.write("PUT", fmt.Sprintf("/api/routes/%d", id), map[string]any{"version": stale, "note": "two"})
	expect(t, r, 409)
	if r.body["current"] == nil || r.body["code"] != "conflict" {
		t.Fatalf("answer %v", r.body)
	}
	r = c.write("PUT", fmt.Sprintf("/api/routes/%d/stops", id), map[string]any{"version": stale, "orderIds": []int64{}})
	expect(t, r, 409)
}

func TestRouteWritesRefuseOtherDepot(t *testing.T) {
	app := newServer(t)
	b := app.as("bjorn@fleet.test", "fleet-dispatcher-2")
	osl := app.routeID("OSL-" + tomorrowTag + "-03")
	for _, r := range []reply{
		b.write("PUT", fmt.Sprintf("/api/routes/%d/stops", osl), map[string]any{"version": app.version(osl), "orderIds": []int64{}}),
		app.status(b, osl, "published"),
		b.write("POST", "/api/routes", map[string]any{"depotId": 1, "plannedOn": tomorrowDay}),
	} {
		expect(t, r, 403)
		if !strings.Contains(fmt.Sprint(r.body["message"]), "belongs to depot") {
			t.Fatalf("message %v", r.body["message"])
		}
	}
}

func TestPublishWritesOneMessage(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.freshRoute(c)
	o := app.light(1)[0]
	expect(t, app.setStops(c, id, o), 200)
	r := app.status(c, id, "published")
	expect(t, r, 200)
	if r.body["status"] != "published" || r.body["publishedAt"] == nil {
		t.Fatalf("answer %v", r.body["status"])
	}
	if n := app.one("SELECT COUNT(*) FROM order_messages WHERE order_id=? AND template='planned'", o); n != 1 {
		t.Fatalf("%d messages", n)
	}
	var body string
	_ = app.store.db.QueryRow("SELECT body FROM order_messages WHERE order_id=?", o).Scan(&body)
	if !strings.Contains(body, "tomorrow") && !strings.Contains(body, "i morgen") {
		t.Fatalf("body %q", body)
	}
	app.noBreaks()
	// back to draft, and a published route refuses a change that breaks a hard rule
	expect(t, app.status(c, id, "draft"), 200)
	expect(t, app.status(c, id, "published"), 200)
	heavy := app.one("SELECT id FROM orders WHERE depot_id=1 AND due_on=? AND status='new' AND needs_tail_lift=1 LIMIT 1", tomorrowDay)
	if heavy > 0 {
		expect(t, app.setStops(c, id, o, heavy), 409)
		if !sameIDs(stopsOf(t, app, id), []int64{o}) {
			t.Fatal("a refused write was kept")
		}
	}
	// cancel sends the order back
	expect(t, app.status(c, id, "cancelled"), 200)
	if app.one("SELECT COUNT(*) FROM orders WHERE id=? AND status='new' AND route_id IS NULL", o) != 1 {
		t.Fatal("the order is not back to new")
	}
	app.noBreaks()
}

func TestRoutePreviewWritesNothing(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.freshRoute(c)
	o := app.light(2)
	stops, versions := app.count("stops"), app.version(id)
	r := c.get(fmt.Sprintf("/api/routes/%d/preview?orders=%d,%d", id, o[0], o[1]))
	expect(t, r, 200)
	if len(r.body["stops"].([]any)) != 2 {
		t.Fatalf("plan %v", r.body)
	}
	expect(t, c.get(fmt.Sprintf("/api/routes/%d/preview?orders=x", id)), 422)
	expect(t, c.get(fmt.Sprintf("/api/routes/%d/preview?orders=%d&vehicle=none", id, o[0])), 200)
	if app.count("stops") != stops || app.version(id) != versions {
		t.Fatal("the preview wrote")
	}
}

func TestPlanDay(t *testing.T) {
	app := newServer(t)
	r := app.dispatcher().get("/api/plan/" + tomorrowDay + "?depot=1")
	expect(t, r, 200)
	if len(r.body["routes"].([]any)) < 4 || num(r.body["unplannedTotal"]) < 45 {
		t.Fatalf("routes %d unplanned %v", len(r.body["routes"].([]any)), r.body["unplannedTotal"])
	}
	found := false
	for _, d := range r.body["drivers"].([]any) {
		m := d.(map[string]any)
		if m["name"] == "Fredrik Ledig" && m["free"] == true {
			found = true
		}
	}
	if !found {
		t.Fatal("Fredrik is not free")
	}
	// the sequence editor sorts vehicles by what fits: capacity and cooling travel with each one
	cooled, el := false, false
	for _, v := range r.body["vehicles"].([]any) {
		m := v.(map[string]any)
		if m["cooled"] == true && num(m["capacityG"]) > 0 {
			cooled = true
		}
		if m["name"] == "EL 10002" && num(m["capacityG"]) == 800000 && m["free"] == true {
			el = true
		}
	}
	if !cooled || !el || num(r.body["maxDailyDriveMin"]) != 540 {
		t.Fatalf("vehicle facts: cooled %v, EL 10002 free with 800 kg %v", cooled, el)
	}
	expect(t, app.dispatcher().get("/api/plan/tomorrow"), 422)
}

func TestOpenExceptionOncePerRecord(t *testing.T) {
	app := newServer(t)
	db := app.store.db
	order := app.light(1)[0]
	before := app.count("exceptions")
	id, opened, err := openException(db, "failedDelivery", excRefs{OrderID: order}, testNow)
	if err != nil || !opened {
		t.Fatalf("first: %v %v", opened, err)
	}
	again, opened, err := openException(db, "failedDelivery", excRefs{OrderID: order}, testNow)
	if err != nil || opened || again != id {
		t.Fatalf("second: %d %v %v", again, opened, err)
	}
	if _, opened, _ := openException(db, "addressProblem", excRefs{OrderID: order}, testNow); !opened {
		t.Fatal("another kind on the same order must open")
	}
	if app.count("exceptions") != before+2 {
		t.Fatalf("%d exceptions", app.count("exceptions")-before)
	}
	app.exec("UPDATE exceptions SET status='resolved' WHERE id=?", id)
	if _, opened, _ := openException(db, "failedDelivery", excRefs{OrderID: order}, testNow); !opened {
		t.Fatal("a resolved exception must not block a new one")
	}
	if _, _, err := openException(db, "nonsense", excRefs{OrderID: order}, testNow); err == nil {
		t.Fatal("an unknown kind was accepted")
	}
	app.noBreaks()
}

func TestExceptionDueByKind(t *testing.T) {
	app := newServer(t)
	db := app.store.db
	plain := app.light(1)[0]
	app.exec("UPDATE orders SET priority='normal' WHERE id=?", plain)
	cooled := app.one("SELECT id FROM orders WHERE number='NF-100005'")
	check := func(kind string, refs excRefs, severity string, due time.Time) {
		t.Helper()
		id, _, err := openException(db, kind, refs, testNow)
		if err != nil {
			t.Fatalf("%s: %v", kind, err)
		}
		var gotSeverity, gotDue string
		_ = db.QueryRow("SELECT severity,due_at FROM exceptions WHERE id=?", id).Scan(&gotSeverity, &gotDue)
		if gotSeverity != severity || gotDue != stamp(due) {
			t.Fatalf("%s: %s due %s, want %s due %s", kind, gotSeverity, gotDue, severity, stamp(due))
		}
	}
	cutoff := localInstant(todayDay, 900)
	check("failedDelivery", excRefs{OrderID: plain}, "medium", cutoff)
	check("failedDelivery", excRefs{OrderID: cooled}, "high", testNow.Add(30*time.Minute))
	check("addressProblem", excRefs{OrderID: cooled}, "medium", testNow.Add(30*time.Minute))
	route := app.routeID("OSL-" + todayTag + "-01")
	check("vehicleBreakdown", excRefs{RouteID: route}, "high", testNow.Add(15*time.Minute))
	check("driverAbsent", excRefs{RouteID: route}, "high", testNow.Add(15*time.Minute))
	check("driverAbsent", excRefs{RouteID: app.routeID("OSL-" + tomorrowTag + "-01")}, "high", cutoff)
	check("vehicleUnavailable", excRefs{RouteID: route, VehicleID: 1}, "medium", cutoff)
	check("cashDifference", excRefs{RouteID: route, DriverID: 1}, "medium", localInstant(tomorrowDay, 900))
	check("missingProof", excRefs{OrderID: plain}, "low", localInstant("2026-12-14", 1320))
	var stop, order int64
	_ = db.QueryRow("SELECT s.id,s.order_id FROM stops s WHERE s.route_id=? AND s.status='pending' LIMIT 1", route).Scan(&stop, &order)
	var to int
	_ = db.QueryRow("SELECT window_to_min FROM orders WHERE id=?", order).Scan(&to)
	check("lateRisk", excRefs{OrderID: order, StopID: stop}, "medium", localInstant(todayDay, to))
}
