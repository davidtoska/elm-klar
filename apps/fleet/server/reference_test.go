package main

import "testing"

func TestReadHandlersF4(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	r := c.get("/api/routes?window=all&pageSize=50")
	expect(t, r, 200)
	if r.body["total"].(float64) < 40 {
		t.Fatalf("routes total %v", r.body["total"])
	}
	expect(t, c.get("/api/routes/1"), 200)
	expect(t, c.get("/api/routes?sort=nope"), 422)
	expect(t, c.get("/api/routes?status=bogus"), 422)
	if n := len(c.get("/api/depots").body["items"].([]any)); n != 2 {
		t.Fatalf("depots %d", n)
	}
	if n := len(c.get("/api/areas?depot=1").body["items"].([]any)); n < 4 {
		t.Fatalf("areas %d", n)
	}
	s := c.get("/api/customers/search?q=a")
	expect(t, s, 200)
	expect(t, c.get("/api/addresses?customer=1&kind=site"), 200)
	if c.get("/api/addresses?kind=x").status != 422 {
		t.Fatal("unknown kind must be 422")
	}
	// a driver sees only own routes
	d := app.driver()
	dr := d.get("/api/routes?window=all&pageSize=200")
	expect(t, dr, 200)
	for _, it := range dr.body["items"].([]any) {
		if it.(map[string]any)["driverId"].(float64) != 1 {
			t.Fatal("driver sees another driver's route")
		}
	}
}
