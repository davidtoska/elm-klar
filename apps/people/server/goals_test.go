package main

import (
	"fmt"
	"testing"
)

func goalsOf(t *testing.T, r reply) []map[string]any {
	t.Helper()
	if r.status != 200 {
		t.Fatalf("goals: %d %s", r.status, r.raw)
	}
	out := []map[string]any{}
	for _, g := range r.body["items"].([]any) {
		out = append(out, g.(map[string]any))
	}
	return out
}

func TestGoalScopes(t *testing.T) {
	s, ts := newTestServer(t, smallSeed.employees)
	as := func(who string) *client { return signIn(t, ts.URL, who+"@people.example", "people-"+who+"-1") }
	mine := goalsOf(t, as("employee").get("/api/goals"))
	if len(mine) != 3 || mine[0]["employeeId"].(float64) != 20 {
		t.Fatalf("own goals: %v", mine)
	}
	id := int64(mine[0]["id"].(float64))
	path, list := fmt.Sprintf("/api/goals/%d", id), "/api/goals?employee=20"
	edit := map[string]any{"title": "A clearer title", "description": "", "dueDate": "2027-03-01", "version": 1}
	step := map[string]any{"progress": 50, "status": "open", "note": "Half way", "version": 1}

	// the manager (21), the director above (22) and HR read and write
	for i, who := range []string{"manager", "director", "hr", "admin"} {
		c := as(who)
		if n := len(goalsOf(t, c.get(list))); n != 3 {
			t.Fatalf("%s sees %d goals", who, n)
		}
		edit["version"], step["version"] = 1+2*i, 2+2*i
		if got := c.send("PUT", path, edit, fmt.Sprintf("edit-%s", who)); got.status != 200 {
			t.Fatalf("%s edits: %d %s", who, got.status, got.raw)
		}
		if got := c.send("POST", path+"/updates", step, fmt.Sprintf("step-%s", who)); got.status != 200 {
			t.Fatalf("%s updates: %d %s", who, got.status, got.raw)
		}
	}
	// a peer and payroll: the goal does not exist; the auditor works with no reviews at all
	for who, want := range map[string]int{"payroll": 404, "newhire": 404, "auditor": 403} {
		c := as(who)
		for _, got := range []reply{c.get(list), c.send("PUT", path, edit, "x-"+who), c.send("POST", path+"/updates", step, "y-"+who),
			c.send("POST", "/api/goals", map[string]any{"employeeId": 20, "title": "For her", "dueDate": "2027-03-01"}, "z-"+who)} {
			if got.status != want {
				t.Fatalf("%s: %d, want %d: %s", who, got.status, want, got.raw)
			}
		}
	}
	if n := count(s.db, `SELECT COUNT(*) FROM goals WHERE title='For her'`); n != 0 {
		t.Fatalf("a stranger added %d goals", n)
	}
}

func TestGoalUpdateWritesHistory(t *testing.T) {
	s, ts := newTestServer(t, smallSeed.employees)
	c := signIn(t, ts.URL, "employee@people.example", "people-employee-1")
	bad := c.send("POST", "/api/goals", map[string]any{"title": " ", "dueDate": "soon"}, "bad")
	if bad.status != 422 || fieldOf(bad, "title") == "" || fieldOf(bad, "dueDate") == "" {
		t.Fatalf("an empty goal: %d %s", bad.status, bad.raw)
	}
	if past := c.send("POST", "/api/goals", map[string]any{"title": "Late", "dueDate": "2020-01-01"}, "past"); past.status != 422 {
		t.Fatalf("a due date in the past: %d", past.status)
	}
	made := c.send("POST", "/api/goals", map[string]any{"title": "Learn SQL", "description": "Two courses", "dueDate": "2027-06-01"}, "new")
	if made.status != 201 || made.body["progress"].(float64) != 0 || made.body["status"] != "open" {
		t.Fatalf("new goal: %d %s", made.status, made.raw)
	}
	path := fmt.Sprintf("/api/goals/%d/updates", int64(made.body["id"].(float64)))
	if wrong := c.send("POST", path, map[string]any{"progress": 120, "status": "done", "version": 1}, "wrong"); wrong.status != 422 || fieldOf(wrong, "progress") == "" || fieldOf(wrong, "status") == "" {
		t.Fatalf("a wrong update: %d %s", wrong.status, wrong.raw)
	}
	if got := c.send("POST", path, map[string]any{"progress": 40, "status": "open", "note": "First course done", "version": 1}, "one"); got.status != 200 {
		t.Fatalf("update: %d %s", got.status, got.raw)
	}
	if stale := c.send("POST", path, map[string]any{"progress": 45, "status": "open", "version": 1}, "stale"); stale.status != 409 {
		t.Fatalf("a stale update: %d", stale.status)
	}
	done := c.send("POST", path, map[string]any{"progress": 80, "status": "achieved", "note": "", "version": 2}, "two")
	updates := done.body["updates"].([]any)
	if done.status != 200 || done.body["progress"].(float64) != 100 || done.body["status"] != "achieved" || len(updates) != 2 {
		t.Fatalf("achieved: %d %s", done.status, done.raw)
	}
	first := updates[1].(map[string]any)
	if first["note"] != "First course done" || first["progress"].(float64) != 40 || first["by"] != "Maja Lunde" {
		t.Fatalf("the history: %v", first)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE entity='goal'`); n != 3 {
		t.Fatalf("audit rows: %d", n)
	}
}
