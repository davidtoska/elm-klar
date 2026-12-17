package main

import (
	"math"
	"testing"
)

func near(a, b float64) bool { return math.Abs(a-b) < 1e-6 }

// putHours replaces a service's hourly points: hour i (0 = the current hour, going back) gets the values of f.
func (x *testServer) putHours(service string, n int, f func(i int) (req, errs, p95 float64)) {
	x.t.Helper()
	cur := testNow.Unix() / 3600 * 3600
	if _, err := x.store.db.Exec(`DELETE FROM metric_points WHERE tier=? AND series_id IN(SELECT se.id FROM metric_series se JOIN services s ON s.id=se.service_id WHERE s.key=?)`, tierHour, service); err != nil {
		x.t.Fatal(err)
	}
	for i := 0; i < n; i++ {
		req, errs, p95 := f(i)
		for metric, v := range map[string]float64{"requests": req, "errors": errs, "latency_p95": p95} {
			if _, err := x.store.db.Exec(`INSERT INTO metric_points(series_id,tier,ts,value,peak) SELECT se.id,?,?,?,? FROM metric_series se JOIN services s ON s.id=se.service_id WHERE s.key=? AND se.metric=?`,
				tierHour, cur-int64(i)*3600, v, v, service, metric); err != nil {
				x.t.Fatal(err)
			}
		}
	}
}

func (x *testServer) sloDetail(id float64) map[string]any {
	x.t.Helper()
	w := x.get("viewer", "/api/slos/"+itoa(int(id)))
	expect(x.t, w, 200)
	return asMap(x.t, w)
}

func TestSloSeedAndBudget(t *testing.T) {
	x := newTestServer(t)
	page := asMap(t, x.get("viewer", "/api/slos?limit=100"))
	items := page["items"].([]any)
	if len(items) < 8 {
		t.Fatalf("seeded %d SLOs, want 8 or more (18 on the full seed)", len(items))
	}
	out := 0
	for _, it := range items {
		if it.(map[string]any)["status"] == "outOfBudget" {
			out++
		}
	}
	if out < 2 {
		t.Fatalf("%d SLOs out of budget, want at least 2", out)
	}
	// Hand computed: 99 % over 7 days, 1000 requests an hour. Five errors an hour except the current
	// hour (20). Budget = 0.01 * 7 * 1440 = 100.8 minutes. 24 hours stored: the ratio over the covered hours is
	// (23*5+20)/24000 = 0.005625, so consumed = 0.005625 * 10080 = 56.7 minutes and the share is 0.5625.
	x.putHours("payments", 24, func(i int) (float64, float64, float64) {
		if i == 0 {
			return 1000, 20, 100
		}
		return 1000, 5, 100
	})
	w := x.send("lead", "POST", "/api/slos", map[string]any{"name": "Test", "serviceKey": "payments", "sli": "availability", "targetPpm": 990000, "windowDays": 7})
	expect(t, w, 201)
	d := x.sloDetail(asMap(t, w)["id"].(float64))
	if !near(d["budget"].(float64), 100.8) || !near(d["consumed"].(float64), 56.7) || !near(d["remaining"].(float64), 44.1) || !near(d["consumedShare"].(float64), 0.5625) {
		t.Fatalf("budget numbers: %v", d)
	}
	// Burn: 1 h is the current hour, 20/1000 over 0.01 = 2; 6 h is (20+5*5)/6000 = 0.0075 over 0.01 = 0.75.
	if !near(d["burn1h"].(float64), 2) || !near(d["burn6h"].(float64), 0.75) {
		t.Fatalf("burn: %v %v", d["burn1h"], d["burn6h"])
	}
	if len(d["burn"].([]any)) != 48 || d["unit"] != "minutes" || d["status"] != "ok" {
		t.Fatalf("detail: %v", d)
	}
}

func TestSloLatencyAndRules(t *testing.T) {
	x := newTestServer(t)
	// Latency: 95 % over 7 days, threshold 500 ms. 10 hours stored, 2 of them over the threshold: bad share 0.2,
	// budget 0.05 * 168 = 8.4 hours, consumed 0.2 * 168 = 33.6 hours, out of budget.
	x.putHours("checkout", 10, func(i int) (float64, float64, float64) {
		if i == 3 || i == 7 {
			return 100, 0, 900
		}
		return 100, 0, 300
	})
	w := x.send("admin", "POST", "/api/slos", map[string]any{"name": "Slow", "serviceKey": "checkout", "sli": "latency", "latencyMs": 500, "targetPpm": 950000, "windowDays": 7})
	expect(t, w, 201)
	m := asMap(t, w)
	d := x.sloDetail(m["id"].(float64))
	if d["unit"] != "hours" || !near(d["budget"].(float64), 8.4) || !near(d["consumed"].(float64), 33.6) || d["status"] != "outOfBudget" {
		t.Fatalf("latency: %v", d)
	}
	// Validation and roles.
	bad := map[string]any{"name": "", "serviceKey": "nope", "sli": "latency", "targetPpm": 999999, "windowDays": 5}
	w = x.send("admin", "POST", "/api/slos", bad)
	expect(t, w, 422)
	expect(t, x.send("viewer", "POST", "/api/slos", bad), 403)
	// A stale version conflicts, a fresh one saves.
	body := map[string]any{"name": "Slower", "serviceKey": "checkout", "sli": "latency", "latencyMs": 600, "targetPpm": 950000, "windowDays": 28, "version": 99}
	expect(t, x.send("admin", "PUT", "/api/slos/"+itoa(int(m["id"].(float64))), body), 409)
	body["version"] = m["version"]
	expect(t, x.send("admin", "PUT", "/api/slos/"+itoa(int(m["id"].(float64))), body), 200)
	expect(t, x.send("admin", "DELETE", "/api/slos/"+itoa(int(m["id"].(float64))), nil), 204)
	expect(t, x.get("viewer", "/api/slos/"+itoa(int(m["id"].(float64)))), 404)
}
