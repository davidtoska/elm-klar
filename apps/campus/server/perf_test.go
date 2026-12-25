package main

import (
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"
)

// Speed at the full seed (COMMON 2.6). With -short, or with -perf-small, both tests use the small seed: the
// queries and the addresses are still checked, the times and the row counts are not those of a school.
var perfSmall = flag.Bool("perf-small", false, "run the perf tests on the small seed")

// perfApp answers the app and the number of rows a table may have and still be scanned.
func perfApp(t *testing.T) (*testApp, int64) {
	t.Helper()
	if testing.Short() || *perfSmall {
		return newApp(t, true), 200
	}
	srv, err := newServer(filepath.Join(t.TempDir(), "campus.sqlite"), func() time.Time { return testNow }, true, "")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { srv.app.Close() })
	if err = seedDemo(srv.store, schoolToday(testNow), fullSeed); err != nil {
		t.Fatal(err)
	}
	return &testApp{t: t, store: srv.store, srv: srv}, 5000
}

// TestListBudgets: every list answers page 1, its last page and a search, and every report and tile answers,
// within 500 ms at the full seed. perf.mjs measures against the real budgets.
func TestListBudgets(t *testing.T) {
	a, _ := perfApp(t)
	admin, teacher, guardian := a.admin(), a.ingrid(), a.kari()
	const budget = 500 * time.Millisecond
	timed := func(cookie, path string) map[string]any {
		t.Helper()
		a.get(path, cookie) // the first answer also warms the caches of the database
		began := time.Now()
		r := a.get(path, cookie)
		if took := time.Since(began); took > budget {
			t.Errorf("%s took %s", path, took.Round(time.Millisecond))
		}
		if r.status != 200 {
			t.Errorf("%s: %d %.200s", path, r.status, r.body)
		}
		return r.json()
	}
	log := "/api/attendance/log?from=2026-09-15&to=2026-12-14&"
	for _, path := range []string{"/api/students?", "/api/guardians?", "/api/staff?", "/api/courses?", "/api/sections?", "/api/absence-notices?", "/api/gradebooks?",
		"/api/messages?", "/api/followups?", "/api/invoices?", "/api/payments?", "/api/audit?", "/api/users?", log} {
		first := timed(admin, path+"pageSize=25")
		if total, ok := first["total"].(float64); ok && total > 25 {
			timed(admin, fmt.Sprintf("%spageSize=25&page=%d", path, (int(total)+24)/25))
		}
		if path != log {
			timed(admin, path+"pageSize=25&q=lund")
		}
	}
	for _, path := range []string{"/api/reports/attendance?from=2026-10-20&to=2026-12-14", "/api/reports/grades", "/api/reports/fees", "/api/dashboard/students", "/api/dashboard/sections",
		"/api/dashboard/sectionsFull", "/api/dashboard/attendanceRate", "/api/dashboard/unexplainedToday", "/api/dashboard/charts/attendance", "/api/dashboard/charts/absences",
		"/api/dashboard/charts/grades", "/api/attendance/day?date=2026-12-14", "/api/timetable?from=2026-12-14&to=2026-12-14", "/api/timetable/clashes", "/api/applications",
		"/api/intakes", "/api/search?q=lund", "/api/changes", "/api/grades/approvals"} {
		timed(admin, path)
	}
	timed(teacher, "/api/my-day")
	timed(teacher, "/api/students?pageSize=25")
	timed(guardian, "/api/portal/children")
}

var scanned = regexp.MustCompile(`^SCAN (\w+)`)

// TestDefaultListsUseIndexes explains the first page of every list whose tables grow, and refuses a scan of a
// large table without an index.
func TestDefaultListsUseIndexes(t *testing.T) {
	a, most := perfApp(t)
	queries := map[string]string{
		// as klar.List writes a page with Joins: the keys of the page first, then the rows of those keys
		"absence log": `SELECT ` + logColumns + ` FROM ` + logFrom + ` ` + logJoins + ` WHERE m.id IN (SELECT m.id FROM ` + logFrom + ` WHERE m.date BETWEEN '2026-12-01' AND '2026-12-14' AND m.status <> 'present' AND m.status <> 'activity' ORDER BY m.date DESC, m.id DESC LIMIT 25)`,
		"notices":     `SELECT ` + noticeColumns + ` FROM ` + noticeFrom + ` ORDER BY n.from_date DESC, n.id DESC LIMIT 25`,
		"messages":    `SELECT ` + messageColumns + ` FROM ` + messageFrom + ` ORDER BY COALESCE(m.sent_at,m.created_at) DESC, m.id DESC LIMIT 25`,
		"invoices":    `SELECT ` + invoiceColumns + ` FROM ` + invoiceFrom + ` ORDER BY COALESCE(i.number,'') DESC, i.id DESC LIMIT 25`,
		"payments":    `SELECT ` + paymentColumns + ` FROM ` + paymentFrom + ` ORDER BY p.received_on DESC, p.id DESC LIMIT 25`,
		"audit":       `SELECT a.id,a.at,a.summary FROM klar_audit a ORDER BY a.at DESC, a.id DESC LIMIT 25`,
		"history":     `SELECT a.id FROM klar_audit a WHERE a.entity='student' AND a.entity_id=1 ORDER BY a.id DESC LIMIT 25`,
		"lessons":     `SELECT l.id FROM lessons l WHERE l.date BETWEEN '2026-12-14' AND '2026-12-20'`,
		"register":    `SELECT m.id FROM attendance_marks m WHERE m.lesson_id=1`,
		"student":     `SELECT sum(marks) FROM student_days WHERE student_id=1 AND date>='2026-08-01'`,
		"roster":      `SELECT e.id FROM enrollments e WHERE e.section_id=1 AND e.status='enrolled'`,
		"enrolments":  `SELECT e.id FROM enrollments e WHERE e.student_id=1`,
		"scores":      `SELECT x.points_x10 FROM scores x JOIN assessments s ON s.id=x.assessment_id WHERE s.section_id=1`,
	}
	for name, query := range queries {
		rows, err := a.store.db.Query("EXPLAIN QUERY PLAN " + query)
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
			if real := regexp.MustCompile(`(\w+) ` + table + `\b`).FindStringSubmatch(query); real != nil && real[1] != "FROM" && real[1] != "JOIN" {
				table = real[1]
			}
			if n := a.count(table); int64(n) > most {
				t.Errorf("%s scans %s (%d rows) without an index: %s", name, table, n, strings.Join(plan, " | "))
			}
		}
	}
}

// TestNoUnbuiltExtension: what is in the permission table and in the seed belongs to something that is built:
// every permission guards a route or is asked for by name in a handler, and every role has a permission and a
// demo user who can sign in.
func TestNoUnbuiltExtension(t *testing.T) {
	a := newApp(t, true)
	used := map[string]bool{}
	for _, r := range a.routes() {
		used[r.permission] = true
	}
	files, err := filepath.Glob("*.go")
	if err != nil || len(files) == 0 {
		t.Fatalf("the server's files: %v", err)
	}
	asked := regexp.MustCompile(`\.Can\("([a-zA-Z.]+)"\)`)
	for _, name := range files {
		if strings.HasSuffix(name, "_test.go") {
			continue
		}
		src, err := os.ReadFile(name)
		if err != nil {
			t.Fatal(err)
		}
		for _, hit := range asked.FindAllStringSubmatch(string(src), -1) {
			used[hit[1]] = true
			if permissions[hit[1]] == nil {
				t.Errorf("%s asks for %s, which is not a permission", name, hit[1])
			}
		}
	}
	roles := map[string]bool{}
	for permission, holders := range permissions {
		if !used[permission] {
			t.Errorf("%s guards nothing", permission)
		}
		for _, role := range holders {
			roles[role] = true
		}
	}
	for _, role := range []string{roleAdministrator, roleRegistrar, roleTeacher, roleBursar, roleGuardian} {
		if !roles[role] {
			t.Errorf("%s has no permission", role)
		}
		if a.one(`SELECT count(*) FROM users WHERE role=? AND active=1`, role) == 0 {
			t.Errorf("%s has no user", role)
		}
		delete(roles, role)
	}
	if len(roles) > 0 {
		t.Errorf("roles without a constant: %v", roles)
	}
}
