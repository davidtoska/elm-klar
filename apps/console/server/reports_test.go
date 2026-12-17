package main

import (
	"bytes"
	"strings"
	"testing"
	"time"
)

const sindre = "sindre@fjordbase.example"

func num(m map[string]any, k string) int64 { return int64(m[k].(float64)) }

func monthsOf(t testing.TB, rows []any) []map[string]any {
	out := []map[string]any{}
	for _, r := range rows {
		out = append(out, r.(map[string]any))
	}
	return out
}

func checkMovements(t *testing.T, label string, rows []map[string]any) {
	t.Helper()
	for i, m := range rows {
		delta := num(m, "new") + num(m, "expansion") + num(m, "contraction") + num(m, "churn") + num(m, "reactivation")
		if num(m, "closing") != num(m, "opening")+delta || num(m, "net") != delta {
			t.Errorf("%s %v: opening %d + %d != closing %d", label, m["month"], num(m, "opening"), delta, num(m, "closing"))
		}
		if i > 0 && num(m, "opening") != num(rows[i-1], "closing") {
			t.Errorf("%s %v: opening %d is not the month before's closing %d", label, m["month"], num(m, "opening"), num(rows[i-1], "closing"))
		}
	}
}

// TestRevenueMovementsSumToDelta: closing = opening + movements for every month, the total is the
// sum of the months, and the last closing is the dashboard's MRR tile.
func TestRevenueMovementsSumToDelta(t *testing.T) {
	ts := newTestServer(t)
	in := ts.as(sindre)
	for _, mode := range []string{"nok", "each"} {
		r := in.get("/api/reports/revenue?currency=" + mode)
		if r.code != 200 {
			t.Fatalf("%s: %d %s", mode, r.code, r.body)
		}
		body := r.obj(t)
		rows := monthsOf(t, body["months"].([]any))
		if len(rows) != 12 {
			t.Fatalf("%d months", len(rows))
		}
		checkMovements(t, "nok", rows)
		total := body["total"].(map[string]any)
		var net int64
		for _, m := range rows {
			net += num(m, "net")
		}
		if num(total, "net") != net || num(total, "closing") != num(rows[11], "closing") || num(total, "opening") != num(rows[0], "opening") {
			t.Errorf("total %v does not match the months", total)
		}
		if num(total, "closing") != num(total, "opening")+net {
			t.Errorf("total closing != opening + net")
		}
		tile := in.get("/api/dashboard/mrr").obj(t)
		if num(rows[11], "closing") != num(tile, "mrrNokMinor") {
			t.Errorf("last closing %d, tile %d", num(rows[11], "closing"), num(tile, "mrrNokMinor"))
		}
		if mode == "each" {
			groups := body["currencies"].([]any)
			if len(groups) < 2 {
				t.Errorf("%d currencies", len(groups))
			}
			for _, g := range groups {
				gm := g.(map[string]any)
				checkMovements(t, gm["currency"].(string), monthsOf(t, gm["months"].([]any)))
			}
			if len(body["rates"].([]any)) == 0 {
				t.Errorf("no rates")
			}
		}
	}
	var some int64
	for _, k := range []string{"new", "churn", "expansion"} {
		r := in.get("/api/reports/revenue?from=2025-01&to=2026-12").obj(t)
		some += num(r["total"].(map[string]any), k)
	}
	if some == 0 {
		t.Errorf("24 months show no movement at all")
	}
}

func TestRevenueRefusals(t *testing.T) {
	ts := newTestServer(t)
	in := ts.as(sindre)
	for _, lang := range []string{"en", "nb"} {
		in.lang = lang
		for _, q := range []string{"from=2024-12&to=2026-12", "from=2026-12&to=2026-01", "from=2026-01&to=2027-01", "from=x", "from=2026-1"} {
			r := in.get("/api/reports/revenue?" + q)
			if r.code != 422 || !strings.Contains(string(r.body), `"range"`) {
				t.Errorf("%s %s: %d %s", lang, q, r.code, r.body)
			}
		}
	}
	if r := in.get("/api/reports/revenue?currency=eur"); r.code != 422 {
		t.Errorf("currency: %d", r.code)
	}
	if r := in.get("/api/reports/revenue?from=2025-01&to=2026-12"); r.code != 200 {
		t.Errorf("24 months: %d %s", r.code, r.body)
	}
	r := in.get("/api/reports/revenue.csv?currency=each")
	if r.code != 200 || !bytes.Contains(r.body, []byte("NOK")) || r.hdr.Get("Content-Type") == "" {
		t.Errorf("csv: %d", r.code)
	}
}

// TestReportUsageTotals: the month total equals the sum of the tenant rows and of usage_monthly;
// refusals are 422; the CSV has one data row per list row.
func TestReportUsageTotals(t *testing.T) {
	ts := newTestServer(t)
	in := ts.as(sindre)
	for _, metric := range usageMetrics {
		r := in.get("/api/reports/usage?metric=" + metric + "&from=2026-07&to=2026-12")
		if r.code != 200 {
			t.Fatalf("%s: %d %s", metric, r.code, r.body)
		}
		body := r.obj(t)
		months := monthsOf(t, body["months"].([]any))
		if len(months) != 6 {
			t.Fatalf("%d months", len(months))
		}
		var sum int64
		for _, m := range months {
			want := ts.one(`SELECT COALESCE(SUM(quantity),0) FROM usage_monthly WHERE metric=? AND month=?`, metric, m["month"])
			if num(m, "total") != want {
				t.Errorf("%s %v: %d, table %d", metric, m["month"], num(m, "total"), want)
			}
			sum += num(m, "total")
		}
		if num(body, "total") != sum {
			t.Errorf("total %d != %d", num(body, "total"), sum)
		}
		list := in.get("/api/reports/usage/tenants?metric=" + metric + "&month=2026-11&pageSize=100")
		if list.code != 200 {
			t.Fatalf("list: %d %s", list.code, list.body)
		}
		lb := list.obj(t)
		var rowsSum int64
		items := list.items(t)
		for i, it := range items {
			rowsSum += num(it, "quantity")
			if i > 0 && num(it, "quantity") > num(items[i-1], "quantity") {
				t.Errorf("not sorted by quantity")
			}
			if over := it["overQuota"].(bool); over != (num(it, "included") > 0 && num(it, "quantity") > num(it, "included")) {
				t.Errorf("overQuota wrong for %v", it["name"])
			}
		}
		if int(lb["total"].(float64)) <= 100 && rowsSum != num(lb, "monthTotal") {
			t.Errorf("rows %d, month total %d", rowsSum, num(lb, "monthTotal"))
		}
		if num(lb, "monthTotal") != ts.one(`SELECT COALESCE(SUM(quantity),0) FROM usage_monthly WHERE metric=? AND month='2026-11'`, metric) {
			t.Errorf("month total differs from usage_monthly")
		}
		csv := in.get("/api/reports/usage/tenants.csv?metric=" + metric + "&month=2026-11")
		if csv.code != 200 || bytes.Count(csv.body, []byte("\n")) != int(lb["total"].(float64))+1 {
			t.Errorf("csv %d: %d lines for %v rows", csv.code, bytes.Count(csv.body, []byte("\n")), lb["total"])
		}
	}
	for _, p := range []string{"/api/reports/usage?metric=bogus", "/api/reports/usage?from=2024-01&to=2026-12", "/api/reports/usage/tenants?month=2027-05", "/api/reports/usage/tenants?metric=x",
		"/api/reports/usage/tenants?overQuota=maybe"} {
		if r := in.get(p); r.code != 422 {
			t.Errorf("%s: %d", p, r.code)
		}
	}
	over := in.get("/api/reports/usage/tenants?metric=api_calls&month=2026-12&overQuota=true&pageSize=100")
	for _, it := range over.items(t) {
		if !it["overQuota"].(bool) {
			t.Errorf("a row that is not over quota in the over-quota list")
		}
	}
}

// TestReportsNeedReportRead: a member gets 403 from every report endpoint.
func TestReportsNeedReportRead(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	for _, p := range []string{"/api/reports/revenue", "/api/reports/revenue.csv", "/api/reports/usage", "/api/reports/usage/tenants", "/api/reports/usage/tenants.csv"} {
		if r := kari.get(p); r.code != 403 {
			t.Errorf("%s: %d", p, r.code)
		}
		if r := ts.anon().get(p); r.code != 401 {
			t.Errorf("%s anonymous: %d", p, r.code)
		}
	}
}

// TestReportsAnswerFast: both reports answer under 300 ms on the small seed.
func TestReportsAnswerFast(t *testing.T) {
	ts := newTestServer(t)
	in := ts.as(sindre)
	for _, p := range []string{"/api/reports/revenue?from=2025-01&to=2026-12&currency=each", "/api/reports/usage?from=2025-01&to=2026-12", "/api/reports/usage/tenants?pageSize=25"} {
		in.get(p)
		started := time.Now()
		r := in.get(p)
		if took := time.Since(started); r.code != 200 || took > 300*time.Millisecond {
			t.Errorf("%s: %d in %s", p, r.code, took)
		}
	}
}
