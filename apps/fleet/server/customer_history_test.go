package main

import (
	"fmt"
	"testing"
)

// TestCustomerHistoryAndSearch: an edit leaves its changed fields in the trail (the client draws them
// as a diff), the trail comes with the audit entry's id and action, and the command palette search
// finds the customer by name and by number.
func TestCustomerHistoryAndSearch(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	created := c.write("POST", "/api/customers", customerBody(app, "Historikk Test AS"))
	expect(t, created, 201)
	id := num(created.body["id"])
	body := customerBody(app, "Historikk Test AS")
	body["version"], body["addresses"], body["phone"] = 1, siteRows(created.body), "+47 911 22 333"
	expect(t, c.write("PUT", fmt.Sprintf("/api/customers/%d", id), body), 200)

	detail := c.get(fmt.Sprintf("/api/customers/%d", id))
	expect(t, detail, 200)
	trail := detail.body["trail"].([]any)
	if len(trail) != 2 {
		t.Fatalf("trail: %s", detail.raw)
	}
	newest := trail[0].(map[string]any)
	if newest["action"] != "customer.update" || num(newest["id"]) == 0 {
		t.Fatalf("newest entry: %v", newest)
	}
	changes := newest["detail"].(map[string]any)["changes"].([]any)
	if len(changes) != 1 || changes[0].(map[string]any)["field"] != "phone" || changes[0].(map[string]any)["to"] != "+47 911 22 333" {
		t.Fatalf("changes: %v", changes)
	}

	for _, q := range []string{"Historikk", created.body["number"].(string)} {
		found := false
		for _, h := range c.get("/api/search?q=" + q).body["items"].([]any) {
			m := h.(map[string]any)
			if m["kind"] == "customer" && num(m["id"]) == id {
				found = true
			}
		}
		if !found {
			t.Errorf("search %q does not find the customer", q)
		}
	}
}
