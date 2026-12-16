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
