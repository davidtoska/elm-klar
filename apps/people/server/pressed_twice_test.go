package main

import (
	"fmt"
	"testing"
)

// The page gives every press that sets a state a key of its own (Klar.Api.writeAnew), so a press repeated
// after a lost answer runs the handler again. It finds things as it wants them: it is answered as the first,
// writes nothing in the log, and raises no version that somebody else has read.
func TestAPressRepeatedAfterALostAnswerIsNoSecondChange(t *testing.T) {
	s, r := setup(t)
	me := myEmployeeID(t, r.employee)
	var dept, top int64
	if err := s.db.QueryRow(`SELECT id FROM departments WHERE parent_id IS NOT NULL AND id NOT IN (SELECT parent_id FROM departments WHERE parent_id IS NOT NULL) LIMIT 1`).Scan(&dept); err != nil {
		t.Fatal(err)
	}
	if err := s.db.QueryRow(`SELECT id FROM departments WHERE id<>? AND id<>(SELECT parent_id FROM departments WHERE id=?) LIMIT 1`, dept, dept).Scan(&top); err != nil {
		t.Fatal(err)
	}
	// a shared view is seen by everybody, and which one is the default is each person's own
	view := func(name string, isDefault bool) map[string]any {
		return map[string]any{"v": 1, "name": name, "rule": nil, "note": "", "default": isDefault, "shared": false, "key": nil, "locked": false}
	}
	locked := items(r.employee.get("/api/saved-views?list=directory"))
	for i := range locked {
		locked[i]["default"] = i == 0
	}
	if len(locked) == 0 {
		t.Fatal("no shared view in the seed")
	}
	version := func(table, where string, args ...any) int {
		return count(s.db, `SELECT COALESCE(SUM(version),0) FROM `+table+` WHERE `+where, args...)
	}
	for _, c := range []struct {
		name         string
		by           *client
		method, path string
		body         any
	}{
		{"move a department", r.hr, "POST", fmt.Sprintf("/api/departments/%d/move", dept), map[string]any{"parentId": top}},
		{"move a department to the top", r.hr, "POST", fmt.Sprintf("/api/departments/%d/move", dept), map[string]any{"parentId": 0}},
		{"acknowledge a result", r.employee, "POST", fmt.Sprintf("/api/review-results/3/%d/acknowledge", me), nil},
		{"grant", r.as("admin"), "PUT", "/api/roles/grants", map[string]any{"changes": []grantChange{{"manager", "audit.view", true}, {"employee", "audit.view", true}}}},
		{"revoke", r.as("admin"), "PUT", "/api/roles/grants", map[string]any{"changes": []grantChange{{"manager", "audit.view", false}, {"employee", "audit.view", false}}}},
		{"save two views", r.employee, "PUT", "/api/saved-views?list=directory", []any{view("One", false), view("Two", true)}},
		{"the other order", r.employee, "PUT", "/api/saved-views?list=directory", []any{view("Two", true), view("One", false)}},
		{"another default", r.employee, "PUT", "/api/saved-views?list=directory", []any{view("Two", false), view("One", true)}},
		{"a shared view as the default", r.employee, "PUT", "/api/saved-views?list=directory", []any{locked[0], view("One", false)}},
		{"no default", r.employee, "PUT", "/api/saved-views?list=directory", []any{view("One", false)}},
		{"no view", r.employee, "PUT", "/api/saved-views?list=directory", []any{}},
	} {
		versions := func() [2]int {
			return [2]int{version("departments", "1=1"), version("review_results", "1=1")}
		}
		before := count(s.db, `SELECT COUNT(*) FROM klar_audit`)
		first := c.by.write(c.method, c.path, c.body)
		if first.status != 200 {
			t.Fatalf("%s: %d %s", c.name, first.status, first.raw)
		}
		once, seen := count(s.db, `SELECT COUNT(*) FROM klar_audit`), versions()
		if once != before+1 {
			t.Errorf("%s: the first press wrote %d rows in the log", c.name, once-before)
		}
		again := c.by.write(c.method, c.path, c.body)
		if again.status != 200 || string(again.raw) != string(first.raw) {
			t.Errorf("%s again: %d %s, the first time %s", c.name, again.status, again.raw, first.raw)
		}
		if n := count(s.db, `SELECT COUNT(*) FROM klar_audit`); n != once {
			t.Errorf("%s again: %d more rows in the log", c.name, n-once)
		}
		if v := versions(); v != seen {
			t.Errorf("%s again: the versions went from %v to %v", c.name, seen, v)
		}
	}
}

// Only the cells that were different are told in the log.
func TestTheLogTellsTheGrantsThatChanged(t *testing.T) {
	s, r := setup(t)
	admin := r.as("admin")
	body := map[string]any{"changes": []grantChange{{"manager", "directory.view", true}, {"manager", "audit.view", true}}}
	if got := admin.write("PUT", "/api/roles/grants", body); got.status != 200 {
		t.Fatalf("grant: %d %s", got.status, got.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='roles.grants' AND summary='Changed 1 role permissions'`); n != 1 {
		t.Error("the log counts a cell that was as it is")
	}
}
