package main

import (
	"fmt"
	"testing"
)

// A write from an older version answers 409 with the record as it is now, so a page can go on from
// it: with the new version, the new value, and what this person may do.
func TestConflictCarriesTheCurrentRecord(t *testing.T) {
	_, ts := newTestServer(t, smallSeed.employees)
	as := func(who string) *client { return signIn(t, ts.URL, who+"@people.example", "people-"+who+"-1") }
	employee, hr, manager := as("employee"), as("hr"), as("manager")
	refused := func(c *client, method, path string, body any, key string) map[string]any {
		t.Helper()
		got := c.send(method, path, body, key)
		current, ok := got.body["current"].(map[string]any)
		if got.status != 409 || got.body["code"] != "conflict" || !ok {
			t.Fatalf("%s %s: %d %s", method, path, got.status, got.raw)
		}
		return current
	}
	saved := func(c *client, method, path string, body any, key string) map[string]any {
		t.Helper()
		got := c.send(method, path, body, key)
		if got.status >= 300 {
			t.Fatalf("%s %s: %d %s", method, path, got.status, got.raw)
		}
		return got.body
	}

	goal := goalsOf(t, employee.get("/api/goals"))[0]
	path := fmt.Sprintf("/api/goals/%.0f/updates", goal["id"])
	step := map[string]any{"progress": 45, "status": "open", "note": "First", "version": goal["version"]}
	saved(manager, "POST", path, step, "goal-1")
	if now := refused(employee, "POST", path, step, "goal-2"); now["progress"].(float64) != 45 || now["version"].(float64) != goal["version"].(float64)+1 || len(now["updates"].([]any)) == 0 {
		t.Fatalf("the goal: %v", now)
	}

	var draft map[string]any
	for _, f := range employee.get("/api/reviews/mine").body["mine"].([]any) {
		if m := f.(map[string]any); m["cycleName"] == "2027 goals check-in" {
			draft = m
		}
	}
	form := fmt.Sprintf("/api/review-forms/%.0f", draft["id"])
	version := employee.get(form).body["version"]
	text := map[string]any{"summary": "First", "competencies": []any{}, "version": version}
	saved(employee, "PUT", form, text, "form-1")
	if now := refused(employee, "PUT", form, text, "form-2"); now["summary"] != "First" || now["canEdit"] != true {
		t.Fatalf("the review form: %v", now)
	}

	cycle := map[string]any{"name": "Pilot", "periodFrom": "2027-01-01", "periodTo": "2027-06-30", "selfDue": "2027-07-10", "managerDue": "2027-07-20", "calibrationDue": "2027-07-30", "audience": ""}
	made := saved(hr, "POST", "/api/review-cycles", cycle, "cycle-0")
	cycle["version"], cycle["name"] = made["version"], "Pilot two"
	path = fmt.Sprintf("/api/review-cycles/%.0f", made["id"])
	saved(hr, "PUT", path, cycle, "cycle-1")
	if now := refused(hr, "PUT", path, cycle, "cycle-2"); now["name"] != "Pilot two" {
		t.Fatalf("the cycle: %v", now)
	}

	round := hr.get("/api/pay/rounds").body["items"].([]any)[0].(map[string]any)
	path = fmt.Sprintf("/api/pay/rounds/%.0f", round["id"])
	line := manager.get(path).body["lines"].([]any)[0].(map[string]any)
	rows := map[string]any{"rows": []any{map[string]any{"employeeId": line["employeeId"], "proposedMinor": line["proposedMinor"], "note": "First", "version": line["version"]}}}
	saved(manager, "PUT", path+"/lines", rows, "line-1")
	now := refused(hr, "PUT", path+"/lines", rows, "line-2")["rows"].([]any)
	if first := now[0].(map[string]any); len(now) != 1 || first["note"] != "First" || first["employeeId"] != line["employeeId"] {
		t.Fatalf("the lines of the round: %v", now)
	}
}
