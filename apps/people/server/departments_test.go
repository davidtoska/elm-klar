package main

import (
	"fmt"
	"testing"
)

func TestDepartmentsAndPermissions(t *testing.T) {
	_, r := setup(t)
	deps := r.employee.get("/api/departments")
	if deps.status != 200 || len(items(deps)) != len(deptDefs) {
		t.Fatalf("departments: %d", len(items(deps)))
	}
	if first := items(deps)[0]; first["depth"].(float64) != 0 {
		t.Fatalf("the tree must start with a root: %v", first)
	}
	if got := r.employee.write("POST", "/api/departments", map[string]any{"name": "Skunkworks"}); got.status != 403 {
		t.Fatalf("employee created a department: %d", got.status)
	}
	if got := r.hr.write("POST", "/api/departments", map[string]any{"name": "platform"}); got.status != 422 || fieldOf(got, "name") == "" {
		t.Fatalf("duplicate department name: %d %v", got.status, got.body)
	}
	made := r.hr.write("POST", "/api/departments", map[string]any{"name": "Skunkworks", "parentId": 2, "costCenter": "CC999", "hrPartnerId": 23})
	if made.status != 201 {
		t.Fatalf("create department: %d %v", made.status, made.body)
	}
	id := int64(made.body["id"].(float64))
	if got := r.hr.write("PUT", "/api/departments/2", map[string]any{"name": "Engineering", "parentId": id}); got.status != 422 || fieldOf(got, "parentId") == "" {
		t.Fatalf("department cycle: %d %v", got.status, got.body)
	}
	if got := r.hr.write("DELETE", "/api/departments/2", nil); got.status != 409 {
		t.Fatalf("deleting a department with people: %d", got.status)
	}
	if got := r.hr.write("DELETE", fmt.Sprintf("/api/departments/%d", id), nil); got.status != 204 {
		t.Fatalf("delete empty department: %d", got.status)
	}
	// Permissions.
	perms := r.employee.get("/api/roles")
	if perms.status != 200 || len(perms.body["permissions"].([]any)) != len(permissionTable) {
		t.Fatal("permissions endpoint")
	}
	me := r.manager.get("/api/me")
	if len(me.body["permissions"].([]any)) <= len(defaultGrants[roleEmployee]) {
		t.Fatal("a manager must have more permissions than an employee")
	}
}
