package main

import (
	"fmt"
	"strings"
	"testing"
)

// userOf builds the user a demo account signs in as, without a session.
func userOf(s *Server, key string) *User {
	for _, a := range demoAccounts {
		if a.key == key {
			return &User{EmployeeID: a.employeeID(), Role: a.role, grants: s.grantsOf(a.role)}
		}
	}
	panic("no demo user " + key)
}

func TestGroupsByRoleAndRelation(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	cases := []struct {
		who, relation string
		emp           int64
		want          [4]string // public, personal, employment, compensation
	}{
		{"employee", "self", 20, [4]string{accView, accEdit, accView, accView}},
		{"employee", "stranger", 1, [4]string{accView, accNone, accNone, accNone}},
		{"manager", "report", 20, [4]string{accView, accLimited, accView, accNone}},
		{"director", "indirect report", 20, [4]string{accView, accLimited, accView, accNone}},
		{"manager", "stranger", 1, [4]string{accView, accNone, accNone, accNone}},
		{"hr", "stranger", 1, [4]string{accEdit, accEdit, accEdit, accEdit}},
		{"payroll", "stranger", 1, [4]string{accView, accNone, accView, accEdit}},
		{"payroll", "self", 24, [4]string{accView, accEdit, accView, accEdit}},
		{"auditor", "stranger", 1, [4]string{accView, accNone, accView, accNone}},
		{"auditor", "self", 25, [4]string{accView, accView, accView, accView}},
		{"admin", "stranger", 1, [4]string{accEdit, accEdit, accEdit, accEdit}},
	}
	for _, c := range cases {
		e, err := loadEmployee(s.db, c.emp)
		if err != nil {
			t.Fatal(err)
		}
		g := s.groupsFor(s.db, userOf(s, c.who), e)
		if got := [4]string{g.Public, g.Personal, g.Employment, g.Compensation}; got != c.want {
			t.Errorf("%s as %s of %d: %v, want %v", c.who, c.relation, c.emp, got, c.want)
		}
	}
}

// bodyHasKeys says whether any of the keys appears anywhere in a JSON value.
func bodyHasKeys(v any, keys ...string) string {
	switch x := v.(type) {
	case map[string]any:
		for k, child := range x {
			if oneOf(k, keys) {
				return k
			}
			if found := bodyHasKeys(child, keys...); found != "" {
				return found
			}
		}
	case []any:
		for _, child := range x {
			if found := bodyHasKeys(child, keys...); found != "" {
				return found
			}
		}
	}
	return ""
}

func TestHiddenGroupKeysAreAbsentFromJson(t *testing.T) {
	s, r := setup(t)
	hidden := []string{"salaryMinor", "nationalId", "birthDate", "bankAccount"}
	walk := func(name string, c *client, own int64, ids []int64) {
		for _, rt := range testRoutes(s) {
			if rt.kind != kindRead || rt.perm == publicRoute {
				continue
			}
			for _, id := range ids {
				got := c.get(pathFor(rt.pattern, id))
				if got.status != 200 {
					continue
				}
				if found := bodyHasKeys(got.body, hidden...); found != "" && !(strings.Contains(rt.pattern, "{id}") && id == own) {
					t.Errorf("%s: GET %s (id %d) carries %s", name, rt.pattern, id, found)
				}
			}
		}
	}
	// the employee looks at a manager and a stranger; the manager at a report and a stranger
	walk("employee", r.employee, 20, []int64{21, 1})
	walk("manager", r.manager, 21, []int64{20, 1})
}

func TestWriteToHiddenFieldIs403(t *testing.T) {
	s, r := setup(t)
	before := count(s.db, `SELECT salary_minor FROM employees WHERE id=20`)
	for _, c := range []struct {
		who  *client
		id   int64
		body map[string]any
	}{
		{r.employee, 20, map[string]any{"salaryMinor": 1}},
		{r.employee, 20, map[string]any{"salary": 99}},
		{r.hr, 20, map[string]any{"salaryMinor": 99}},
		{r.hr, 20, map[string]any{"title": "Boss"}},
		{r.manager, 20, map[string]any{"phone": "+47 111 11 111"}},
	} {
		c.body["version"] = 1
		if got := c.who.write("PUT", fmt.Sprintf("/api/employees/%d", c.id), c.body); got.status != 403 {
			t.Errorf("%v: %d, want 403", c.body, got.status)
		}
	}
	if count(s.db, `SELECT salary_minor FROM employees WHERE id=20`) != before {
		t.Fatal("a refused write changed the pay")
	}
}

func TestAccessLogOncePerDay(t *testing.T) {
	s, r := setup(t)
	rows := func() int {
		return count(s.db, `SELECT COUNT(*) FROM access_log WHERE viewer_id=23 AND employee_id=20 AND grp='compensation'`)
	}
	base := rows()
	r.hr.get("/api/employees/20")
	r.hr.get("/api/employees/20")
	r.hr.get("/api/employees/20/records")
	if got := rows(); got != base+1 && !(base == 1 && got == 1) {
		t.Fatalf("access rows %d after two reads on one day (before %d)", got, base)
	}
	today := rows()
	before := count(s.db, `SELECT COUNT(*) FROM access_log`)
	r.employee.get("/api/employees/20") // one's own record writes nothing
	if count(s.db, `SELECT COUNT(*) FROM access_log`) != before {
		t.Fatal("reading one's own record wrote the access log")
	}
	atDate(s, "2026-12-02")
	hr := signIn(t, r.hr.base, "hr@people.example", "people-hr-1")
	hr.get("/api/employees/20")
	if rows() != today+1 {
		t.Fatalf("a read on the next day must add one row: %d, was %d", rows(), today)
	}
	log := r.employee.get("/api/employees/20/access-log")
	_ = log
}

func TestAccessLogOnlyForRecordReads(t *testing.T) {
	s, r := setup(t)
	before := count(s.db, `SELECT COUNT(*) FROM access_log`)
	for _, p := range []string{"/api/employees", "/api/employees?q=a", "/api/search?q=a", "/api/employees/20/reports", "/api/employees/20/history", "/api/departments/2"} {
		r.hr.get(p)
	}
	r.manager.get("/api/employees/20") // a manager sees no pay of a report: nothing to log
	r.manager.get("/api/employees/20/records")
	if got := count(s.db, `SELECT COUNT(*) FROM access_log`); got != before {
		t.Fatalf("lists and non-pay reads wrote %d access rows", got-before)
	}
	r.hr.get("/api/employees/21/records")
	if count(s.db, `SELECT COUNT(*) FROM access_log WHERE viewer_id=23 AND employee_id=21`) != 1 {
		t.Fatal("reading pay records must write one access row")
	}
	if got := r.manager.get("/api/employees/21/access-log"); got.status != 200 || len(items(got)) == 0 {
		t.Fatalf("a person must see who read their pay: %d %v", got.status, got.body)
	}
	if got := r.employee.get("/api/employees/21/access-log"); got.status != 403 {
		t.Fatalf("a stranger read the access log: %d", got.status)
	}
}

func TestNationalIdMasked(t *testing.T) {
	s, r := setup(t)
	var raw string
	if err := s.db.QueryRow(`SELECT national_id FROM employees WHERE id=20`).Scan(&raw); err != nil || len(raw) < 8 {
		t.Fatalf("seeded national id %q: %v", raw, err)
	}
	for _, c := range []*client{r.hr, r.employee} {
		got := c.get("/api/employees/20")
		masked, _ := got.body["nationalId"].(string)
		if masked == raw || !strings.HasSuffix(masked, raw[len(raw)-4:]) || !strings.HasPrefix(masked, "*") {
			t.Fatalf("national id on output: %q (stored %q)", masked, raw)
		}
	}
}

func TestDetailCarriesManagerChain(t *testing.T) {
	s, r := setup(t)
	got := r.employee.get("/api/employees/20")
	if got.status != 200 {
		t.Fatalf("status %d", got.status)
	}
	m := got.body
	chain, ok := m["chain"].([]any)
	if !ok || len(chain) == 0 {
		t.Fatalf("no chain in %v", m["chain"])
	}
	first := chain[0].(map[string]any)
	if int64(first["id"].(float64)) != 21 {
		t.Errorf("nearest manager %v, want 21", first["id"])
	}
	want := 0
	for id := int64(20); ; want++ {
		var mgr int64
		if err := s.db.QueryRow(`SELECT COALESCE(manager_id,0) FROM employees WHERE id=?`, id).Scan(&mgr); err != nil || mgr == 0 {
			break
		}
		id = mgr
	}
	if len(chain) != want {
		t.Errorf("chain has %d links, want %d", len(chain), want)
	}
}

func TestViewAsEqualsRealSession(t *testing.T) {
	s, ts := newTestServer(t, 60)
	admin := signIn(t, ts.URL, "admin@people.example", "people-admin-1")
	for _, key := range []string{"employee", "manager", "director", "hr", "payroll", "auditor"} {
		real := signIn(t, ts.URL, key+"@people.example", "people-"+key+"-1")
		id := userID(t, admin, key+"@people.example")
		for _, emp := range []int{1, 20, 21} {
			want := real.get(fmt.Sprintf("/api/employees/%d", emp))
			got := admin.get(fmt.Sprintf("/api/employees/%d?viewAs=%d", emp, id))
			if want.status != 200 || got.status != 200 || string(want.raw) != string(got.raw) {
				t.Fatalf("%s sees employee %d: %d %s, the preview: %d %s", key, emp, want.status, want.raw, got.status, got.raw)
			}
		}
	}
	// Only roles.manage may preview, and a preview writes no access row.
	hr := signIn(t, ts.URL, "hr@people.example", "people-hr-1")
	if got := hr.get("/api/employees/20?viewAs=1"); got.status != 403 {
		t.Fatalf("hr previews: %d", got.status)
	}
	payroll := userID(t, admin, "payroll@people.example")
	if got := admin.get(fmt.Sprintf("/api/employees/1?viewAs=%d", payroll)); got.status != 200 || got.body["salaryMinor"] == nil {
		t.Fatalf("payroll preview: %d", got.status)
	}
	if count(s.db, `SELECT COUNT(*) FROM access_log WHERE viewer_id=26`) != 0 {
		t.Fatal("a preview wrote the access log")
	}
}

func TestViewAsWithUnsavedGrants(t *testing.T) {
	_, ts := newTestServer(t, 60)
	admin := signIn(t, ts.URL, "admin@people.example", "people-admin-1")
	manager := userID(t, admin, "manager@people.example")
	base := fmt.Sprintf("/api/employees/20?viewAs=%d", manager)
	if got := admin.get(base); got.status != 200 || got.body["salaryMinor"] != nil || got.body["access"].(map[string]any)["compensation"] != "none" {
		t.Fatalf("manager before: %d %v", got.status, got.body["access"])
	}
	got := admin.get(base + "&grants=manager:compensation.viewTeam:1")
	if got.status != 200 || got.body["salaryMinor"] == nil || got.body["access"].(map[string]any)["compensation"] != "view" {
		t.Fatalf("manager with the unsaved cell: %d %v", got.status, got.body["access"])
	}
	// Nothing was saved: the real manager still sees no pay, and a cell for another role changes nothing.
	real := signIn(t, ts.URL, "manager@people.example", "people-manager-1")
	if r := real.get("/api/employees/20"); r.body["salaryMinor"] != nil {
		t.Fatal("the unsaved cell reached the real session")
	}
	if got := admin.get(base + "&grants=hr:compensation.viewAll:0"); got.body["salaryMinor"] != nil {
		t.Fatal("a cell of another role changed the preview")
	}
	if got := admin.get(base + "&grants=manager:nope:1"); got.status != 422 {
		t.Fatalf("a bad cell: %d", got.status)
	}
}
