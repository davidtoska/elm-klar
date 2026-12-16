package main

import (
	"fmt"
	"testing"
	"time"
)

// newIssue creates an issue in the project with the given id as the token's person.
func (a *app) newIssue(token string, project int64, extra map[string]any) IssueDetail {
	a.t.Helper()
	body := map[string]any{"projectId": project, "title": "Patched issue"}
	for k, v := range extra {
		body[k] = v
	}
	r := a.send(token, "POST", "/api/issues", body)
	expect(a.t, r, 201)
	var d IssueDetail
	r.into(a.t, &d)
	return d
}

func (a *app) patch(token string, id int64, version int, set map[string]any) reply {
	return a.send(token, "PATCH", fmt.Sprintf("/api/issues/%d", id), map[string]any{"version": version, "set": set})
}

// detailOf reads the detail answer of a PATCH.
func detailOf(t *testing.T, r reply) patchAnswer {
	t.Helper()
	var d IssueDetail
	r.into(t, &d)
	var m struct {
		Merged []string `json:"merged"`
	}
	r.into(t, &m)
	return patchAnswer{&d, m.Merged}
}

func (a *app) projectID(key string) int64 {
	var id int64
	if err := a.store.db.QueryRow(`SELECT id FROM projects WHERE key=?`, key).Scan(&id); err != nil {
		a.t.Fatal(err)
	}
	return id
}

// walk moves an issue through statuses one PATCH at a time and returns the last answer.
func (a *app) walk(token string, d IssueDetail, statuses ...string) patchAnswer {
	a.t.Helper()
	var last patchAnswer
	version := d.Version
	for _, st := range statuses {
		r := a.patch(token, d.ID, version, map[string]any{"status": st})
		expect(a.t, r, 200)
		last = detailOf(a.t, r)
		version = last.Version
	}
	return last
}

func TestPatchMergesDisjointFields(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	ola := a.login("ola@northwind.test", "tracker-member-2")
	d := a.newIssue(mia, a.projectID("WEB"), nil)
	// Ola changes the priority from the version both read; Mia then edits the title from that same version.
	r := a.patch(ola, d.ID, 1, map[string]any{"priority": "urgent"})
	expect(t, r, 200)
	r = a.patch(mia, d.ID, 1, map[string]any{"title": "Mia's title"})
	expect(t, r, 200)
	got := detailOf(t, r)
	if got.Title != "Mia's title" || got.Priority != "urgent" || got.Version != 3 {
		t.Fatalf("merged record: %+v", got.IssueDetail.IssueRow)
	}
	if len(got.Merged) != 1 || got.Merged[0] != "priority" {
		t.Fatalf("merged fields: %v", got.Merged)
	}
}

func TestPatchConflictsOnSameField(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	ola := a.login("ola@northwind.test", "tracker-member-2")
	d := a.newIssue(mia, a.projectID("WEB"), nil)
	expect(t, a.patch(ola, d.ID, 1, map[string]any{"description": "Ola's text"}), 200)
	r := a.patch(mia, d.ID, 1, map[string]any{"description": "Mia's text"})
	expect(t, r, 409)
	var p problemBody
	r.into(t, &p)
	if p.Code != "conflict" || p.Current == nil || len(p.ChangedFields) != 1 || p.ChangedFields[0] != "description" {
		t.Fatalf("conflict body: %s", r.Raw)
	}
	if a.count(`SELECT count(*) FROM issues WHERE id=? AND description='Ola''s text'`, d.ID) != 1 {
		t.Fatal("the refused change was written")
	}
	// A version from the future and a body with both set and undo are refused too.
	expect(t, a.patch(mia, d.ID, 9, map[string]any{"title": "x"}), 409)
	expect(t, a.send(mia, "PATCH", fmt.Sprintf("/api/issues/%d", d.ID), map[string]any{"version": 2, "set": map[string]any{"title": "x"}, "undo": 1}), 422)
}

func TestStrictTransitionRefused(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	d := a.newIssue(mia, a.projectID("WEB"), nil)
	if d.Status != "backlog" || d.WorkflowMode != "strict" || len(d.Transitions) == 0 {
		t.Fatalf("WEB is strict and starts in backlog: %s %s %d", d.Status, d.WorkflowMode, len(d.Transitions))
	}
	r := a.patch(mia, d.ID, 1, map[string]any{"status": "done"})
	expect(t, r, 409)
	var p problemBody
	r.into(t, &p)
	if p.Code != "transitionNotAllowed" || p.Fields["status"] == "" {
		t.Fatalf("body: %s", r.Raw)
	}
	if a.count(`SELECT count(*) FROM issues WHERE id=? AND status='backlog' AND version=1`, d.ID) != 1 {
		t.Fatal("a refused move changed the issue")
	}
	expect(t, a.patch(mia, d.ID, 1, map[string]any{"status": "todo"}), 200)
}

func TestFreeWorkflowAllowsAny(t *testing.T) {
	a := newApp(t, 100)
	admin := a.admin()
	d := a.newIssue(admin, a.projectID("LAB"), nil)
	if d.WorkflowMode != "free" {
		t.Fatalf("LAB is free, got %s", d.WorkflowMode)
	}
	got := a.walk(admin, d, "done", "todo", "in_progress")
	if got.Status != "in_progress" || got.Version != 4 {
		t.Fatalf("free moves: %s v%d", got.Status, got.Version)
	}
}

func TestDoneSetsClosedAndResolution(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	web := a.projectID("WEB")
	d := a.newIssue(mia, web, nil)
	if d.ClosedAt != "" || d.StartedAt != "" {
		t.Fatalf("a new issue is neither started nor closed: %+v", d)
	}
	got := a.walk(mia, d, "todo", "in_progress")
	if got.StartedAt == "" || got.ClosedAt != "" || got.Resolution != "" {
		t.Fatalf("in progress: started %q closed %q res %q", got.StartedAt, got.ClosedAt, got.Resolution)
	}
	started := got.StartedAt
	got = a.walk(mia, d2(got), "done")
	if got.ClosedAt == "" || got.Resolution != "done" || got.StartedAt != started {
		t.Fatalf("done: started %q closed %q res %q", got.StartedAt, got.ClosedAt, got.Resolution)
	}
	// A status such as Cancelled closes with the resolution "wontfix".
	e := a.newIssue(mia, web, nil)
	got = a.walk(mia, e, "cancelled")
	if got.Resolution != "wontfix" || got.ClosedAt == "" {
		t.Fatalf("cancelled: res %q closed %q", got.Resolution, got.ClosedAt)
	}
}

// d2 turns an answer back into the issue to walk on.
func d2(p patchAnswer) IssueDetail { return *p.IssueDetail }

func TestReopenClearsResolution(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	d := a.newIssue(mia, a.projectID("WEB"), nil)
	got := a.walk(mia, d, "todo", "in_progress", "done")
	got = a.walk(mia, d2(got), "todo")
	if got.ClosedAt != "" || got.Resolution != "" || got.Status != "todo" {
		t.Fatalf("reopened: %s closed %q res %q", got.Status, got.ClosedAt, got.Resolution)
	}
	if a.count(`SELECT count(*) FROM activity WHERE issue=? AND kind='reopened'`, d.ID) != 1 {
		t.Fatal("no reopened row")
	}
	if a.count(`SELECT count(*) FROM issues WHERE id=? AND resolution='' AND closed_at=''`, d.ID) != 1 {
		t.Fatal("the columns kept the closed state")
	}
}

// lastActivity is the id of the newest activity row of an issue for a field.
func (a *app) lastActivity(issue int64, field string) int64 {
	var id int64
	if err := a.store.db.QueryRow(`SELECT id FROM activity WHERE issue=? AND field=? ORDER BY id DESC LIMIT 1`, issue, field).Scan(&id); err != nil {
		a.t.Fatal(err)
	}
	return id
}

func TestUndoStatusBypassesTransition(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	d := a.newIssue(mia, a.projectID("WEB"), nil)
	// This test is about undo, not about the limit of In review (TestWipLimitRefuses).
	_, _ = a.store.db.Exec(`UPDATE workflow_statuses SET wip_limit=NULL WHERE key='review'`)
	got := a.walk(mia, d, "todo", "in_progress", "review", "done")
	// Done back to In review is no transition of the workflow, but undo restores it.
	expect(t, a.patch(mia, d.ID, got.Version, map[string]any{"status": "review"}), 409)
	path := fmt.Sprintf("/api/issues/%d", d.ID)
	r := a.send(mia, "PATCH", path, map[string]any{"version": got.Version, "undo": a.lastActivity(d.ID, "status")})
	expect(t, r, 200)
	back := detailOf(t, r)
	if back.Status != "review" || back.Version != got.Version+1 || back.ClosedAt != "" || back.Resolution != "" {
		t.Fatalf("after undo: %s v%d closed %q res %q", back.Status, back.Version, back.ClosedAt, back.Resolution)
	}
	if a.count(`SELECT count(*) FROM activity WHERE issue=? AND kind='undone' AND version_after=?`, d.ID, back.Version) != 1 {
		t.Fatal("no undone row")
	}
}

func TestUndoExpires(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	ola := a.login("ola@northwind.test", "tracker-member-2")
	d := a.newIssue(mia, a.projectID("WEB"), nil)
	path := fmt.Sprintf("/api/issues/%d", d.ID)
	expect(t, a.patch(mia, d.ID, 1, map[string]any{"status": "todo"}), 200)
	first := a.lastActivity(d.ID, "status")
	// Someone else is not allowed to undo it.
	expect(t, a.send(ola, "PATCH", path, map[string]any{"version": 2, "undo": first}), 409)
	// A newer change makes it stale.
	expect(t, a.patch(mia, d.ID, 2, map[string]any{"priority": "high"}), 200)
	expect(t, a.send(mia, "PATCH", path, map[string]any{"version": 3, "undo": first}), 409)
	// And a minute and more later, the newest change cannot be undone either.
	newest := a.lastActivity(d.ID, "priority")
	srv := a.server()
	real := srv.now
	srv.now = func() time.Time { return real().Add(2 * time.Minute) }
	r := a.send(mia, "PATCH", path, map[string]any{"version": 3, "undo": newest})
	srv.now = real
	expect(t, r, 409)
	var p problemBody
	r.into(t, &p)
	if p.Code != "undoExpired" {
		t.Fatalf("code %q", p.Code)
	}
	expect(t, a.send(mia, "PATCH", path, map[string]any{"version": 3, "undo": newest}), 200)
}

func TestVersionOnlyWithActivity(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	d := a.newIssue(mia, a.projectID("WEB"), nil)
	got := a.walk(mia, d, "todo", "in_progress")
	expect(t, a.patch(mia, d.ID, got.Version, map[string]any{"title": "Another", "priority": "high", "labels": []string{"frontend"}}), 200)
	expect(t, a.send(mia, "PUT", fmt.Sprintf("/api/issues/%d", d.ID), map[string]any{"version": got.Version + 1, "estimate": 5}), 200)
	expect(t, a.send(mia, "PATCH", fmt.Sprintf("/api/issues/%d", d.ID), map[string]any{"undo": a.lastActivity(d.ID, "estimate")}), 200)
	// An edit that changes nothing writes nothing and leaves the version alone.
	var cur IssueDetail
	a.get(mia, fmt.Sprintf("/api/issues/%d", d.ID)).into(t, &cur)
	expect(t, a.patch(mia, d.ID, cur.Version, map[string]any{"title": cur.Title}), 200)
	for _, id := range []int64{d.ID} {
		if a.count(`SELECT count(*) FROM issues i WHERE i.id=? AND i.version <> (SELECT max(version_after) FROM activity WHERE issue=i.id)`, id) != 0 {
			t.Fatal("an issue's version is not its newest activity's version")
		}
	}
	if a.count(`SELECT count(*) FROM issues WHERE id=? AND version=?`, d.ID, cur.Version) != 1 {
		t.Fatal("a no-op bumped the version")
	}
}

func TestGuestEditsOnlyOwnReported(t *testing.T) {
	a := newApp(t, 100)
	guest := a.as(roleGuest)
	own := a.newIssue(guest, a.projectID("SUP"), map[string]any{"title": "My request"})
	expect(t, a.patch(guest, own.ID, 1, map[string]any{"title": "My request, clearer"}), 200)
	expect(t, a.patch(guest, own.ID, 2, map[string]any{"description": "More words"}), 200)
	expect(t, a.patch(guest, own.ID, 3, map[string]any{"status": "ready"}), 403)
	expect(t, a.patch(guest, own.ID, 3, map[string]any{"title": "Fine", "priority": "urgent"}), 403)
	// An issue the guest cannot see does not exist for them.
	var other int64
	if err := a.store.db.QueryRow(`SELECT id FROM issues i WHERE project=? AND reporter<>(SELECT id FROM users WHERE email='gus@fjordbank.test') LIMIT 1`, a.projectID("WEB")).Scan(&other); err != nil {
		t.Fatal(err)
	}
	expect(t, a.patch(guest, other, 1, map[string]any{"title": "Not mine"}), 404)
	// The own-reporter rule does not reach undo either.
	expect(t, a.send(guest, "PATCH", fmt.Sprintf("/api/issues/%d", own.ID), map[string]any{"undo": 1}), 403)
}

func TestParentMustBeEpicOfSameProject(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	web := a.projectID("WEB")
	story := a.newIssue(mia, web, map[string]any{"type": "story"})
	epic := a.newIssue(mia, web, map[string]any{"type": "epic"})
	elsewhere := a.newIssue(a.admin(), a.projectID("API"), map[string]any{"type": "epic"})
	child := a.newIssue(mia, web, nil)
	for _, parent := range []int64{story.ID, elsewhere.ID} {
		r := a.patch(mia, child.ID, 1, map[string]any{"parentId": parent})
		expect(t, r, 422)
		var p problemBody
		r.into(t, &p)
		if p.Fields["parentId"] == "" {
			t.Fatalf("no message on parentId: %s", r.Raw)
		}
	}
	r := a.patch(mia, child.ID, 1, map[string]any{"parentId": epic.ID})
	expect(t, r, 200)
	if got := detailOf(t, r); got.ParentID == nil || *got.ParentID != epic.ID {
		t.Fatalf("parent: %+v", got.ParentID)
	}
}

func TestIssueNumbersNeverReused(t *testing.T) {
	a := newApp(t, 100)
	admin := a.admin()
	web := a.projectID("WEB")
	first := a.newIssue(admin, web, nil)
	second := a.newIssue(admin, web, nil)
	expect(t, a.send(admin, "DELETE", fmt.Sprintf("/api/issues/%d", second.ID), nil), 204)
	third := a.newIssue(admin, web, nil)
	if second.Number != first.Number+1 || third.Number != second.Number+1 {
		t.Fatalf("numbers %d %d %d", first.Number, second.Number, third.Number)
	}
}

func TestWatchSelfOnly(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	d := a.newIssue(a.admin(), a.projectID("WEB"), nil)
	path := fmt.Sprintf("/api/issues/%d/watch", d.ID)
	r := a.send(mia, "PUT", path, nil)
	expect(t, r, 200)
	got := detailOf(t, r)
	if len(got.Watchers) != 1 || got.Watchers[0].Name != "Mia Dahl" {
		t.Fatalf("watchers: %+v", got.Watchers)
	}
	// Watching twice is the same as once; a body naming another person is not accepted.
	expect(t, a.send(mia, "PUT", path, nil), 200)
	if a.count(`SELECT count(*) FROM watchers WHERE issue=?`, d.ID) != 1 {
		t.Fatal("watching twice made two rows")
	}
	// The viewer may watch (it reads), the guest cannot watch what they cannot see.
	expect(t, a.send(a.viewer(), "PUT", path, nil), 200)
	expect(t, a.send(a.as(roleGuest), "PUT", path, nil), 404)
	expect(t, a.send(mia, "DELETE", path, nil), 200)
	if a.count(`SELECT count(*) FROM watchers WHERE issue=?`, d.ID) != 1 {
		t.Fatal("stopping to watch removed someone else too")
	}
}

func TestPutRefusesStrictTransition(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	d := a.newIssue(mia, a.projectID("WEB"), nil)
	path := fmt.Sprintf("/api/issues/%d", d.ID)
	r := a.send(mia, "PUT", path, map[string]any{"version": 1, "status": "done"})
	expect(t, r, 409)
	var p problemBody
	r.into(t, &p)
	if p.Code != "transitionNotAllowed" || p.Fields["status"] == "" {
		t.Fatalf("body: %s", r.Raw)
	}
	if a.count(`SELECT count(*) FROM issues WHERE id=? AND status='backlog' AND version=1`, d.ID) != 1 {
		t.Fatal("a refused PUT changed the issue")
	}
	expect(t, a.send(mia, "PUT", path, map[string]any{"version": 1, "status": "todo"}), 200)
}

func TestBulkSkipsStrictTransition(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	d := a.newIssue(mia, a.projectID("WEB"), nil)
	got := a.bulkOf(a.bulk(mia, "/api/issues/bulk", []int64{d.ID}, map[string]any{"status": "done"}))
	if got.WillChange != 0 || len(got.Skipped) != 1 || got.Skipped[0].Reason != "noTransition" {
		t.Fatalf("answer: %+v", got)
	}
	if a.count(`SELECT count(*) FROM issues WHERE id=? AND status='backlog' AND version=1`, d.ID) != 1 {
		t.Fatal("a skipped bulk move changed the issue")
	}
	if got = a.bulkOf(a.bulk(mia, "/api/issues/bulk", []int64{d.ID}, map[string]any{"status": "todo"})); got.WillChange != 1 {
		t.Fatalf("answer: %+v", got)
	}
}
