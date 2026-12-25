package main

import (
	"fmt"
	"strings"
	"testing"
)

// partly records the next stop of Ola's route as partly delivered, 2 of 3 parcels, with 1000,00 of
// 2500,00 kr in cash, and answers the stop, its order and the exception.
func (a *testApp) partly() (stop, order, exception int64) {
	a.t.Helper()
	ola := a.driver()
	stop, order = a.plainNext(demoRoute)
	a.exec("UPDATE orders SET cod_minor=250000 WHERE id=?", order)
	expect(a.t, a.arrive(ola, stop), 200)
	r := a.complete(ola, stop, map[string]any{"outcome": "partial", "reason": "refused", "parcelsDone": 2, "codCollectedMinor": 300000})
	expect(a.t, r, 422) // more than the order asks for
	if fieldsOf(r)["codCollectedMinor"] == "" {
		a.t.Fatalf("fields %v", fieldsOf(r))
	}
	expect(a.t, a.complete(ola, stop, map[string]any{"outcome": "partial", "reason": "refused", "parcelsDone": 2, "codCollectedMinor": 100000}), 200)
	return stop, order, a.one("SELECT id FROM exceptions WHERE order_id=? AND kind='refused' AND status='open'", order)
}

// options are the resolutions of an exception that can be made now.
func (a *testApp) options(c *client, id int64) string {
	a.t.Helper()
	var out []string
	for _, r := range c.get(fmt.Sprintf("/api/exceptions/%d", id)).body["resolutions"].([]any) {
		if o := r.(map[string]any); o["enabled"] == true {
			out = append(out, o["code"].(string))
		}
	}
	return strings.Join(out, ",")
}

// fleet-1-2, fleet-2-1: the rest of a partly delivered order can be handled, and its next stop asks for the rest only.
func TestRestOfPartialGetsANewAttempt(t *testing.T) {
	app := newServer(t)
	dana := app.dispatcher()
	stop, order, ex := app.partly()
	if got := app.options(dana, ex); got != "newAttempt,returnToSender,hold" {
		t.Fatalf("options %q", got)
	}
	// the exception names the route of the stop (fleet-1-13)
	if app.one("SELECT route_id FROM exceptions WHERE id=?", ex) != app.routeID(demoRoute) {
		t.Fatal("the exception has no route")
	}
	expect(t, app.resolve(dana, ex, map[string]any{"resolution": "newAttempt", "dueOn": app.srv.today(), "windowFromMin": 480, "windowToMin": 1200}), 200)
	if app.orderStatus(order) != "new" || app.one("SELECT attempts FROM orders WHERE id=?", order) != 2 {
		t.Fatalf("order %s", app.orderStatus(order))
	}
	var body string
	if err := app.store.db.QueryRow("SELECT body FROM order_messages WHERE order_id=? ORDER BY id DESC LIMIT 1", order).Scan(&body); err != nil || !strings.Contains(body, "est") {
		t.Fatalf("message %q %v", body, err)
	}
	// what comes back on the vehicle is counted from the first stop only, also after the resolution
	for _, l := range dana.get(fmt.Sprintf("/api/routes/%d/closeout", app.routeID(demoRoute))).body["returns"].([]any) {
		if line := l.(map[string]any); num(line["orderId"]) == order && num(line["parcels"]) != 1 {
			t.Fatalf("returns %v", line)
		}
	}
	// a second stop, on a route that is then out
	route := app.routeID(kariRoute)
	app.exec("UPDATE orders SET route_id=?,status='out' WHERE id=?", route, order)
	app.exec("UPDATE routes SET status='out',started_at=? WHERE id=?", stamp(app.srv.now()), route)
	app.exec(`INSERT INTO stops(route_id,order_id,attempt,seq,status,day,depot_id,customer_id,driver_id,area_id,created_at,updated_at)
		SELECT r.id,s.order_id,2,(SELECT MAX(seq)+1 FROM stops WHERE route_id=r.id),'pending',r.planned_on,r.depot_id,s.customer_id,r.driver_id,s.area_id,s.created_at,s.created_at
		FROM stops s JOIN routes r ON r.id=? WHERE s.id=?`, route, stop)
	second := app.one("SELECT id FROM stops WHERE order_id=? AND attempt=2", order)
	mats := app.manager()
	r := app.arrive(mats, second)
	expect(t, r, 200)
	if num(r.body["parcels"]) != 1 || num(r.body["codMinor"]) != 150000 {
		t.Fatalf("the second stop asks for %v parcels and %v", r.body["parcels"], r.body["codMinor"])
	}
	expect(t, app.complete(mats, second, map[string]any{"outcome": "delivered", "recipient": "Hanne", "codCollectedMinor": 250000}), 422)
	expect(t, app.complete(mats, second, map[string]any{"outcome": "delivered", "recipient": "Hanne", "codCollectedMinor": 150000}), 200)
	if app.orderStatus(order) != "delivered" || app.one("SELECT SUM(parcels_done) FROM stops WHERE order_id=?", order) != 3 {
		t.Fatalf("order %s", app.orderStatus(order))
	}
	for _, line := range checkInvariants(app.store.db) {
		if strings.Contains(line, "cash") || strings.Contains(line, "attempts") {
			t.Fatal(line)
		}
	}
}

func TestRestOfPartialIsReturnedOrHeld(t *testing.T) {
	app := newServer(t)
	dana := app.dispatcher()
	_, order, ex := app.partly()
	expect(t, app.resolve(dana, ex, map[string]any{"resolution": "returnToSender"}), 200)
	if app.orderStatus(order) != "returned" {
		t.Fatalf("order %s", app.orderStatus(order))
	}
	_, order, ex = app.partly()
	expect(t, app.resolve(dana, ex, map[string]any{"resolution": "hold", "note": "The customer decides"}), 200)
	if app.orderStatus(order) != "on_hold" {
		t.Fatalf("order %s", app.orderStatus(order))
	}
	// released, it has a new attempt: the first one has its stop, so the order could not be planned otherwise
	expect(t, app.act(dana, order, "release", nil), 200)
	if app.one("SELECT attempts FROM orders WHERE id=?", order) != 2 {
		t.Fatal("the released order still has the attempt that is used")
	}
	// an order without a stop keeps its attempt
	fresh := app.orderIn("o.status='new' AND o.attempts=1 AND o.depot_id=1")
	expect(t, app.act(dana, fresh, "hold", nil), 200)
	expect(t, app.act(dana, fresh, "release", nil), 200)
	if app.one("SELECT attempts FROM orders WHERE id=?", fresh) != 1 {
		t.Fatal("a hold used an attempt")
	}
	app.noBreaks()
}

// An order handled on its own page leaves no exception behind that nobody can resolve.
func TestOrderPageClosesTheException(t *testing.T) {
	app := newServer(t)
	dana := app.dispatcher()
	_, order, ex := app.partly()
	expect(t, app.act(dana, order, "cancel", nil), 409) // parcels of it are delivered
	expect(t, app.act(dana, order, "reattempt", map[string]any{"dueOn": tomorrowOf(app), "windowFromMin": 480, "windowToMin": 720}), 200)
	if app.exceptionStatus(ex) != "resolved" {
		t.Fatal("the exception is still open")
	}
	ex = app.exceptionOf("failedDelivery", "o.number='NF-100003'")
	expect(t, app.act(dana, app.orderIn("o.number='NF-100003'"), "cancel", nil), 200)
	if app.exceptionStatus(ex) != "resolved" {
		t.Fatal("the exception of a cancelled order is still open")
	}
}

// fleet-1-3: a driver reaches no customer register and no board or plan of the depot.
func TestDriverSeesNoRegisterAndNoBoard(t *testing.T) {
	app := newServer(t)
	kari, today := app.kari(), app.srv.today()
	for _, path := range []string{"/api/customers", "/api/customers/1", "/api/customers/1/stats", "/api/customers/search?q=a", "/api/addresses?customer=1",
		"/api/board/" + today, "/api/plan/" + today, "/api/plan/" + today + "/run-sheets", "/api/plan/counts?from=" + today + "&to=" + today} {
		expect(t, kari.get(path), 403)
		expect(t, app.dispatcher().get(path), 200)
	}
}

// fleet-1-10, fleet-2-14, fleet-1-23.
func TestCountsAndSuggestionsAgree(t *testing.T) {
	app := newServer(t)
	mats, today := app.manager(), app.srv.today()
	if out := app.one("SELECT COUNT(*) FROM routes WHERE planned_on=? AND status='out'", today); num(mats.get("/api/dashboard/tiles").body["routesOut"]) != out {
		t.Fatal("the tile counts more than the routes that are out")
	}
	r := mats.get("/api/reports/on-time").body
	var late, minutes int64
	for _, l := range r["lateReasons"].([]any) {
		late, minutes = late+num(l.(map[string]any)["count"]), minutes+num(l.(map[string]any)["minutes"])
	}
	if sum := r["summary"].(map[string]any); num(sum["late"]) != late || num(sum["lateMin"]) != minutes {
		t.Fatalf("headline %v and %v, the reasons add up to %v and %v", sum["late"], sum["lateMin"], late, minutes)
	}
	if n := app.one("SELECT COUNT(*) FROM orders o JOIN depots d ON d.id=o.depot_id WHERE o.window_to_min>d.closes_min OR o.window_from_min<d.opens_min"); n != 0 {
		t.Fatalf("%d seeded orders have a window outside the depot's hours", n)
	}
	app.exec("UPDATE orders SET window_from_min=1140,window_to_min=1380 WHERE id=(SELECT MAX(id) FROM orders WHERE customer_id=35)")
	hit := mats.get("/api/customers/search?q=C-00035").body["items"].([]any)[0].(map[string]any)
	if num(hit["windowFromMin"]) != 1140 || num(hit["windowToMin"]) != 1320 {
		t.Fatalf("suggested window %v-%v", hit["windowFromMin"], hit["windowToMin"])
	}
}

// fleet-2-23: dates in messages follow the language, and the code is a sentence of its own.
func TestMessagesReadWell(t *testing.T) {
	app := newServer(t)
	if n := app.one("SELECT COUNT(*) FROM order_messages WHERE body GLOB '*20[0-9][0-9]-[0-9][0-9]-*' OR body GLOB '*[0-9] Din kode*' OR body GLOB '*[0-9] Your code*'"); n != 0 {
		t.Fatalf("%d seeded messages", n)
	}
	order := app.orderIn("o.number='NF-100003'")
	app.exec("UPDATE orders SET due_on='2027-03-04',language='nb',delivery_code='1234',window_from_min=540,window_to_min=780 WHERE id=?", order)
	m, err := messageFor(app.store.db, order, "planned", app.srv.now(), msgArgs{})
	if err != nil || m.Body != "Pakken din NF-100003 kommer 04.03.2027, 09:00-13:00. Din kode er 1234. Gi den til sjåføren." {
		t.Fatalf("%q %v", m.Body, err)
	}
	app.exec("UPDATE orders SET language='en' WHERE id=?", order)
	if m, _ = messageFor(app.store.db, order, "planned", app.srv.now(), msgArgs{}); !strings.Contains(m.Body, "arrives 4 March 2027, 09:00-13:00. Your code is 1234.") {
		t.Fatalf("%q", m.Body)
	}
}
