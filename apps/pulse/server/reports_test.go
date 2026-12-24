package main

import (
	"math"
	"strings"
	"testing"
	"time"
)

func num(v any) int { f, _ := v.(float64); return int(math.Round(f)) }

func TestReliabilityReportAgrees(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	start := time.Now()
	w := x.get("viewer", "/api/reports/reliability?from=2026-09-14&to=2026-12-13")
	expect(t, w, 200)
	if d := time.Since(start); d > 300*time.Millisecond {
		t.Logf("slow: %v", d)
	}
	r := asMap(t, w)
	tiles := r["tiles"].(map[string]any)
	// What the test counts by hand, straight from the tables.
	var n int
	var ackSum, ackN, resSum, resN, impact int64
	rows, err := x.store.db.Query(`SELECT opened_at,acked_at,resolved_at FROM incidents WHERE merged_into_id IS NULL AND opened_at>=? AND opened_at<?`, "2026-09-14T00:00:00Z", "2026-12-14T00:00:00Z")
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var o string
		var a, s *string
		if err = rows.Scan(&o, &a, &s); err != nil {
			t.Fatal(err)
		}
		n++
		at := parseStamp(o)
		end := testNow
		if a != nil {
			ackSum += int64(parseStamp(*a).Sub(at) / time.Second)
			ackN++
		}
		if s != nil {
			end = parseStamp(*s)
			resSum += int64(end.Sub(at) / time.Second)
			resN++
		}
		impact += int64(end.Sub(at) / time.Minute)
	}
	rows.Close()
	if n == 0 {
		t.Fatal("the small seed has no incident in 90 days")
	}
	if num(tiles["incidents"]) != n || int64(num(tiles["impactMinutes"])) != impact {
		t.Fatalf("tiles %v, by hand incidents %d impact %d", tiles, n, impact)
	}
	if int64(num(tiles["mttaSeconds"])) != ackSum/ackN || int64(num(tiles["mttrSeconds"])) != resSum/resN {
		t.Fatalf("MTTA/MTTR %v, by hand %d %d", tiles, ackSum/ackN, resSum/resN)
	}
	bars, rowsSum, impactSum := 0, 0, 0
	weeks := r["weeks"].([]any)
	for _, wk := range weeks {
		m := wk.(map[string]any)
		sum := num(m["sev1"]) + num(m["sev2"]) + num(m["sev3"]) + num(m["sev4"])
		if sum != num(m["total"]) {
			t.Fatalf("week %v", m)
		}
		bars += sum
	}
	for _, sv := range r["services"].([]any) {
		m := sv.(map[string]any)
		rowsSum += num(m["incidents"])
		impactSum += num(m["impactMinutes"])
	}
	if bars != n || rowsSum != n || int64(impactSum) != impact {
		t.Fatalf("bars %d table %d minutes %d, by hand %d %d", bars, rowsSum, impactSum, n, impact)
	}
	// 13 weeks and a bit: empty weeks are zeros, not gaps.
	if len(weeks) < 13 {
		t.Fatalf("%d weeks", len(weeks))
	}
	// A range with no incident answers zeros and no rows.
	empty := asMap(t, x.get("viewer", "/api/reports/reliability?from=2020-01-01&to=2020-01-31"))
	if num(empty["tiles"].(map[string]any)["incidents"]) != 0 || len(empty["services"].([]any)) != 0 || len(empty["weeks"].([]any)) != 5 {
		t.Fatalf("%v", empty)
	}
	// The CSV: the services table and a header.
	w = x.get("viewer", "/api/reports/reliability/export.csv?from=2026-09-14&to=2026-12-13")
	expect(t, w, 200)
	if !strings.HasPrefix(w.Header().Get("Content-Type"), "text/csv") {
		t.Fatal(w.Header())
	}
	if lines := strings.Count(strings.TrimSpace(w.Body.String()), "\n") + 1; lines != len(r["services"].([]any))+1 {
		t.Fatalf("%d lines", lines)
	}
}

func TestAlertNoiseReportAgrees(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	expect(t, x.get("viewer", "/api/reports/alerts"), 403)
	w := x.get("lead", "/api/reports/alerts?from=2026-09-14&to=2026-12-13")
	expect(t, w, 200)
	r := asMap(t, w)
	var n int
	if err := x.store.db.QueryRow(`SELECT COUNT(*) FROM alert_events WHERE to_state='firing' AND at>=? AND at<?`, "2026-09-14T00:00:00Z", "2026-12-14T00:00:00Z").Scan(&n); err != nil {
		t.Fatal(err)
	}
	if n == 0 {
		t.Fatal("the small seed has no firing in 90 days")
	}
	days, rules := 0, 0
	for _, d := range r["days"].([]any) {
		days += num(d.(map[string]any)["firings"])
	}
	for _, ru := range r["rules"].([]any) {
		m := ru.(map[string]any)
		rules += num(m["firings"])
		if num(m["paged"]) > num(m["firings"]) || num(m["recoveredQuickly"]) > num(m["firings"]) {
			t.Fatalf("%v", m)
		}
	}
	if days != n || rules != n || num(r["tiles"].(map[string]any)["firings"]) != n || len(r["days"].([]any)) != 91 {
		t.Fatalf("days %d rules %d tiles %v, by hand %d", days, rules, r["tiles"], n)
	}
	w = x.get("lead", "/api/reports/alerts/export.csv?from=2026-09-14&to=2026-12-13")
	expect(t, w, 200)
	if !strings.HasPrefix(w.Header().Get("Content-Type"), "text/csv") {
		t.Fatal(w.Header())
	}
	if lines := strings.Count(strings.TrimSpace(w.Body.String()), "\n") + 1; lines != len(r["rules"].([]any))+1 {
		t.Fatalf("%d lines", lines)
	}
	expect(t, x.get("viewer", "/api/reports/alerts/export.csv"), 403)
}

func TestReportRange422(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	for _, path := range []string{"/api/reports/reliability", "/api/reports/alerts"} {
		w := x.get("lead", path+"?from=2026-12-10&to=2026-12-01")
		expect(t, w, 422)
		if _, ok := asMap(t, w)["fields"].(map[string]any)["from"]; !ok {
			t.Fatal(w.Body.String())
		}
		w = x.get("lead", path+"?from=2024-01-01&to=2026-12-13")
		expect(t, w, 422)
		if msg, _ := asMap(t, w)["fields"].(map[string]any)["from"].(string); !strings.Contains(msg, "24 months") {
			t.Fatal(w.Body.String())
		}
		expect(t, x.get("lead", path+"?from=2024-12-14&to=2026-12-13"), 200)
		expect(t, x.get("lead", path+"?from=nope"), 422)
		expect(t, x.get("lead", path), 200) // the default: the last 30 days
	}
}

// The default range reads through an index, never a scan of the table (plan X10).
func TestReportsUseIndexes(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	for _, q := range []string{
		`SELECT i.severity FROM incidents i JOIN services s ON s.id=i.service_id WHERE i.merged_into_id IS NULL AND i.opened_at>=? AND i.opened_at<?`,
		`SELECT e.rule_id,(SELECT n.at FROM alert_events n WHERE n.rule_id=e.rule_id AND n.service_id=e.service_id AND n.id>e.id AND n.from_state='firing' ORDER BY n.id LIMIT 1) FROM alert_events e JOIN alert_rules r ON r.id=e.rule_id WHERE e.to_state='firing' AND e.at>=? AND e.at<?`,
	} {
		rows, err := x.store.db.Query(`EXPLAIN QUERY PLAN `+q, "2026-11-14T00:00:00Z", "2026-12-14T00:00:00Z")
		if err != nil {
			t.Fatal(err)
		}
		for rows.Next() {
			var a, b, c int
			var detail string
			if err = rows.Scan(&a, &b, &c, &detail); err != nil {
				t.Fatal(err)
			}
			if strings.HasPrefix(detail, "SCAN incidents") || strings.HasPrefix(detail, "SCAN e") || strings.HasPrefix(detail, "SCAN n") {
				t.Errorf("a scan: %s", detail)
			}
		}
		rows.Close()
	}
}
