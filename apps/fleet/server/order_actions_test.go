package main

import (
	"fmt"
	"testing"
)

// orderIn is the id of the first order that matches a where clause.
func (a *testApp) orderIn(where string, args ...any) int64 {
	a.t.Helper()
	return a.one("SELECT o.id FROM orders o WHERE "+where+" ORDER BY o.id LIMIT 1", args...)
}

func (a *testApp) orderVersion(id int64) int {
	return int(a.one("SELECT version FROM orders WHERE id=?", id))
}

func (a *testApp) orderStatus(id int64) string {
	var s string
	if err := a.store.db.QueryRow("SELECT status FROM orders WHERE id=?", id).Scan(&s); err != nil {
		a.t.Fatal(err)
	}
	return s
}

func (a *testApp) act(c *client, id int64, action string, extra map[string]any) reply {
	body := map[string]any{"version": a.orderVersion(id)}
	for k, v := range extra {
		body[k] = v
	}
	return c.write("POST", fmt.Sprintf("/api/orders/%d/%s", id, action), body)
}

func TestOrderStateMachine(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.orderIn("o.status='new' AND o.depot_id=1")

	// hold, then release: back to new, version up twice, two events
	v0 := app.orderVersion(id)
	r := app.act(c, id, "hold", nil)
	expect(t, r, 200)
	if r.body["status"] != "on_hold" {
		t.Fatalf("after hold: %v", r.body["status"])
	}
	expect(t, app.act(c, id, "hold", nil), 409) // already on hold
	expect(t, app.act(c, id, "release", nil), 200)
	if app.orderStatus(id) != "new" || app.orderVersion(id) != v0+2 {
		t.Fatalf("after release: %s v%d", app.orderStatus(id), app.orderVersion(id))
	}
	if n := scalar(t, app.store.db, "SELECT COUNT(*) FROM order_events WHERE order_id=? AND kind IN ('held','released')", id); n != 2 {
		t.Fatalf("%d events", n)
	}

	// a stale version is a conflict that carries the order
	stale := c.write("POST", fmt.Sprintf("/api/orders/%d/hold", id), map[string]any{"version": v0})
	expect(t, stale, 409)
	if stale.body["current"] == nil {
		t.Fatal("no current in the conflict")
	}
	expect(t, c.write("POST", fmt.Sprintf("/api/orders/%d/hold", id), map[string]any{}), 422)

	// a planned order on hold leaves its route
	planned := app.orderIn("o.status='planned' AND o.depot_id=1 AND o.route_id IN (SELECT id FROM routes WHERE status IN ('draft','published'))")
	route := app.one("SELECT route_id FROM orders WHERE id=?", planned)
	before := app.one("SELECT COUNT(*) FROM stops WHERE route_id=?", route)
	expect(t, app.act(c, planned, "hold", nil), 200)
	if after := app.one("SELECT COUNT(*) FROM stops WHERE route_id=?", route); after != before-1 {
		t.Fatalf("stops %d to %d", before, after)
	}
	if app.one("SELECT COUNT(*) FROM orders WHERE id=? AND route_id IS NOT NULL", planned) != 0 {
		t.Fatal("the order is still on the route")
	}

	// out and delivered orders cannot be held or cancelled
	out := app.orderIn("o.status='out'")
	expect(t, app.act(c, out, "hold", nil), 409)
	expect(t, app.act(c, out, "cancel", nil), 409)
	delivered := app.orderIn("o.status='delivered' AND o.depot_id=1")
	expect(t, app.act(c, delivered, "release", nil), 409)

	// cancel needs order.cancel: the viewer has no write permission at all
	expect(t, app.act(app.withRole("viewer"), id, "cancel", nil), 403)
	expect(t, app.act(c, id, "cancel", nil), 200)
	if app.orderStatus(id) != "cancelled" {
		t.Fatal("not cancelled")
	}
	expect(t, app.act(c, id, "release", nil), 409)

	// another depot's dispatcher is refused with the depot message
	other := app.orderIn("o.status='new' AND o.depot_id=1 AND o.id<>?", id)
	bjorn := app.as("bjorn@fleet.test", "fleet-dispatcher-2")
	r = app.act(bjorn, other, "hold", nil)
	expect(t, r, 403)
	if m, _ := r.body["message"].(string); len(m) < 10 {
		t.Fatalf("message %q", m)
	}
}

func TestReattemptRefusedAtMax(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	three := app.orderIn("o.number='NF-100006'")
	r := app.act(c, three, "reattempt", map[string]any{"dueOn": "2030-01-01", "windowFromMin": 480, "windowToMin": 600})
	expect(t, r, 409)
	if r.body["code"] != "maxAttempts" {
		t.Fatalf("code %v", r.body["code"])
	}
	// an order with fewer failures gets a new attempt
	one := app.orderIn("o.status='failed' AND o.number<>'NF-100006' AND o.depot_id=1")
	attempts := app.one("SELECT attempts FROM orders WHERE id=?", one)
	today := app.srv.today()
	expect(t, app.act(c, one, "reattempt", map[string]any{"dueOn": "2000-01-01", "windowFromMin": 480, "windowToMin": 600}), 422)
	expect(t, app.act(c, one, "reattempt", map[string]any{"dueOn": today, "windowFromMin": 480, "windowToMin": 490}), 422)
	r = app.act(c, one, "reattempt", map[string]any{"dueOn": today, "windowFromMin": 480, "windowToMin": 600})
	expect(t, r, 200)
	if r.body["status"] != "new" || app.one("SELECT attempts FROM orders WHERE id=?", one) != attempts+1 {
		t.Fatalf("after reattempt: %v", r.body["status"])
	}
	expect(t, app.act(c, one, "reattempt", map[string]any{"dueOn": today, "windowFromMin": 480, "windowToMin": 600}), 409)
}

func TestOrderTrackingMergesTimestamps(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	id := app.orderIn("o.number='NF-100007'")
	r := c.get(fmt.Sprintf("/api/orders/%d", id))
	expect(t, r, 200)
	tr, _ := r.body["tracking"].([]any)
	if len(tr) < 4 {
		t.Fatalf("%d tracking entries", len(tr))
	}
	last := float64(1 << 62)
	for _, e := range tr {
		at := e.(map[string]any)["at"].(float64)
		if at > last {
			t.Fatal("tracking is not newest first")
		}
		last = at
	}
	if files, _ := r.body["files"].([]any); len(files) == 0 {
		t.Fatal("NF-100007 has no proof file")
	} else {
		url := files[0].(map[string]any)["url"].(string)
		f := c.get(url)
		expect(t, f, 200)
		if f.header.Get("Content-Type") != "image/png" || len(f.raw) < 100 {
			t.Fatalf("file: %s %d bytes", f.header.Get("Content-Type"), len(f.raw))
		}
	}
	// an order with no stored events still has its history from its own timestamps
	app.exec("DELETE FROM order_events WHERE order_id=?", id)
	r = c.get(fmt.Sprintf("/api/orders/%d", id))
	if tr, _ := r.body["tracking"].([]any); len(tr) < 2 {
		t.Fatalf("merged tracking has %d entries", len(tr))
	}
	// the audit trail is for those who may read the audit log
	if tr, _ := app.dispatcher().get(fmt.Sprintf("/api/orders/%d", id)).body["trail"].([]any); len(tr) != 0 {
		t.Fatal("a dispatcher sees the trail")
	}
}

func TestMessageCodeMaskedWithoutWrite(t *testing.T) {
	app := newServer(t)
	id := app.orderIn("o.delivery_code IS NOT NULL")
	code := app.one("SELECT CAST(delivery_code AS INTEGER) FROM orders WHERE id=?", id)
	app.exec("INSERT INTO order_messages(order_id,at,channel,template,recipient,body,cause) VALUES(?,?,?,?,?,?,?)",
		id, "2026-12-13T09:00:00Z", "sms", "planned", "+4790000000", fmt.Sprintf("Your code is %04d.", code), "test")
	body := func(c *client) string {
		r := c.get(fmt.Sprintf("/api/orders/%d", id))
		expect(t, r, 200)
		m := r.body["messages"].([]any)
		return m[0].(map[string]any)["body"].(string)
	}
	if got := body(app.manager()); got != fmt.Sprintf("Your code is %04d.", code) {
		t.Fatalf("manager sees %q", got)
	}
	if got := body(app.withRole("viewer")); got != "Your code is ****." {
		t.Fatalf("viewer sees %q", got)
	}
}
