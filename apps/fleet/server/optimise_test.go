package main

import (
	"fmt"
	"testing"
)

func (a *testApp) planInput(code string) PlanInput {
	a.t.Helper()
	in, err := loadPlanInput(a.store.db, a.routeID(code))
	if err != nil {
		a.t.Fatal(err)
	}
	return in
}

var proposalRoutes = []string{"OSL-" + tomorrowTag + "-09", "OSL-" + tomorrowTag + "-01", "OSL-" + tomorrowTag + "-04",
	"OSL-" + todayTag + "-02", "OSL-" + todayTag + "-01", "OSL-" + todayTag + "-08"}

func TestProposalNeverWorse(t *testing.T) {
	app := newServer(t)
	for _, code := range proposalRoutes {
		in := app.planInput(code)
		next := proposal(in)
		if len(next) != len(in.Stops) {
			t.Fatalf("%s: %d stops became %d", code, len(in.Stops), len(next))
		}
		if now, was := objective(computeSchedule(withStops(in, next))), objective(computeSchedule(in)); now > was {
			t.Fatalf("%s: objective %d is worse than %d", code, now, was)
		}
	}
}

func TestProposalKeepsRecordedStops(t *testing.T) {
	app := newServer(t)
	for _, code := range proposalRoutes {
		in := app.planInput(code)
		fixed := fixedPrefix(in.Stops)
		next := proposal(in)
		for i := 0; i < fixed; i++ {
			if next[i].OrderID != in.Stops[i].OrderID {
				t.Fatalf("%s: recorded stop %d moved", code, i+1)
			}
		}
	}
	if fixedPrefix(app.planInput("OSL-"+todayTag+"-02").Stops) == 0 {
		t.Fatal("the fixture route has no recorded stops")
	}
}

func TestProposalIsDeterministic(t *testing.T) {
	app := newServer(t)
	in := app.planInput("OSL-" + tomorrowTag + "-09")
	first := orderIDsOf(proposal(in))
	for i := 0; i < 3; i++ {
		if !sameIDs(first, orderIDsOf(proposal(in))) {
			t.Fatal("the proposal changed between runs")
		}
	}
}

func TestProposalShorterOnFixtureRoute(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.routeID("OSL-" + tomorrowTag + "-09")
	r := c.get(fmt.Sprintf("/api/routes/%d/proposal", id))
	expect(t, r, 200)
	cur, prop := r.body["current"].(map[string]any), r.body["proposed"].(map[string]any)
	if r.body["better"] != true || num(prop["kmX10"]) >= num(cur["kmX10"]) {
		t.Fatalf("km %v -> %v", cur["kmX10"], prop["kmX10"])
	}
	if len(r.body["orderIds"].([]any)) != len(cur["stops"].([]any)) {
		t.Fatal("the proposal lost stops")
	}
	stops, v := app.count("stops"), app.version(id)
	expect(t, c.get(fmt.Sprintf("/api/routes/%d/proposal", id)), 200)
	if app.count("stops") != stops || app.version(id) != v {
		t.Fatal("the proposal wrote")
	}
}

func TestInsertBestPosition(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	id := app.freshRoute(c)
	o := app.light(4)
	expect(t, app.setStops(c, id, o[0], o[1], o[2]), 200)
	in := app.planInput(fmt.Sprintf("%s", app.routeCode(id)))
	add, err := loadPlanStop(app.store.db, id, o[3])
	if err != nil {
		t.Fatal(err)
	}
	want := insertBest(in, add)
	r := c.write("POST", fmt.Sprintf("/api/routes/%d/stops/insert", id), map[string]any{"version": app.version(id), "orderId": o[3]})
	expect(t, r, 200)
	if int(num(r.body["position"])) != want {
		t.Fatalf("position %v, want %d", r.body["position"], want)
	}
	got := stopsOf(t, app, id)
	if len(got) != 4 || got[want-1] != o[3] {
		t.Fatalf("sequence %v", got)
	}
	// no other position is better on lateness, then minutes
	best := -1
	for pos := 1; pos <= 4; pos++ {
		stops := append(append(append([]PlanStop{}, in.Stops[:pos-1]...), add), in.Stops[pos-1:]...)
		p := computeSchedule(withStops(in, stops))
		if best < 0 || lateMinutes(p) < best {
			best = lateMinutes(p)
		}
	}
	if lateMinutes(computeSchedule(app.planInput(app.routeCode(id)))) != best {
		t.Fatalf("lateness is not the lowest: %d", best)
	}
	app.noBreaks()
}

func (a *testApp) routeCode(id int64) string {
	var code string
	if err := a.store.db.QueryRow("SELECT code FROM routes WHERE id=?", id).Scan(&code); err != nil {
		a.t.Fatal(err)
	}
	return code
}

func TestRouteSplit(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	from, to := app.freshRoute(c), app.bareRoute(c)
	o := app.light(4)
	expect(t, app.setStops(c, from, o[0], o[1], o[2]), 200)
	expect(t, app.setStops(c, to, o[3]), 200)
	before := app.count("stops")
	pre := c.get(fmt.Sprintf("/api/routes/%d/preview?moveTo=%d&moved=%d,%d", from, to, o[0], o[1]))
	expect(t, pre, 200)
	if n := len(pre.body["to"].(map[string]any)["after"].(map[string]any)["stops"].([]any)); n != 3 {
		t.Fatalf("preview target has %d stops", n)
	}
	if app.count("stops") != before {
		t.Fatal("the preview wrote")
	}
	r := c.write("POST", fmt.Sprintf("/api/routes/%d/split", from), map[string]any{"version": app.version(from), "orderIds": []int64{o[0], o[1]}, "toRouteId": to})
	expect(t, r, 200)
	if got := stopsOf(t, app, from); !sameIDs(got, []int64{o[2]}) {
		t.Fatalf("source %v", got)
	}
	if got := stopsOf(t, app, to); len(got) != 3 {
		t.Fatalf("target %v", got)
	}
	expect(t, c.write("POST", fmt.Sprintf("/api/routes/%d/split", from), map[string]any{"version": app.version(from), "orderIds": []int64{o[0]}, "toRouteId": to}), 422)
	app.noBreaks()
}

func TestRouteSplitRefusedByTarget(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	from, to := app.bareRoute(c), app.freshRoute(c)
	o := app.light(2)
	lift := app.one(`SELECT id FROM orders WHERE depot_id=1 AND due_on=? AND status='new' AND service='delivery' AND cooled=0 AND needs_tail_lift=1 ORDER BY weight_g LIMIT 1`, tomorrowDay)
	expect(t, app.setStops(c, from, o[0], lift), 200)
	app.exec("UPDATE vehicles SET tail_lift=0 WHERE plate='EL 10002'")
	app.exec("UPDATE vehicles SET tail_lift=0 WHERE plate='EL 10002'")
	expect(t, app.setStops(c, to, o[1]), 200)
	stops, vf, vt := app.count("stops"), app.version(from), app.version(to)
	r := c.write("POST", fmt.Sprintf("/api/routes/%d/split", from), map[string]any{"version": vf, "orderIds": []int64{lift}, "toRouteId": to})
	expect(t, r, 409)
	if app.count("stops") != stops || app.version(from) != vf || app.version(to) != vt {
		t.Fatal("a refused split changed something")
	}
	if got := stopsOf(t, app, from); len(got) != 2 {
		t.Fatalf("source %v", got)
	}
}

// bareRoute creates a draft for tomorrow in OSL with no crew.
func (a *testApp) bareRoute(c *client) int64 {
	a.t.Helper()
	r := c.write("POST", "/api/routes", map[string]any{"depotId": 1, "plannedOn": tomorrowDay})
	expect(a.t, r, 201)
	return num(r.body["id"])
}
