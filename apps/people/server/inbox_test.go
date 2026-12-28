package main

import (
	"fmt"
	"testing"
)

// Tests of S11a: the Inbox and the saved views of the leave list.

func TestInboxHoldsWhatWaitsForMe(t *testing.T) {
	_, r := majaSetup(t)
	id := requestAs(t, r.employee, "vacation", fiveDays, fiveDaysEnd, nil)
	got := r.manager.get("/api/inbox")
	if got.status != 200 || got.body["total"].(float64) < 1 {
		t.Fatalf("manager inbox: %d %s", got.status, got.raw)
	}
	found := false
	for _, it := range got.body["items"].([]any) {
		m := it.(map[string]any)
		if int64(m["id"].(float64)) == id && m["kind"] == "leave" && m["questionAsked"] == false {
			// The line carries the approval flow the request page draws.
			if steps, _ := m["steps"].([]any); len(steps) == 0 || m["flow"] == "" {
				t.Fatalf("the item has no approval flow: %v", m)
			}
			found = true
		}
	}
	if !found {
		t.Fatalf("the request is not in the inbox: %s", got.raw)
	}
	if mine := r.employee.get("/api/inbox"); mine.body["total"].(float64) != 0 {
		t.Fatalf("the requester's inbox is not empty: %s", mine.raw)
	}
	r.manager.write("POST", fmt.Sprintf("/api/leave/requests/%d/comments", id), map[string]any{"body": "Can it wait?"})
	again := r.manager.get("/api/inbox")
	for _, it := range again.body["items"].([]any) {
		m := it.(map[string]any)
		if int64(m["id"].(float64)) == id && (m["questionAsked"] != true || m["summary"].(string)[:8] != "Question") {
			t.Fatalf("the question is not on the line: %v", m)
		}
	}
	decide(r.manager, id, true, "")
	after := r.manager.get("/api/inbox")
	if after.body["total"].(float64) != got.body["total"].(float64)-1 {
		t.Fatalf("a decided request stays: %s", after.raw)
	}
}

// The default of a locked shared view is the person's own: it is kept for them and not for
// anyone else, and an own default replaces it.
func TestSharedViewDefaultIsPerUser(t *testing.T) {
	_, r := setup(t)
	items := r.employee.get("/api/saved-views?list=leave").body["items"].([]any)
	first := items[1].(map[string]any)
	first["default"] = true
	put := r.employee.write("PUT", "/api/saved-views?list=leave", items)
	if put.status != 200 {
		t.Fatalf("%d %s", put.status, put.raw)
	}
	for _, it := range r.employee.get("/api/saved-views?list=leave").body["items"].([]any) {
		v := it.(map[string]any)
		if (v["name"] == first["name"]) != (v["default"] == true) {
			t.Fatalf("only the chosen view is the default: %v", v)
		}
	}
	for _, it := range r.manager.get("/api/saved-views?list=leave").body["items"].([]any) {
		if it.(map[string]any)["default"] == true {
			t.Fatalf("another person's default leaks: %v", it)
		}
	}
	cleared := r.employee.get("/api/saved-views?list=leave").body["items"].([]any)
	for _, it := range cleared {
		it.(map[string]any)["default"] = false
	}
	r.employee.write("PUT", "/api/saved-views?list=leave", cleared)
	for _, it := range r.employee.get("/api/saved-views?list=leave").body["items"].([]any) {
		if it.(map[string]any)["default"] == true {
			t.Fatalf("a cleared default stays: %v", it)
		}
	}
}

// A save by HR writes the shared views again; the one another person made their default is still theirs,
// also under a new name, and a view that is gone is nobody's default when its number is used again.
func TestASaveKeepsTheDefaultsOfOthers(t *testing.T) {
	_, r := setup(t)
	views := func(c *client) []any { return c.get("/api/saved-views?list=leave").body["items"].([]any) }
	chosen := func(c *client) string {
		for _, it := range views(c) {
			if v := it.(map[string]any); v["default"] == true {
				return v["name"].(string)
			}
		}
		return ""
	}
	save := func(c *client, items []any) {
		t.Helper()
		if put := c.write("PUT", "/api/saved-views?list=leave", items); put.status != 200 {
			t.Fatalf("save: %d %s", put.status, put.raw)
		}
	}
	items := views(r.employee)
	last := items[len(items)-1].(map[string]any)
	last["default"] = true
	save(r.employee, items)
	want := last["name"].(string)

	hr := views(r.hr)
	hr[0], hr[2] = hr[2], hr[0]
	save(r.hr, hr)
	if got := chosen(r.employee); got != want {
		t.Fatalf("after a save by HR the default is %q, want %q", got, want)
	}
	hr = views(r.hr)
	for _, it := range hr {
		if v := it.(map[string]any); v["name"] == want {
			v["name"] = "Turned down"
		}
	}
	save(r.hr, hr)
	if got := chosen(r.employee); got != "Turned down" {
		t.Fatalf("after a new name the default is %q", got)
	}
	left := []any{}
	for _, it := range views(r.hr) {
		if it.(map[string]any)["name"] != "Turned down" {
			left = append(left, it)
		}
	}
	save(r.hr, left)
	save(r.hr, append(views(r.hr), map[string]any{"v": 1, "name": "Another", "rule": last["rule"], "shared": true}))
	if got := chosen(r.employee); got != "" {
		t.Fatalf("a view that is gone left the default %q", got)
	}
}

func TestSavedViews(t *testing.T) {
	_, r := setup(t)
	got := r.employee.get("/api/saved-views?list=leave")
	items := got.body["items"].([]any)
	if got.status != 200 || len(items) != 3 {
		t.Fatalf("seeded views: %d %s", got.status, got.raw)
	}
	if items[0].(map[string]any)["locked"] != true {
		t.Fatalf("a shared view is locked for others: %s", got.raw)
	}
	own := map[string]any{"v": 1, "name": "My pending", "rule": map[string]any{"type": "group", "combinator": "all", "not": false, "children": []any{}}, "shared": false, "default": false}
	put := r.employee.write("PUT", "/api/saved-views?list=leave", append(items, own))
	if put.status != 200 || len(put.body["items"].([]any)) != 4 {
		t.Fatalf("save: %d %s", put.status, put.raw)
	}
	if other := r.manager.get("/api/saved-views?list=leave"); len(other.body["items"].([]any)) != 3 {
		t.Fatalf("a private view leaks: %s", other.raw)
	}
	shared := map[string]any{"v": 1, "name": "Team", "rule": own["rule"], "shared": true}
	if got := r.employee.write("PUT", "/api/saved-views?list=leave", []any{shared}); got.status != 403 {
		t.Fatalf("a shared view needs org.manage: %d", got.status)
	}
	if got := r.hr.write("PUT", "/api/saved-views?list=leave", append(r.hr.get("/api/saved-views?list=leave").body["items"].([]any), shared)); got.status != 200 {
		t.Fatalf("hr shares a view: %d %s", got.status, got.raw)
	}
	if other := r.employee.get("/api/saved-views?list=leave"); len(other.body["items"].([]any)) != 5 {
		t.Fatalf("the shared view reaches others: %s", other.raw)
	}
	if got := r.employee.write("PUT", "/api/saved-views?list=nope", []any{}); got.status != 422 {
		t.Fatalf("unknown list: %d", got.status)
	}
	dup := []any{own, own}
	if got := r.employee.write("PUT", "/api/saved-views?list=leave", dup); got.status != 422 {
		t.Fatalf("duplicate names: %d", got.status)
	}
}
