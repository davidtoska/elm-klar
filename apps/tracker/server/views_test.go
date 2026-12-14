package main

import (
	"testing"
)

func TestViewsOwnAndShared(t *testing.T) {
	a := newApp(t, 100)
	token := a.member()
	expect(t, a.send(token, "POST", "/api/v1/saved-views", map[string]any{"name": "Mine", "filters": map[string]any{"status": "todo"}, "shared": true}), 201)
	expect(t, a.send(token, "POST", "/api/v1/saved-views", map[string]any{"name": "Mine", "filters": map[string]any{}}), 422)
	var views struct{ Items []SavedView }
	a.get(a.viewer(), "/api/v1/saved-views").into(t, &views)
	found := false
	for _, v := range views.Items {
		found = found || v.Name == "Mine"
	}
	if !found {
		t.Fatal("a shared view must be visible to others")
	}
}
