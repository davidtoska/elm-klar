package main

import (
	"testing"
)

func TestViewsOwnAndShared(t *testing.T) {
	a := newApp(t, 100)
	token := a.lead()
	// Sharing needs view.share: a member may save a view for themselves, not share it.
	expect(t, a.send(a.member(), "POST", "/api/saved-views", map[string]any{"name": "Theirs", "filters": map[string]any{}, "shared": true}), 422)
	expect(t, a.send(token, "POST", "/api/saved-views", map[string]any{"name": "Mine", "filters": map[string]any{"status": "todo"}, "shared": true}), 201)
	expect(t, a.send(token, "POST", "/api/saved-views", map[string]any{"name": "Mine", "filters": map[string]any{}}), 422)
	var views struct{ Items []SavedView }
	a.get(a.viewer(), "/api/saved-views").into(t, &views)
	found := false
	for _, v := range views.Items {
		found = found || v.Name == "Mine"
	}
	if !found {
		t.Fatal("a shared view must be visible to others")
	}
}
