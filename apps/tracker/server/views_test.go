package main

import (
	"encoding/json"
	"fmt"
	"net/url"
	"testing"
)

func TestViewsOwnAndShared(t *testing.T) {
	a := newApp(t, 100)
	lead := a.lead()
	// Sharing needs view.share: a member may save a view for themselves, not share it.
	expect(t, a.send(a.member(), "POST", "/api/views", map[string]any{"name": "Theirs", "json": map[string]any{}, "shared": true}), 422)
	expect(t, a.send(lead, "POST", "/api/views", map[string]any{"name": "Mine", "json": map[string]any{"status": "todo"}, "shared": true}), 201)
	expect(t, a.send(lead, "POST", "/api/views", map[string]any{"name": "mine", "json": map[string]any{}}), 422)
	expect(t, a.send(lead, "POST", "/api/views", map[string]any{"name": "Bad scope", "scope": "x", "json": map[string]any{}}), 422)
	expect(t, a.send(lead, "POST", "/api/views", map[string]any{"name": "Not an object", "json": []int{1}}), 422)
	var second SavedView
	a.send(lead, "POST", "/api/views", map[string]any{"name": "Mine too", "scope": "my", "json": map[string]any{}}).into(t, &second)
	if second.Scope != "my" || second.Position != 1 || second.Version != 1 {
		t.Fatalf("second view: scope %q position %d version %d", second.Scope, second.Position, second.Version)
	}
	var views struct{ Items []SavedView }
	a.get(a.viewer(), "/api/views?scope=issues").into(t, &views)
	found := false
	for _, v := range views.Items {
		found = found || v.Name == "Mine"
		if v.Name == "Mine too" {
			t.Fatal("the scope filter must leave out the my-scope view")
		}
	}
	if !found {
		t.Fatal("a shared view must be visible to others")
	}
	expect(t, a.get(a.viewer(), "/api/views?scope=bogus"), 422)
}

// A shared view is listed for others with its owner and is locked for them: they cannot rename,
// unshare or delete it (403); an unshared view is not there at all (404). The owner renames with
// the version; a stale version is 409. Reordering sets the positions of one's own views.
func TestViewsLockedForOthers(t *testing.T) {
	a := newApp(t, 100)
	lead, member, admin := a.lead(), a.member(), a.admin()
	var shared, private SavedView
	a.send(lead, "POST", "/api/views", map[string]any{"name": "Shared of the lead", "json": map[string]any{"type": "bug"}, "shared": true}).into(t, &shared)
	a.send(lead, "POST", "/api/views", map[string]any{"name": "Private of the lead", "json": map[string]any{}}).into(t, &private)
	path := func(v SavedView) string { return fmt.Sprintf("/api/views/%d", v.ID) }
	var listed struct{ Items []SavedView }
	a.get(member, "/api/views").into(t, &listed)
	seen := false
	for _, v := range listed.Items {
		seen = seen || (v.ID == shared.ID && v.OwnerName != "")
		if v.ID == private.ID {
			t.Fatal("a private view must not be listed for others")
		}
	}
	if !seen {
		t.Fatal("the shared view is not listed for a member")
	}
	expect(t, a.send(member, "PUT", path(shared), map[string]any{"version": 1, "name": "Taken"}), 403)
	expect(t, a.send(member, "PUT", path(shared), map[string]any{"version": 1, "shared": false}), 403)
	expect(t, a.send(member, "DELETE", path(shared), nil), 403)
	expect(t, a.send(member, "PUT", path(private), map[string]any{"version": 1, "name": "Taken"}), 404)
	expect(t, a.send(member, "DELETE", path(private), nil), 404)
	// The owner renames; the version moves; a second save from the old version is a conflict.
	expect(t, a.send(lead, "PUT", path(shared), map[string]any{"version": 1, "name": "Bugs for all"}), 200)
	a.get(lead, "/api/views").into(t, &listed)
	var renamed SavedView
	for _, v := range listed.Items {
		if v.ID == shared.ID {
			renamed = v
		}
	}
	if renamed.Name != "Bugs for all" || renamed.Version != 2 {
		t.Fatalf("renamed view: %q v%d", renamed.Name, renamed.Version)
	}
	expect(t, a.send(lead, "PUT", path(shared), map[string]any{"version": 1, "name": "Late"}), 409)
	// Reordering is for one's own views only.
	expect(t, a.send(lead, "PUT", "/api/views/order", map[string]any{"ids": []int64{private.ID, shared.ID}}), 200)
	expect(t, a.send(member, "PUT", "/api/views/order", map[string]any{"ids": []int64{shared.ID}}), 422)
	a.get(lead, "/api/views").into(t, &listed)
	order := map[int64]int{}
	for _, v := range listed.Items {
		order[v.ID] = v.Position
	}
	if order[private.ID] != 0 || order[shared.ID] != 1 {
		t.Fatalf("positions after reorder: %v", order)
	}
	// An admin may delete anyone's view.
	expect(t, a.send(admin, "DELETE", path(shared), nil), 200)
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
