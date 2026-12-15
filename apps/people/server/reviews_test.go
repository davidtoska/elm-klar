package main

import (
	"fmt"
	"testing"
)

func TestReviewsFlow(t *testing.T) {
	s, r := setup(t)
	selfID := myEmployeeID(t, r.employee)
	if got := r.employee.write("POST", "/api/reviews", map[string]any{"employeeId": selfID, "period": "2027-H1"}); got.status != 403 {
		t.Fatalf("employee wrote a review: %d", got.status)
	}
	if got := r.manager.write("POST", "/api/reviews", map[string]any{"employeeId": 1, "period": "2027-H1"}); got.status != 422 || fieldOf(got, "employeeId") == "" {
		t.Fatalf("review of a non-report: %d %v", got.status, got.body)
	}
	made := r.manager.write("POST", "/api/reviews", map[string]any{"employeeId": selfID, "period": "2027-H1", "rating": 0, "summary": ""})
	if made.status != 201 {
		t.Fatalf("create review: %d %v", made.status, made.body)
	}
	id := int64(made.body["id"].(float64))
	if dup := r.manager.write("POST", "/api/reviews", map[string]any{"employeeId": selfID, "period": "2027-H1"}); dup.status != 422 || fieldOf(dup, "period") == "" {
		t.Fatalf("duplicate period: %d", dup.status)
	}
	submitPath := fmt.Sprintf("/api/reviews/%d/submit", id)
	if early := r.manager.write("POST", submitPath, nil); early.status != 422 || fieldOf(early, "rating") == "" || fieldOf(early, "summary") == "" {
		t.Fatalf("early submit: %d %v", early.status, early.body)
	}
	// The subject cannot see a draft.
	for _, l := range items(r.employee.get("/api/reviews?pageSize=200")) {
		if l["id"].(float64) == float64(id) {
			t.Fatal("a draft review is visible to its subject")
		}
	}
	edited := r.manager.write("PUT", fmt.Sprintf("/api/reviews/%d", id), map[string]any{"rating": 4, "summary": "Consistent and careful work throughout the half year."})
	if edited.status != 200 || int(edited.body["rating"].(float64)) != 4 {
		t.Fatalf("edit draft: %d %v", edited.status, edited.body)
	}
	if got := r.manager.write("POST", submitPath, nil); got.status != 200 || got.body["status"] != "submitted" {
		t.Fatalf("submit: %d %v", got.status, got.body)
	}
	if got := r.manager.write("PUT", fmt.Sprintf("/api/reviews/%d", id), map[string]any{"rating": 1, "summary": "x"}); got.status != 409 {
		t.Fatalf("editing a submitted review: %d", got.status)
	}
	seen := false
	for _, l := range items(r.employee.get("/api/reviews?pageSize=200")) {
		seen = seen || l["id"].(float64) == float64(id)
	}
	if !seen {
		t.Fatal("the subject cannot see the submitted review")
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE entity='review' AND entity_id=?`, id); n != 3 {
		t.Fatalf("review audit rows: %d", n)
	}
}
