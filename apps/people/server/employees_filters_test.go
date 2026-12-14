package main

import (
	"fmt"
	"testing"
)

// The Directory's filters (S4b): comma-separated values, the derived state, the hire
// date range, managerId (an id or me) and the number sort. The expected counts come from
// SQL on the same database.
func TestDirectoryFilters(t *testing.T) {
	s, r := setup(t)
	today := s.today()
	total := func(path string) int {
		got := r.hr.get(path + "&pageSize=1")
		if got.status != 200 {
			t.Fatalf("%s: %d %v", path, got.status, got.body)
		}
		return int(got.body["total"].(float64))
	}

	if got, want := total("/api/employees?location=Oslo,Bergen"), count(s.db, `SELECT COUNT(*) FROM employees WHERE location IN ('Oslo','Bergen')`); got != want || got == 0 {
		t.Fatalf("two locations: %d, want %d", got, want)
	}
	if got, want := total("/api/employees?employmentType=permanent&level=3,4"), count(s.db, `SELECT COUNT(*) FROM employees WHERE employment_type='permanent' AND level IN (3,4)`); got != want {
		t.Fatalf("type and level: %d, want %d", got, want)
	}
	if got, want := total("/api/employees?state=starting"), count(s.db, `SELECT COUNT(*) FROM employees WHERE hire_date > ?`, today); got != want || got == 0 {
		t.Fatalf("starting: %d, want %d", got, want)
	}
	if got, want := total("/api/employees?state=terminated,leaving"), count(s.db, `SELECT COUNT(*) FROM employees WHERE hire_date <= ? AND (status='terminated' OR termination_date >= ? AND termination_date != '')`, today, today); got != want {
		t.Fatalf("terminated or leaving: %d, want %d", got, want)
	}
	if got, want := total("/api/employees?from=2020-01-01&to=2020-12-31"), count(s.db, `SELECT COUNT(*) FROM employees WHERE hire_date BETWEEN '2020-01-01' AND '2020-12-31'`); got != want {
		t.Fatalf("hired in 2020: %d, want %d", got, want)
	}
	// A row carries its derived state and level.
	first := items(r.hr.get("/api/employees?state=active&pageSize=1"))[0]
	if first["state"] != "active" || first["level"] == nil {
		t.Fatalf("row without state or level: %v", first)
	}

	// managerId: me is the signed-in person; an id is that person's direct reports.
	mine := myEmployeeID(t, r.manager)
	byMe := r.manager.get("/api/employees?managerId=me&pageSize=200")
	byID := r.manager.get(fmt.Sprintf("/api/employees?managerId=%d&pageSize=200", mine))
	want := count(s.db, `SELECT COUNT(*) FROM employees WHERE manager_id=?`, mine)
	if int(byMe.body["total"].(float64)) != want || int(byID.body["total"].(float64)) != want || want == 0 {
		t.Fatalf("direct reports: me %v, id %v, want %d", byMe.body["total"], byID.body["total"], want)
	}

	if got := r.hr.get("/api/employees?sort=number&pageSize=3"); got.status != 200 || len(items(got)) != 3 {
		t.Fatalf("sort by number: %d", got.status)
	}
	for _, bad := range []string{"state=gone", "level=99", "location=Mars", "employmentType=x", "from=yesterday", "managerId=x", "department=1,x"} {
		if got := r.hr.get("/api/employees?" + bad); got.status != 422 {
			t.Fatalf("%s: %d, want 422", bad, got.status)
		}
	}
}
