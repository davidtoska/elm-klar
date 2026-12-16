package main

import (
	"testing"
)

func hireBody(s *Server, email string) map[string]any {
	var dept, loc int64
	_ = s.db.QueryRow(`SELECT id FROM departments WHERE active=1 ORDER BY id LIMIT 1`).Scan(&dept)
	_ = s.db.QueryRow(`SELECT id FROM locations WHERE name='Oslo'`).Scan(&loc)
	return map[string]any{
		"firstName": "Nora", "lastName": "Testesen", "email": email, "phone": "+47 900 00 000", "birthDate": "1990-05-04",
		"startDate": "2027-02-01", "departmentId": dept, "title": "Engineer", "jobFamily": "engineering", "level": 3,
		"managerId": 0, "locationId": loc, "employmentType": "permanent", "ftePercent": 100, "workDays": "12345",
		"salaryMinor": 60000000, "bonusPercent": 5,
	}
}

func directIn(t *testing.T, c *client, dept int64, asOf string) int {
	t.Helper()
	got := c.get("/api/departments/tree?asOf=" + asOf)
	for _, it := range got.body["items"].([]any) {
		m := it.(map[string]any)
		if int64(m["id"].(float64)) == dept {
			return int(m["direct"].(float64))
		}
	}
	t.Fatalf("department %d not in the tree", dept)
	return 0
}

func TestHireCreatesRecordsAndGrant(t *testing.T) {
	s, ts := newTestServer(t, smallSeed.employees)
	r := signInRoles(t, ts.URL)
	body := hireBody(s, "nora.testesen@people.example")
	dept := int64(body["departmentId"].(int64))
	before := directIn(t, r.hr, dept, "2027-02-01")
	if got := r.employee.write("POST", "/api/employees", body); got.status != 403 {
		t.Fatalf("employee may not hire: %d", got.status)
	}
	got := r.hr.write("POST", "/api/employees", body)
	if got.status != 201 || got.body["state"] != "starting" {
		t.Fatalf("hire: %d %s", got.status, got.raw)
	}
	id := idOf(got)
	if n := count(s.db, `SELECT COUNT(*) FROM employment_records WHERE employee_id=? AND reason='hire' AND effective_from='2027-02-01' AND effective_to IS NULL`, id); n != 1 {
		t.Errorf("job records: %d", n)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM compensation_records WHERE employee_id=? AND reason='hire' AND salary_minor=60000000`, id); n != 1 {
		t.Errorf("pay records: %d", n)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_ledger WHERE employee_id=? AND type_code='vacation' AND kind='grant' AND amount_c>0`, id); n != 1 {
		t.Errorf("vacation grants: %d", n)
	}
	if after := directIn(t, r.hr, dept, "2027-02-01"); after != before+1 {
		t.Errorf("organisation on the start date: %d, want %d", after, before+1)
	}
	// Roll-forward on the start date posts nothing a second time.
	if err := postDays(s.db, "2027-01-31", "2027-02-01", s.stamp()); err != nil {
		t.Fatal(err)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_ledger WHERE employee_id=? AND type_code='vacation' AND kind='grant'`, id); n != 1 {
		t.Errorf("grants after roll-forward: %d", n)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='create' AND entity='employee' AND entity_id=?`, id); n != 1 {
		t.Errorf("audit rows: %d", n)
	}
	// The same key twice makes one person.
	body2 := hireBody(s, "once@people.example")
	key := "hire-twice"
	a := r.hr.send("POST", "/api/employees", body2, key)
	b := r.hr.send("POST", "/api/employees", body2, key)
	if a.status != 201 || b.status != 201 || idOf(a) != idOf(b) {
		t.Fatalf("idempotent hire: %d %d", a.status, b.status)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM employees WHERE email='once@people.example'`); n != 1 {
		t.Errorf("people with that email: %d", n)
	}
}

func TestHireDuplicateEmail(t *testing.T) {
	s, ts := newTestServer(t, smallSeed.employees)
	r := signInRoles(t, ts.URL)
	var email string
	_ = s.db.QueryRow(`SELECT email FROM employees WHERE id=1`).Scan(&email)
	body := hireBody(s, email)
	body["firstName"] = ""
	body["level"] = 9
	got := r.hr.write("POST", "/api/employees", body)
	if got.status != 422 || fieldOf(got, "email") == "" {
		t.Fatalf("duplicate email: %d %s", got.status, got.raw)
	}
	for _, f := range []string{"firstName", "level"} {
		if fieldOf(got, f) == "" {
			t.Errorf("all problems at once: %s missing in %s", f, got.raw)
		}
	}
	if n := count(s.db, `SELECT COUNT(*) FROM employees WHERE last_name='Testesen'`); n != 0 {
		t.Errorf("a refused hire left %d people", n)
	}
	body = hireBody(s, "outside@people.example")
	body["salaryMinor"] = 1
	if got := r.hr.write("POST", "/api/employees", body); got.status != 422 || fieldOf(got, "salaryMinor") == "" {
		t.Fatalf("outside the band needs the tick: %d %s", got.status, got.raw)
	}
	body["outsideBand"] = true
	if got := r.hr.write("POST", "/api/employees", body); got.status != 201 {
		t.Fatalf("outside the band with the tick: %d %s", got.status, got.raw)
	}
}
