package main

import (
	"flag"
	"fmt"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"
)

// Speed on the full seed (COMMON 2.6). With -short, or with -perf-small, both tests use the small
// seed: the queries and the addresses are still checked, the times say nothing about the budgets.
var perfSmall = flag.Bool("perf-small", false, "run the perf tests on the small seed")

// perfApp answers the app and the number of rows a table may have and still be scanned.
func perfApp(t *testing.T) (*testApp, int64) {
	t.Helper()
	if testing.Short() || *perfSmall {
		return newServer(t), 1200
	}
	file := filepath.Join(t.TempDir(), "full.sqlite")
	store, err := openStore(file)
	if err != nil {
		t.Fatal(err)
	}
	began := time.Now()
	if err := seedDemo(store, anchor, "full"); err != nil {
		t.Fatal(err)
	}
	t.Logf("the full seed took %s", time.Since(began).Round(time.Millisecond))
	store.db.Close()
	return startApp(t, file, true), 5000
}

// perfPaths are the lists (page 1, the last page and a search are measured) and the other answers.
var perfLists = []string{"/api/orders?window=all&", "/api/routes?window=all&", "/api/customers?", "/api/drivers?", "/api/vehicles?", "/api/work-orders?filter=all&", "/api/exceptions?", "/api/audit?", "/api/users?"}
var perfPaths = []string{"/api/orders?pageSize=25", "/api/routes?pageSize=25", "/api/dashboard/tiles", "/api/dashboard/on-time", "/api/dashboard/status", "/api/dashboard/hourly",
	"/api/dashboard/at-risk", "/api/dashboard/manager", "/api/board/2026-12-14", "/api/plan/2026-12-14", "/api/plan/counts?from=2026-12-01&to=2026-12-31",
	"/api/reports/on-time?from=2024-12-14&to=2026-12-13", "/api/reports/on-time?from=2024-12-14&to=2026-12-13&group=customer", "/api/reports/on-time?from=2024-12-14&to=2026-12-13&group=driver",
	"/api/reports/failures?from=2024-12-14&to=2026-12-13", "/api/reports/utilisation?from=2024-12-14&to=2026-12-13", "/api/reports/utilisation?from=2024-12-14&to=2026-12-13&group=driver",
	"/api/maintenance/due", "/api/maintenance/tiles", "/api/maintenance/calendar?from=2026-12-01&to=2027-01-31", "/api/shifts?from=2026-12-14&to=2026-12-20&depot=1", "/api/search?q=NF-1000", "/api/search?q=apotek",
	"/api/customers/1", "/api/customers/1/stats", "/api/notifications", "/api/changes"}

// TestListBudgets: every list answers page 1, its last page and a search, and every report and tile
// answers, within 500 ms on the full seed. perf.mjs measures against the real budgets.
func TestListBudgets(t *testing.T) {
	app, _ := perfApp(t)
	c := app.withRole("admin")
	const budget = 500 * time.Millisecond
	timed := func(path string) reply {
		t.Helper()
		c.get(path) // the first answer also warms the caches of the database
		began := time.Now()
		r := c.get(path)
		if took := time.Since(began); took > budget {
			t.Errorf("%s took %s", path, took.Round(time.Millisecond))
		}
		if r.status != 200 {
			t.Errorf("%s: %d %.200s", path, r.status, r.raw)
		}
		return r
	}
	for _, path := range perfLists {
		first := timed(path + "pageSize=25")
		if total, ok := first.body["total"].(float64); ok && total > 25 {
			timed(fmt.Sprintf("%spageSize=25&page=%d", path, (int(total)+24)/25))
		}
		timed(path + "pageSize=25&q=lund")
	}
	for _, path := range perfPaths {
		timed(path)
	}
}

var (
	scanned   = regexp.MustCompile(`^SCAN (\w+)`)
	realTable = `(\w+) %s\b`
)

// TestDefaultListsUseIndexes explains the first page of every list whose table grows, and refuses a
// scan of a large table without an index.
func TestDefaultListsUseIndexes(t *testing.T) {
	app, most := perfApp(t)
	queries := map[string]string{
		"orders":         "SELECT " + orderColumns + " FROM " + orderFrom + " WHERE o.due_on>='2026-11-13' ORDER BY o.due_on DESC,o.id DESC LIMIT 25",
		"orders by no.":  "SELECT " + orderColumns + " FROM " + orderFrom + " WHERE o.number='NF-100002'",
		"customer":       "SELECT " + orderColumns + " FROM " + orderFrom + " WHERE o.customer_id=1 ORDER BY o.due_on DESC LIMIT 25",
		"routes":         "SELECT " + routeColumns + " FROM " + routeFrom + " WHERE r.planned_on='2026-12-14' ORDER BY r.code LIMIT 25",
		"exceptions":     "SELECT " + excColumns + " FROM " + excFrom + " WHERE e.status IN ('open','acknowledged') ORDER BY e.due_at,e.id LIMIT 25",
		"stops of route": "SELECT id FROM stops WHERE route_id=1 ORDER BY seq",
		"stops of order": "SELECT id FROM stops WHERE order_id=1",
		"events":         "SELECT id FROM order_events WHERE order_id=1 ORDER BY id",
		"messages":       "SELECT id FROM order_messages WHERE order_id=1",
		"files":          "SELECT id FROM pod_files WHERE stop_id=1",
		"addresses":      "SELECT id FROM addresses WHERE customer_id=1",
		"shifts":         "SELECT id FROM shifts WHERE driver_id=1 AND starts_at>='2026-12-14'",
		"notes":          "SELECT id FROM notes WHERE entity='order' AND entity_id=1 ORDER BY id",
		"history":        "SELECT id FROM klar_audit WHERE entity='order' AND entity_id=1 ORDER BY id DESC LIMIT 25",
		"audit":          "SELECT a.id FROM klar_audit a ORDER BY a.at DESC,a.id DESC LIMIT 25",
		"utilisation":    "SELECT r.id FROM routes r WHERE r.planned_on>='2026-12-01' AND r.planned_on<='2026-12-13' AND r.status IN ('out','completed')",
	}
	for name, query := range queries {
		rows, err := app.store.db.Query("EXPLAIN QUERY PLAN " + query)
		if err != nil {
			t.Errorf("%s: %v", name, err)
			continue
		}
		var plan []string
		for rows.Next() {
			var id, parent, unused int
			var detail string
			if err = rows.Scan(&id, &parent, &unused, &detail); err != nil {
				t.Fatal(err)
			}
			plan = append(plan, detail)
		}
		rows.Close()
		t.Logf("%s: %s", name, strings.Join(plan, " | "))
		for _, line := range plan {
			hit := scanned.FindStringSubmatch(line)
			if hit == nil || strings.Contains(line, "USING") {
				continue
			}
			table := hit[1]
			if found := regexp.MustCompile(fmt.Sprintf(realTable, table)).FindStringSubmatch(query); found != nil && !contains([]string{"FROM", "JOIN"}, found[1]) {
				table = found[1]
			}
			if n := app.count(table); int64(n) > most {
				t.Errorf("%s scans %s (%d rows) without an index: %s", name, table, n, strings.Join(plan, " | "))
			}
		}
	}
}
