package main

import (
	"bytes"
	"fmt"
	"strings"
	"testing"
)

func reportRows(t *testing.T, r reply) []map[string]any {
	t.Helper()
	expect(t, r, 200)
	out := []map[string]any{}
	for _, v := range r.body["rows"].([]any) {
		out = append(out, v.(map[string]any))
	}
	return out
}

// The headline, the series and the table of the on-time report are one answer: the rows add up to the
// summary in every grouping, and the headline does not move when the grouping changes.
func TestOnTimeReportEqualsRows(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	var headline any
	for _, group := range []string{"day", "week", "month", "customer", "driver", "area"} {
		r := m.get("/api/reports/on-time?from=2026-06-01&to=2026-12-12&group=" + group)
		rows := reportRows(t, r)
		if len(rows) == 0 {
			t.Fatalf("%s: no rows", group)
		}
		sum := r.body["summary"].(map[string]any)
		var windowed, onTime, late int64
		for _, row := range rows {
			windowed += num(row["windowed"])
			onTime += num(row["onTime"])
			late += num(row["lateMin"])
		}
		if windowed != num(sum["windowed"]) || onTime != num(sum["onTime"]) || late != num(sum["lateMin"]) {
			t.Fatalf("%s: rows %d/%d/%d, summary %v", group, windowed, onTime, late, sum)
		}
		if n := len(r.body["series"].([]any)); n != len(rows) {
			t.Fatalf("%s: series %d rows %d", group, n, len(rows))
		}
		if headline == nil {
			headline = sum["rate"]
		} else if headline != sum["rate"] {
			t.Fatalf("%s: the headline moved from %v to %v", group, headline, sum["rate"])
		}
	}
	// the same period straight from the stops
	var w, o int64
	if err := app.store.db.QueryRow("SELECT SUM(on_time IS NOT NULL),SUM(on_time=1) FROM stops WHERE day>=? AND day<=?", "2026-06-01", "2026-12-12").Scan(&w, &o); err != nil {
		t.Fatal(err)
	}
	sum := m.get("/api/reports/on-time?from=2026-06-01&to=2026-12-12").body["summary"].(map[string]any)
	if num(sum["windowed"]) != w || num(sum["onTime"]) != o {
		t.Fatalf("summary %v, stops %d/%d", sum, o, w)
	}
}

func TestOnTimeReportRefusals(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	for _, q := range []string{"group=hour", "from=nope", "from=2026-12-12&to=2026-12-01", "from=2020-01-01&to=2026-12-01", "depot=x"} {
		r := m.get("/api/reports/on-time?" + q)
		expect(t, r, 422)
	}
	expect(t, app.driver().get("/api/reports/on-time"), 403)
}

func TestFailureReportEqualsRows(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	for _, group := range []string{"area", "customer"} {
		r := m.get("/api/reports/failures?from=2026-06-01&to=2026-12-12&group=" + group)
		rows := reportRows(t, r)
		sum := r.body["summary"].(map[string]any)
		var delivered, failed, first int64
		for _, row := range rows {
			delivered += num(row["delivered"])
			failed += num(row["failed"])
			first += num(row["firstOk"])
		}
		if delivered != num(sum["delivered"]) || failed != num(sum["failed"]) || first != num(sum["firstOk"]) {
			t.Fatalf("%s: rows %d/%d/%d, summary %v", group, delivered, failed, first, sum)
		}
		var byReason int64
		for _, v := range r.body["series"].([]any) {
			byReason += num(v.(map[string]any)["count"])
		}
		if byReason != failed {
			t.Fatalf("%s: reasons add up to %d, failed %d", group, byReason, failed)
		}
		want := float64(first) / float64(delivered+failed)
		if got := sum["firstAttemptRate"].(float64); got < want-1e-9 || got > want+1e-9 {
			t.Fatalf("%s: headline %v, table %v", group, got, want)
		}
	}
	heat := m.get("/api/reports/failures?from=2026-06-01&to=2026-12-12").body["heat"].(map[string]any)
	if len(heat["areas"].([]any)) == 0 || len(heat["cells"].([]any)) == 0 {
		t.Fatal("empty heat map")
	}
	for _, c := range heat["cells"].([]any) {
		if d := num(c.(map[string]any)["weekday"]); d < 0 || d > 5 {
			t.Fatalf("weekday %d", d)
		}
	}
}

func TestReportExportsHaveRowsPlusHeader(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	for _, kind := range []string{"on-time", "failures"} {
		q := "?from=2026-06-01&to=2026-12-12"
		rows := reportRows(t, m.get("/api/reports/"+kind+q))
		r := m.get("/api/reports/" + kind + "/export.csv" + q)
		expect(t, r, 200)
		if !bytes.HasPrefix(r.raw, []byte("\xEF\xBB\xBF")) {
			t.Fatalf("%s: no byte order mark", kind)
		}
		lines := strings.Split(strings.TrimSpace(string(r.raw)), "\n")
		if len(lines) != len(rows)+1 {
			t.Fatalf("%s: %d lines for %d rows", kind, len(lines), len(rows))
		}
	}
}

func TestOrdersListFiltersByArea(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	var area int64
	if err := app.store.db.QueryRow("SELECT id FROM areas ORDER BY id LIMIT 1").Scan(&area); err != nil {
		t.Fatal(err)
	}
	all := num(m.get("/api/orders?window=all&pageSize=1").body["total"])
	in := num(m.get(fmt.Sprintf("/api/orders?window=all&pageSize=1&area=%d", area)).body["total"])
	if in >= all {
		t.Fatalf("an area keeps %d of %d orders", in, all)
	}
	expect(t, m.get("/api/orders?area=x"), 422)
}

// The orders behind a cell of the heat map are the orders of exactly the attempts the cell counts, also those that were
// delivered later and whose due date has moved.
func TestFailureCellOpensItsOrders(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	const from, to = "2026-11-01", "2026-12-13"
	heat := m.get("/api/reports/failures?from=" + from + "&to=" + to).body["heat"].(map[string]any)
	cells, later := 0, int64(0)
	for _, v := range heat["cells"].([]any) {
		cell := v.(map[string]any)
		area, weekday := num(cell["areaId"]), num(cell["weekday"])
		r := m.get(fmt.Sprintf("/api/orders?pageSize=100&failedOn=%d,%d,%s,%s", area, weekday, from, to))
		expect(t, r, 200)
		want := app.one("SELECT COUNT(DISTINCT order_id) FROM stops WHERE status='failed' AND area_id=? AND day>=? AND day<=? AND (CAST(strftime('%w',day) AS INTEGER)+6)%7=?", area, from, to, weekday)
		if num(r.body["total"]) != want || (want == 0) != (num(cell["failed"]) == 0) || num(r.body["windowDays"]) != 0 {
			t.Fatalf("area %d weekday %d: %v orders, want %d, the cell says %v", area, weekday, r.body["total"], want, cell["failed"])
		}
		if want > 0 {
			cells++
			if r.body["failedArea"] == nil {
				t.Fatal("the answer does not name the area")
			}
		}
		for _, item := range r.body["items"].([]any) {
			if item.(map[string]any)["status"] != "failed" {
				later++
			}
		}
	}
	if cells == 0 || later == 0 {
		t.Fatalf("%d cells with failures, %d orders that are not failed any more: the seed no longer covers the case", cells, later)
	}
	for _, bad := range []string{"3", "3,7,2026-12-01,2026-12-02", "x,1,2026-12-01,2026-12-02", "3,1,2026-12-01,soon"} {
		expect(t, m.get("/api/orders?failedOn="+bad), 422)
	}
}
