package main

import (
	"fmt"
	"testing"
	"time"
)

// Standing orders (D3): the rules, the permissions, and one order per date whatever happens.

func standingBody(customer, address int64, dates ...string) map[string]any {
	return map[string]any{"customerId": customer, "addressId": address, "rrule": "FREQ=WEEKLY;BYDAY=MO,TH", "startOn": "2026-12-13", "dates": dates,
		"windowFromMin": 480, "windowToMin": 720, "weightG": 12000, "volumeL": 40, "parcels": 2, "cooled": false, "priceMinor": 19900}
}

func (a *testApp) freeSite() (customer, address int64) {
	address = a.one(`SELECT MIN(a.id) FROM addresses a JOIN customers c ON c.id=a.customer_id JOIN depots d ON d.id=a.depot_id
		WHERE a.kind='site' AND a.active=1 AND c.active=1 AND d.code='OSL' AND c.id NOT IN (SELECT customer_id FROM standing_orders)`)
	return a.one("SELECT customer_id FROM addresses WHERE id=?", address), address
}

func TestStandingGenerateOnce(t *testing.T) {
	app := newServer(t)
	dana := app.dispatcher()
	customer, address := app.freeSite()
	r := dana.write("POST", "/api/standing-orders", standingBody(customer, address, "2026-12-14", "2026-12-17", "2026-12-21", "2026-12-24", "2026-12-28", "2026-12-31"))
	expect(t, r, 201)
	if made := r.body["made"].([]any); len(made) != 4 {
		t.Fatalf("made %v, want the four dates of the next 14 days", made)
	}
	id := int64(r.body["standing"].(map[string]any)["id"].(float64))
	count := func() int64 { return app.one("SELECT COUNT(*) FROM orders WHERE standing_id=?", id) }
	generate := fmt.Sprintf("/api/standing-orders/%d/generate", id)
	r = dana.write("POST", generate, map[string]any{})
	expect(t, r, 200)
	if len(r.body["made"].([]any)) != 0 || count() != 4 {
		t.Fatalf("a second press made %v; %d orders", r.body["made"], count())
	}
	if app.one("SELECT COUNT(*) FROM orders WHERE standing_id=? AND due_on='2026-12-14' AND weight_g=12000 AND window_from_min=480 AND price_minor=19900 AND status='new'", id) != 1 {
		t.Fatal("the order does not carry what the standing order says")
	}

	// the order says where it came from
	order := app.one("SELECT MIN(id) FROM orders WHERE standing_id=?", id)
	if from, _ := dana.get(fmt.Sprintf("/api/orders/%d", order)).body["standing"].(map[string]any); from["rrule"] != "FREQ=WEEKLY;BYDAY=MO,TH" {
		t.Fatalf("the order's standing order: %v", from)
	}

	// a change keeps the orders that exist and only makes the new days
	change := standingBody(customer, address, "2026-12-14", "2026-12-15", "2026-12-17")
	change["version"] = 1
	path := fmt.Sprintf("/api/standing-orders/%d", id)
	r = dana.write("PUT", path, change)
	expect(t, r, 200)
	if len(r.body["made"].([]any)) != 1 || count() != 5 {
		t.Fatalf("the change made %v; %d orders", r.body["made"], count())
	}
	expect(t, dana.write("PUT", path, change), 409) // the old version
	expect(t, dana.write("PUT", path, map[string]any{"version": 2, "active": false}), 200)
	expect(t, dana.write("POST", generate, map[string]any{}), 409)
	if count() != 5 || app.one("SELECT COUNT(*) FROM standing_order_dates WHERE standing_id=? AND order_id IS NULL", id) != 0 {
		t.Fatal("stopping changed the orders, or left dates behind")
	}
}

func TestStandingRulesAndRoles(t *testing.T) {
	app := newServer(t)
	dana := app.dispatcher()
	customer, address := app.freeSite()
	try := func(change func(map[string]any)) map[string]any {
		body := standingBody(customer, address, "2026-12-14", "2026-12-17")
		change(body)
		r := dana.write("POST", "/api/standing-orders", body)
		if r.status != 422 {
			t.Fatalf("%v: %d", body, r.status)
		}
		out := map[string]any{}
		for k, v := range fieldsOf(r) {
			out[k] = v
		}
		return out
	}
	for field, change := range map[string]func(map[string]any){
		"rrule":       func(b map[string]any) { b["rrule"] = "" },
		"dates":       func(b map[string]any) { b["dates"] = []string{"2026-12-17", "2026-12-14"} },
		"startOn":     func(b map[string]any) { b["startOn"] = "monday" },
		"weightG":     func(b map[string]any) { b["weightG"] = 0 },
		"windowToMin": func(b map[string]any) { b["windowToMin"] = 490 },
		"addressId": func(b map[string]any) {
			b["addressId"] = app.one("SELECT MIN(id) FROM addresses WHERE customer_id<>?", customer)
		},
	} {
		if got := try(change); got[field] == nil {
			t.Fatalf("%s: %v", field, got)
		}
	}
	if got := try(func(b map[string]any) { b["dates"] = []string{"2027-12-14"} }); got["dates"] == nil {
		t.Fatalf("a date a year ahead: %v", got)
	}

	list := fmt.Sprintf("/api/standing-orders?customer=%d", customer)
	expect(t, dana.get("/api/standing-orders"), 422)
	for role, want := range map[string][2]int{"admin": {200, 201}, "manager": {200, 201}, "dispatcher": {200, 201}, "viewer": {200, 403}, "driver": {200, 403}, "mechanic": {403, 403}} {
		c := app.withRole(role)
		expect(t, c.get(list), want[0])
		expect(t, c.write("POST", "/api/standing-orders", standingBody(customer, address, "2026-12-14")), want[1])
		if want[1] == 403 {
			expect(t, c.write("PUT", "/api/standing-orders/1", map[string]any{"version": 1, "active": false}), 403)
			expect(t, c.write("POST", "/api/standing-orders/1/generate", map[string]any{}), 403)
		}
	}
	bergen := app.as("bjorn@fleet.test", "fleet-dispatcher-2")
	expect(t, bergen.write("POST", "/api/standing-orders", standingBody(customer, address, "2026-12-14")), 403)
}

func TestStandingDayRoll(t *testing.T) {
	app := newServer(t)
	if n := app.one("SELECT COUNT(*) FROM standing_orders"); n != 6 {
		t.Fatalf("%d seeded standing orders", n)
	}
	if err := app.srv.rollForward(testNow.Add(24 * time.Hour)); err != nil {
		t.Fatal(err)
	}
	if app.one("SELECT COUNT(*) FROM orders WHERE standing_id=1") == 0 {
		t.Fatal("the day roll made no order")
	}
	if app.one("SELECT COUNT(*) FROM (SELECT 1 FROM orders WHERE standing_id IS NOT NULL GROUP BY standing_id,due_on HAVING COUNT(*)>1)") != 0 {
		t.Fatal("two orders for one date")
	}
	if app.one("SELECT COUNT(*) FROM klar_notifications WHERE kind='standing' AND entity='customer'") == 0 {
		t.Fatal("nobody hears that a standing order runs out")
	}
}
