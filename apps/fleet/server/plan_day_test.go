package main

import (
	"encoding/json"
	"fmt"
	"testing"
)

const dayAfterTomorrow = "2026-12-15"

func suggestVan(id int64, capG int) PlanVehicle {
	return PlanVehicle{ID: id, Plate: fmt.Sprintf("V%d", id), Kind: "van", MinLicence: "B", CapG: capG, CapL: 90000, Status: "in_service"}
}

func suggestOrderAt(id int64, x, y, weight int) suggestOrder {
	s := planStop(fmt.Sprintf("N%d", id), x, y, weight, 0, 1440)
	s.OrderID = id
	return suggestOrder{PlanStop: s}
}

func TestSuggestRespectsCapacityAndCooling(t *testing.T) {
	cooled := suggestVan(2, 500000)
	cooled.Cooled = true
	in := suggestInput{Day: "2026-12-14", Rules: defaultRules(), DepotCloses: 1320,
		Vehicles: []PlanVehicle{suggestVan(1, 300000), cooled},
		Drivers:  []suggestDriver{{PlanDriver: PlanDriver{ID: 1, Name: "A", Licence: "CE", ExpiresOn: "2030-01-01", ColdChain: true, Active: true}, ShiftStart: -1, ShiftEnd: -1}}}
	for i := int64(1); i <= 8; i++ {
		in.Orders = append(in.Orders, suggestOrderAt(i, 1000*int(i), 500, 100000))
	}
	cold := suggestOrderAt(9, 2000, -500, 50000)
	cold.Cooled = true
	in.Orders = append(in.Orders, cold)
	res := suggestRoutes(in)
	if len(res.Routes) != 2 {
		t.Fatalf("routes %d", len(res.Routes))
	}
	for _, r := range res.Routes {
		w := 0
		for _, s := range r.Stops {
			w += s.WeightG
			if s.Cooled && !r.Vehicle.Cooled {
				t.Fatalf("cooled order on %s", r.Vehicle.Plate)
			}
		}
		if w > r.Vehicle.CapG {
			t.Fatalf("%s carries %d of %d", r.Vehicle.Plate, w, r.Vehicle.CapG)
		}
	}
	placed := 0
	for _, r := range res.Routes {
		placed += len(r.Stops)
	}
	if placed+len(res.Left) != 9 {
		t.Fatalf("placed %d left %d", placed, len(res.Left))
	}
}

func TestSuggestLeavesReason(t *testing.T) {
	in := suggestInput{Day: "2026-12-14", Rules: defaultRules(), DepotCloses: 1320, Vehicles: []PlanVehicle{suggestVan(1, 300000)},
		Drivers: []suggestDriver{{PlanDriver: PlanDriver{ID: 1, Licence: "B", ExpiresOn: "2030-01-01", Active: true}, ShiftStart: -1, ShiftEnd: -1}}}
	heavy := suggestOrderAt(1, 1000, 0, 900000)
	cold := suggestOrderAt(2, 1000, 100, 1000)
	cold.Cooled = true
	lift := suggestOrderAt(3, 1000, 200, 1000)
	lift.TailLift = true
	reg := suggestOrderAt(4, 1000, 300, 1000)
	reg.Regional = true
	in.Orders = []suggestOrder{heavy, cold, lift, reg, suggestOrderAt(5, 1000, 400, 1000)}
	res := suggestRoutes(in)
	got := map[int64]string{}
	for _, l := range res.Left {
		got[l.Order.OrderID] = l.Reason
	}
	want := map[int64]string{1: "tooHeavy", 2: "noCooledVehicle", 3: "noTailLiftVehicle", 4: "noRegionalTruck"}
	for id, r := range want {
		if got[id] != r {
			t.Fatalf("order %d reason %q, want %q (all %v)", id, got[id], r, got)
		}
	}
	if len(res.Routes) != 1 || len(res.Routes[0].Stops) != 1 {
		t.Fatalf("routes %+v", res.Routes)
	}
}

func TestPublishAllFeasible(t *testing.T) {
	app := newServer(t)
	d := app.dispatcher()
	before := app.count("routes")
	r := d.write("POST", "/api/plan/"+dayAfterTomorrow+"/suggest", map[string]any{"depotId": 1})
	expect(t, r, 200)
	routes := r.body["routes"].([]any)
	if len(routes) == 0 || app.count("routes") != before+len(routes) {
		t.Fatalf("routes made %d, table %d to %d", len(routes), before, app.count("routes"))
	}
	for _, x := range routes {
		m := x.(map[string]any)
		if num(m["hardViolations"]) != 0 || num(m["stops"]) == 0 {
			t.Fatalf("route %v", m)
		}
		if a := app.one("SELECT hard_violations FROM routes WHERE id=?", num(m["id"])); a != 0 {
			t.Fatalf("stored hard violations %d", a)
		}
	}
	app.noBreaks()
	// one route made infeasible by hand stays a draft
	first := num(routes[0].(map[string]any)["id"])
	app.exec("UPDATE vehicles SET status='workshop' WHERE id=(SELECT vehicle_id FROM routes WHERE id=?)", first)
	p := d.write("POST", "/api/plan/"+dayAfterTomorrow+"/publish", map[string]any{"depotId": 1})
	expect(t, p, 200)
	pub, skipped := p.body["published"].([]any), p.body["skipped"].([]any)
	if len(pub) != len(routes)-1 || len(skipped) != 1 {
		t.Fatalf("published %d skipped %d of %d", len(pub), len(skipped), len(routes))
	}
	if app.one("SELECT COUNT(*) FROM routes WHERE id=? AND status='draft'", first) != 1 {
		t.Fatal("the skipped route is not a draft")
	}
	app.noBreaks()
	// the pool is empty or only holds what the suggestion left
	counts := d.get("/api/plan/counts?depot=1&from=" + tomorrowDay + "&to=" + dayAfterTomorrow)
	expect(t, counts, 200)
	rs := d.get("/api/plan/" + dayAfterTomorrow + "/run-sheets?depot=1")
	expect(t, rs, 200)
	if got := len(rs.body["routes"].([]any)); got != int(app.one("SELECT COUNT(*) FROM routes WHERE planned_on=? AND depot_id=1 AND status<>'cancelled'", dayAfterTomorrow)) || got < len(routes) {
		t.Fatalf("run sheets %d", got)
	}
	b := app.as("bjorn@fleet.test", "fleet-dispatcher-2")
	expect(t, b.write("POST", "/api/plan/"+dayAfterTomorrow+"/suggest", map[string]any{"depotId": 1}), 403)
	expect(t, b.write("POST", "/api/plan/"+dayAfterTomorrow+"/publish", map[string]any{"depotId": 1}), 403)
}

func TestPlanCountsRange(t *testing.T) {
	app := newServer(t)
	d := app.dispatcher()
	r := d.get("/api/plan/counts?depot=1&from=" + todayDay + "&to=" + dayAfterTomorrow)
	expect(t, r, 200)
	var days []any
	if err := json.Unmarshal(r.raw, &days); err != nil {
		t.Fatal(err)
	}
	if len(days) != 3 || days[1].(map[string]any)["day"] != tomorrowDay || num(days[1].(map[string]any)["unplanned"]) < 45 {
		t.Fatalf("days %v", days)
	}
	expect(t, d.get("/api/plan/counts?depot=1&from=2026-01-01&to=2026-12-31"), 422)
	expect(t, d.get("/api/plan/counts?depot=1&from=x&to=y"), 422)
}
