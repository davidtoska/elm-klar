package main

import (
	"fmt"
	"testing"
)

func searchKinds(t *testing.T, c *client, text string) map[string][]map[string]any {
	t.Helper()
	r := c.get("/api/search?q=" + text)
	expect(t, r, 200)
	found := map[string][]map[string]any{}
	for _, h := range r.body["items"].([]any) {
		m := h.(map[string]any)
		found[m["kind"].(string)] = append(found[m["kind"].(string)], m)
	}
	return found
}

// Each kind needs its own read permission, and no kind answers more than eight.
func TestSearchByPermission(t *testing.T) {
	app := newServer(t)
	for role, kinds := range map[string]map[string]bool{
		"admin":      {"order": true, "customer": true, "route": true, "driver": true, "vehicle": true},
		"manager":    {"order": true, "customer": true, "route": true, "driver": true, "vehicle": true},
		"dispatcher": {"order": true, "customer": true, "route": true, "driver": true, "vehicle": true},
		"viewer":     {"order": true, "customer": true, "route": true, "driver": true, "vehicle": true},
		"mechanic":   {"driver": true, "vehicle": true},
	} {
		c := app.withRole(role)
		for _, kind := range []string{"order", "customer", "route", "driver", "vehicle"} {
			hits := searchKinds(t, c, "a")[kind]
			if kind == "route" {
				hits = searchKinds(t, c, "OSL")[kind]
			}
			if (len(hits) > 0) != kinds[kind] {
				t.Errorf("%s searching %s: %d hits", role, kind, len(hits))
			}
			if len(hits) > searchEach {
				t.Errorf("%s: %d hits of %s", role, len(hits), kind)
			}
		}
	}
	expect(t, app.client().get("/api/search?q=a"), 401)
}

// A driver finds the orders and routes of the own routes and nothing else.
func TestSearchOfADriverStaysOnTheOwnRoutes(t *testing.T) {
	app := newServer(t)
	c := app.driver()
	found := searchKinds(t, c, "NF-1")
	if len(found["order"]) == 0 {
		t.Fatal("a driver finds no order of the own route")
	}
	for _, h := range found["order"] {
		expect(t, c.get(fmt.Sprintf("/api/orders/%d", int(num(h["id"])))), 200)
	}
	for _, h := range searchKinds(t, c, "OSL")["route"] {
		expect(t, c.get(fmt.Sprintf("/api/routes/%d", int(num(h["id"])))), 200)
	}
	for _, kind := range []string{"driver", "vehicle"} {
		if n := len(searchKinds(t, c, "a")[kind]); n > 0 {
			t.Errorf("a driver finds %d of %s", n, kind)
		}
	}
}

// The number typed in full comes first, a wildcard is an ordinary character, and a long text is refused.
func TestSearchOrderAndText(t *testing.T) {
	app := newServer(t)
	c := app.withRole("admin")
	if hits := searchKinds(t, c, "NF-100003")["order"]; len(hits) == 0 || hits[0]["title"] != "NF-100003" || hits[0]["status"] == "" {
		t.Errorf("NF-100003: %v", hits)
	}
	if found := searchKinds(t, c, "%25"); len(found) != 0 {
		t.Errorf("a percent sign finds %v", found)
	}
	long := ""
	for len(long) <= 60 {
		long += "long"
	}
	expect(t, c.get("/api/search?q="+long), 422)
}
