package main

import "testing"

func TestDeployImpact(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	w := x.get("viewer", "/api/deploys?sort=at&limit=200")
	expect(t, w, 200)
	page := asMap(t, w)
	items := page["items"].([]any)
	if len(items) == 0 {
		t.Fatal("no deploys")
	}
	var faulty map[string]any
	for _, it := range items {
		m := it.(map[string]any)
		if m["followedByFault"] == true && m["serviceKey"] == "shipping" {
			faulty = m
		}
	}
	if faulty == nil {
		t.Fatalf("no deploy of shipping followed by a fault in %d rows", len(items))
	}
	w = x.get("viewer", "/api/deploys/"+itoa(int(faulty["id"].(float64)))+"/impact")
	expect(t, w, 200)
	m := asMap(t, w)
	before, after := m["before"].(map[string]any), m["after"].(map[string]any)
	if before["minutes"].(float64) != 30 || after["minutes"].(float64) < 1 {
		t.Fatalf("windows: %v %v", before, after)
	}
	if after["p95"].(float64) <= before["p95"].(float64) {
		t.Fatalf("a fault followed the deploy but p95 did not rise: %v %v", before, after)
	}
	if after["errorRate"].(float64) <= before["errorRate"].(float64) {
		t.Fatalf("error rate did not rise: %v %v", before, after)
	}
	// The same record twice: the model is pure.
	again := asMap(t, x.get("viewer", "/api/deploys/"+itoa(int(faulty["id"].(float64)))+"/impact"))
	if again["after"].(map[string]any)["p95"] != after["p95"] {
		t.Fatal("impact is not repeatable")
	}
	expect(t, x.get("viewer", "/api/deploys/99999999/impact"), 404)
	// Filters: team and service narrow the feed; the status filter keeps rolled back ones.
	w = x.get("viewer", "/api/deploys?q=shipping&limit=200")
	expect(t, w, 200)
	for _, it := range asMap(t, w)["items"].([]any) {
		if it.(map[string]any)["serviceKey"] != "shipping" {
			t.Fatalf("search by service: %v", it)
		}
	}
	expect(t, x.get("viewer", "/api/deploys?sort=nope"), 422)
}
