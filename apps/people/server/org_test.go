package main

import (
	"fmt"
	"testing"
)

func treeOf(r reply) map[int64]map[string]any {
	out := map[int64]map[string]any{}
	for _, it := range items(r) {
		out[int64(it["id"].(float64))] = it
	}
	return out
}

func TestTreeCounts(t *testing.T) {
	_, r := setup(t)
	tree := r.employee.get("/api/departments/tree")
	if tree.status != 200 {
		t.Fatalf("tree: %d %v", tree.status, tree.body)
	}
	byID := treeOf(tree)
	root := items(tree)[0]
	if root["parentId"].(float64) != 0 {
		t.Fatalf("the tree starts with a root: %v", root)
	}
	var all float64
	for _, it := range items(tree) {
		if it["parentId"].(float64) == 0 {
			all += it["people"].(float64)
		}
		// A department's people are its own and everything below it.
		var below float64
		for _, c := range items(tree) {
			if c["parentId"] == it["id"] {
				below += c["people"].(float64)
			}
		}
		if it["people"].(float64) != it["direct"].(float64)+below {
			t.Fatalf("%v: people %v != direct %v + below %v", it["name"], it["people"], it["direct"], below)
		}
	}
	heads := r.employee.get("/api/employees?state=active,on_leave,leaving&pageSize=1")
	if len(byID) == 0 || all <= 0 || all > heads.body["total"].(float64)+5 {
		t.Fatalf("root people %v against the directory %v", all, heads.body["total"])
	}
}

func TestTreeAsOfFutureDate(t *testing.T) {
	_, r := setup(t)
	if got := r.employee.get("/api/departments/tree?asOf=nonsense"); got.status != 422 && got.status != 400 {
		t.Fatalf("bad asOf: %d", got.status)
	}
	now, later := r.employee.get("/api/departments/tree"), r.employee.get("/api/departments/tree?asOf=2027-01-02")
	if later.status != 200 || len(items(later)) != len(items(now)) {
		t.Fatalf("asOf tree: %d", later.status)
	}
	if later.body["asOf"] != "2027-01-02" {
		t.Fatalf("asOf echoed: %v", later.body["asOf"])
	}
}

func TestPlannedMoves(t *testing.T) {
	_, r := setup(t)
	none := r.employee.get("/api/org/planned")
	if none.status != 200 || len(items(none)) != 0 {
		t.Fatalf("no date, no moves: %v", none.body)
	}
	got := r.employee.get("/api/org/planned?asOf=2027-01-02")
	found := false
	for _, m := range items(got) {
		if m["number"] == "10010" {
			found = true
			if m["effectiveFrom"] != "2027-01-01" || m["oldTitle"] == m["newTitle"] {
				t.Fatalf("planned move of 10010: %v", m)
			}
		}
	}
	if !found {
		t.Fatalf("10010 is not among the planned moves: %v", got.body)
	}
	if before := r.employee.get("/api/org/planned?asOf=2026-12-05"); len(items(before)) >= len(items(got)) && len(items(got)) > 1 {
		t.Fatalf("a nearer date lists fewer moves: %d against %d", len(items(before)), len(items(got)))
	}
}

func TestMoveDepartmentNoCycle(t *testing.T) {
	_, r := setup(t)
	made := r.hr.write("POST", "/api/departments", map[string]any{"name": "Pod A", "parentId": 2, "hrPartnerId": 23})
	if made.status != 201 {
		t.Fatalf("create: %d %v", made.status, made.body)
	}
	child := int64(made.body["id"].(float64))
	if got := r.employee.write("POST", "/api/departments/2/move", map[string]any{"parentId": 3}); got.status != 403 {
		t.Fatalf("employee moved a department: %d", got.status)
	}
	if got := r.hr.write("POST", "/api/departments/2/move", map[string]any{"parentId": child}); got.status != 422 || fieldOf(got, "parentId") == "" {
		t.Fatalf("cycle: %d %v", got.status, got.body)
	}
	if got := r.hr.write("POST", "/api/departments/2/move", map[string]any{"parentId": 2}); got.status != 422 {
		t.Fatalf("below itself: %d", got.status)
	}
	if got := r.hr.write("POST", fmt.Sprintf("/api/departments/%d/move", child), map[string]any{"parentId": 3}); got.status != 200 || got.body["parentId"].(float64) != 3 {
		t.Fatalf("move: %d %v", got.status, got.body)
	}
	tree := treeOf(r.hr.get("/api/departments/tree"))
	if tree[child]["parentId"].(float64) != 3 {
		t.Fatalf("the tree shows the move: %v", tree[child])
	}
}

func TestCloseDepartmentNotEmpty(t *testing.T) {
	_, r := setup(t)
	got := r.hr.write("DELETE", "/api/departments/2", nil)
	if got.status != 409 || got.body["code"] != "notEmpty" || got.body["message"] == "" {
		t.Fatalf("closing a department with people: %d %v", got.status, got.body)
	}
	made := r.hr.write("POST", "/api/departments", map[string]any{"name": "Short lived", "hrPartnerId": 23})
	id := int64(made.body["id"].(float64))
	if got := r.hr.write("DELETE", fmt.Sprintf("/api/departments/%d", id), nil); got.status != 204 {
		t.Fatalf("closing an empty department: %d", got.status)
	}
	if got := r.hr.get(fmt.Sprintf("/api/departments/%d", id)); got.status != 404 {
		t.Fatalf("a closed department is gone from reads: %d", got.status)
	}
	if _, ok := treeOf(r.hr.get("/api/departments/tree"))[id]; ok {
		t.Fatal("a closed department is in the tree")
	}
}

func TestDepartmentNeedsHrPartner(t *testing.T) {
	_, r := setup(t)
	if got := r.hr.write("POST", "/api/departments", map[string]any{"name": "No partner"}); got.status != 422 || fieldOf(got, "hrPartnerId") == "" {
		t.Fatalf("create without an HR partner: %d %v", got.status, got.body)
	}
	if got := r.hr.write("PUT", "/api/departments/2", map[string]any{"name": "Engineering"}); got.status != 422 || fieldOf(got, "hrPartnerId") == "" {
		t.Fatalf("edit without an HR partner: %d %v", got.status, got.body)
	}
	one := r.hr.get("/api/departments/2")
	d := one.body["department"].(map[string]any)
	if got := r.hr.write("PUT", "/api/departments/2", map[string]any{"name": d["name"], "hrPartnerId": 23, "version": 99}); got.status != 409 {
		t.Fatalf("stale version: %d", got.status)
	}
	members := r.hr.get("/api/departments/2/members")
	if members.status != 200 || len(items(members)) == 0 {
		t.Fatalf("members: %d", members.status)
	}
}

func TestReportsCarryStatusBelowCountAndNoSuccessor(t *testing.T) {
	s, r := setup(t)
	var boss int64
	if err := s.db.QueryRow(`SELECT manager_id FROM employees WHERE id=21`).Scan(&boss); err != nil || boss == 0 {
		t.Fatalf("the leader has a manager: %d %v", boss, err)
	}
	entry := func() map[string]any {
		got := r.hr.get(jobPath(boss, "/reports"))
		for _, it := range items(got) {
			if int64(it["id"].(float64)) == 21 {
				return it
			}
		}
		t.Fatalf("21 is a report of %d: %v", boss, got.body)
		return nil
	}
	e := entry()
	if e["status"] != "active" || e["noSuccessor"] != false || e["belowCount"].(float64) < e["reportCount"].(float64) || e["reportCount"].(float64) != 8 {
		t.Fatalf("an ordinary leader: %v", e)
	}
	if _, err := s.db.Exec(`UPDATE employees SET termination_date='2026-12-05' WHERE id=21`); err != nil {
		t.Fatal(err)
	}
	if e := entry(); e["status"] != "leaving" || e["noSuccessor"] != true {
		t.Fatalf("a leaver whose reports get no new manager: %v", e)
	}
}
