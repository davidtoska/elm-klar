package main

import (
	"fmt"
	"net/url"
	"testing"
)

func homeClients(t *testing.T) (*Server, map[string]*client) {
	t.Helper()
	s, ts := newTestServer(t, smallSeed.employees)
	by := map[string]*client{}
	for _, role := range []string{"employee", "manager", "hr", "auditor", "payroll"} {
		by[role] = signIn(t, ts.URL, role+"@people.example", "people-"+role+"-1")
	}
	return s, by
}

func TestHomePartsByPermission(t *testing.T) {
	_, by := homeClients(t)
	parts := []string{"me", "team", "company", "headcountByMonth", "hiresAndLeavers", "byDepartment", "activity"}
	allowed := map[string]map[string]bool{
		"employee": {"me": true},
		"manager":  {"me": true, "team": true},
		"hr":       {"me": true, "company": true, "headcountByMonth": true, "hiresAndLeavers": true, "byDepartment": true, "activity": true},
		"auditor":  {"company": true, "headcountByMonth": true, "hiresAndLeavers": true, "byDepartment": true, "activity": true},
		"payroll":  {"me": true, "company": true, "headcountByMonth": true, "hiresAndLeavers": true, "byDepartment": true},
	}
	for role, c := range by {
		for _, part := range parts {
			got := c.get("/api/me/home/" + part)
			want := 403
			if allowed[role][part] {
				want = 200
			}
			if got.status != want {
				t.Fatalf("%s reads %s: %d, want %d (%s)", role, part, got.status, want, got.raw)
			}
		}
	}
	if got := by["hr"].get("/api/me/home/nothing"); got.status != 404 {
		t.Fatalf("unknown part: %d", got.status)
	}
	if got := (&client{t: t, base: by["hr"].base}).get("/api/me/home/me"); got.status != 401 {
		t.Fatalf("signed out: %d", got.status)
	}
	// the old dashboard is gone
	if got := by["hr"].get("/api/dash" + "board"); got.status != 404 {
		t.Fatalf("the old dashboard answers %d", got.status)
	}
}

func TestHomeMeAndTeam(t *testing.T) {
	s, by := homeClients(t)
	me := by["employee"].get("/api/me/home/me")
	if me.status != 200 || me.body["vacation"] == nil || me.body["newHire"] != false {
		t.Fatalf("me: %d %v", me.status, me.body)
	}
	team := by["manager"].get("/api/me/home/team")
	rows := items(team)
	if team.status != 200 || len(rows) != count(s.db, `SELECT COUNT(*) FROM employees WHERE manager_id=(SELECT employee_id FROM users WHERE email='manager@people.example') AND status<>'terminated'`) || len(rows) == 0 {
		t.Fatalf("team: %d %v", team.status, team.body)
	}
	for _, r := range rows {
		if r["name"] == "" || r["state"] == "" {
			t.Fatalf("team row: %v", r)
		}
	}
}

func TestHeadcountMatchesRecords(t *testing.T) {
	s, by := homeClients(t)
	check := func() {
		t.Helper()
		today := s.today()
		company := by["hr"].get("/api/me/home/company")
		tile := int(company.body["headcount"].(float64))
		list := int(by["hr"].get("/api/employees?state=active,on_leave,leaving&pageSize=1").body["total"].(float64))
		records := count(s.db, `SELECT COUNT(DISTINCT r.employee_id) FROM employment_records r JOIN employees e ON e.id=r.employee_id
			WHERE r.cancelled_at IS NULL AND r.effective_from<=?1 AND (r.effective_to IS NULL OR r.effective_to>=?1) AND e.hire_date<=?1 AND e.status<>'terminated'`, today)
		series := items(by["hr"].get("/api/me/home/headcountByMonth"))
		last := int(series[len(series)-1]["value"].(float64))
		if len(series) != 12 || tile != list || tile != records || tile != last {
			t.Fatalf("on %s: tile %d, list %d, records %d, chart %d (%d points)", today, tile, list, records, last, len(series))
		}
		sum := 0
		for _, d := range items(by["hr"].get("/api/me/home/byDepartment")) {
			sum += int(d["value"].(float64))
		}
		if sum != tile {
			t.Fatalf("on %s: departments add up to %d, the tile says %d", today, sum, tile)
		}
	}
	check()
	atDate(s, "2026-06-10")
	check()
	hl := items(by["hr"].get("/api/me/home/hiresAndLeavers"))
	if len(hl) != 12 || hl[11]["month"] != "2026-06" {
		t.Fatalf("hires and leavers: %v", hl)
	}
}

func TestSearchScopes(t *testing.T) {
	s, by := homeClients(t)
	manager, employee := myEmployeeID(t, by["manager"]), myEmployeeID(t, by["employee"])
	// a request of a person who is neither the searcher nor a report of the manager
	var id int64
	var name string
	err := s.db.QueryRow(`SELECT r.id,e.first_name||' '||e.last_name FROM leave_requests r JOIN employees e ON e.id=r.employee_id
		WHERE e.id<>? AND e.id<>? AND COALESCE(e.manager_id,0)<>? AND (SELECT COUNT(*) FROM employees x WHERE x.first_name||' '||x.last_name=e.first_name||' '||e.last_name)=1 ORDER BY r.start_date DESC,r.id DESC LIMIT 1`, manager, employee, manager).Scan(&id, &name)
	if err != nil {
		t.Fatal(err)
	}
	leaveIDs := func(c *client, text string) map[int64]bool {
		out := map[int64]bool{}
		got := c.get("/api/search?q=" + url.QueryEscape(text))
		if got.status != 200 {
			t.Fatalf("search %q: %d", text, got.status)
		}
		for _, l := range got.body["leave"].([]any) {
			out[int64(l.(map[string]any)["id"].(float64))] = true
		}
		return out
	}
	if leaveIDs(by["employee"], name)[id] || leaveIDs(by["manager"], name)[id] {
		t.Fatalf("a stranger's leave request %d was found", id)
	}
	if !leaveIDs(by["hr"], name)[id] || !leaveIDs(by["auditor"], name)[id] {
		t.Fatalf("hr and the auditor hold leave.viewAll and must find request %d", id)
	}
	// the stranger is still a person in the directory
	if got := by["employee"].get("/api/search?q=" + url.QueryEscape(name)); len(got.body["people"].([]any)) == 0 {
		t.Fatalf("the directory is open to everyone: %v", got.body)
	}
	// own and a report's requests are found
	var own int64
	var ownName string
	if err := s.db.QueryRow(`SELECT r.id,e.first_name||' '||e.last_name FROM leave_requests r JOIN employees e ON e.id=r.employee_id WHERE e.id=? ORDER BY r.start_date DESC,r.id DESC LIMIT 1`, employee).Scan(&own, &ownName); err == nil {
		if !leaveIDs(by["employee"], ownName)[own] {
			t.Fatalf("a person finds their own request %d", own)
		}
	}
	var report int64
	var reportName string
	if err := s.db.QueryRow(`SELECT r.id,e.first_name||' '||e.last_name FROM leave_requests r JOIN employees e ON e.id=r.employee_id WHERE e.manager_id=? ORDER BY r.start_date DESC,r.id DESC LIMIT 1`, manager).Scan(&report, &reportName); err == nil {
		if !leaveIDs(by["manager"], reportName)[report] {
			t.Fatalf("a manager finds the request %d of a report", report)
		}
	}
	// an exact employee number finds one person; a percent sign matches nothing
	number := fmt.Sprint(10000 + employee)
	got := by["hr"].get("/api/search?q=" + number)
	if p := got.body["people"].([]any); len(p) != 1 || p[0].(map[string]any)["id"] != float64(employee) {
		t.Fatalf("search by number: %v", got.body)
	}
	if got := by["hr"].get("/api/search?q=" + url.QueryEscape("%")); len(got.body["people"].([]any)) != 0 {
		t.Fatalf("a percent sign matched people: %v", got.body)
	}
}
