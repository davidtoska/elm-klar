package main

import (
	"database/sql"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

// The tests of this file run on the full seed (COMMON 2.6) and are skipped with -short.
// They share one database, built on first use in a temporary directory that TestMain
// removes. They are run by the orchestrator at the full seed, and once by the lane.

var full struct {
	once    sync.Once
	dir     string
	path    string
	seeded  time.Duration
	err     error
	server  *Server
	ts      *httptest.Server
	hr      *client
	manager *client
	admin   *client
}

// fullServer builds the shared full-seed database once and serves it.
func fullServer(t *testing.T) (*Server, *client) {
	t.Helper()
	if testing.Short() {
		t.Skip("the full seed runs only for the orchestrator")
	}
	full.once.Do(func() {
		full.dir, full.err = os.MkdirTemp("", "people-full-")
		if full.err != nil {
			return
		}
		full.path = filepath.Join(full.dir, "people.sqlite")
		began := time.Now()
		full.server, full.err = newServer(full.path, "", func() time.Time { return testClock }, true,
			func(db *sql.DB) error { return seedDemo(db, testClock, fullSeed) })
		full.seeded = time.Since(began)
		if full.err != nil {
			return
		}
		full.ts = httptest.NewServer(full.server)
	})
	if full.err != nil {
		t.Fatal(full.err)
	}
	if full.hr == nil {
		full.hr = signIn(t, full.ts.URL, "hr@people.example", "people-hr-1")
		full.manager = signIn(t, full.ts.URL, "manager@people.example", "people-manager-1")
		full.admin = signIn(t, full.ts.URL, "admin@people.example", "people-admin-1")
	}
	return full.server, full.hr
}

// removeFull closes and deletes the shared database; TestMain calls it.
func removeFull() {
	if full.ts != nil {
		full.ts.Close()
	}
	if full.server != nil {
		full.server.app.Close()
	}
	if full.dir != "" {
		os.RemoveAll(full.dir)
	}
}

// TestFullSeedNumbers: the size of the demo company, the time to seed it and the time to
// start on the finished database (budget 2 s).
func TestFullSeedNumbers(t *testing.T) {
	s, _ := fullServer(t)
	want := map[string]int{"employees": 3000, "departments": 20, "history": 13000, "leave_requests": 5000, "leave_days": 20000}
	for table, least := range want {
		if n := count(s.db, `SELECT COUNT(*) FROM `+table); n < least {
			t.Errorf("%s has %d rows, want at least %d", table, n, least)
		}
	}
	for _, table := range []string{"employees", "leave_requests", "leave_days", "history", "klar_audit"} {
		t.Logf("%s: %d rows", table, count(s.db, `SELECT COUNT(*) FROM `+table))
	}
	t.Logf("seed and first start: %s", full.seeded.Round(time.Millisecond))
	if full.seeded > 90*time.Second {
		t.Errorf("seeding took %s", full.seeded)
	}
	// Start on the existing file: a second server on a copy is not possible while the
	// first holds it, so the shared one is closed, reopened and put back.
	full.ts.Close()
	full.server.app.Close()
	began := time.Now()
	again, err := newServer(full.path, "", func() time.Time { return testClock }, true, nil)
	took := time.Since(began)
	if err != nil {
		t.Fatal(err)
	}
	full.server = again
	full.ts = httptest.NewServer(again)
	full.hr, full.manager, full.admin = nil, nil, nil
	t.Logf("start on an existing database: %s", took.Round(time.Millisecond))
	if took > 2*time.Second {
		t.Errorf("start on an existing database took %s, budget 2 s", took)
	}
}

type budgetCase struct {
	who    *client
	path   string
	budget time.Duration
}

// TestListBudgets: every list answers page 1, the last page and a search within 500 ms
// (the plan's 100 and 250 ms with room for other lanes) and the report endpoints within
// 500 ms (300 ms in perf.mjs).
func TestListBudgets(t *testing.T) {
	_, hr := fullServer(t)
	const wide = 500 * time.Millisecond
	who := func(p string) *client {
		if strings.HasPrefix(p, "/api/me/home/team") {
			return full.manager
		}
		return hr
	}
	lists := []struct {
		who     *client
		path, q string
	}{
		{hr, "/api/employees", "lund"},
		{hr, "/api/leave/requests", "lund"},
		{hr, "/api/leave/balances", "lund"},
		{hr, "/api/audit", "hire"},
		{hr, "/api/checklists", "lund"},
		{full.admin, "/api/users", "hr"},
		{hr, "/api/departments", "eng"},
	}
	var cases []budgetCase
	for _, l := range lists {
		first := l.who.get(l.path + "?pageSize=25")
		if first.status != 200 {
			t.Errorf("%s: %d %v", l.path, first.status, first.body)
			continue
		}
		total, _ := first.body["total"].(float64)
		last := int(total+24) / 25
		if last < 1 {
			last = 1
		}
		cases = append(cases,
			budgetCase{l.who, l.path + "?pageSize=25", wide},
			budgetCase{l.who, l.path + "?pageSize=25&page=" + itoa(last), wide},
			budgetCase{l.who, l.path + "?pageSize=25&q=" + url.QueryEscape(l.q), wide})
	}
	for _, p := range []string{"/api/leave/calendar?from=2026-12-01&to=2026-12-31", "/api/reports/workforce?from=2024-12-01&to=2026-12-01",
		"/api/reports/absence?from=2024-12-01&to=2026-12-01", "/api/departments/tree", "/api/departments/tree?asOf=2026-06-01",
		"/api/me/home/me", "/api/me/home/team", "/api/me/home/company", "/api/me/home/headcountByMonth",
		"/api/me/home/hiresAndLeavers", "/api/me/home/byDepartment", "/api/inbox", "/api/search?q=lund", "/api/changes?since=0"} {
		cases = append(cases, budgetCase{who(p), p, wide})
	}
	for _, c := range cases {
		c.who.get(c.path) // warm the page cache
		best := time.Hour
		var status int
		for i := 0; i < 3; i++ {
			began := time.Now()
			r := c.who.get(c.path)
			status = r.status
			if d := time.Since(began); d < best {
				best = d
			}
		}
		if status != 200 {
			t.Errorf("%s: status %d", c.path, status)
		} else if best > c.budget {
			t.Errorf("%s: %s, budget %s", c.path, best, c.budget)
		}
		t.Logf("%4d ms  %s", best.Milliseconds(), c.path)
	}
}

func itoa(n int) string { return strconv.Itoa(n) }

// tableOf maps the name a plan line shows (the alias, or the table) to the table in q.
func tableOf(q, name string) string {
	m := regexp.MustCompile(`(?i)\b(?:FROM|JOIN)\s+(\w+)(?:\s+AS)?\s+` + regexp.QuoteMeta(name) + `\b`).FindStringSubmatch(q)
	if m != nil {
		return m[1]
	}
	return name
}

// TestDefaultListsUseIndexes: the default query of each list (page 1, default sort, what
// a role with the widest view sees) never scans a table of more than 5 000 rows. A scan
// that walks an index in the order of the sort stops after one page and is allowed; a
// scan of a table, or a scan followed by a temporary b-tree for a table over 5 000 rows,
// is not.
//
// /leave/balances page 1 pages the people first: its plan reads `employees` by the
// index employees_name (or the primary key) with a LIMIT and then looks up the ledger and
// the pending requests of those 25 people by employee_id; the ledger is never scanned.
func TestDefaultListsUseIndexes(t *testing.T) {
	s, _ := fullServer(t)
	queries := map[string]string{
		"employees":          `SELECT ` + employeeColumns + ` FROM ` + employeeFrom + ` ORDER BY ` + byPerson + `, e.id LIMIT 25`,
		"leave requests":     `SELECT ` + leaveColumns + ` FROM ` + leaveFrom + ` ORDER BY r.start_date DESC, r.id DESC LIMIT 25`,
		"leave requests q":   `SELECT ` + leaveColumns + ` FROM ` + leaveFrom + ` WHERE r.status IN ('pending') ORDER BY r.start_date DESC, r.id DESC LIMIT 25`,
		"leave requests own": `SELECT ` + leaveColumns + ` FROM ` + leaveFrom + ` WHERE r.employee_id=21 ORDER BY r.start_date DESC, r.id DESC LIMIT 25`,
		"leave balances":     `SELECT e.id,e.number,e.first_name||' '||e.last_name,d.name FROM employees e JOIN departments d ON d.id=e.department_id WHERE e.status<>'terminated' AND e.hire_date<='2026-12-31' ORDER BY ` + byPerson + `, e.id LIMIT 25`,
		"audit":              `SELECT a.id FROM klar_audit a LEFT JOIN users u ON u.id=a.user_id ORDER BY a.id DESC LIMIT 25`,
		"audit by entity":    `SELECT a.id FROM klar_audit a WHERE a.entity='employee' AND a.entity_id=21 ORDER BY a.id DESC LIMIT 25`,
		"balance card count": `SELECT COUNT(*) FROM leave_requests WHERE employee_id=100 AND kind='sick' AND status='approved' AND start_date>='2025-12-01'`,
		"absence sick days":  `SELECT day,part_c FROM leave_days WHERE type_code='sick' AND day>='2024-12-01' AND day<='2026-12-01'`,
		"absence by dept":    `SELECT dep.name,d.type_code,SUM(d.part_c),COUNT(DISTINCT d.employee_id) FROM leave_days d JOIN departments dep ON dep.id=d.department_id WHERE d.type_code<>'vacation' AND d.day>='2024-12-01' AND d.day<='2026-12-01' GROUP BY dep.name,d.type_code`,
		"history":            `SELECT id FROM history WHERE employee_id=21 ORDER BY id LIMIT 25`,
		"ledger":             `SELECT * FROM leave_ledger WHERE employee_id=21 LIMIT 25`,
	}
	for name, q := range queries {
		rows, err := s.db.Query("EXPLAIN QUERY PLAN " + q)
		if err != nil {
			if strings.Contains(err.Error(), "no such table") {
				continue // a table of a later slice
			}
			t.Errorf("%s: %v", name, err)
			continue
		}
		var plan []string
		for rows.Next() {
			var id, parent, unused int
			var detail string
			if err := rows.Scan(&id, &parent, &unused, &detail); err != nil {
				t.Fatal(err)
			}
			plan = append(plan, detail)
		}
		rows.Close()
		for _, d := range plan {
			table, scan := scannedTable(d)
			if !scan || strings.Contains(d, "USING") {
				continue
			}
			table = tableOf(q, table)
			if n := count(s.db, `SELECT COUNT(*) FROM `+table); n > 5000 {
				t.Errorf("%s scans %s (%d rows) without an index: %s\nplan: %s", name, table, n, d, strings.Join(plan, " | "))
			}
		}
		t.Logf("%s: %s", name, strings.Join(plan, " | "))
		if (name == "employees" || name == "leave balances") && !strings.Contains(strings.Join(plan, " | "), "SCAN e USING INDEX employees_name") {
			t.Errorf("%s: a list by name must read the people in the order of employees_name: %s", name, strings.Join(plan, " | "))
		}
	}
}

// scannedTable reads "SCAN e" or "SCAN leave_requests AS r" from a plan line.
func scannedTable(detail string) (string, bool) {
	if !strings.HasPrefix(detail, "SCAN ") {
		return "", false
	}
	f := strings.Fields(detail)
	if len(f) < 2 {
		return "", false
	}
	return f[1], true
}

// TestRequestBodyCap: klar caps a request body at 1 MiB; a larger one is refused before
// any handler reads it (a short test: it needs the small seed only).
func TestRequestBodyCap(t *testing.T) {
	_, r := setup(t)
	big := map[string]any{"name": strings.Repeat("x", 2<<20), "costCenter": "CC1"}
	got := r.hr.write("POST", "/api/departments", big)
	if got.status != 413 && got.status != 400 {
		t.Fatalf("a 2 MiB body answered %d, want 413 or 400", got.status)
	}
}
