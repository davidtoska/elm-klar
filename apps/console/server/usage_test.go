package main

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

func usagePath(ts *testServer, slug, tail string) string {
	return fmt.Sprintf("/api/tenants/%d/usage/%s", ts.tenantID(slug), tail)
}

// TestUsageMonthlyEqualsDaily: for the month that is running, usage_monthly is the sum (the peak
// for storage) of the daily rows, for every row of the seed, and stays so after counted calls.
func TestUsageMonthlyEqualsDaily(t *testing.T) {
	ts := newTestServer(t)
	check := func() {
		t.Helper()
		bad := ts.one(`SELECT COUNT(*) FROM usage_monthly m WHERE m.month IN ('2026-12','2026-11') AND m.quantity <>
(SELECT CASE WHEN m.metric='storage_gb' THEN MAX(d.quantity) ELSE SUM(d.quantity) END FROM usage_daily d
 WHERE d.tenant_id=m.tenant_id AND d.metric=m.metric AND substr(d.day,1,7)=m.month)`)
		if bad != 0 {
			t.Fatalf("%d monthly rows differ from their days", bad)
		}
	}
	check()
	kari := ts.as("kari@nordlys.example")
	secret, _ := newKey(t, ts, kari, "Counting", []string{"documents.read"}, nil)
	for i := 0; i < 3; i++ {
		if r := v1get(ts, "/v1/whoami", secret); r.code != 200 {
			t.Fatalf("whoami: %d", r.code)
		}
	}
	check()
}

// TestV1CountsCalls: a served call raises today's api_calls by one in both tables; a refusal does not.
func TestV1CountsCalls(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	secret, _ := newKey(t, ts, kari, "Counting", []string{"usage.read"}, nil)
	id := ts.tenantID("nordlys")
	day := func() int64 {
		return ts.one(`SELECT quantity FROM usage_daily WHERE tenant_id=? AND metric='api_calls' AND day='2026-12-13'`, id)
	}
	month := func() int64 {
		return ts.one(`SELECT quantity FROM usage_monthly WHERE tenant_id=? AND metric='api_calls' AND month='2026-12'`, id)
	}
	d, m := day(), month()
	if r := v1get(ts, "/v1/whoami", secret); r.code != 200 {
		t.Fatalf("%d", r.code)
	}
	if day() != d+1 || month() != m+1 {
		t.Fatalf("day %d -> %d, month %d -> %d", d, day(), m, month())
	}
	if r := v1get(ts, "/v1/documents", secret); r.code != 403 {
		t.Fatalf("scope: %d", r.code)
	}
	if day() != d+1 {
		t.Fatalf("a refused call was counted")
	}
}

// TestV1HardCap: Kvikk Kode AS is over the cap of Free; its key answers 429 and is logged, not counted.
func TestV1HardCap(t *testing.T) {
	ts := newTestServer(t)
	id := ts.tenantID("over-cap")
	secret := "ck_live_overcap1_" + strings.Repeat("c", 32)
	ts.store.db.Exec(`UPDATE api_keys SET prefix='ck_live_overcap1' WHERE id=(SELECT MIN(id) FROM api_keys WHERE tenant_id=? AND status='active')`, id)
	ts.store.db.Exec(`UPDATE api_keys SET secret_hash=? WHERE tenant_id=? AND prefix='ck_live_overcap1'`, tokenHash(secret), id)
	if ts.one(`SELECT COUNT(*) FROM api_keys WHERE secret_hash=?`, tokenHash(secret)) != 1 {
		t.Fatal("the seed gave Kvikk Kode no key")
	}
	before := ts.one(`SELECT quantity FROM usage_monthly WHERE tenant_id=? AND metric='api_calls' AND month='2026-12'`, id)
	r := v1get(ts, "/v1/whoami", secret)
	if r.code != 429 || code(r, t) != "quotaExceeded" || r.hdr.Get("Retry-After") == "" {
		t.Fatalf("%d %s", r.code, r.body)
	}
	if ts.one(`SELECT quantity FROM usage_monthly WHERE tenant_id=? AND metric='api_calls' AND month='2026-12'`, id) != before {
		t.Fatal("a refused call was counted")
	}
	// the page says so
	staff := ts.as("astrid@fjordbase.example")
	s := staff.send("GET", usagePath(ts, "over-cap", "summary"), nil)
	if s.code != 200 || s.obj(t)["hardCapReached"] != true {
		t.Fatalf("summary: %d %s", s.code, s.body)
	}
}

// TestUsageThresholdAlertOnce: crossing 80 and 100 percent each notifies the owners once.
func TestUsageThresholdAlertOnce(t *testing.T) {
	ts := newTestServer(t)
	id := ts.tenantID("vestkyst")
	ts.store.db.Exec(`DELETE FROM usage_alerts WHERE tenant_id=?`, id)
	inc := ts.one(`SELECT l.included FROM plan_limits l JOIN plans p ON p.id=l.plan_id WHERE p.key='scale' AND l.metric='events_delivered'`)
	ts.store.db.Exec(`UPDATE usage_monthly SET quantity=? WHERE tenant_id=? AND metric='events_delivered' AND month='2026-12'`, inc*79/100, id)
	count := func() int64 {
		return ts.one(`SELECT COUNT(*) FROM klar_notifications WHERE kind='quotaReached' AND json_extract(params,'$.tenantId')=?`, id)
	}
	owners := ts.one(`SELECT COUNT(*) FROM users WHERE tenant_id=? AND kind='member' AND active=1 AND role_id=?`, id, ownerRoleID)
	if owners == 0 {
		t.Skip("no owner")
	}
	base := count()
	add := func(n int64) { ts.inTx(func(db DB) error { return addUsage(db, testNow, id, "events_delivered", n) }) }
	add(1)
	if count() != base {
		t.Fatal("below 80 percent")
	}
	add(inc / 50)
	if count() != base+owners {
		t.Fatalf("80 percent: %d, want %d", count(), base+owners)
	}
	add(5)
	if count() != base+owners {
		t.Fatal("80 percent twice")
	}
	add(inc)
	if count() != base+2*owners {
		t.Fatalf("100 percent: %d", count())
	}
	add(5)
	if count() != base+2*owners {
		t.Fatal("100 percent twice")
	}
}

// TestUsageGranularity: last month is a daily line, last 12 months are monthly; the meters and the
// price preview agree with the plan.
func TestUsageGranularity(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	for _, c := range []struct {
		period, gran string
		n            int
	}{{"thisMonth", "day", 13}, {"lastMonth", "day", 30}, {"last30", "day", 30}, {"last12", "month", 12}} {
		r := kari.send("GET", usagePath(ts, "nordlys", "series?period="+c.period), nil)
		if r.code != 200 {
			t.Fatalf("%s: %d %s", c.period, r.code, r.body)
		}
		o := r.obj(t)
		if o["granularity"] != c.gran || len(o["labels"].([]any)) != c.n {
			t.Errorf("%s: %v with %d labels", c.period, o["granularity"], len(o["labels"].([]any)))
		}
	}
	// last month has no empty day for Nordlys
	zero := ts.one(`SELECT COUNT(*) FROM usage_daily WHERE tenant_id=? AND metric='api_calls' AND substr(day,1,7)='2026-11' AND quantity=0`, ts.tenantID("nordlys"))
	days := ts.one(`SELECT COUNT(*) FROM usage_daily WHERE tenant_id=? AND metric='api_calls' AND substr(day,1,7)='2026-11'`, ts.tenantID("nordlys"))
	if zero != 0 || days != 30 {
		t.Errorf("November: %d days, %d empty", days, zero)
	}
	if r := kari.send("GET", usagePath(ts, "nordlys", "series?period=nope"), nil); r.code != 422 {
		t.Errorf("bad period: %d", r.code)
	}
	r := kari.send("GET", usagePath(ts, "nordlys", "summary"), nil)
	meters := r.obj(t)["meters"].([]any)
	if p := meters[0].(map[string]any)["percent"].(float64); p != 83 {
		t.Errorf("api_calls meter %v, want 83", p)
	}
	// the preview: 1 200 000 calls on Growth in NOK is 200 000 units at 0.0004 = 80.00
	p := kari.send("POST", "/api/plans/price-preview", map[string]any{"plan": "growth", "metric": "api_calls", "quantity": 1_200_000, "currency": "NOK"})
	if p.code != 200 || p.obj(t)["totalMinor"].(float64) != 8000 {
		t.Errorf("preview: %d %s", p.code, p.body)
	}
	if bad := kari.send("POST", "/api/plans/price-preview", map[string]any{"plan": "growth", "metric": "x", "quantity": 1, "currency": "NOK"}); bad.code != 422 {
		t.Errorf("bad metric: %d", bad.code)
	}
	// heat map and the CSV
	if h := kari.send("GET", usagePath(ts, "nordlys", "heatmap"), nil); h.code != 200 || len(h.obj(t)["cells"].([]any)) != 7 {
		t.Errorf("heatmap: %d", h.code)
	}
	if e := kari.send("GET", usagePath(ts, "nordlys", "export.csv?period=last12"), nil); e.code != 200 || !strings.Contains(string(e.body), "api_calls") {
		t.Errorf("csv: %d", e.code)
	}
	_ = time.Now
}
