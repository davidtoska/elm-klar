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

func TestEmployeeCreateValidationAndEffects(t *testing.T) {
	s, r := setup(t)
	if got := r.employee.write("POST", "/api/employees", validEmployee("x@y.example")); got.status != 403 {
		t.Fatalf("employee created an employee: %d", got.status)
	}
	empty := r.hr.write("POST", "/api/employees", map[string]any{})
	if empty.status != 422 {
		t.Fatalf("empty create: %d", empty.status)
	}
	for _, f := range []string{"firstName", "lastName", "email", "title", "departmentId", "status", "location", "employmentType", "hireDate", "currency"} {
		if fieldOf(empty, f) == "" {
			t.Errorf("no field error for %s", f)
		}
	}
	dup := validEmployee("hr@northwind.example")
	existing := items(r.hr.get("/api/employees?pageSize=1"))[0]["email"].(string)
	dup["email"] = strings.ToUpper(existing)
	if got := r.hr.write("POST", "/api/employees", dup); got.status != 422 || fieldOf(got, "email") == "" {
		t.Fatalf("duplicate email: %d %v", got.status, got.body)
	}
	loop := validEmployee("loop@northwind.example")
	loop["emergencyPhone"] = ""
	if got := r.hr.write("POST", "/api/employees", loop); got.status != 422 || fieldOf(got, "emergencyPhone") == "" {
		t.Fatalf("emergency contact needs a phone: %v", got.body)
	}
	good := r.hr.write("POST", "/api/employees", validEmployee("new.hire@northwind.example"))
	if good.status != 201 {
		t.Fatalf("create: %d %v", good.status, good.body)
	}
	id := int64(good.body["id"].(float64))
	if count(s.db, `SELECT COUNT(*) FROM onboarding_tasks WHERE employee_id=?`, id) != len(defaultOnboarding) {
		t.Fatal("no onboarding checklist for the new employee")
	}
	if count(s.db, `SELECT COUNT(*) FROM history WHERE employee_id=?`, id) != 1 {
		t.Fatal("no history entry for the new employee")
	}
	if count(s.db, `SELECT COUNT(*) FROM audit_log WHERE entity='employee' AND entity_id=? AND action='create'`, id) != 1 {
		t.Fatal("no audit row for the new employee")
	}
}

func TestEmployeeVisibilityAndSelfService(t *testing.T) {
	_, r := setup(t)
	selfID, managerID := myEmployeeID(t, r.employee), myEmployeeID(t, r.manager)
	own := r.employee.get(fmt.Sprintf("/api/employees/%d", selfID))
	if own.status != 200 || own.body["salary"] == nil || own.body["emergencyName"] == nil {
		t.Fatalf("own record misses sections: %v", own.body)
	}
	boss := r.employee.get(fmt.Sprintf("/api/employees/%d", managerID))
	if boss.status != 200 || boss.body["salary"] != nil || boss.body["address"] != nil || boss.body["birthDate"] != nil {
		t.Fatalf("a colleague's private sections leaked: %v", boss.body)
	}
	if h := r.employee.get(fmt.Sprintf("/api/employees/%d/history", managerID)); h.status != 403 {
		t.Fatalf("history of another: %d", h.status)
	}
	team := r.manager.get(fmt.Sprintf("/api/employees/%d", selfID))
	if team.body["address"] == nil || team.body["salary"] != nil {
		t.Fatalf("a manager sees personal details but not compensation: %v", team.body)
	}
	if got := r.hr.get(fmt.Sprintf("/api/employees/%d", selfID)); got.body["salary"] == nil {
		t.Fatal("HR must see compensation")
	}
	if got := r.hr.get("/api/employees/999999"); got.status != 404 {
		t.Fatalf("missing employee: %d", got.status)
	}

	// Self-service: phone and emergency contact only.
	edit := map[string]any{}
	for k, v := range validEmployee("") {
		edit[k] = v
	}
	copyFrom := func(src reply) map[string]any {
		in := validEmployee("")
		for _, k := range []string{"firstName", "lastName", "email", "phone", "title", "status", "location", "employmentType", "hireDate", "birthDate", "address", "currency", "emergencyName", "emergencyPhone", "emergencyRelation"} {
			if v, ok := src.body[k]; ok {
				in[k] = v
			}
		}
		for _, k := range []string{"departmentId", "managerId", "salary", "bonusPercent", "version"} {
			if v, ok := src.body[k]; ok {
				in[k] = v
			}
		}
		return in
	}
	in := copyFrom(own)
	in["phone"] = "+47 999 99 999"
	in["emergencyName"] = "Ola Nordmann"
	in["emergencyPhone"] = "+47 888 88 888"
	saved := r.employee.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), in)
	if saved.status != 200 || saved.body["phone"] != "+47 999 99 999" || int(saved.body["version"].(float64)) != int(own.body["version"].(float64))+1 {
		t.Fatalf("self edit: %d %v", saved.status, saved.body)
	}
	hist := r.hr.get(fmt.Sprintf("/api/employees/%d/history?pageSize=3", selfID))
	if first := items(hist)[0]; first["actor"] == "" || first["new"] == "" {
		t.Fatalf("history missing the change: %v", hist.body)
	}
	// A stale version is a conflict that carries the current record.
	stale := r.employee.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), in)
	if stale.status != 409 || stale.body["current"] == nil {
		t.Fatalf("stale save: %d %v", stale.status, stale.body)
	}
	// Restricted fields are refused per field.
	fresh := copyFrom(r.employee.get(fmt.Sprintf("/api/employees/%d", selfID)))
	fresh["title"] = "Chief Everything"
	fresh["salary"] = 9000000
	denied := r.employee.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), fresh)
	if denied.status != 422 || fieldOf(denied, "title") == "" || fieldOf(denied, "salary") == "" {
		t.Fatalf("restricted fields: %d %v", denied.status, denied.body)
	}
	if other := r.employee.write("PUT", fmt.Sprintf("/api/employees/%d", managerID), in); other.status != 403 {
		t.Fatalf("editing another employee: %d", other.status)
	}
	// HR changes everything.
	hrIn := copyFrom(r.hr.get(fmt.Sprintf("/api/employees/%d", selfID)))
	hrIn["title"] = "Principal Engineer"
	hrIn["salary"] = 910000
	if got := r.hr.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), hrIn); got.status != 200 || got.body["title"] != "Principal Engineer" {
		t.Fatalf("HR edit: %d %v", got.status, got.body)
	}
	// A manager loop is rejected.
	loop := copyFrom(r.hr.get(fmt.Sprintf("/api/employees/%d", managerID)))
	loop["managerId"] = selfID
	if got := r.hr.write("PUT", fmt.Sprintf("/api/employees/%d", managerID), loop); got.status != 422 || fieldOf(got, "managerId") == "" {
		t.Fatalf("reporting loop: %d %v", got.status, got.body)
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
	body := map[string]any{}
	for _, k := range []string{"firstName", "lastName", "email", "phone", "title", "departmentId", "managerId", "status", "location", "employmentType", "hireDate"} {
		body[k] = e.body[k]
	}
	body["birthDate"], body["address"] = e.body["birthDate"], e.body["address"]
	body["salary"], body["currency"], body["bonusPercent"] = e.body["salary"], e.body["currency"], e.body["bonusPercent"]
	body["version"] = 99
	if got := r.hr.write("PUT", "/api/employees/5", body); got.status != 409 || got.body["current"] == nil {
		t.Fatalf("stale version: %d %v", got.status, got.body)
	}
	if got := r.employee.get("/api/employee-options"); got.status != 200 {
		t.Fatalf("employee options: %d", got.status)
	}
}

// The approvals screen reads the pending queue of the team (manager) or everyone (HR),
// filtered by status and kind, and decides one request; the decision is in the audit log.
