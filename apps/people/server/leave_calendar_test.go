package main

import "testing"

func TestPrivateTypeHiddenInCalendar(t *testing.T) {
	s, r := majaSetup(t)
	var peer int64
	if err := s.db.QueryRow(`SELECT id FROM employees WHERE manager_id=? AND id<>? AND status='active' ORDER BY id LIMIT 1`, henrikID, majaID).Scan(&peer); err != nil {
		t.Fatal(err)
	}
	if _, err := s.db.Exec(`INSERT INTO leave_requests(employee_id,kind,start_date,end_date,days,status,created_at,amount_c,updated_at) VALUES(?,'sick','2026-12-02','2026-12-03',2,'approved','2026-12-01T08:00:00Z',200,'2026-12-01T08:00:00Z')`, peer); err != nil {
		t.Fatal(err)
	}
	mine := requestAs(t, r.employee, "sick", "2026-12-02", "2026-12-02", nil)
	find := func(c *client, who int64) map[string]any {
		got := c.get("/api/leave/calendar?from=2026-12-01&to=2026-12-31&scope=team")
		if got.status != 200 {
			t.Fatalf("calendar: %d %s", got.status, got.raw)
		}
		for _, a := range got.body["absences"].([]any) {
			if int64(a.(map[string]any)["employeeId"].(float64)) == who {
				return a.(map[string]any)
			}
		}
		t.Fatalf("no absence of %d: %s", who, got.raw)
		return nil
	}
	if a := find(r.employee, peer); a["type"] != "" || a["private"] != true || a["requestId"] != float64(0) {
		t.Fatalf("a peer sees only that the person is away: %v", a)
	}
	if a := find(r.employee, majaID); a["type"] != "sick" || a["requestId"] != float64(mine) {
		t.Fatalf("one's own sick leave shows its type: %v", a)
	}
	if a := find(r.manager, peer); a["type"] != "sick" || a["requestId"] == float64(0) {
		t.Fatalf("the manager sees the type: %v", a)
	}
}

func TestCalendarCaps(t *testing.T) {
	s, r := majaSetup(t)
	if got := r.employee.get("/api/leave/calendar?from=2026-12-01&to=2026-12-31&scope=department"); got.status != 200 || got.body["holidays"] == nil {
		t.Fatalf("department: %d %s", got.status, got.raw)
	}
	if got := r.employee.get("/api/leave/calendar?from=2026-12-01&to=2027-02-20&scope=team"); got.status != 422 || fieldOf(got, "to") == "" {
		t.Fatalf("over 62 days: %d %s", got.status, got.raw)
	}
	if got := r.employee.get("/api/leave/calendar?scope=all"); got.status != 403 {
		t.Fatalf("all needs leave.viewAll: %d", got.status)
	}
	if got := r.employee.get("/api/leave/calendar?scope=planet"); got.status != 422 {
		t.Fatalf("unknown scope: %d", got.status)
	}
	if _, err := s.db.Exec(`INSERT INTO employees(number,first_name,last_name,email,title,department_id,manager_id,status,location,employment_type,hire_date,updated_at,country)
		SELECT 'C'||id,first_name,last_name,'c'||id||'@example.test',title,department_id,manager_id,status,location,employment_type,hire_date,updated_at,country FROM employees WHERE status<>'terminated'`); err != nil {
		t.Fatal(err)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM employees WHERE status<>'terminated'`); n <= 60 {
		t.Fatalf("only %d people", n)
	}
	got := r.hr.get("/api/leave/calendar?from=2026-12-01&to=2026-12-31&scope=all")
	if got.status != 422 || fieldOf(got, "scope") == "" {
		t.Fatalf("more than 60 people: %d %s", got.status, got.raw)
	}
}
