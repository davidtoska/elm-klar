package main

import "testing"

func TestAuditDashboardSearchPreferences(t *testing.T) {
	s, r := setup(t)
	if got := r.employee.get("/api/audit"); got.status != 403 {
		t.Fatalf("employee read the audit log: %d", got.status)
	}
	if got := r.employee.get("/api/dashboard"); got.status != 200 || got.body["scope"] != "team" || got.body["headcount"] != float64(0) {
		t.Fatalf("an employee's dashboard is the empty team: %d %v", got.status, got.body)
	}
	prefs := r.employee.write("PUT", "/api/me/preferences", preferences{"nb", "dark", "compact"})
	if prefs.status != 200 {
		t.Fatalf("preferences: %d %v", prefs.status, prefs.body)
	}
	if got := r.employee.write("PUT", "/api/me/preferences", preferences{"nb", "dark", "normal"}); got.status != 200 {
		t.Fatalf("density normal: %d %v", got.status, got.body)
	}
	if got := r.employee.get("/api/me"); got.body["preferences"].(map[string]any)["locale"] != "nb" {
		t.Fatalf("preferences were not stored: %v", got.body)
	}
	if got := r.employee.write("PUT", "/api/me/preferences", preferences{"xx", "neon", "huge"}); got.status != 422 || fieldOf(got, "locale") == "" || fieldOf(got, "mode") == "" || fieldOf(got, "density") == "" {
		t.Fatalf("invalid preferences: %d %v", got.status, got.body)
	}
	log := r.hr.get("/api/audit?entity=preferences")
	if log.status != 200 || len(items(log)) != 2 || items(log)[0]["actor"] == "" {
		t.Fatalf("audit log: %v", log.body)
	}
	// Failed writes leave no audit row.
	before := count(s.db, `SELECT COUNT(*) FROM klar_audit`)
	r.hr.write("POST", "/api/employees", map[string]any{})
	if count(s.db, `SELECT COUNT(*) FROM klar_audit`) != before {
		t.Fatal("a rejected write left an audit row")
	}
	sorted := r.hr.get("/api/audit?sort=at&dir=asc&pageSize=3")
	if sorted.status != 200 || len(items(sorted)) != 3 {
		t.Fatalf("audit sort: %d", sorted.status)
	}
	if got := r.hr.get("/api/audit?q=signed+in"); int(got.body["total"].(float64)) < 3 {
		t.Fatalf("audit text filter: %v", got.body["total"])
	}
	dash := r.manager.get("/api/dashboard")
	if dash.status != 200 || dash.body["scope"] != "team" || len(dash.body["hiresPerMonth"].([]any)) != 12 {
		t.Fatalf("manager dashboard: %v", dash.body)
	}
	company := r.hr.get("/api/dashboard")
	if company.body["scope"] != "company" || int(company.body["headcount"].(float64)) < 50 {
		t.Fatalf("company dashboard: %v", company.body)
	}
	name := items(r.hr.get("/api/employees?pageSize=1"))[0]["lastName"].(string)
	found := r.employee.get("/api/search?q=" + name)
	if found.status != 200 || len(found.body["employees"].([]any)) < 1 {
		t.Fatalf("search: %v", found.body)
	}
}
