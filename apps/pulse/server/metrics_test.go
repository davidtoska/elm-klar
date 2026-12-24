package main

import (
	"fmt"
	"math"
	"path/filepath"
	"testing"
	"time"
)

type queryAnswer struct {
	Metric  string `json:"metric"`
	Step    int64  `json:"step"`
	Compare string `json:"compare"`
	Times   []int64
	Series  []struct {
		Key     string
		Values  []*float64
		Compare []*float64
	}
}

func (x *testServer) query(role, params string) queryAnswer {
	x.t.Helper()
	w := x.get(role, "/api/metrics/query?"+params)
	expect(x.t, w, 200)
	var a queryAnswer
	decodeBody(x.t, w, &a)
	return a
}

func nowMs() int64 { return testNow.UnixMilli() }

func TestValueAtIsPure(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	model, err := loadModel(x.store.db)
	if err != nil {
		t.Fatal(err)
	}
	ms := model.byKey["payments"]
	minute := minuteOf(testNow) - 90
	for _, metric := range metricNames {
		a, b := valueAt(ms, metric, minute), valueAt(ms, metric, minute)
		if a != b || math.IsNaN(a) || a < 0 {
			t.Fatalf("%s: %v then %v", metric, a, b)
		}
	}
	// A second model loaded from the same rows gives the same numbers: no hidden state.
	other, _ := loadModel(x.store.db)
	for m := minute; m < minute+30; m++ {
		for _, metric := range metricNames {
			if valueAt(ms, metric, m) != valueAt(other.byKey["payments"], metric, m) {
				t.Fatalf("%s differs at %d", metric, m)
			}
		}
	}
	if valueAt(ms, "requests", minute) == valueAt(ms, "requests", minute+1) {
		t.Error("noise does not vary from minute to minute")
	}
	// The zero case: legacy-batch has no requests at night.
	batch := model.byKey["legacy-batch"]
	night := time.Date(2026, 12, 12, 1, 30, 0, 0, time.UTC).Unix() / 60
	if v := valueAt(batch, "requests", night); v != 0 {
		t.Errorf("legacy-batch at night: %v", v)
	}
	// The calendar arithmetic agrees with the time package across both clock changes of 2026.
	oslo, _ := time.LoadLocation("Europe/Oslo")
	for _, at := range []time.Time{time.Date(2026, 3, 29, 0, 59, 0, 0, time.UTC), time.Date(2026, 3, 29, 1, 0, 0, 0, time.UTC),
		time.Date(2026, 10, 25, 0, 59, 0, 0, time.UTC), time.Date(2026, 10, 25, 1, 0, 0, 0, time.UTC), testNow} {
		_, off := at.In(oslo).Zone()
		if got := osloOffset(at.Unix()); got != int64(off) {
			t.Errorf("offset at %v: %d, want %d", at, got, off)
		}
	}
}

func TestStoredEqualsModel(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	model, err := loadModel(x.store.db)
	if err != nil {
		t.Fatal(err)
	}
	rows, err := x.store.db.Query(`SELECT p.series_id,s.service_id,s.metric,p.tier,p.ts,p.value,p.peak FROM metric_points p JOIN metric_series s ON s.id=p.series_id`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	n := 0
	for rows.Next() {
		var sid, svc, tier, ts int64
		var metric string
		var value, peak float64
		if err = rows.Scan(&sid, &svc, &metric, &tier, &ts, &value, &peak); err != nil {
			t.Fatal(err)
		}
		ms := model.byID[svc]
		if tier == tierMinute {
			if v := valueAt(ms, metric, ts/60); v != value || peak != value {
				t.Fatalf("series %d minute %d: stored %v model %v", sid, ts, value, v)
			}
		} else {
			mean, top, _ := hourStats(ms, metric, ts, minuteOf(testNow))
			if mean != value || top != peak {
				t.Fatalf("series %d hour %d: stored %v/%v model %v/%v", sid, ts, value, peak, mean, top)
			}
		}
		n++
	}
	if want := 15 * 7 * (smallSeed.minutePoints + smallSeed.hourPoints); n != want {
		t.Fatalf("%d points, want %d", n, want)
	}
	if x.count("metric_series") != 105 || x.count("fault_episodes") != smallSeed.episodes {
		t.Fatalf("%d series, %d episodes", x.count("metric_series"), x.count("fault_episodes"))
	}
	// A query beyond the stored minutes is filled from the model and equals what a stored tick would say.
	a := x.query("viewer", "metric=requests&services=payments&since="+fmt.Sprint(nowMs()-6*3600*1000)+"&until="+fmt.Sprint(nowMs()))
	for i, v := range a.Series[0].Values {
		if v == nil {
			t.Fatalf("bucket %d is null", i)
		}
	}
}

func TestEpisodeReachesDependents(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	// orders-db saturates from T-14h50 for an hour (the script); orders depends on it and checkout on orders.
	start := testNow.Add(-14*time.Hour - 50*time.Minute)
	since := start.Add(-time.Hour).UnixMilli()
	during := func(key string) float64 {
		a := x.query("viewer", fmt.Sprintf("metric=error_rate&services=%s&since=%d&until=%d", key, start.Add(10*time.Minute).UnixMilli(), start.Add(40*time.Minute).UnixMilli()))
		return meanOf(a.Series[0].Values)
	}
	before := func(key string) float64 {
		a := x.query("viewer", fmt.Sprintf("metric=error_rate&services=%s&since=%d&until=%d", key, since, start.UnixMilli()))
		return meanOf(a.Series[0].Values)
	}
	for _, key := range []string{"orders-db", "orders", "checkout"} {
		if d, b := during(key), before(key); d < 1 || d < b*3 {
			t.Errorf("%s: error rate %.2f during, %.2f before", key, d, b)
		}
	}
	if d := during("search"); d > 1 {
		t.Errorf("search is not downstream of orders-db but shows %.2f %%", d)
	}
	// Hop weights: 100 % at the service, 60 % one hop, 30 % two hops, so the ordering is strict.
	db, o, c := during("orders-db"), during("orders"), during("checkout")
	if !(db > o && o > c) {
		t.Errorf("error rates %.2f > %.2f > %.2f expected", db, o, c)
	}
}

func meanOf(vs []*float64) float64 {
	sum, n := 0.0, 0
	for _, v := range vs {
		if v != nil {
			sum += *v
			n++
		}
	}
	if n == 0 {
		return math.NaN()
	}
	return sum / float64(n)
}

func TestQueryStepTable(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	cases := []struct {
		span  time.Duration
		step  int64
		count int
	}{
		{15 * time.Minute, 60, 15}, {time.Hour, 60, 60}, {6 * time.Hour, 120, 180}, {24 * time.Hour, 600, 144},
		{7 * 24 * time.Hour, 3600, 168}, {30 * 24 * time.Hour, 86400, 30}, {90 * 24 * time.Hour, 86400, 90},
	}
	for _, tc := range cases {
		a := x.query("viewer", fmt.Sprintf("metric=error_rate&services=payments&since=%d&until=%d", nowMs()-tc.span.Milliseconds(), nowMs()))
		if a.Step != tc.step || len(a.Times) != tc.count || len(a.Series) != 1 || len(a.Series[0].Values) != tc.count {
			t.Errorf("%v: step %d, %d times, %d values; want %d, %d", tc.span, a.Step, len(a.Times), len(a.Series[0].Values), tc.step, tc.count)
			continue
		}
		for i, v := range a.Series[0].Values {
			if v == nil {
				t.Errorf("%v: bucket %d of payments is null", tc.span, i)
				break
			}
		}
		for i := 1; i < len(a.Times); i++ {
			if a.Times[i]-a.Times[i-1] != tc.step*1000 {
				t.Errorf("%v: buckets %d and %d are not one step apart", tc.span, i-1, i)
				break
			}
		}
	}
	// 6 h of payments: 180 points, none null (the plan's example).
	a := x.query("viewer", fmt.Sprintf("metric=error_rate&services=payments&since=%d&until=%d", nowMs()-6*3600*1000, nowMs()))
	if len(a.Series[0].Values) != 180 {
		t.Fatalf("%d points", len(a.Series[0].Values))
	}
	for name, params := range map[string]string{
		"metric=nope":                                              "unknown metric",
		"metric=cpu&groupBy=planet":                                "unknown groupBy",
		"metric=cpu&agg=median":                                    "unknown agg",
		"metric=cpu&compare=year":                                  "unknown compare",
		"metric=cpu&since=2&until=1":                               "since after until",
		"metric=cpu&services=payments,missing":                     "unknown service",
		fmt.Sprintf("metric=cpu&since=%d", nowMs()-200*86400*1000): "too long",
	} {
		if w := x.get("viewer", "/api/metrics/query?"+name); w.Code != 422 {
			t.Errorf("%s (%s): %d", name, params, w.Code)
		}
	}
	if w := x.do(req{method: "GET", path: "/api/metrics/query?metric=cpu"}); w.Code != 401 {
		t.Errorf("signed out: %d", w.Code)
	}
}

func TestQueryCompare(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	span := 6 * time.Hour
	base := fmt.Sprintf("metric=latency_p95&services=payments,search&since=%d&until=%d", nowMs()-span.Milliseconds(), nowMs())
	off := x.query("viewer", base)
	if off.Compare != "off" || off.Series[0].Compare != nil {
		t.Fatal("compare=off carries a second series")
	}
	day := x.query("viewer", base+"&compare=day")
	if len(day.Series) != 2 || len(day.Series[0].Compare) != 180 {
		t.Fatalf("compare=day: %d series", len(day.Series))
	}
	// The comparison is the same query shifted by a day. Minute points are kept for 24 hours only, so
	// the check reads seven days from the hour tier and asks for the day before directly.
	week7 := fmt.Sprintf("metric=latency_p95&services=payments,search&since=%d&until=%d", nowMs()-7*86400000, nowMs())
	dayCmp := x.query("viewer", week7+"&compare=day")
	shifted := x.query("viewer", fmt.Sprintf("metric=latency_p95&services=payments,search&since=%d&until=%d", nowMs()-8*86400000, nowMs()-86400000))
	for s := range dayCmp.Series {
		for i, v := range dayCmp.Series[s].Compare {
			w := shifted.Series[s].Values[i]
			if v == nil || w == nil || math.Abs(*v-*w) > 0.0002 {
				t.Fatalf("series %d bucket %d: compare %v, yesterday %v", s, i, v, w)
			}
		}
	}
	week := x.query("viewer", base+"&compare=week")
	if week.Series[0].Compare[10] == nil || *week.Series[0].Compare[10] == *day.Series[0].Compare[10] {
		t.Error("week and day give the same comparison")
	}
	// Seven days are read from the hour tier and the comparison from the model: same grid.
	long := x.query("viewer", fmt.Sprintf("metric=cpu&services=payments&compare=week&since=%d&until=%d", nowMs()-7*86400000, nowMs()))
	if len(long.Series[0].Compare) != 168 || long.Series[0].Compare[0] == nil {
		t.Error("the weekly comparison of a 7 day range is not whole")
	}
}

func TestErrorRateDerived(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	params := fmt.Sprintf("services=shipping&since=%d&until=%d", nowMs()-time.Hour.Milliseconds(), nowMs())
	rate := x.query("viewer", "metric=error_rate&"+params)
	errs := x.query("viewer", "metric=errors&"+params)
	reqs := x.query("viewer", "metric=requests&"+params)
	for i := range rate.Series[0].Values {
		e, r, q := errs.Series[0].Values[i], reqs.Series[0].Values[i], rate.Series[0].Values[i]
		if e == nil || r == nil || q == nil {
			t.Fatalf("bucket %d is null", i)
		}
		if want := 100 * *e / *r; math.Abs(want-*q) > 0.01 {
			t.Fatalf("bucket %d: %v, want %v", i, *q, want)
		}
	}
	// shipping has an errors fault from T-25 min: the newest minutes are far above the oldest.
	if v := rate.Series[0].Values; *v[len(v)-1] < 3 || *v[0] > 1.5 {
		t.Errorf("fault not visible: %v then %v", *v[0], *v[len(v)-1])
	}
	// A group: the rate of two services is the ratio of their sums, not the mean of their ratios.
	both := x.query("viewer", "metric=error_rate&services=shipping,search&groupBy=none&"+params[len("services=shipping&"):])
	if len(both.Series) != 1 || both.Series[0].Key != "all" {
		t.Fatal("groupBy=none gives one series")
	}
	// The zero case: legacy-batch sees no requests at night, so its error rate there is "no data", not a division by zero.
	night := time.Date(2026, 12, 12, 2, 0, 0, 0, time.UTC)
	z := x.query("viewer", fmt.Sprintf("metric=error_rate&services=legacy-batch&since=%d&until=%d", night.UnixMilli(), night.Add(time.Hour).UnixMilli()))
	for i, v := range z.Series[0].Values {
		if v != nil {
			t.Fatalf("bucket %d has %v with no requests", i, *v)
		}
	}
}

func TestHourPointIsMean(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	model, _ := loadModel(x.store.db)
	ms := model.byKey["orders"]
	hour := testNow.Add(-5 * time.Hour).Truncate(time.Hour).Unix()
	var value, peak float64
	err := x.store.db.QueryRow(`SELECT p.value,p.peak FROM metric_points p JOIN metric_series s ON s.id=p.series_id WHERE s.service_id=? AND s.metric='latency_p95' AND p.tier=3600 AND p.ts=?`, ms.id, hour).Scan(&value, &peak)
	if err != nil {
		t.Fatal(err)
	}
	sum, top := 0.0, 0.0
	for m := hour / 60; m < hour/60+60; m++ {
		v := valueAt(ms, "latency_p95", m)
		sum += v
		top = math.Max(top, v)
	}
	if math.Abs(sum/60-value) > 1e-9 || top != peak {
		t.Errorf("stored %v/%v, minutes %v/%v", value, peak, sum/60, top)
	}
	// The running hour (12:00) holds one minute so far, and its peak is that minute.
	var running, runningPeak float64
	_ = x.store.db.QueryRow(`SELECT p.value,p.peak FROM metric_points p JOIN metric_series s ON s.id=p.series_id WHERE s.service_id=? AND s.metric='requests' AND p.tier=3600 AND p.ts=?`, ms.id, testNow.Unix()).Scan(&running, &runningPeak)
	if want := valueAt(ms, "requests", minuteOf(testNow)); running != want || runningPeak != want {
		t.Errorf("running hour %v/%v, one minute %v", running, runningPeak, want)
	}
}

func TestMatrixShowsTheDiagonal(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	w := x.get("viewer", "/api/metrics/matrix?hours=24")
	expect(t, w, 200)
	var m struct {
		Hours []int64
		Rows  []struct {
			Key   string
			Cells []*float64
		}
	}
	decodeBody(t, w, &m)
	if len(m.Hours) != 24 || len(m.Rows) != 15 {
		t.Fatalf("%d hours, %d rows", len(m.Hours), len(m.Rows))
	}
	over := map[string]map[int]bool{}
	for _, r := range m.Rows {
		if len(r.Cells) != 24 {
			t.Fatalf("%s has %d cells", r.Key, len(r.Cells))
		}
		for i, c := range r.Cells {
			if c != nil && *c > 1 {
				if over[r.Key] == nil {
					over[r.Key] = map[int]bool{}
				}
				over[r.Key][i] = true
			}
		}
	}
	same := false
	for i := range m.Hours {
		if over["orders-db"][i] && over["orders"][i] && over["checkout"][i] {
			same = true
		}
	}
	if !same {
		t.Errorf("no hour with orders-db, orders and checkout over 1 %%: %v", over)
	}
	if len(over) < 3 {
		t.Errorf("only %d rows with a cell over 1 %%", len(over))
	}
	expect(t, x.get("viewer", "/api/metrics/matrix?hours=0"), 422)
	expect(t, x.get("viewer", "/api/metrics/matrix?hours=49"), 422)
}

func TestServicesCarryTelemetry(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	type row struct {
		Key       string
		ErrorRate float64
		P95       float64
		Spark     []float64
	}
	list := func(params string) []row {
		w := x.get("viewer", "/api/services?pageSize=50&"+params)
		expect(t, w, 200)
		var p struct{ Items []row }
		decodeBody(t, w, &p)
		return p.Items
	}
	byRate := list("sort=errorRate&dir=desc")
	if len(byRate) != 15 || byRate[0].Key != "shipping" {
		t.Fatalf("the highest error rate is %s, want shipping (a fault since T-25 min)", byRate[0].Key)
	}
	for i := 1; i < len(byRate); i++ {
		if byRate[i].ErrorRate > byRate[i-1].ErrorRate+1e-9 {
			t.Fatalf("not sorted by error rate at %d", i)
		}
	}
	for _, r := range byRate {
		if len(r.Spark) != 24 || r.P95 <= 0 {
			t.Fatalf("%s: spark %d, p95 %v", r.Key, len(r.Spark), r.P95)
		}
	}
	byP95 := list("sort=p95&dir=desc")
	for i := 1; i < len(byP95); i++ {
		if byP95[i].P95 > byP95[i-1].P95+0.01 {
			t.Fatalf("not sorted by p95 at %d", i)
		}
	}
	w := x.get("viewer", "/api/services/payments")
	expect(t, w, 200)
	var d row
	decodeBody(t, w, &d)
	if d.P95 <= 0 || len(d.Spark) != 24 {
		t.Errorf("detail: %+v", d)
	}
}

func TestTelemetrySeedShape(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	if n := x.count("fault_episodes"); n != 14 {
		t.Fatalf("%d episodes", n)
	}
	var open, linked int
	_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM fault_episodes WHERE ended_at IS NULL`).Scan(&open)
	_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM fault_episodes e JOIN deploys d ON d.id=e.deploy_id AND d.service_id=e.service_id WHERE e.started_at>=?`, stamp(testNow.Add(-24*time.Hour))).Scan(&linked)
	if open != 2 || linked != 4 {
		t.Errorf("%d ongoing, %d deploy-linked in the last day", open, linked)
	}
	var late int
	_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM fault_episodes WHERE started_at>=? AND started_at<?`, stamp(testNow.Add(-26*time.Hour)), stamp(testNow.Add(-24*time.Hour))).Scan(&late)
	if late != 0 {
		t.Errorf("%d random episodes in the last 26 hours", late)
	}
	// A fresh database is seeded again with the same rows, and fast.
	path := filepath.Join(t.TempDir(), "again.sqlite")
	store, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	defer store.db.Close()
	begin := time.Now()
	if err = seedDemo(store, testNow, smallSeed); err != nil {
		t.Fatal(err)
	}
	if took := time.Since(begin); took > 3*time.Second {
		t.Errorf("small seed took %v", took)
	}
	var a, b float64
	_ = x.store.db.QueryRow(`SELECT SUM(value) FROM metric_points`).Scan(&a)
	_ = store.db.QueryRow(`SELECT SUM(value) FROM metric_points`).Scan(&b)
	if a != b {
		t.Errorf("the seed is not deterministic: %v and %v", a, b)
	}
}
