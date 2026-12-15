package main

import (
	"encoding/json"
	"net/url"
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

// Every seeded saved view stores only list parameters of section 6: the issue list accepts each
// view's query as it is stored (an old name such as open=1 is 422 since S9).
func TestSeedSavedViewsAreValidQueries(t *testing.T) {
	a := newApp(t, smallSeed.Issues)
	rows, err := a.store.db.Query(`SELECT v.name, v.json, u.email FROM saved_views v JOIN users u ON u.id=v.user`)
	if err != nil {
		t.Fatal(err)
	}
	type view struct{ name, raw, email string }
	var views []view
	for rows.Next() {
		var v view
		if err := rows.Scan(&v.name, &v.raw, &v.email); err != nil {
			t.Fatal(err)
		}
		views = append(views, v)
	}
	rows.Close()
	if len(views) < 3 {
		t.Fatalf("the seed has %d saved views, want 3 or more", len(views))
	}
	tokens := map[string]string{}
	for _, v := range views {
		var params map[string]string
		if err := json.Unmarshal([]byte(v.raw), &params); err != nil {
			t.Fatalf("view %q: %v", v.name, err)
		}
		q := url.Values{}
		for k, val := range params {
			q.Set(k, val)
		}
		token, ok := tokens[v.email]
		if !ok {
			for _, p := range demoPasswords {
				if p[0] == v.email {
					token = a.login(p[0], p[1])
				}
			}
			if token == "" {
				t.Fatalf("view %q belongs to %s, who cannot sign in", v.name, v.email)
			}
			tokens[v.email] = token
		}
		r := a.get(token, "/api/issues?"+q.Encode())
		if r.Status != 200 {
			t.Errorf("view %q (%s): status %d: %s", v.name, q.Encode(), r.Status, r.Raw)
		}
	}
}
