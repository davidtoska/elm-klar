package main

import (
	"fmt"
	"strings"
	"testing"
)

// The write routes; TestEveryRouteIsHit relies on the tests of each slice to hit them.
var f2WriteRoutes = map[string]bool{
	"PUT /api/preferences":            true,
	"POST /api/imports":               true, // the import writes are hit by imports_test.go
	"PUT /api/imports/{id}/rows":      true,
	"POST /api/imports/{id}/commit":   true,
	"POST /api/imports/{id}/discard":  true,
	"POST /api/users":                 true, // the user writes are hit by admin_test.go
	"PUT /api/users/{id}":             true,
	"POST /api/users/{id}/deactivate": true,
	"POST /api/users/{id}/reactivate": true,
	"POST /api/users/{id}/password":   true,
	"PUT /api/preferences/ui":         true,
	"PUT /api/session/password":       true,
	"POST /api/notifications/read":    true, // notifications_test.go
	"POST /api/notifications/dismiss": true,
	// the route writes of F7 are hit by routes_test.go
	"POST /api/plan/{date}/suggest":      true, // plan_day_test.go
	"POST /api/plan/{date}/publish":      true,
	"POST /api/routes":                   true,
	"PUT /api/routes/{id}":               true,
	"DELETE /api/routes/{id}":            true,
	"PUT /api/routes/{id}/stops":         true,
	"POST /api/routes/{id}/stops/insert": true,
	"POST /api/routes/{id}/stops/remove": true,
	"POST /api/routes/{id}/split":        true,
	"POST /api/routes/{id}/status":       true,
	// the order actions of F8 are hit by order_actions_test.go, the order form (F9) by this file
	"POST /api/orders":                true,
	"PUT /api/orders/{id}":            true,
	"POST /api/orders/{id}/hold":      true,
	"POST /api/orders/{id}/release":   true,
	"POST /api/orders/{id}/cancel":    true,
	"POST /api/orders/{id}/reattempt": true,
	// the bulk action and the saved views of F22 are hit by orders_bulk_test.go
	"POST /api/orders/bulk":       true,
	"PUT /api/saved-views/{list}": true,
	// the driver and absence writes of F23 are hit by drivers_test.go
	"POST /api/drivers":                 true,
	"PUT /api/drivers/{id}":             true,
	"POST /api/drivers/{id}/deactivate": true,
	"POST /api/vehicles":                true, // vehicles_test.go
	"PUT /api/vehicles/{id}":            true,
	"POST /api/vehicles/{id}/retire":    true,
	"POST /api/maintenance/plans":       true, // maintenance_test.go
	"PUT /api/maintenance/plans/{id}":   true,
	"POST /api/work-orders":             true, // workorders_test.go
	"PUT /api/work-orders/{id}":         true,
	"POST /api/work-orders/{id}/status": true,
	"POST /api/absences":                true,
	"DELETE /api/absences/{id}":         true,
	// the shift writes of F24 are hit by shifts_test.go
	"POST /api/shifts":             true,
	"PUT /api/shifts/{id}":         true,
	"DELETE /api/shifts/{id}":      true,
	"POST /api/shifts/{id}/status": true,
	"POST /api/shifts/confirm":     true,
	// the exception writes of F14 are hit by exceptions_test.go
	"POST /api/exceptions/{id}/acknowledge": true,
	"POST /api/exceptions/{id}/assign":      true,
	"POST /api/exceptions/{id}/resolve":     true,
	"POST /api/exceptions/acknowledge":      true,
	// the customer writes of F21 are hit by customers_test.go
	"POST /api/customers":                 true,
	"PUT /api/customers/{id}":             true,
	"POST /api/customers/{id}/deactivate": true,
	// the run sheet of F13 is hit by stops_test.go
	"POST /api/stops/{id}/arrive":             true,
	"POST /api/shifts/copy-week":              true, // shift_week_test.go
	"POST /api/notes":                         true, // notes_test.go
	"POST /api/standing-orders":               true, // standing_test.go
	"PUT /api/standing-orders/{id}":           true,
	"POST /api/standing-orders/{id}/generate": true,
	"POST /api/my/route/seen":                 true, // driver_notice_test.go
	"POST /api/my/route/problem":              true,
	"POST /api/routes/{id}/problem":           true,
	"POST /api/my/route/check":                true, // closeout_test.go
	"POST /api/routes/{id}/check":             true,
	"POST /api/routes/{id}/closeout":          true,
	"POST /api/stops/{id}/complete":           true,
	"POST /api/stops/{id}/files":              true,
	"DELETE /api/files/{id}":                  true,
}

// site is a customer and a site address in a depot.
func (a *testApp) site(depot int64) (customer, address int64) {
	a.t.Helper()
	customer = a.one("SELECT customer_id FROM addresses WHERE kind='site' AND depot_id=? AND active=1 ORDER BY id LIMIT 1", depot)
	address = a.one("SELECT id FROM addresses WHERE kind='site' AND depot_id=? AND active=1 ORDER BY id LIMIT 1", depot)
	return customer, address
}

// newOrderBody is a valid order for the customer and address, due the day after the test clock.
func newOrderBody(customer, address int64) map[string]any {
	return map[string]any{
		"customerId": customer, "addressId": address, "recipientName": "Test Mottaker", "recipientPhone": "+47 900 00 000",
		"language": "nb", "service": "delivery", "dueOn": "2026-12-14", "windowFromMin": 600, "windowToMin": 720, "priority": "normal",
		"weightG": 12000, "volumeL": 40, "parcels": 2, "cooled": false, "needsTailLift": false, "podRequired": false, "codeRequired": false,
		"codMinor": 0, "priceMinor": 12900, "reference": "REF-T1", "instructions": "",
	}
}

// editBody is the body that saves an order as it is now.
func editBody(detail map[string]any) map[string]any {
	addr := detail["address"].(map[string]any)
	body := newOrderBody(num(detail["customerId"]), num(addr["id"]))
	for _, k := range []string{"recipientName", "recipientPhone", "language", "service", "dueOn", "priority", "reference", "instructions"} {
		body[k] = detail[k]
	}
	for _, k := range []string{"windowFromMin", "windowToMin", "weightG", "volumeL", "parcels", "codMinor", "priceMinor"} {
		body[k] = num(detail[k])
	}
	for _, k := range []string{"cooled", "needsTailLift", "podRequired", "codeRequired"} {
		body[k] = detail[k]
	}
	body["version"] = num(detail["version"])
	return body
}

func TestOrderCreateRules(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	customer, address := app.site(1)
	before := app.count("orders")

	r := c.write("POST", "/api/orders", newOrderBody(customer, address))
	expect(t, r, 201)
	if !strings.HasPrefix(r.body["number"].(string), "NF-") || r.body["status"] != "new" || num(r.body["version"]) != 1 || num(r.body["attempts"]) != 1 {
		t.Fatalf("created order: %s", r.raw)
	}
	if app.count("orders") != before+1 {
		t.Fatal("no order was added")
	}
	id := num(r.body["id"])
	if app.one("SELECT COUNT(*) FROM order_events WHERE order_id=? AND kind='created'", id) != 1 {
		t.Fatal("no created event")
	}

	// every rule lands on its field; the server's date (13 Dec) decides "in the past"
	refused := []struct {
		field  string
		change func(map[string]any)
	}{
		{"dueOn", func(b map[string]any) { b["dueOn"] = "2026-12-12" }},
		{"dueOn", func(b map[string]any) { b["dueOn"] = "tomorrow" }},
		{"windowFromMin", func(b map[string]any) { b["windowFromMin"], b["windowToMin"] = 120, 240 }},
		{"windowToMin", func(b map[string]any) { b["windowToMin"] = 610 }},
		{"weightG", func(b map[string]any) { b["weightG"] = 60000000 }},
		{"weightG", func(b map[string]any) { b["weightG"] = 0 }},
		{"customerId", func(b map[string]any) { b["customerId"] = 999999 }},
		{"addressId", func(b map[string]any) { b["customerId"] = customer + 1 }},
		{"parcels", func(b map[string]any) { b["parcels"] = 0 }},
		{"priority", func(b map[string]any) { b["priority"] = "urgent" }},
	}
	for _, rf := range refused {
		body := newOrderBody(customer, address)
		rf.change(body)
		got := c.write("POST", "/api/orders", body)
		expect(t, got, 422)
		if _, ok := fieldsOf(got)[rf.field]; !ok {
			t.Errorf("%s not named: %s", rf.field, got.raw)
		}
	}
	// the three problems of one request come back together
	body := newOrderBody(customer, address)
	body["dueOn"], body["parcels"], body["priority"] = "2026-12-01", 0, "x"
	if f := fieldsOf(c.write("POST", "/api/orders", body)); len(f) != 3 {
		t.Errorf("fields %v", f)
	}
	body = newOrderBody(customer, address)
	body["surprise"] = true
	expect(t, c.write("POST", "/api/orders", body), 400)

	// a dispatcher of another depot, and a role without order.write
	otherCustomer, otherAddress := app.site(2)
	expect(t, c.write("POST", "/api/orders", newOrderBody(otherCustomer, otherAddress)), 403)
	expect(t, app.withRole("viewer").write("POST", "/api/orders", newOrderBody(customer, address)), 403)
	expect(t, app.manager().write("POST", "/api/orders", newOrderBody(otherCustomer, otherAddress)), 201)

	// an edit changes the fields, bumps the version and writes the audit row with the changes
	detail := c.get(fmt.Sprintf("/api/orders/%d", id))
	edit := editBody(detail.body)
	edit["parcels"], edit["priority"] = 5, "express"
	up := c.write("PUT", fmt.Sprintf("/api/orders/%d", id), edit)
	expect(t, up, 200)
	if num(up.body["parcels"]) != 5 || up.body["priority"] != "express" || num(up.body["version"]) != 2 {
		t.Fatalf("after edit: %s", up.raw)
	}
	if app.one("SELECT COUNT(*) FROM klar_audit WHERE action='order.update' AND entity_id=? AND detail LIKE '%parcels%'", id) != 1 {
		t.Fatal("the audit row has no parcels change")
	}
	// a delivered order is locked
	done := app.orderIn("o.status='delivered' AND o.depot_id=1")
	d := c.get(fmt.Sprintf("/api/orders/%d", done))
	expect(t, c.write("PUT", fmt.Sprintf("/api/orders/%d", done), editBody(d.body)), 409)
}

func TestOrderNewRecipientAddress(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	customer, address := app.site(1)
	body := newOrderBody(customer, address)
	delete(body, "addressId")
	body["newAddress"] = map[string]any{"street": "Testveien 5", "postalCode": "0350", "label": "Hjemme"}

	r := c.write("POST", "/api/orders", body)
	expect(t, r, 201)
	addr := r.body["address"].(map[string]any)
	if addr["kind"] != "recipient" || addr["street"] != "Testveien 5" || addr["postalCode"] != "0350" || r.body["postalCode"] != "0350" {
		t.Fatalf("address: %s", r.raw)
	}
	var area, x, y int64
	if err := app.store.db.QueryRow("SELECT area_id,x_m,y_m FROM addresses WHERE id=?", num(addr["id"])).Scan(&area, &x, &y); err != nil || area == 0 {
		t.Fatalf("not placed: %v", err)
	}
	// the same street lands on the same spot
	again := c.write("POST", "/api/orders", body)
	expect(t, again, 201)
	a2 := again.body["address"].(map[string]any)
	var x2, y2 int64
	_ = app.store.db.QueryRow("SELECT x_m,y_m FROM addresses WHERE id=?", num(a2["id"])).Scan(&x2, &y2)
	if x != x2 || y != y2 {
		t.Fatalf("(%d,%d) and (%d,%d)", x, y, x2, y2)
	}

	// a postal code outside the depot's areas lands on the postal code field and writes nothing
	addresses, orders := app.count("addresses"), app.count("orders")
	body["newAddress"] = map[string]any{"street": "Utenfor 1", "postalCode": "0100"}
	out := c.write("POST", "/api/orders", body)
	expect(t, out, 422)
	if _, ok := fieldsOf(out)["postalCode"]; !ok {
		t.Fatalf("fields %v", fieldsOf(out))
	}
	body["newAddress"] = map[string]any{"street": "", "postalCode": "12"}
	if f := fieldsOf(c.write("POST", "/api/orders", body)); len(f) != 2 {
		t.Fatalf("fields %v", f)
	}
	if app.count("addresses") != addresses || app.count("orders") != orders {
		t.Fatal("a refused order left rows behind")
	}
}

func TestOrderConflictHasCurrent(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.orderIn("o.status='new' AND o.depot_id=1")
	detail := c.get(fmt.Sprintf("/api/orders/%d", id))
	mine := editBody(detail.body)
	theirs := editBody(detail.body)
	theirs["parcels"] = 9
	expect(t, app.manager().write("PUT", fmt.Sprintf("/api/orders/%d", id), theirs), 200)

	mine["priority"] = "critical"
	r := c.write("PUT", fmt.Sprintf("/api/orders/%d", id), mine)
	expect(t, r, 409)
	current, ok := r.body["current"].(map[string]any)
	if !ok || num(current["parcels"]) != 9 || num(current["version"]) != 2 {
		t.Fatalf("no current: %s", r.raw)
	}
	if app.orderStatus(id) != "new" || app.one("SELECT parcels FROM orders WHERE id=?", id) != 9 {
		t.Fatal("the conflicting save changed the order")
	}
	mine["version"] = 2
	expect(t, c.write("PUT", fmt.Sprintf("/api/orders/%d", id), mine), 200)
}

func TestPlannedOrderDateRefused(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.orderIn("o.status='planned' AND o.depot_id=1 AND o.route_id IN (SELECT id FROM routes WHERE status='draft')")
	route := app.one("SELECT route_id FROM orders WHERE id=?", id)
	detail := c.get(fmt.Sprintf("/api/orders/%d", id))
	code := detail.body["routeCode"].(string)

	moved := editBody(detail.body)
	moved["dueOn"] = "2027-02-01"
	r := c.write("PUT", fmt.Sprintf("/api/orders/%d", id), moved)
	expect(t, r, 422)
	if msg := fieldsOf(r)["dueOn"]; !strings.Contains(msg, "Take the order off route "+code) {
		t.Fatalf("dueOn says %q", msg)
	}
	swapped := editBody(detail.body)
	swapped["addressId"] = app.one("SELECT id FROM addresses WHERE customer_id=? AND id<>? ORDER BY id LIMIT 1", num(detail.body["customerId"]), num(detail.body["address"].(map[string]any)["id"]))
	if app.one("SELECT COUNT(*) FROM addresses WHERE customer_id=?", num(detail.body["customerId"])) > 1 {
		expect(t, c.write("PUT", fmt.Sprintf("/api/orders/%d", id), swapped), 422)
	}

	// goods may change: the route is recomputed
	version := app.one("SELECT version FROM routes WHERE id=?", route)
	light := editBody(detail.body)
	light["weightG"] = num(detail.body["weightG"]) + 500
	expect(t, c.write("PUT", fmt.Sprintf("/api/orders/%d", id), light), 200)
	if app.one("SELECT version FROM routes WHERE id=?", route) != version+1 {
		t.Fatal("the route was not recomputed")
	}
	if app.orderStatus(id) != "planned" {
		t.Fatal("the order left its route")
	}
}

func TestOrderCodeDrawnAndHidden(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	customer, address := app.site(1)
	body := newOrderBody(customer, address)
	body["codeRequired"] = true
	r := c.write("POST", "/api/orders", body)
	expect(t, r, 201)
	code, _ := r.body["deliveryCode"].(string)
	if len(code) != 4 || r.body["codeRequired"] != true {
		t.Fatalf("no code for the dispatcher: %s", r.raw)
	}
	id := num(r.body["id"])
	vera := app.withRole("viewer").get(fmt.Sprintf("/api/orders/%d", id))
	expect(t, vera, 200)
	if _, has := vera.body["deliveryCode"]; has || vera.body["codeRequired"] != true {
		t.Fatalf("Vera sees %s", vera.raw)
	}
	// unchanged keeps the code, switched off clears it, switched on draws one
	edit := editBody(r.body)
	same := c.write("PUT", fmt.Sprintf("/api/orders/%d", id), edit)
	expect(t, same, 200)
	if same.body["deliveryCode"] != code {
		t.Fatalf("code changed: %s", same.raw)
	}
	edit["version"], edit["codeRequired"] = num(same.body["version"]), false
	off := c.write("PUT", fmt.Sprintf("/api/orders/%d", id), edit)
	expect(t, off, 200)
	if _, has := off.body["deliveryCode"]; has || off.body["codeRequired"] != false {
		t.Fatalf("code not cleared: %s", off.raw)
	}
	edit["version"], edit["codeRequired"] = num(off.body["version"]), true
	on := c.write("PUT", fmt.Sprintf("/api/orders/%d", id), edit)
	expect(t, on, 200)
	if s, _ := on.body["deliveryCode"].(string); len(s) != 4 {
		t.Fatalf("no code drawn: %s", on.raw)
	}
}
