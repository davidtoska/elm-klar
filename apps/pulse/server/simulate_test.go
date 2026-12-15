package main

import (
	"context"
	"math"
	"math/rand/v2"
	"os"
	"path/filepath"
	"testing"
	"time"

	"klar-pulse/public"
)

// newClockServer is a test server on a simulated clock: "frozen" moves only through the step
// endpoint, "virtual" moves with the ticker.
func newClockServer(t *testing.T, mode string) (*testServer, *simClock) {
	t.Helper()
	data, err := os.ReadFile(templateDB)
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "pulse.sqlite")
	if err = os.WriteFile(path, data, 0o600); err != nil {
		t.Fatal(err)
	}
	store, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.db.Close() })
	clk := newSimClock(testNow, mode)
	s := newServer(store, public.Files, true, clk.now, withClock(clk))
	return &testServer{t: t, s: s, store: store, cookies: map[string]string{}}, clk
}

func (x *testServer) pointOf(service, metric string, tier, ts int64) (float64, bool) {
	x.t.Helper()
	var v float64
	err := x.store.db.QueryRow(`SELECT p.value FROM metric_points p JOIN metric_series m ON m.id=p.series_id JOIN services s ON s.id=m.service_id WHERE s.key=? AND m.metric=? AND p.tier=? AND p.ts=?`, service, metric, tier, ts).Scan(&v)
	return v, err == nil
}

func (x *testServer) errorRateAt(service string, minute int64) float64 {
	x.t.Helper()
	e, ok1 := x.pointOf(service, "errors", tierMinute, minute*60)
	r, ok2 := x.pointOf(service, "requests", tierMinute, minute*60)
	if !ok1 || !ok2 || r == 0 {
		x.t.Fatalf("no point for %s at minute %d", service, minute)
	}
	return 100 * e / r
}

func (x *testServer) step(clockServer bool, steps, seconds int) {
	x.t.Helper()
	expect(x.t, x.send("engineer", "POST", "/api/simulator/step", map[string]int{"steps": steps, "seconds": seconds}), 200)
}

func TestStepEndpointOnlyWithClock(t *testing.T) {
	plain := newTestServer(t)
	expect(t, plain.send("engineer", "POST", "/api/simulator/step", map[string]int{"steps": 1}), 404)
	x, clk := newClockServer(t, "frozen")
	expect(t, x.send("viewer", "POST", "/api/simulator/step", map[string]int{"steps": 1}), 403)
	expect(t, x.send("engineer", "POST", "/api/simulator/step", map[string]int{"steps": 0}), 422)
	x.step(true, 2, 30)
	if got := clk.now(); !got.Equal(testNow.Add(time.Minute)) {
		t.Fatalf("clock %v", got)
	}
	if _, err := clockFor("2026-12-13T12:00:00Z", true, true); err == nil {
		t.Error("--clock with --simulate must refuse")
	}
}

func TestRunningHourUpserted(t *testing.T) {
	x, _ := newClockServer(t, "frozen")
	model, _ := loadModel(x.store.db)
	ms := model.byKey["payments"]
	hour := testNow.Unix() / 3600 * 3600
	for i := 1; i <= 3; i++ {
		x.step(true, 1, 60)
		last := minuteOf(testNow) + int64(i)
		want, _, _ := hourStats(ms, "latency_p50", hour, last)
		got, ok := x.pointOf("payments", "latency_p50", tierHour, hour)
		if !ok || math.Abs(got-want) > 1e-9 {
			t.Fatalf("step %d: hour point %v want %v", i, got, want)
		}
		if _, ok = x.pointOf("payments", "latency_p50", tierMinute, last*60); !ok {
			t.Fatalf("step %d: no minute point", i)
		}
	}
}

func TestCatchUpFillsGap(t *testing.T) {
	x := newTestServer(t)
	later := testNow.Add(3 * time.Hour)
	if err := catchUp(x.store, later); err != nil {
		t.Fatal(err)
	}
	var n int
	x.store.db.QueryRow(`SELECT COUNT(*) FROM metric_points p JOIN metric_series m ON m.id=p.series_id JOIN services s ON s.id=m.service_id WHERE s.key='payments' AND m.metric='requests' AND p.tier=60`).Scan(&n)
	if n != 60+180 {
		t.Fatalf("minute points %d, want 240: a hole in the gap", n)
	}
	for _, off := range []int64{1, 90, 180} {
		minute := minuteOf(testNow) + off
		v, ok := x.pointOf("payments", "cpu", tierMinute, minute*60)
		model, _ := loadModel(x.store.db)
		if !ok || v != valueAt(model.byKey["payments"], "cpu", minute) {
			t.Fatalf("minute +%d: %v %v", off, v, ok)
		}
	}
	// the running hour holds the mean of its minutes up to now
	model, _ := loadModel(x.store.db)
	hour := later.Unix() / 3600 * 3600
	want, _, _ := hourStats(model.byKey["payments"], "cpu", hour, minuteOf(later))
	if got, _ := x.pointOf("payments", "cpu", tierHour, hour); math.Abs(got-want) > 1e-9 {
		t.Fatalf("hour %v want %v", got, want)
	}
}

func TestCatchUpNoGap(t *testing.T) {
	x := newTestServer(t)
	before := x.count("metric_points")
	if err := catchUp(x.store, testNow.Add(30*time.Second)); err != nil {
		t.Fatal(err)
	}
	if x.count("metric_points") != before {
		t.Fatal("a gap under a minute changed the points")
	}
}

func TestRetentionKeepsWindows(t *testing.T) {
	x := newTestServer(t)
	later := testNow.Add(48 * time.Hour)
	if err := catchUp(x.store, later); err != nil {
		t.Fatal(err)
	}
	nowMin := minuteOf(later)
	var oldest, count int64
	x.store.db.QueryRow(`SELECT MIN(ts),COUNT(*) FROM metric_points p JOIN metric_series m ON m.id=p.series_id WHERE m.metric='requests' AND m.service_id=1 AND p.tier=60`).Scan(&oldest, &count)
	if oldest != (nowMin-retentionMinutes+1)*60 || count != retentionMinutes {
		t.Fatalf("minute window: oldest %d count %d", oldest, count)
	}
	// hour points of the seed (48 of them) and the gap stay: nothing there is older than 90 days.
	var hours int64
	x.store.db.QueryRow(`SELECT COUNT(*) FROM metric_points p JOIN metric_series m ON m.id=p.series_id WHERE m.metric='requests' AND m.service_id=1 AND p.tier=3600`).Scan(&hours)
	if hours != 48+48 {
		t.Fatalf("hour points %d, want 96", hours)
	}
	// an old hour point and an old idempotency row go; a recent one stays
	x.store.db.Exec(`INSERT INTO metric_points(series_id,tier,ts,value,peak) VALUES(1,3600,?,1,1)`, (nowMin/60-retentionHours-5)*3600)
	x.store.db.Exec(`INSERT INTO idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(1,'old','POST','/x','h',200,'',?),(1,'new','POST','/x','h',200,'',?)`,
		stamp(later.Add(-25*time.Hour)), stamp(later.Add(-time.Hour)))
	if err := retention(x.store.db, later); err != nil {
		t.Fatal(err)
	}
	var old, keys int
	x.store.db.QueryRow(`SELECT COUNT(*) FROM metric_points WHERE tier=3600 AND ts<?`, (nowMin/60-retentionHours+1)*3600).Scan(&old)
	x.store.db.QueryRow(`SELECT COUNT(*) FROM idempotency WHERE key IN('old','new')`).Scan(&keys)
	if old != 0 || keys != 1 {
		t.Fatalf("old hour points %d, idempotency rows %d", old, keys)
	}
}

func TestVirtualClockAdvances(t *testing.T) {
	x, _ := newClockServer(t, "virtual")
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { x.s.runTicker(ctx, 300*time.Millisecond); close(done) }()
	t.Cleanup(func() { cancel(); <-done })
	read := func() int64 {
		var a struct {
			Now int64 `json:"now"`
		}
		decodeBody(t, x.get("engineer", "/api/changes"), &a)
		return a.Now
	}
	first := read()
	time.Sleep(time.Second)
	second := read()
	if second-first <= 2*60*1000 {
		t.Fatalf("clock moved %d ms in a second", second-first)
	}
}

func TestScenarioErrorBurstAndBadDeploy(t *testing.T) {
	base, _ := newClockServer(t, "frozen")
	burst, _ := newClockServer(t, "frozen")
	bad, _ := newClockServer(t, "frozen")
	expect(t, burst.send("engineer", "POST", "/api/simulator/scenarios", map[string]string{"scenario": "errorBurst", "service": "payments"}), 201)
	deploys := bad.count("deploys")
	w := bad.send("engineer", "POST", "/api/simulator/scenarios", map[string]string{"scenario": "badDeploy", "service": "payments"})
	expect(t, w, 201)
	if m := asMap(t, w); m["waiting"] != true {
		t.Fatalf("the fault should wait: %v", m)
	}
	if bad.count("deploys") != deploys+1 {
		t.Fatal("the deploy was not recorded")
	}
	for _, x := range []*testServer{base, burst, bad} {
		x.step(true, 1, 60)
	}
	next := minuteOf(testNow) + 1
	plain := base.errorRateAt("payments", next)
	if got := burst.errorRateAt("payments", next); got <= plain+1 {
		t.Fatalf("error burst: %v against %v", got, plain)
	}
	if got := bad.errorRateAt("payments", next); got != plain {
		t.Fatalf("bad deploy, first step: %v against %v", got, plain)
	}
	for _, x := range []*testServer{base, bad} {
		x.step(true, 1, 60)
	}
	if got, want := bad.errorRateAt("payments", next+1), base.errorRateAt("payments", next+1); got <= want+5 {
		t.Fatalf("bad deploy, second step: %v against %v", got, want)
	}
	// the simulator answers with the fault and the chain; the limit and unknown names are refused
	m := asMap(t, bad.get("engineer", "/api/simulator"))
	if len(m["faults"].([]any)) == 0 || len(m["chain"].([]any)) != 6 {
		t.Fatalf("simulator: %v", m)
	}
	expect(t, bad.send("engineer", "POST", "/api/simulator/scenarios", map[string]string{"scenario": "nope", "service": "payments"}), 422)
	expect(t, bad.send("engineer", "POST", "/api/simulator/scenarios", map[string]string{"scenario": "errorBurst", "service": "search"}), 201)
	expect(t, bad.send("engineer", "POST", "/api/simulator/scenarios", map[string]string{"scenario": "errorBurst", "service": "orders"}), 409)
	faults := m["faults"].([]any)
	id := int64(faults[0].(map[string]any)["id"].(float64))
	end := "/api/simulator/faults/" + fmtID(id) + "/end"
	expect(t, bad.send("engineer", "POST", end, map[string]string{}), 200)
	expect(t, bad.send("engineer", "POST", end, map[string]string{}), 409)
	expect(t, bad.send("viewer", "POST", end, map[string]string{}), 403)
}

func TestScenarioBadDeployWaits(t *testing.T) {
	x, _ := newClockServer(t, "frozen")
	expect(t, x.send("lead", "POST", "/api/simulator/scenarios", map[string]string{"scenario": "badDeploy", "service": "checkout"}), 201)
	var waiting int
	x.store.db.QueryRow(`SELECT COUNT(*) FROM fault_episodes WHERE scenario='badDeploy' AND started_at>? AND deploy_id IS NOT NULL`, stamp(testNow)).Scan(&waiting)
	if waiting != 1 {
		t.Fatalf("waiting episodes: %d", waiting)
	}
}

func TestChangesCarriesTelemetry(t *testing.T) {
	x := newTestServer(t)
	var a struct {
		Latest    int64
		Entities  []string
		Now       int64
		Telemetry int64
	}
	decodeBody(t, x.get("viewer", "/api/changes"), &a)
	if a.Now != testNow.UnixMilli() || a.Telemetry != testNow.Unix() || a.Latest == 0 {
		t.Fatalf("%+v", a)
	}
	decodeBody(t, x.get("viewer", "/api/changes?since=0"), &a)
	if len(a.Entities) == 0 {
		t.Fatal("no entities since 0")
	}
	var b struct{ Entities []string }
	decodeBody(t, x.get("viewer", "/api/changes?since="+fmtID(a.Latest)), &b)
	if len(b.Entities) != 0 {
		t.Fatalf("entities after the latest: %v", b.Entities)
	}
	expect(t, x.get("viewer", "/api/changes?since=abc"), 422)
}

func TestTileEndpoints(t *testing.T) {
	x := newTestServer(t)
	for _, name := range []string{"incidents", "alerts", "errorRate", "latency"} {
		expect(t, x.get("viewer", "/api/overview/tiles/"+name), 200)
	}
	expect(t, x.get("viewer", "/api/overview/tiles/nope"), 404)
	m := asMap(t, x.get("viewer", "/api/overview/tiles/errorRate"))
	if m["value"] == nil || len(m["trend"].([]any)) != 12 {
		t.Fatalf("errorRate tile: %v", m)
	}
	if m := asMap(t, x.get("viewer", "/api/overview/tiles/latency")); m["value"] == nil || m["value"].(float64) <= 0 {
		t.Fatalf("latency tile: %v", m)
	}
	var list []map[string]any
	decodeBody(t, x.get("viewer", "/api/overview/deploys"), &list)
	if len(list) != 8 {
		t.Fatalf("deploys: %d", len(list))
	}
	flagged := 0
	for _, d := range list {
		if d["followedByFault"] == true {
			flagged++
		}
	}
	if flagged == 0 {
		t.Error("no recent deploy is followed by a fault, yet the script has four")
	}
}

// 300 steps with a fixed seed: the invariants of the simulated system hold.
func TestStepInvariants(t *testing.T) {
	x := newTestServer(t)
	rng := rand.New(rand.NewPCG(1, 2))
	deploys, episodes := x.count("deploys"), x.count("fault_episodes")
	now := testNow
	for i := 0; i < 300; i++ {
		now = now.Add(time.Minute)
		tx, err := x.store.db.Begin()
		if err != nil {
			t.Fatal(err)
		}
		if err = simulateStep(tx, now, rng); err != nil {
			t.Fatal(err)
		}
		var active int
		tx.QueryRow(`SELECT COUNT(*) FROM fault_episodes WHERE ended_at IS NULL AND injected_by IS NULL AND planned_end>? AND started_at<=?`, stamp(now), stamp(now)).Scan(&active)
		if active > 4 { // the two scripted ongoing faults may still run, plus two random ones
			t.Fatalf("step %d: %d active faults", i, active)
		}
		if err = tx.Commit(); err != nil {
			t.Fatal(err)
		}
	}
	if x.count("deploys") <= deploys {
		t.Errorf("300 minutes of steps produced no deploy (%d to %d; faults %d to %d)", deploys, x.count("deploys"), episodes, x.count("fault_episodes"))
	}
	// stored equals model for every minute written, and nothing was deleted
	model, _ := loadModel(x.store.db)
	for _, key := range []string{"payments", "orders-db"} {
		for _, minute := range []int64{minuteOf(testNow) + 1, minuteOf(testNow) + 150, minuteOf(now)} {
			v, ok := x.pointOf(key, "errors", tierMinute, minute*60)
			if !ok || v != valueAt(model.byKey[key], "errors", minute) {
				t.Fatalf("%s minute %d: stored %v (%v)", key, minute, v, ok)
			}
		}
	}
	var rolled int
	x.store.db.QueryRow(`SELECT COUNT(*) FROM audit_log WHERE user_name='System'`).Scan(&rolled)
	if rolled == 0 {
		t.Error("the System user wrote no audit row")
	}
}
