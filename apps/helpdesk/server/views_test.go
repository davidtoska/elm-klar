package main

import (
	"fmt"
	"testing"
)

func TestSettingsViewsAndSearch(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	if status, body := c.write("PUT", "/api/preferences", map[string]any{"locale": "xx", "mode": "pink", "density": "tiny"}); status != 422 || len(fieldsOf(t, body)) != 3 {
		t.Fatalf("settings validation: %d %s", status, body)
	}
	if status, body := c.write("POST", "/api/views", map[string]any{"name": "Shared try", "json": "", "shared": true}); status != 422 || fieldsOf(t, body)["shared"] == "" {
		t.Fatalf("agent shares: %d %s", status, body)
	}
	var views struct{ Items []View }
	c.get("/api/views", &views)
	if len(views.Items) < 4 {
		t.Fatalf("views: %+v", views.Items)
	}
	var someoneElses View
	for _, v := range views.Items {
		if !v.Mine {
			someoneElses = v
		}
	}
	if status, _ := c.write("DELETE", fmt.Sprintf("/api/views/%s", someoneElses.Key), nil); status != 403 {
		t.Fatalf("delete a shared view of another: %d", status)
	}
	var hits struct{ Items []searchHit }
	c.get("/api/search?q=refund", &hits)
	if len(hits.Items) == 0 {
		t.Fatal("search found nothing")
	}
	var customers Page[Customer]
	if c.get("/api/customers?sort=tickets&dir=desc&pageSize=5", &customers) != 200 || len(customers.Items) != 5 || customers.Items[0].Tickets < customers.Items[4].Tickets {
		t.Fatalf("customers: %+v", customers)
	}
	var orgs Page[Organisation]
	if c.get("/api/organisations?pageSize=5", &orgs) != 200 || orgs.Total != smallSeed.Orgs {
		t.Fatalf("organisations: %+v", orgs.Total)
	}
}
