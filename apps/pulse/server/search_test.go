package main

import (
	"fmt"
	"testing"
)

// TestSearchRespectsRole: the viewer gets services and incidents but no alert rules; an engineer gets all three, ten at most each.
func TestSearchRespectsRole(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("engineer", "payments", "sev2")
	var viewer, engineer searchAnswer
	w := x.get("viewer", "/api/search?q=payments")
	expect(t, w, 200)
	decodeBody(t, w, &viewer)
	if viewer.Rules != nil {
		t.Fatalf("the viewer sees rules: %s", w.Body.String())
	}
	if viewer.Services == nil || len(*viewer.Services) == 0 || viewer.Incidents == nil {
		t.Fatalf("the viewer misses services or incidents: %s", w.Body.String())
	}
	w = x.get("engineer", "/api/search?q=payments")
	expect(t, w, 200)
	decodeBody(t, w, &engineer)
	if engineer.Rules == nil || len(*engineer.Rules) == 0 {
		t.Fatalf("the engineer gets no rules: %s", w.Body.String())
	}
	for _, list := range []*[]searchHit{engineer.Services, engineer.Incidents, engineer.Rules} {
		if len(*list) > searchLimit {
			t.Fatalf("more than %d hits", searchLimit)
		}
	}
	// a number finds the incident
	var byNumber searchAnswer
	decodeBody(t, x.get("viewer", fmt.Sprintf("/api/search?q=INC-%d", n)), &byNumber)
	found := false
	for _, h := range *byNumber.Incidents {
		found = found || h.Key == fmt.Sprint(n)
	}
	if !found {
		t.Fatalf("INC-%d is not found by its number", n)
	}
	expect(t, x.do(req{method: "GET", path: "/api/search?q=payments"}), 401)
}
