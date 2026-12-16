package main

import (
	"math/rand/v2"
	"strconv"
	"testing"
	"time"
)

// TestSimulate300StepsKeepsInvariants runs 300 steps, a minute and a half apart on a clock that
// starts at the test anchor, and checks the invariants of plan section 3 afterwards. The steps
// must have changed things: recorded stops, sent routes, new orders.
func TestSimulate300StepsKeepsInvariants(t *testing.T) {
	app := newServer(t)
	clock := testNow
	app.srv.clock = func() time.Time { return clock }
	rng := rand.New(rand.NewPCG(7, 19))
	before := app.one("SELECT COALESCE(MAX(id),0) FROM klar_audit")
	stopsBefore := app.one("SELECT COUNT(*) FROM stops WHERE status IN ('delivered','failed')")
	ordersBefore := app.one("SELECT COUNT(*) FROM orders")
	for i := 0; i < 300; i++ {
		clock = clock.Add(90 * time.Second)
		if err := app.srv.simulateStep(clock, rng); err != nil {
			t.Fatalf("step %d: %v", i, err)
		}
	}
	if bad := checkInvariants(app.store.db); len(bad) > 0 {
		t.Fatalf("invariants broken: %v", bad)
	}
	changed := app.one("SELECT COUNT(*) FROM klar_audit WHERE id>? AND user_name='System'", before)
	if changed < 150 {
		t.Fatalf("only %d System audit rows after 300 steps", changed)
	}
	if app.one("SELECT COUNT(*) FROM stops WHERE status IN ('delivered','failed')") <= stopsBefore {
		t.Fatal("no stop was recorded")
	}
	if app.one("SELECT COUNT(*) FROM orders") <= ordersBefore {
		t.Fatal("no order was created")
	}
	if app.one("SELECT COUNT(*) FROM klar_audit WHERE id>? AND user_name<>'System'", before) != 0 {
		t.Fatal("a person's name is on a simulated change")
	}
}

// TestSimulateLeavesRecentlyTouchedAlone: a route a person changed a minute ago gets no step
// while the guard of ten minutes lasts.
func TestSimulateLeavesRecentlyTouchedAlone(t *testing.T) {
	app := newServer(t)
	clock := testNow
	app.srv.clock = func() time.Time { return clock }
	if _, err := app.store.db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail)
		SELECT ?,1,'Dana','route.update','route',id,'touched','{}' FROM routes`, stamp(clock.Add(-time.Minute))); err != nil {
		t.Fatal(err)
	}
	snapshot := func() int64 {
		return app.one("SELECT COUNT(*) FROM stops WHERE status<>'pending'") +
			1000*app.one("SELECT COUNT(*) FROM routes WHERE status IN ('loading','out','completed')")
	}
	was := snapshot()
	rng := rand.New(rand.NewPCG(3, 3))
	for i := 0; i < 8; i++ {
		clock = clock.Add(time.Minute)
		if err := app.srv.simulateStep(clock, rng); err != nil {
			t.Fatal(err)
		}
	}
	if snapshot() != was {
		t.Fatal("a step touched a route a person had just changed")
	}
}

// TestChangesSince: the feed names the entities written after an audit id and carries the clock.
func TestChangesSince(t *testing.T) {
	app := newServer(t)
	dana := app.as("dana@fleet.test", "fleet-dispatcher-1")
	first := dana.get("/api/changes")
	if first.status != 200 || num(first.body["now"]) != testNow.UnixMilli() {
		t.Fatalf("changes: %d %s", first.status, first.raw)
	}
	latest := num(first.body["latest"])
	if latest < 1 {
		t.Fatal("seed has no audit rows")
	}
	if ents := first.body["entities"].([]any); len(ents) != 0 {
		t.Fatalf("no since, yet entities %v", ents)
	}
	quiet := dana.get("/api/changes?since=" + itoa(latest))
	if ents := quiet.body["entities"].([]any); len(ents) != 0 {
		t.Fatalf("nothing changed, yet %v", ents)
	}
	customer, address := app.site(app.one("SELECT id FROM depots ORDER BY id LIMIT 1"))
	if r := dana.write("POST", "/api/orders", newOrderBody(customer, address)); r.status != 201 && r.status != 200 {
		t.Fatalf("create: %d %s", r.status, r.raw)
	}
	after := dana.get("/api/changes?since=" + itoa(latest))
	ents := after.body["entities"].([]any)
	if len(ents) != 1 || ents[0] != "order" || num(after.body["latest"]) <= latest {
		t.Fatalf("after an order: %s", after.raw)
	}
	if r := dana.get("/api/changes?since=abc"); r.status != 422 {
		t.Fatalf("bad since: %d", r.status)
	}
	if r := app.client().get("/api/changes"); r.status != 401 {
		t.Fatalf("signed out: %d", r.status)
	}
}

func itoa(n int64) string { return strconv.FormatInt(n, 10) }
