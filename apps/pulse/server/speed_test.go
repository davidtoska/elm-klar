package main

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"
)

// The speed tests of Z1 (plan 6.7, COMMON 1.3 and 2.6). The plans are read on the small seed, so a missing index is
// found on every run; the budgets need the full seed (fullServer).

// TestDefaultListsUseIndexes: no default list over a table that grows reads the whole table or sorts it. "SCAN x USING
// INDEX" is a walk along the index in the wanted order and stops after a page.
func TestDefaultListsUseIndexes(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	hour := testNow.Add(-time.Hour).UnixMilli()
	for _, c := range []struct {
		name, query string
		args        []any
		sorted      bool // may sort what an index has already narrowed
	}{
		{name: "audit", query: `SELECT ` + auditColumns + ` FROM klar_audit ORDER BY at DESC,id DESC LIMIT 25`},
		{name: "services", query: `SELECT ` + serviceColumns + ` FROM ` + serviceFrom + ` ORDER BY s.name COLLATE NOCASE,s.id LIMIT 25`, sorted: true},
		{name: "incidents", query: `SELECT ` + incidentColumns + ` FROM ` + incidentFrom + ` ORDER BY i.opened_at DESC,i.id DESC LIMIT 25`},
		{name: "deploys", query: `SELECT ` + deployColumns + ` FROM ` + deployFeedFrom + ` WHERE d.at<=? ORDER BY d.at DESC,d.id DESC LIMIT 25`, args: []any{stamp(testNow)}},
		{name: "a rule's events", query: `SELECT ` + alertEventColumns + ` FROM ` + alertEventFrom + ` WHERE e.rule_id=? ORDER BY e.at DESC,e.id DESC LIMIT 25`, args: []any{1}, sorted: true},
		{name: "a timeline", query: `SELECT ` + eventColumns + ` FROM incident_events e LEFT JOIN users u ON u.id=e.actor_id WHERE e.incident_id=? ORDER BY e.at DESC,e.id DESC LIMIT 101`, args: []any{1}, sorted: true},
		{name: "logs", query: `SELECT ` + logColumns + ` FROM ` + logFrom + ` WHERE l.ts>=? AND l.ts<? ORDER BY l.ts DESC,l.id DESC LIMIT 100`, args: []any{hour, testNow.UnixMilli()}},
		{name: "an error's lines", query: `SELECT ` + logColumns + ` FROM ` + logFrom + ` WHERE l.fingerprint=? ORDER BY l.ts DESC,l.id DESC LIMIT 100`, args: []any{112}},
		{name: "error counts", query: `SELECT fingerprint,COUNT(*),MIN(ts),MAX(ts) FROM logs l WHERE fingerprint IS NOT NULL GROUP BY fingerprint`},
		{name: "a trace", query: `SELECT ` + logColumns + ` FROM ` + logFrom + ` WHERE l.trace_id=? ORDER BY l.ts,l.id`, args: []any{1}, sorted: true},
		// The queries of klar-go's inbox and of Ctx.Unread, which the shell polls (klar-go/personal.go).
		{name: "the inbox", query: `SELECT id,at,kind,params,entity,entity_id,read_at IS NULL,(SELECT count(*) FROM klar_notifications WHERE user_id=?1 AND dismissed_at IS NULL AND read_at IS NULL) FROM klar_notifications WHERE id IN (
  SELECT id FROM (SELECT id FROM klar_notifications WHERE user_id=?1 AND dismissed_at IS NULL ORDER BY id DESC LIMIT 100)
  UNION
  SELECT id FROM (SELECT id FROM klar_notifications WHERE user_id=?1 AND dismissed_at IS NULL AND read_at IS NULL ORDER BY id DESC LIMIT 100))
ORDER BY id DESC`, args: []any{1}, sorted: true},
		{name: "the unread count", query: `SELECT count(*) FROM klar_notifications WHERE user_id=?1 AND dismissed_at IS NULL AND read_at IS NULL`, args: []any{1}},
		{name: "the newest notice", query: `SELECT id FROM klar_notifications WHERE user_id=? AND dismissed_at IS NULL ORDER BY id DESC LIMIT 1`, args: []any{1}},
	} {
		rows, err := x.store.db.Query(`EXPLAIN QUERY PLAN `+c.query, c.args...)
		if err != nil {
			t.Fatalf("%s: %v", c.name, err)
		}
		for rows.Next() {
			var a, b, n int
			var detail string
			if err = rows.Scan(&a, &b, &n, &detail); err != nil {
				t.Fatal(err)
			}
			if strings.HasPrefix(detail, "SCAN ") && !strings.Contains(detail, "USING") && !strings.HasPrefix(detail, "SCAN CONSTANT") && !strings.HasPrefix(detail, "SCAN (subquery-") {
				t.Errorf("%s: %s", c.name, detail)
			}
			if strings.Contains(detail, "TEMP B-TREE") && !c.sorted {
				t.Errorf("%s: %s", c.name, detail)
			}
		}
		rows.Close()
	}
}

// TestListBudgets: every table list at the full seed, page 1, the last page and a search, 500 ms each (wide: COMMON
// 2.6 gives 100 and 250 ms on a quiet machine, which scripts/perf.mjs measures).
func TestListBudgets(t *testing.T) {
	x, _ := fullServer(t)
	timed := func(path string, budget time.Duration) string {
		t.Helper()
		began := time.Now()
		w := x.get("admin", path)
		took := time.Since(began)
		expect(t, w, 200)
		t.Logf("%8.1f ms  %s", float64(took.Microseconds())/1000, path)
		if took > budget {
			t.Errorf("%s: %v, budget %v", path, took, budget)
		}
		return w.Body.String()
	}
	for _, path := range []string{"services", "incidents", "deploys", "alert-rules", "postmortems", "action-items", "slos", "errors", "audit", "users"} {
		first := timed("/api/"+path+"?pageSize=25", 500*time.Millisecond)
		var page struct{ Total int }
		if err := json.Unmarshal([]byte(first), &page); err != nil {
			t.Fatal(err)
		}
		if last := (page.Total + 24) / 25; last > 1 {
			timed(fmt.Sprintf("/api/%s?pageSize=25&page=%d", path, last), 500*time.Millisecond)
		}
		timed("/api/"+path+"?pageSize=25&q=pay", 500*time.Millisecond)
	}
	for _, path := range []string{"errors/1", "incidents/1001", "incidents/1001/events", "reports/reliability", "reports/alerts", "alerts/inbox", "overview/me", "changes"} {
		timed("/api/"+path, 500*time.Millisecond)
	}
}

// The total of a range without a filter is a sum of ids and an offset a jump (logs.go): both must equal the lines.
func TestLogOffsetIsTheLine(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	since, until := testNow.Add(-7*24*time.Hour).UnixMilli(), testNow.UnixMilli()
	n := x.scalar(`SELECT COUNT(*) FROM logs WHERE ts>=? AND ts<?`, since, until)
	for _, dir := range []string{"desc", "asc"} {
		for _, offset := range []int{0, 7, int(n) - 3} {
			a, w := x.logs(fmt.Sprintf("since=%d&until=%d&limit=5&offset=%d&dir=%s", since, until, offset, dir))
			expect(t, w, 200)
			want := x.scalar(`SELECT id FROM logs WHERE ts>=? AND ts<? ORDER BY ts `+dir+`,id `+dir+` LIMIT 1 OFFSET ?`, since, until, offset)
			if len(a.Items) != min(5, int(n)-offset) || a.Items[0].ID != want || *a.Total != n {
				t.Errorf("%s offset %d: %d lines, first %d (want %d), total %v (want %d)", dir, offset, len(a.Items), a.Items[0].ID, want, *a.Total, n)
			}
		}
	}
}
