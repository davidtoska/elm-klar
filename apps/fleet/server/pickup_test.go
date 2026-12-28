package main

import (
	"fmt"
	"strings"
	"testing"
)

// shortPickup records the next stop of Ola's route as a pickup where one of three parcels stood ready.
func (a *testApp) shortPickup() (stop, order int64) {
	a.t.Helper()
	ola := a.driver()
	stop, order = a.plainNext(demoRoute)
	a.exec("UPDATE orders SET service='pickup' WHERE id=?", order)
	expect(a.t, a.arrive(ola, stop), 200)
	r := a.complete(ola, stop, map[string]any{"outcome": "delivered", "parcelsDone": 1})
	expect(a.t, r, 200)
	if num(r.body["parcelsDone"]) != 1 || num(r.body["parcels"]) != 3 {
		a.t.Fatalf("the driver's stop does not say what was collected: %v of %v", r.body["parcelsDone"], r.body["parcels"])
	}
	return stop, order
}

func (a *testApp) trackingOf(c *client, order int64, kind string) string {
	a.t.Helper()
	for _, e := range c.get(fmt.Sprintf("/api/orders/%d", order)).body["tracking"].([]any) {
		if row := e.(map[string]any); row["kind"] == kind {
			return row["detail"].(string)
		}
	}
	a.t.Fatalf("no %s in the tracking", kind)
	return ""
}

func TestShortPickupIsSeenByDispatch(t *testing.T) {
	app := newServer(t)
	stop, order := app.shortPickup()
	dana := app.dispatcher()

	if got := app.trackingOf(dana, order, "delivered"); got != "1 of 3 parcels collected" {
		t.Fatalf("tracking says %q", got)
	}
	d := dana.get(fmt.Sprintf("/api/orders/%d", order)).body
	if top := d["tracking"].([]any)[0].(map[string]any); top["kind"] != "delivered" { // the test clock stands still
		t.Fatalf("the arrival stands above the result: %v", top)
	}
	attempt := d["attemptList"].([]any)[0].(map[string]any)
	if attempt["service"] != "pickup" || num(attempt["parcels"]) != 3 || num(attempt["parcelsDone"]) != 1 {
		t.Fatalf("attempt %v", attempt)
	}
	route := app.one("SELECT route_id FROM stops WHERE id=?", stop)
	found := false
	for _, s := range dana.get(fmt.Sprintf("/api/routes/%d", route)).body["stops"].([]any) {
		if row := s.(map[string]any); int64(num(row["id"])) == stop {
			found = row["service"] == "pickup" && num(row["parcelsDone"]) == 1 && num(row["parcels"]) == 3
		}
	}
	if !found {
		t.Fatal("the route does not say what was collected")
	}

	id := app.one("SELECT id FROM exceptions WHERE stop_id=? AND kind='parcelsMissing' AND status='open'", stop)
	x := dana.get(fmt.Sprintf("/api/exceptions/%d", id))
	expect(t, x, 200)
	if s := x.body["stop"].(map[string]any); num(s["parcelsDone"]) != 1 || num(s["parcels"]) != 3 {
		t.Fatalf("exception stop %v", s)
	}
	if got := app.options(dana, id); got != "noted credit" && got != "noted,credit" {
		t.Fatalf("resolutions %q", got)
	}
	if app.one("SELECT COUNT(*) FROM klar_notifications n JOIN users u ON u.id=n.user_id WHERE n.entity='exception' AND n.entity_id=? AND u.email='dana@fleet.test'", id) != 1 {
		t.Fatal("the dispatcher was not told")
	}
	version := int(num(x.body["version"]))
	expect(t, dana.write("POST", fmt.Sprintf("/api/exceptions/%d/resolve", id), map[string]any{"version": version, "resolution": "noted", "note": "The sender sends the rest tomorrow."}), 200)
	if app.orderStatus(order) != "delivered" {
		t.Fatalf("order %s", app.orderStatus(order))
	}
	app.noBreaks()
}

func TestFullPickupOpensNothing(t *testing.T) {
	app := newServer(t)
	ola := app.driver()
	stop, order := app.plainNext(demoRoute)
	app.exec("UPDATE orders SET service='pickup' WHERE id=?", order)
	expect(t, app.arrive(ola, stop), 200)
	expect(t, app.complete(ola, stop, map[string]any{"outcome": "delivered", "parcelsDone": 3}), 200)
	if app.one("SELECT COUNT(*) FROM exceptions WHERE stop_id=? AND kind='parcelsMissing'", stop) != 0 {
		t.Fatal("nothing is missing")
	}
	if got := app.trackingOf(app.dispatcher(), order, "delivered"); got != "3 of 3 parcels collected" {
		t.Fatalf("tracking says %q", got)
	}
}

// A result recorded now says as much in the tracking as a seeded one.
func TestTrackingSaysWhatHappenedAtTheStop(t *testing.T) {
	for _, c := range []struct {
		body map[string]any
		kind string
		want string
	}{
		{map[string]any{"outcome": "partial", "reason": "damaged", "parcelsDone": 2}, "partial", "2 of 3 parcels delivered"},
		{map[string]any{"outcome": "failed", "reason": "noAccess"}, "failed", "Failed: noAccess"},
		{map[string]any{"outcome": "delivered", "recipient": "Hanne Moe"}, "delivered", "Received by Hanne Moe"},
	} {
		app := newServer(t)
		ola := app.driver()
		stop, order := app.plainNext(demoRoute)
		expect(t, app.arrive(ola, stop), 200)
		expect(t, app.complete(ola, stop, c.body), 200)
		if got := app.trackingOf(app.dispatcher(), order, c.kind); got != c.want {
			t.Errorf("%s: tracking says %q", c.kind, got)
		}
	}
}

// The seeded pickups that were made say how many parcels, and none lacks some without an exception.
func TestSeededPickupsSayTheCount(t *testing.T) {
	app := newServer(t)
	if n := app.one("SELECT COUNT(*) FROM stops s JOIN orders o ON o.id=s.order_id WHERE o.service='pickup' AND s.status='delivered' AND s.parcels_done<>" + restParcels); n != 0 {
		t.Fatalf("%d seeded pickups lack parcels", n)
	}
	if n := app.one("SELECT COUNT(*) FROM order_events e JOIN orders o ON o.id=e.order_id WHERE o.service='pickup' AND e.kind='delivered' AND e.detail NOT LIKE '%parcels collected'"); n != 0 {
		t.Fatalf("%d seeded pickups do not say the count", n)
	}
}

// Every kind of exception has words on the queue and on the order, and a resolution.
func TestEveryExceptionKindHasWords(t *testing.T) {
	queue, order := elmFunction(t, "Exceptions.elm", "kind"), elmFunction(t, "OrderPage.elm", "exceptionKind")
	for _, kind := range exceptionKinds {
		if !strings.Contains(queue, `"`+kind+`" ->`) {
			t.Errorf("%s has no words in Copy.Exceptions.kind", kind)
		}
		// an exception about a route, a driver or a vehicle is never listed on an order
		if !contains([]string{"vehicleBreakdown", "driverAbsent", "vehicleUnavailable"}, kind) && !strings.Contains(order, `"`+kind+`" ->`) {
			t.Errorf("%s has no words in Copy.OrderPage.exceptionKind", kind)
		}
		if len(resolutionsByKind[kind]) == 0 {
			t.Errorf("%s has no resolution", kind)
		}
	}
}
