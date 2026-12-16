package main

import (
	"fmt"
	"strings"
	"testing"
)

// S8b: the Directory's bulk reassign, its shared views and its CSV.

func TestBulkManagerMovesEveryoneAtTheDay(t *testing.T) {
	s, r := setup(t)
	// A boss with a few reports and no planned move among them (a planned record blocks a later one).
	var mine, target int64
	if err := s.db.QueryRow(`SELECT m.id FROM employees m WHERE m.status='active' AND m.id>40 AND
		(SELECT COUNT(*) FROM employees e WHERE e.manager_id=m.id AND e.status='active')>=2 AND
		NOT EXISTS (SELECT 1 FROM employees e JOIN employment_records j ON j.employee_id=e.id WHERE e.manager_id=m.id AND j.effective_from>?)
		ORDER BY m.id LIMIT 1`, s.today()).Scan(&mine); err != nil {
		t.Fatal(err)
	}
	reports := r.hr.get(fmt.Sprintf("/api/employees?managerId=%d&pageSize=200", mine))
	total := int(reports.body["total"].(float64))
	if err := s.db.QueryRow(`SELECT id FROM employees WHERE id<>? AND status='active' AND hire_date<'2020-01-01' AND department_id IS NOT NULL
		AND id NOT IN (SELECT id FROM employees WHERE manager_id=?) AND NOT EXISTS (SELECT 1 FROM employment_records j WHERE j.employee_id=employees.id AND j.effective_from>?)
		ORDER BY id DESC LIMIT 1`, mine, mine, s.today()).Scan(&target); err != nil {
		t.Fatal(err)
	}
	day := "2027-02-01"
	got := r.hr.write("POST", "/api/employees/bulk/manager", map[string]any{
		"matching":      map[string]any{"query": fmt.Sprintf("managerId=%d", mine), "except": []int64{}},
		"effectiveFrom": day, "managerId": target,
	})
	if got.status != 200 || int(got.body["count"].(float64)) != total {
		t.Fatalf("bulk: %d %v, want %d", got.status, got.body, total)
	}
	// Scheduled, not applied: today the reports are still the manager's.
	if now := count(s.db, `SELECT COUNT(*) FROM employees WHERE manager_id=?`, mine); now != total {
		t.Fatalf("applied early: %d reports now", now)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM employment_records WHERE effective_from=? AND manager_id=? AND cancelled_at IS NULL`, day, target); n != total {
		t.Fatalf("%d scheduled records, want %d", n, total)
	}
	atDate(s, day)
	s.ensureRolled()
	if n := count(s.db, `SELECT COUNT(*) FROM employees WHERE manager_id=?`, target); n < total {
		t.Fatalf("after the day only %d report to the new manager", n)
	}
}

func TestBulkManagerAllOrNothing(t *testing.T) {
	s, r := setup(t)
	mine := myEmployeeID(t, r.manager)
	var report int64
	if err := s.db.QueryRow(`SELECT id FROM employees WHERE manager_id=? ORDER BY id LIMIT 1`, mine).Scan(&report); err != nil {
		t.Fatal(err)
	}
	before := count(s.db, `SELECT COUNT(*) FROM employment_records`)
	// The second person is the new manager's own manager: a loop, so the whole request is refused.
	got := r.hr.write("POST", "/api/employees/bulk/manager", map[string]any{
		"ids": []int64{report, mine}, "effectiveFrom": "2027-02-01", "managerId": report,
	})
	if got.status != 422 || fieldOf(got, "ids") == "" {
		t.Fatalf("refusal: %d %v", got.status, got.body)
	}
	if after := count(s.db, `SELECT COUNT(*) FROM employment_records`); after != before {
		t.Fatalf("a refused request wrote %d records", after-before)
	}
	for _, c := range []*client{r.manager, r.employee} {
		if got := c.write("POST", "/api/employees/bulk/manager", map[string]any{"ids": []int64{report}, "effectiveFrom": "2027-02-01", "managerId": mine}); got.status != 403 {
			t.Fatalf("without org.manage: %d", got.status)
		}
	}
}

func TestBulkDepartmentAndTheCap(t *testing.T) {
	s, r := setup(t)
	var dept int64
	if err := s.db.QueryRow(`SELECT id FROM departments WHERE active=1 ORDER BY id DESC LIMIT 1`).Scan(&dept); err != nil {
		t.Fatal(err)
	}
	var one int64
	if err := s.db.QueryRow(`SELECT id FROM employees WHERE status='active' AND department_id<>? ORDER BY id LIMIT 1`, dept).Scan(&one); err != nil {
		t.Fatal(err)
	}
	got := r.hr.write("POST", "/api/employees/bulk/department", map[string]any{"ids": []int64{one}, "effectiveFrom": "2027-02-01", "departmentId": dept})
	if got.status != 200 || got.body["count"].(float64) != 1 {
		t.Fatalf("department: %d %v", got.status, got.body)
	}
	// Over 500 matches: refused with a message, nothing written.
	for i := 0; i < 520; i++ {
		if _, err := s.db.Exec(`INSERT INTO employees(number,first_name,last_name,email,department_id,status,hire_date,title,location,employment_type,level) SELECT 'X'||?,'Bulk','Person'||?,'bulk'||?||'@people.example',department_id,'active','2024-01-01','Tester','Oslo','permanent',1 FROM employees WHERE id=?`, i, i, i, one); err != nil {
			t.Skipf("cannot add people for the cap test: %v", err)
		}
	}
	before := count(s.db, `SELECT COUNT(*) FROM employment_records`)
	got = r.hr.write("POST", "/api/employees/bulk/department", map[string]any{
		"matching": map[string]any{"query": "state=active", "except": []int64{}}, "effectiveFrom": "2027-02-01", "departmentId": dept,
	})
	if got.status != 422 || fieldOf(got, "matching") == "" {
		t.Fatalf("over the cap: %d %v", got.status, got.body)
	}
	if count(s.db, `SELECT COUNT(*) FROM employment_records`) != before {
		t.Fatal("a refused request wrote records")
	}
}

func TestDirectoryViewsAreSeededAndMyReportsListsTheReports(t *testing.T) {
	s, r := setup(t)
	got := r.manager.get("/api/saved-views?list=directory")
	if got.status != 200 || len(items(got)) != 4 {
		t.Fatalf("views: %d %v", got.status, got.body)
	}
	names := []string{}
	for _, v := range items(got) {
		names = append(names, v["name"].(string))
		if v["locked"] != true {
			t.Fatalf("a shared view is locked: %v", v)
		}
	}
	if strings.Join(names, ",") != "Starting soon,On probation,Leaving,My reports" {
		t.Fatalf("names: %v", names)
	}
	mine := myEmployeeID(t, r.manager)
	list := r.manager.get("/api/employees?manager=me&pageSize=200")
	if int(list.body["total"].(float64)) != count(s.db, `SELECT COUNT(*) FROM employees WHERE manager_id=?`, mine) {
		t.Fatalf("my reports: %v", list.body["total"])
	}
	if list.body["total"].(float64) != 8 {
		t.Fatalf("the demo manager has %v reports, the plan says 8", list.body["total"])
	}
	if got := r.hr.get("/api/employees?probation=on&pageSize=1"); got.status != 200 {
		t.Fatalf("probation filter: %d", got.status)
	}
	if got := r.hr.get("/api/employees?probation=x"); got.status != 422 {
		t.Fatalf("probation x: %d", got.status)
	}
}

func TestDirectoryCsvHasTotalPlusOneLinesAndGuardsFormulas(t *testing.T) {
	s, r := setup(t)
	if _, err := s.db.Exec(`UPDATE employees SET title='=SUM(1+1)' WHERE id=(SELECT MIN(id) FROM employees)`); err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{"", "?state=active", "?location=Oslo,Bergen"} {
		list := r.hr.get("/api/employees" + q)
		total := int(list.body["total"].(float64))
		got := r.hr.get("/api/employees/export.csv" + q)
		if got.status != 200 || !strings.HasPrefix(got.header.Get("Content-Type"), "text/csv") {
			t.Fatalf("csv %s: %d", q, got.status)
		}
		lines := strings.Split(strings.TrimRight(string(got.raw), "\r\n"), "\n")
		if len(lines) != total+1 {
			t.Errorf("%s: %d lines for %d people", q, len(lines), total)
		}
		if q == "" && (!strings.Contains(string(got.raw), "'=SUM(1+1)") || strings.Contains(string(got.raw), ",=SUM(")) {
			t.Error("the formula cell is not guarded")
		}
	}
	if got := r.employee.get("/api/employees/export.csv"); got.status != 403 {
		t.Errorf("employee: %d", got.status)
	}
}
