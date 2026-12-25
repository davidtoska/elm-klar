package main

import (
	"fmt"
	"strings"
	"testing"
)

func commentOf(t *testing.T, r reply) CommentRow {
	t.Helper()
	var c CommentRow
	r.into(t, &c)
	return c
}

func TestOnlyAuthorEditsComment(t *testing.T) {
	a := newApp(t, 100)
	mia, ada := a.member(), a.admin()
	c := commentOf(t, a.send(mia, "POST", "/api/issues/1/comments", map[string]any{"body": "First"}))
	reply1 := commentOf(t, a.send(ada, "POST", "/api/issues/1/comments", map[string]any{"body": "Reply", "parent": c.ID}))
	if reply1.ParentID == nil || *reply1.ParentID != c.ID {
		t.Fatalf("reply: %+v", reply1)
	}
	expect(t, a.send(ada, "POST", "/api/issues/1/comments", map[string]any{"body": "Deep", "parent": reply1.ID}), 422)
	path := fmt.Sprintf("/api/comments/%d", c.ID)
	expect(t, a.send(ada, "PUT", path, map[string]any{"body": "Hijack", "version": 1}), 403)
	expect(t, a.send(mia, "PUT", path, map[string]any{"body": "Stale", "version": 9}), 409)
	e := commentOf(t, a.send(mia, "PUT", path, map[string]any{"body": "Edited", "version": 1}))
	if e.Body != "Edited" || e.Version != 2 || e.EditedAt == "" {
		t.Fatalf("edit: %+v", e)
	}
	expect(t, a.send(a.viewer(), "DELETE", path, nil), 403)
	n := a.count(`SELECT comment_count FROM issues WHERE id=1`)
	d := commentOf(t, a.send(ada, "DELETE", path, nil))
	if !d.Removed || d.Body != "" || a.count(`SELECT comment_count FROM issues WHERE id=1`) != n-1 {
		t.Fatalf("delete: %+v", d)
	}
}

func TestMentionNotifies(t *testing.T) {
	a := newApp(t, 100)
	before := a.count(`SELECT count(*) FROM notifications WHERE kind='mention'`)
	expect(t, a.send(a.member(), "POST", "/api/issues/1/comments", map[string]any{"body": "Please look, @ada.nilsen and @mia.dahl"}), 201)
	if got := a.count(`SELECT count(*) FROM notifications WHERE kind='mention'`); got != before+1 {
		t.Fatalf("mentions %d -> %d (the actor is not notified)", before, got)
	}
}

func TestActorIsNotNotified(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	a.send(mia, "PUT", "/api/issues/1/watch", nil)
	expect(t, a.send(mia, "POST", "/api/issues/1/comments", map[string]any{"body": "Mine @mia.dahl"}), 201)
	if a.count(`SELECT count(*) FROM notifications n JOIN users u ON u.id=n.user WHERE u.email='mia@northwind.test' AND n.actor=n.user`) != 0 {
		t.Fatal("the actor was notified")
	}
}

func TestKeyLinksOnlyVisibleIssues(t *testing.T) {
	a := newApp(t, 100)
	key := keyOf(a.store.db, 1)
	body := "See " + key + " and `" + key + "` and NOPE-99999"
	c := commentOf(t, a.send(a.member(), "POST", "/api/issues/1/comments", map[string]any{"body": body}))
	want := "[" + key + "](/issues/" + key + ")"
	if strings.Count(c.BodyLinked, want) != 1 || strings.Contains(c.BodyLinked, "[NOPE") {
		t.Fatalf("linked: %s", c.BodyLinked)
	}
	if c.Body != body {
		t.Fatal("raw body changed")
	}
}

func TestLinkRules(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	k := func(i int64) string { return keyOf(a.store.db, i) }
	expect(t, a.send(mia, "POST", "/api/issues/1/links", map[string]any{"kind": "relates", "target": k(1)}), 422)
	expect(t, a.send(mia, "POST", "/api/issues/1/links", map[string]any{"kind": "relates", "target": k(2)}), 201)
	expect(t, a.send(mia, "POST", "/api/issues/2/links", map[string]any{"kind": "relates", "target": k(1)}), 422)
	expect(t, a.send(mia, "POST", "/api/issues/1/links", map[string]any{"kind": "bogus", "target": k(3)}), 422)
	expect(t, a.send(a.viewer(), "POST", "/api/issues/1/links", map[string]any{"kind": "relates", "target": k(3)}), 403)
	var id int64
	_ = a.store.db.QueryRow(`SELECT id FROM issue_links WHERE kind='relates' AND source=1 AND target=2`).Scan(&id)
	expect(t, a.send(mia, "DELETE", fmt.Sprintf("/api/issues/1/links/%d", id), nil), 200)
}

// A relation is removed from either end, and the answer is the issue in the address: the page takes
// it as its content.
func TestRemovedLinkAnswersTheIssueInTheAddress(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	a.store.db.Exec(`DELETE FROM issue_links`)
	for _, kind := range []string{"blockedBy", "blocks", "relates", "duplicates"} {
		made := a.send(mia, "POST", "/api/issues/2/links", map[string]any{"kind": kind, "target": keyOf(a.store.db, 1)})
		expect(t, made, 201)
		var d IssueDetail
		made.into(t, &d)
		link := d.Links[0].ID
		// Neither the issue of another address nor a link of another issue.
		expect(t, a.send(mia, "DELETE", fmt.Sprintf("/api/issues/3/links/%d", link), nil), 404)
		gone := a.send(mia, "DELETE", fmt.Sprintf("/api/issues/2/links/%d", link), nil)
		expect(t, gone, 200)
		gone.into(t, &d)
		if d.ID != 2 || len(d.Links) != 0 {
			t.Fatalf("%s: the answer is issue %d with %d links", kind, d.ID, len(d.Links))
		}
	}
}

func TestBlocksCycleRefused(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	k := func(i int64) string { return keyOf(a.store.db, i) }
	expect(t, a.send(mia, "POST", "/api/issues/1/links", map[string]any{"kind": "blocks", "target": k(2)}), 201)
	expect(t, a.send(mia, "POST", "/api/issues/2/links", map[string]any{"kind": "blocks", "target": k(3)}), 201)
	r := a.send(mia, "POST", "/api/issues/3/links", map[string]any{"kind": "blocks", "target": k(1)})
	expect(t, r, 422)
	if !strings.Contains(string(r.Raw), k(1)) {
		t.Fatalf("cycle path missing: %s", r.Raw)
	}
}

func TestBlockedFlag(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	a.store.db.Exec(`DELETE FROM issue_links WHERE target=2`)
	expect(t, a.send(mia, "POST", "/api/issues/2/links", map[string]any{"kind": "blockedBy", "target": keyOf(a.store.db, 1)}), 201)
	var cat string
	_ = a.store.db.QueryRow(`SELECT w.category FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.id=1`).Scan(&cat)
	var d IssueDetail
	a.get(mia, "/api/issues/2").into(t, &d)
	if d.Blocked != (cat != "done") || len(d.Links) == 0 || d.Links[0].Outgoing {
		t.Fatalf("blocked %v with blocker category %s, links %+v", d.Blocked, cat, d.Links)
	}
}

func TestHiddenLinkEnd(t *testing.T) {
	a := newApp(t, 100)
	var hidden int64
	if err := a.store.db.QueryRow(`SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE p.visibility='private' AND i.deleted_at='' LIMIT 1`).Scan(&hidden); err != nil {
		t.Skip("no private project in this seed")
	}
	gus := a.login("gus@fjordbank.test", "tracker-guest-1")
	var own int64
	for id := int64(1); id < 100 && own == 0; id++ {
		if a.get(gus, fmt.Sprintf("/api/issues/%d", id)).Status == 200 {
			own = id
		}
	}
	if own == 0 {
		t.Skip("guest sees nothing")
	}
	a.store.db.Exec(`INSERT INTO issue_links(source,target,kind,created_by,created_at) VALUES(?,?,'relates',1,'2026-01-01T00:00:00Z')`, own, hidden)
	var d IssueDetail
	a.get(gus, fmt.Sprintf("/api/issues/%d", own)).into(t, &d)
	found := false
	for _, l := range d.Links {
		if l.Hidden {
			found = true
			if l.Key != "" || l.Title != "" || l.OtherID != 0 {
				t.Fatalf("hidden end leaks: %+v", l)
			}
		}
	}
	if !found {
		t.Fatalf("no hidden end in %+v", d.Links)
	}
}

func TestDuplicateClosesAndMovesWatchers(t *testing.T) {
	a := newApp(t, 100)
	ada := a.admin()
	a.store.db.Exec(`DELETE FROM watchers WHERE issue IN (2,3)`)
	a.store.db.Exec(`INSERT INTO watchers(issue,user) VALUES(2,1)`)
	expect(t, a.send(ada, "POST", "/api/issues/2/links", map[string]any{"kind": "duplicates", "target": keyOf(a.store.db, 3)}), 201)
	var res string
	_ = a.store.db.QueryRow(`SELECT resolution FROM issues WHERE id=2`).Scan(&res)
	if res != "duplicate" || a.count(`SELECT count(*) FROM watchers WHERE issue=3 AND user=1`) != 1 {
		t.Fatalf("resolution %q", res)
	}
}

func TestTriageActions(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	for _, id := range []int{4, 5, 6} {
		a.store.db.Exec(`UPDATE issues SET triaged_at='' WHERE id=?`, id)
	}
	untriaged := func(id int) bool {
		var d IssueDetail
		r := a.get(mia, fmt.Sprintf("/api/issues/%d", id))
		expect(t, r, 200)
		r.into(t, &d)
		return d.Untriaged
	}
	if !untriaged(4) || !untriaged(5) || !untriaged(6) {
		t.Fatal("issues with no triage stamp must answer untriaged: true")
	}
	expect(t, a.send(mia, "POST", "/api/issues/4/triage", map[string]any{"action": "accept"}), 200)
	if untriaged(4) || !untriaged(5) {
		t.Fatal("accepting issue 4 must clear its untriaged flag and leave issue 5 alone")
	}
	expect(t, a.send(mia, "POST", "/api/issues/4/triage", map[string]any{"action": "accept"}), 409)
	expect(t, a.send(mia, "POST", "/api/issues/5/triage", map[string]any{"action": "decline"}), 422)
	expect(t, a.send(mia, "POST", "/api/issues/5/triage", map[string]any{"action": "decline", "comment": "Out of scope"}), 200)
	var res string
	_ = a.store.db.QueryRow(`SELECT resolution FROM issues WHERE id=5`).Scan(&res)
	if res != "wontfix" {
		t.Fatalf("decline resolution %q", res)
	}
	expect(t, a.send(mia, "POST", "/api/issues/6/triage", map[string]any{"action": "duplicate", "of": keyOf(a.store.db, 1)}), 200)
	_ = a.store.db.QueryRow(`SELECT resolution FROM issues WHERE id=6`).Scan(&res)
	if res != "duplicate" || a.count(`SELECT count(*) FROM issues WHERE id IN (4,5,6) AND triaged_at=''`) != 0 {
		t.Fatalf("duplicate resolution %q", res)
	}
	if untriaged(5) || untriaged(6) {
		t.Fatal("decline and duplicate must clear the untriaged flag")
	}
}

func TestBlockerClosedNotifies(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	a.store.db.Exec(`DELETE FROM issue_links WHERE source IN (1,2) OR target IN (1,2)`)
	a.store.db.Exec(`DELETE FROM watchers WHERE issue=2`)
	a.store.db.Exec(`INSERT INTO watchers(issue,user) VALUES(2,1)`)
	a.store.db.Exec(`INSERT INTO issue_links(source,target,kind,created_by,created_at) VALUES(1,2,'blocks',1,'2026-01-01T00:00:00Z')`)
	a.store.db.Exec(`UPDATE issues SET status=(SELECT key FROM workflow_statuses WHERE project=issues.project AND category='todo' LIMIT 1), closed_at='', resolution='' WHERE id=1`)
	var done string
	_ = a.store.db.QueryRow(`SELECT w.key FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.category='done' WHERE i.id=1 LIMIT 1`).Scan(&done)
	before := a.count(`SELECT count(*) FROM notifications WHERE kind='blocker' AND issue=2`)
	expect(t, a.send(mia, "PATCH", "/api/issues/1", map[string]any{"set": map[string]any{"status": done}, "version": a.count(`SELECT version FROM issues WHERE id=1`)}), 200)
	if a.count(`SELECT count(*) FROM notifications WHERE kind='blocker' AND issue=2`) != before+1 {
		t.Fatal("watcher of the blocked issue was not told")
	}
}
