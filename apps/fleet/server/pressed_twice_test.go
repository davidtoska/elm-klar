package main

import (
	"fmt"
	"testing"
)

// What sets a state is asked for with a key of its own at every press (Api.writeAnew), and an open dialog can
// ask again with the version it has read since; so a press repeated after a lost answer runs the handler
// again. It finds things as it wants them: it is answered as the first, writes nothing in the log, and raises
// no version that somebody else has read.
func TestAPressRepeatedAfterALostAnswerIsNoSecondChange(t *testing.T) {
	app := newServer(t)
	manager, ola := app.withRole("manager"), app.driver()
	customer, address := app.freeSite()
	made := manager.write("POST", "/api/standing-orders", standingBody(customer, address, addDays(todayDay, 1)))
	expect(t, made, 201)
	standing := made.body["standing"].(map[string]any)
	idle := app.one("SELECT MIN(c.id) FROM customers c WHERE c.active=1 AND NOT EXISTS(SELECT 1 FROM orders o WHERE o.customer_id=c.id AND o.status IN ('new','planned','dispatched','out','on_hold'))")
	driver := newDriverID(t, app, "B")
	exception := app.one("SELECT MIN(id) FROM exceptions WHERE status='open' AND severity<>'high'")
	many := app.one("SELECT MAX(id) FROM exceptions WHERE status='open' AND severity<>'high'")
	order := app.one("SELECT MIN(id) FROM orders WHERE status='new' AND priority<>'critical'")
	route := app.one("SELECT r.id FROM routes r JOIN drivers d ON d.id=r.driver_id JOIN users u ON u.driver_id=d.id WHERE u.email='ola@fleet.test' AND r.planned_on=?", todayDay)
	from, to := mondayOf(addDays(todayDay, 60)), addDays(mondayOf(addDays(todayDay, 60)), 7)
	expect(t, manager.write("POST", "/api/shifts", shiftBody(driver, from, 360, 840)), 201)
	if idle == 0 || exception == 0 || many == exception || order == 0 || route == 0 {
		t.Fatalf("the seed lacks a record: customer %d, exceptions %d and %d, order %d, route %d", idle, exception, many, order, route)
	}
	versionOf := func(table string, id int64) int64 {
		return app.one("SELECT version FROM "+table+" WHERE id=?", id)
	}
	versions := func() string {
		out := ""
		for _, table := range []string{"customers", "drivers", "exceptions", "orders", "routes", "shifts", "standing_orders"} {
			out += fmt.Sprintf("%s %d ", table, app.one("SELECT SUM(version) FROM "+table))
		}
		return out
	}
	withVersion := func(table string, id int64, more map[string]any) func() map[string]any {
		return func() map[string]any {
			body := map[string]any{"version": versionOf(table, id)}
			for k, v := range more {
				body[k] = v
			}
			return body
		}
	}
	fixed := func(body map[string]any) func() map[string]any { return func() map[string]any { return body } }
	stop := standingBody(customer, address)
	stop["active"] = false
	stopped := num(standing["id"])
	dana := app.one("SELECT id FROM users WHERE email='dana@fleet.test'")
	for _, c := range []struct {
		who          *client
		method, path string
		body         func() map[string]any
	}{
		{manager, "PUT", "/api/preferences/ui", fixed(map[string]any{"ui": `{"depot":2}`})},
		{manager, "POST", fmt.Sprintf("/api/exceptions/%d/assign", exception), withVersion("exceptions", exception, map[string]any{"userId": dana})},
		{manager, "POST", "/api/exceptions/acknowledge", fixed(map[string]any{"ids": []int64{exception, many}})},
		{manager, "POST", "/api/orders/bulk", fixed(map[string]any{"target": map[string]any{"ids": []int64{order}}, "action": "setPriority", "value": "critical"})},
		{manager, "POST", "/api/orders/bulk", fixed(map[string]any{"target": map[string]any{"ids": []int64{order}}, "action": "setDueOn", "value": addDays(todayDay, 9)})},
		{manager, "POST", "/api/orders/bulk", fixed(map[string]any{"target": map[string]any{"ids": []int64{order}}, "action": "hold"})},
		{manager, "POST", "/api/shifts/copy-week", fixed(weekBody(1, from, to))},
		{manager, "POST", "/api/shifts/confirm", fixed(map[string]any{"depotId": 1, "from": from, "to": addDays(from, 6)})},
		{manager, "PUT", fmt.Sprintf("/api/standing-orders/%d", stopped), withVersion("standing_orders", stopped, stop)},
		{manager, "POST", fmt.Sprintf("/api/customers/%d/deactivate", idle), withVersion("customers", idle, nil)},
		{manager, "POST", fmt.Sprintf("/api/drivers/%d/deactivate", driver), withVersion("drivers", driver, nil)},
		{ola, "POST", "/api/my/route/seen", withVersion("routes", route, nil)},
	} {
		body := c.body()
		what := fmt.Sprintf("%s %s %v", c.method, c.path, body)
		logged := app.count("klar_audit")
		if r := c.who.write(c.method, c.path, body); r.status != 200 {
			t.Errorf("%s: %d %s", what, r.status, r.raw)
			continue
		}
		once, seen := app.count("klar_audit"), versions()
		if once == logged {
			t.Errorf("%s: the first press wrote nothing in the log", what)
		}
		if r := c.who.write(c.method, c.path, c.body()); r.status != 200 {
			t.Errorf("%s again: %d %s", what, r.status, r.raw)
		}
		if n := app.count("klar_audit"); n != once {
			t.Errorf("%s again: %d more rows in the log", what, n-once)
		}
		if v := versions(); v != seen {
			t.Errorf("%s again: the versions went from %s to %s", what, seen, v)
		}
	}
}
