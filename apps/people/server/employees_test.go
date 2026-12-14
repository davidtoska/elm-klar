package main

import (
	"fmt"
	"sort"
	"strings"
	"testing"
)

func TestEmployeeListPagingSortingFiltering(t *testing.T) {
	s, r := setup(t)
	all := r.employee.get("/api/employees?pageSize=200&sort=name")
	if all.status != 200 || int(all.body["total"].(float64)) != count(s.db, `SELECT COUNT(*) FROM employees`) || int(all.body["page"].(float64)) != 1 {
		t.Fatalf("list: %d %v", all.status, all.body["total"])
	}
	names := []string{}
	for _, e := range items(all) {
		names = append(names, strings.ToLower(e["lastName"].(string)+" "+e["firstName"].(string)))
	}
	if !sort.StringsAreSorted(names) {
		t.Fatal("sort=name is not ordered by last name, first name")
	}
	desc := r.employee.get("/api/employees?pageSize=5&sort=name&dir=desc")
	if items(desc)[0]["lastName"] == items(all)[0]["lastName"] && len(items(desc)) != 5 {
		t.Fatal("descending page is wrong")
	}
	// Pages do not overlap and cover everything.
	seen := map[float64]bool{}
	for p := 1; p <= 6; p++ {
		page := r.employee.get(fmt.Sprintf("/api/employees?pageSize=30&page=%d&sort=hireDate", p))
		for _, e := range items(page) {
			if seen[e["id"].(float64)] {
				t.Fatalf("employee %v appears on two pages", e["id"])
			}
			seen[e["id"].(float64)] = true
		}
	}
	if total := count(s.db, `SELECT COUNT(*) FROM employees`); len(seen) != total {
		t.Fatalf("pages cover %d employees", len(seen))
	}
	active := r.employee.get("/api/employees?status=active&pageSize=200")
	for _, e := range items(active) {
		if e["status"] != "active" {
			t.Fatal("status filter leaked")
		}
	}
	someone := items(all)[10]
	found := r.employee.get("/api/employees?q=" + strings.ToLower(someone["lastName"].(string)))
	if int(found.body["total"].(float64)) < 1 {
		t.Fatal("search did not find an existing last name")
	}
	platform := r.employee.get("/api/employees?department=2&pageSize=200") // Engineering includes its sub-departments
	if int(platform.body["total"].(float64)) < 10 {
		t.Fatalf("department filter with sub-departments: %v", platform.body["total"])
	}
	for _, bad := range []string{"sort=salary", "dir=sideways", "pageSize=1000", "page=0", "status=gone", "department=x"} {
		if got := r.employee.get("/api/employees?" + bad); got.status != 422 {
			t.Fatalf("%s: %d, want 422", bad, got.status)
		}
	}
	if got := r.employee.get("/api/employees?q=%25"); got.status != 200 || int(got.body["total"].(float64)) != 0 {
		t.Fatalf("a percent sign must be literal: %v", got.body["total"])
	}
}

func TestEmployeeVisibilityAndSelfService(t *testing.T) {
	_, r := setup(t)
	selfID, managerID := myEmployeeID(t, r.employee), myEmployeeID(t, r.manager)
	own := r.employee.get(fmt.Sprintf("/api/employees/%d", selfID))
	if own.status != 200 || own.body["salaryMinor"] == nil || own.body["emergencyName"] == nil || own.body["contacts"] == nil {
		t.Fatalf("own record misses sections: %v", own.body)
	}
	boss := r.employee.get(fmt.Sprintf("/api/employees/%d", managerID))
	if boss.status != 200 || boss.body["salaryMinor"] != nil || boss.body["address"] != nil || boss.body["birthDate"] != nil {
		t.Fatalf("a colleague's private sections leaked: %v", boss.body)
	}
	h := r.employee.get(fmt.Sprintf("/api/employees/%d/history", managerID))
	if h.status != 200 {
		t.Fatalf("history of another: %d", h.status)
	}
	for _, e := range items(h) {
		if fieldGroup(e["field"].(string)) != "public" {
			t.Fatalf("a private history field leaked: %v", e)
		}
	}
	team := r.manager.get(fmt.Sprintf("/api/employees/%d", selfID))
	if team.body["privatePhone"] == nil || team.body["address"] != nil || team.body["salaryMinor"] != nil {
		t.Fatalf("a manager sees the limited personal group but not address or pay: %v", team.body)
	}
	if got := r.hr.get(fmt.Sprintf("/api/employees/%d", selfID)); got.body["salaryMinor"] == nil || got.body["address"] == nil {
		t.Fatal("HR must see compensation and personal data")
	}
	if got := r.hr.get("/api/employees/999999"); got.status != 404 {
		t.Fatalf("missing employee: %d", got.status)
	}
	// Self-service: phone, address and emergency contacts.
	in := map[string]any{"phone": "+47 999 99 999", "contacts.1.name": "Ola Nordmann", "contacts.1.phone": "+47 888 88 888", "version": own.body["version"]}
	saved := r.employee.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), in)
	if saved.status != 200 || saved.body["phone"] != "+47 999 99 999" || int(saved.body["version"].(float64)) != int(own.body["version"].(float64))+1 || saved.body["emergencyName"] != "Ola Nordmann" {
		t.Fatalf("self edit: %d %v", saved.status, saved.body)
	}
	if first := items(r.hr.get(fmt.Sprintf("/api/employees/%d/history?pageSize=3", selfID)))[0]; first["actor"] == "" || first["new"] == "" {
		t.Fatalf("history missing the change: %v", first)
	}
	if stale := r.employee.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), in); stale.status != 409 || stale.body["current"] == nil {
		t.Fatalf("stale save: %d %v", stale.status, stale.body)
	}
	cur := r.employee.get(fmt.Sprintf("/api/employees/%d", selfID)).body["version"]
	// Fields of groups one may not edit are refused with 403, never ignored.
	for _, bad := range []map[string]any{{"title": "Chief Everything"}, {"salaryMinor": 1}, {"salary": 5}, {"lastName": "Other"}, {"birthDate": "1980-01-01"}} {
		bad["version"] = cur
		if got := r.employee.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), bad); got.status != 403 {
			t.Fatalf("%v: %d, want 403", bad, got.status)
		}
	}
	if other := r.employee.write("PUT", fmt.Sprintf("/api/employees/%d", managerID), map[string]any{"phone": "+47 999 99 998", "version": 1}); other.status != 403 {
		t.Fatalf("editing another employee: %d", other.status)
	}
	hrCur := r.hr.get(fmt.Sprintf("/api/employees/%d", selfID)).body["version"]
	if got := r.hr.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), map[string]any{"lastName": "Lunde-Berg", "version": hrCur}); got.status != 200 || got.body["lastName"] != "Lunde-Berg" {
		t.Fatalf("HR edit: %d %v", got.status, got.body)
	}
	if got := r.hr.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), map[string]any{"email": "not an email", "version": hrCur.(float64) + 1}); got.status != 422 || fieldOf(got, "email") == "" {
		t.Fatalf("bad email: %d %v", got.status, got.body)
	}
}

func TestFormSupportEndpoints(t *testing.T) {
	_, r := setup(t)
	opts := r.manager.get("/api/employee-options?reports=1")
	if opts.status != 200 || len(items(opts)) == 0 {
		t.Fatalf("report options: %d %v", opts.status, opts.body)
	}
	mine := myEmployeeID(t, r.manager)
	for _, o := range items(opts) {
		e := r.manager.get(fmt.Sprintf("/api/employees/%v", o["id"]))
		if int64(e.body["managerId"].(float64)) != mine {
			t.Fatalf("option %v does not report to the manager", o)
		}
	}
	first := items(r.hr.get("/api/employee-options?q=a"))
	if len(first) == 0 || len(first) > 20 {
		t.Fatalf("search options: %d", len(first))
	}
	// Members of a department: direct only, or with the sub-departments.
	deps := items(r.hr.get("/api/departments"))
	var parent float64
	for _, d := range deps {
		if d["parentId"].(float64) == 0 {
			parent = d["id"].(float64)
			break
		}
	}
	all := r.hr.get(fmt.Sprintf("/api/employees?department=%v&pageSize=1", parent))
	direct := r.hr.get(fmt.Sprintf("/api/employees?department=%v&direct=1&pageSize=1", parent))
	if all.status != 200 || direct.status != 200 || direct.body["total"].(float64) > all.body["total"].(float64) {
		t.Fatalf("members: %v %v", all.body["total"], direct.body["total"])
	}
	// Version conflict on edit answers 409 with the current record.
	e := r.hr.get("/api/employees/5")
	body := map[string]any{"firstName": e.body["firstName"], "version": 99}
	if got := r.hr.write("PUT", "/api/employees/5", body); got.status != 409 || got.body["current"] == nil {
		t.Fatalf("stale version: %d %v", got.status, got.body)
	}
	if got := r.employee.get("/api/employee-options"); got.status != 200 {
		t.Fatalf("employee options: %d", got.status)
	}
}

// The approvals screen reads the pending queue of the team (manager) or everyone (HR),
// filtered by status and kind, and decides one request; the decision is in the audit log.
