package main

import (
	"fmt"
	"strings"
	"testing"
)

// customerBody is a valid customer with one site address in a postal code the depot serves.
func customerBody(app *testApp, name string) map[string]any {
	var postal string
	_ = app.store.db.QueryRow("SELECT postal_code FROM addresses WHERE kind='site' AND depot_id=1 ORDER BY id LIMIT 1").Scan(&postal)
	return map[string]any{
		"name": name, "orgNo": "914 778 271", "segment": "retail", "serviceClass": "standard", "contact": "Kari Test",
		"phone": "+47 900 11 222", "email": "kari@example.test", "invoiceRef": "INV-T1", "note": "",
		"addresses": []map[string]any{{"label": "Main", "street": "Testveien 1", "postalCode": postal, "depotId": 1, "accessNote": "Back door"}},
	}
}

// siteRows is the address rows the form would send back for a stored customer.
func siteRows(detail map[string]any) []map[string]any {
	rows := []map[string]any{}
	for _, a := range detail["addresses"].([]any) {
		m := a.(map[string]any)
		rows = append(rows, map[string]any{"id": m["id"], "label": m["label"], "street": m["street"], "postalCode": m["postalCode"],
			"depotId": m["depotId"], "accessNote": m["accessNote"]})
	}
	return rows
}

func TestCustomerRenameUpdatesOrders(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	created := c.write("POST", "/api/customers", customerBody(app, "Rename Test AS"))
	expect(t, created, 201)
	id := num(created.body["id"])
	if !strings.HasPrefix(created.body["number"].(string), "C-") || num(created.body["version"]) != 1 {
		t.Fatalf("created: %s", created.raw)
	}
	address := num(created.body["addresses"].([]any)[0].(map[string]any)["id"])
	expect(t, c.write("POST", "/api/orders", newOrderBody(id, address)), 201)

	// a duplicate name among active customers lands on the field
	dup := c.write("POST", "/api/customers", customerBody(app, "rename test as"))
	expect(t, dup, 422)
	if _, ok := fieldsOf(dup)["name"]; !ok {
		t.Fatalf("name not named: %s", dup.raw)
	}

	body := customerBody(app, "Renamed Test AS")
	body["version"], body["addresses"] = 1, siteRows(created.body)
	updated := c.write("PUT", fmt.Sprintf("/api/customers/%d", id), body)
	expect(t, updated, 200)
	if updated.body["name"] != "Renamed Test AS" || num(updated.body["version"]) != 2 {
		t.Fatalf("updated: %s", updated.raw)
	}
	var name string
	if err := app.store.db.QueryRow("SELECT customer_name FROM orders WHERE customer_id=?", id).Scan(&name); err != nil || name != "Renamed Test AS" {
		t.Fatalf("order carries %q (%v)", name, err)
	}
	// the same version again is a conflict that carries the record
	stale := c.write("PUT", fmt.Sprintf("/api/customers/%d", id), body)
	expect(t, stale, 409)
	if stale.body["code"] != "conflict" || stale.body["current"] == nil {
		t.Fatalf("conflict: %s", stale.raw)
	}
	// open orders keep the customer from being deactivated
	open := c.write("POST", fmt.Sprintf("/api/customers/%d/deactivate", id), map[string]any{"version": 2})
	expect(t, open, 409)
	if open.body["code"] != "hasOpenOrders" {
		t.Fatalf("deactivate: %s", open.raw)
	}
	lonely := c.write("POST", "/api/customers", customerBody(app, "Deactivate Me AS"))
	expect(t, lonely, 201)
	gone := c.write("POST", fmt.Sprintf("/api/customers/%d/deactivate", num(lonely.body["id"])), map[string]any{"version": 1})
	expect(t, gone, 200)
	if gone.body["active"] != false {
		t.Fatalf("still active: %s", gone.raw)
	}
}

func TestCustomerAddressRows(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	created := c.write("POST", "/api/customers", customerBody(app, "Rows Test AS"))
	expect(t, created, 201)
	id := num(created.body["id"])
	path := fmt.Sprintf("/api/customers/%d", id)

	// errors land on the row that caused them
	body := customerBody(app, "Rows Test AS")
	body["version"] = 1
	rows := siteRows(created.body)
	rows = append(rows,
		map[string]any{"street": "", "postalCode": "12", "depotId": 1},
		map[string]any{"street": "Utenfor 5", "postalCode": "9999", "depotId": 1})
	body["addresses"] = rows
	bad := c.write("PUT", path, body)
	expect(t, bad, 422)
	f := fieldsOf(bad)
	for _, key := range []string{"addresses.1.street", "addresses.1.postalCode", "addresses.2.postalCode"} {
		if _, ok := f[key]; !ok {
			t.Errorf("%s not named: %v", key, f)
		}
	}
	// the cap
	many := []map[string]any{}
	for i := 0; i < 31; i++ {
		many = append(many, map[string]any{"street": fmt.Sprintf("Gate %d", i+1), "postalCode": rows[0]["postalCode"], "depotId": 1})
	}
	body["addresses"] = many
	if _, ok := fieldsOf(c.write("PUT", path, body))["addresses"]; !ok {
		t.Error("31 addresses were accepted")
	}

	// a second row is added; one used by an order is deactivated, an unused one deleted
	body["addresses"] = append(siteRows(created.body), map[string]any{"label": "Second", "street": "Annen vei 2", "postalCode": rows[0]["postalCode"], "depotId": 1})
	two := c.write("PUT", path, body)
	expect(t, two, 200)
	if n := len(two.body["addresses"].([]any)); n != 2 {
		t.Fatalf("addresses: %s", two.raw)
	}
	first := num(two.body["addresses"].([]any)[0].(map[string]any)["id"])
	second := num(two.body["addresses"].([]any)[1].(map[string]any)["id"])
	expect(t, c.write("POST", "/api/orders", newOrderBody(id, first)), 201)
	body["version"], body["addresses"] = 2, []map[string]any{}
	none := c.write("PUT", path, body)
	expect(t, none, 200)
	if len(none.body["addresses"].([]any)) != 0 {
		t.Fatalf("addresses: %s", none.raw)
	}
	if app.one("SELECT active FROM addresses WHERE id=?", first) != 0 {
		t.Error("the address in use was not deactivated")
	}
	if app.one("SELECT COUNT(*) FROM addresses WHERE id=?", second) != 0 {
		t.Error("the unused address was not deleted")
	}
}

func TestCustomerStats(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	id := app.one("SELECT id FROM customers WHERE number='C-00004'")
	r := c.get(fmt.Sprintf("/api/customers/%d/stats", id))
	expect(t, r, 200)
	since := addDays(app.srv.today(), -90)
	want := app.one("SELECT COUNT(*) FROM orders WHERE customer_id=? AND due_on>? AND due_on<=? AND status<>'cancelled'", id, since, app.srv.today())
	if num(r.body["orders90"]) != want || want == 0 {
		t.Errorf("orders90 %v, SQL says %d", r.body["orders90"], want)
	}
	weeks := r.body["weeks"].([]any)
	if len(weeks) != 26 {
		t.Fatalf("%d weeks", len(weeks))
	}
	var sum int64
	for _, w := range weeks {
		sum += num(w.(map[string]any)["orders"])
	}
	if sum < want {
		t.Errorf("26 weeks hold %d orders, the 90 days hold %d", sum, want)
	}
	if weeks[25].(map[string]any)["weekStart"] != mondayOf(app.srv.today()) {
		t.Errorf("last week %v", weeks[25])
	}
	if r.body["onTimeRate"] == nil {
		t.Error("no on-time rate for a customer with history")
	}
	detail := c.get(fmt.Sprintf("/api/customers/%d", id))
	expect(t, detail, 200)
	if len(detail.body["addresses"].([]any)) < 12-int(num(detail.body["recipientCount"])) {
		t.Errorf("C-00004 sites: %s", detail.raw)
	}
	expect(t, c.get("/api/customers/999999"), 404)
}

func TestCustomerListAndExport(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	total := func(query string) int64 {
		r := c.get("/api/customers?pageSize=5&" + query)
		expect(t, r, 200)
		return num(r.body["total"])
	}
	if got, want := total("segment=pharmacy"), app.one("SELECT COUNT(*) FROM customers WHERE segment='pharmacy'"); got != want || want == 0 {
		t.Errorf("pharmacy %d, SQL says %d", got, want)
	}
	if got, want := total("active=no"), app.one("SELECT COUNT(*) FROM customers WHERE active=0"); got != want {
		t.Errorf("inactive %d, SQL says %d", got, want)
	}
	expect(t, c.get("/api/customers?segment=zoo"), 422)
	r := c.get("/api/customers/export.csv?segment=pharmacy")
	expect(t, r, 200)
	lines := strings.Split(strings.TrimSpace(string(r.raw)), "\n")
	if int64(len(lines)) != total("segment=pharmacy")+1 {
		t.Errorf("export has %d lines", len(lines))
	}
	expect(t, app.as("viewer@fleet.test", "fleet-viewer-1").write("POST", "/api/customers", customerBody(app, "No")), 403)
}
