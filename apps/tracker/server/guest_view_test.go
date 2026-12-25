package main

import (
	"fmt"
	"strings"
	"testing"
)

const hannes = `SELECT id FROM users WHERE email='hanne@nordkraft.test'`

// TestGuestLearnsNothingOfTheTeam: a customer's answers hold no other customer, no team numbers, and
// the pages of the team are refused by the server (QA tracker-1-1, tracker-1-2).
func TestGuestLearnsNothingOfTheTeam(t *testing.T) {
	a := newApp(t, 600)
	a.atSeedDay()
	gus := a.as(roleGuest)
	sup := a.projectID("SUP")
	sprint := a.count(`SELECT id FROM sprints LIMIT 1`)
	for _, path := range []string{"/api/projects/SUP/overview", "/api/projects/SUP/backlog", "/api/projects/SUP/workflow", "/api/projects/SUP/activity", "/api/board?project=SUP",
		fmt.Sprintf("/api/sprints/%d", sprint), fmt.Sprintf("/api/sprints/%d/report", sprint), fmt.Sprintf("/api/print/sprint/%d", sprint)} {
		expect(t, a.get(gus, path), 403)
	}
	expect(t, a.get(gus, fmt.Sprintf("/api/labels?project=%d", a.projectID("WEB"))), 404)

	own := `FROM issues i JOIN users u ON u.id=i.reporter WHERE u.email='gus@fjordbank.test' AND i.deleted_at=''`
	var d ProjectDetail
	a.get(gus, "/api/projects/SUP").into(t, &d)
	if mine := a.count(`SELECT count(*) `+own+` AND i.project=?`, sup); d.Issues < mine || d.Issues >= a.count(`SELECT count(*) FROM issues WHERE project=? AND deleted_at=''`, sup) {
		t.Errorf("a customer reads %d issues, %d are their own", d.Issues, mine)
	}
	for _, m := range d.Members {
		if m.Role == roleGuest && m.Email != "gus@fjordbank.test" {
			t.Errorf("a customer reads another customer: %s", m.Name)
		}
	}
	for _, l := range d.Labels {
		if l.Issues != 0 {
			t.Errorf("a customer reads how many issues have %s", l.Name)
		}
	}
	list := a.get(gus, "/api/projects")
	for _, other := range []string{"Hanne Vik", "Liam Aasen", "offTrack", "atRisk"} {
		if strings.Contains(string(list.Raw), other) {
			t.Errorf("the project list tells a customer of %s: %.300s", other, list.Raw)
		}
	}

	var found struct {
		Counts   map[string]int
		Projects []ProjectRow
		Issues   []IssueRow
	}
	a.newIssue(gus, sup, map[string]any{"title": "Quibbling invoices"})
	a.get(gus, "/api/search?q=quibbling").into(t, &found)
	for _, kind := range []string{"issues", "projects", "people", "comments"} {
		if _, ok := found.Counts[kind]; !ok {
			t.Errorf("the counts of a customer's search lack %q, which the client reads", kind)
		}
	}
	if found.Counts["issues"] == 0 || len(found.Issues) == 0 || len(found.Projects) != 0 {
		t.Errorf("a customer finds %d issues and %d projects", len(found.Issues), len(found.Projects))
	}
}

// TestNoNotificationOfAHiddenIssue: a mention does not cross the wall between customers, and rows
// from before the rule are not shown (QA tracker-1-3).
func TestNoNotificationOfAHiddenIssue(t *testing.T) {
	a := newApp(t, 200)
	gus := a.as(roleGuest)
	hanne := int64(a.count(hannes))
	mine := a.newIssue(gus, a.projectID("SUP"), map[string]any{"title": "Between customers"})
	expect(t, a.send(gus, "POST", fmt.Sprintf("/api/issues/%d/comments", mine.ID), map[string]any{"body": "@hanne.vik and @mia.dahl, can you look?"}), 201)
	about := `SELECT count(*) FROM notifications WHERE kind='mention' AND issue=? AND user=?`
	if a.count(about, mine.ID, hanne) != 0 {
		t.Error("another customer is told of a request they may not see")
	}
	if a.count(about, mine.ID, a.userID("mia@northwind.test")) != 1 {
		t.Error("the team member who was mentioned is not told")
	}

	token := a.login("hanne@nordkraft.test", "tracker-guest-2")
	was := unreadItems(a.store.db, hanne)
	if _, err := a.store.db.Exec(`INSERT INTO notifications(user,kind,issue,actor,title,body,at) VALUES(?,'mention',?,1,'Gus Fjeld mentioned you','SUP-1','2026-12-16T08:00:00Z')`, hanne, mine.ID); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(a.get(token, "/api/notifications").Raw), "Gus Fjeld") || unreadItems(a.store.db, hanne) != was {
		t.Error("an old row about a hidden request is shown or counted")
	}
}

// TestMovesAreNamed: a move is told with the status's name, in new rows and in old ones, and the
// history carries the names beside the keys (QA tracker-1-9, tracker-2-10).
func TestMovesAreNamed(t *testing.T) {
	a := newApp(t, 200)
	mia, admin := a.member(), a.admin()
	is := a.newIssue(admin, a.projectID("WEB"), map[string]any{"title": "Moves"})
	expect(t, a.send(mia, "PUT", fmt.Sprintf("/api/issues/%d/watch", is.ID), nil), 200)
	expect(t, a.patch(admin, is.ID, is.Version, map[string]any{"status": "todo"}), 200)
	moved := func() (NotificationItem, bool) {
		var in struct{ Items []NotificationItem }
		a.get(mia, "/api/notifications").into(t, &in)
		for _, it := range in.Items {
			if it.Issue != nil && *it.Issue == is.ID {
				return it, true
			}
		}
		return NotificationItem{}, false
	}
	if it, ok := moved(); !ok || it.To != "To do" || it.Title != is.Key+" moved to To do" {
		t.Errorf("the move reads %q, to %q", it.Title, it.To)
	}
	if _, err := a.store.db.Exec(`UPDATE notifications SET title=? WHERE issue=?`, is.Key+" moved to todo", is.ID); err != nil {
		t.Fatal(err)
	}
	if it, _ := moved(); it.To != "To do" || it.Title != is.Key+" moved to To do" {
		t.Errorf("an old row reads %q, to %q", it.Title, it.To)
	}
	var feed struct{ Items []ActivityRow }
	a.get(mia, fmt.Sprintf("/api/issues/%d/activity", is.ID)).into(t, &feed)
	if len(feed.Items) == 0 || feed.Items[0].NewName != "To do" || feed.Items[0].OldName == "" {
		t.Errorf("the history has no status names: %+v", feed.Items)
	}
}

// TestPlanningLeavesNoRemovedScope: only what is taken out after the start counts as removed, and the
// tile, the group and the total agree (QA tracker-2-4).
func TestPlanningLeavesNoRemovedScope(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	id := a.sprintOf("API", "planned", false)
	pick := func() int64 {
		return int64(a.count(`SELECT id FROM issues WHERE sprint=? AND estimate>0 AND deleted_at='' ORDER BY id LIMIT 1`, id))
	}
	early := pick()
	expect(t, a.patch(admin, early, a.issueVersion(early), map[string]any{"sprintId": nil}), 200)
	// A row of older data, removed while the sprint was planned.
	if _, err := a.store.db.Exec(`INSERT OR REPLACE INTO sprint_issues(sprint,issue,added_at,removed_at) VALUES(?,?,'2026-12-01T00:00:00Z','2026-12-02T00:00:00Z')`, id, early); err != nil {
		t.Fatal(err)
	}
	expect(t, a.startSprint(admin, id), 200)
	rep := a.report(admin, id)
	if rep.RemovedN != 0 || rep.Removed != 0 {
		t.Fatalf("%d issues count as removed at the start", rep.RemovedN)
	}
	late := pick()
	points := a.count(`SELECT estimate FROM issues WHERE id=?`, late)
	expect(t, a.patch(admin, late, a.issueVersion(late), map[string]any{"sprintId": nil}), 200)
	rep = a.report(admin, id)
	total, group := 0, 0
	for _, it := range rep.Items {
		total += it.Points
		if it.Group == 4 {
			group += it.Points
		}
	}
	if rep.RemovedN != 1 || rep.Removed != points || group != points || total != rep.Committed {
		t.Fatalf("removed %d issues, %d points, group %d, total %d of %d committed, want one of %d points", rep.RemovedN, rep.Removed, group, total, rep.Committed, points)
	}
}

// TestAuditFollowsTheClock: the column the list says it is sorted by decides the order (QA tracker-2-20).
func TestAuditFollowsTheClock(t *testing.T) {
	a := newApp(t, 200)
	var list struct{ Items []AuditRow }
	a.get(a.admin(), "/api/audit?pageSize=100").into(t, &list)
	for i := 1; i < len(list.Items); i++ {
		if list.Items[i].At > list.Items[i-1].At {
			t.Fatalf("row %d of %s stands under %s", i, list.Items[i].At, list.Items[i-1].At)
		}
	}
}

// TestLastAdminIsAboutTheRole: the refusal names the field that caused it (QA tracker-2-19).
func TestLastAdminIsAboutTheRole(t *testing.T) {
	a := newApp(t, 200)
	r := a.send(a.admin(), "PUT", fmt.Sprintf("/api/users/%d", a.userID("ada@northwind.test")), map[string]any{"role": "member", "version": a.count(`SELECT version FROM users WHERE email='ada@northwind.test'`)})
	expect(t, r, 409)
	var p problemBody
	r.into(t, &p)
	if p.Fields["role"] == "" {
		t.Errorf("the message is not on the role: %.200s", r.Raw)
	}
}

// TestEstimatedTellsZeroFromNone: WEB-4 is a real zero, a new issue has no estimate (QA tracker-1-22).
func TestEstimatedTellsZeroFromNone(t *testing.T) {
	a := newApp(t, 200)
	var four IssueDetail
	a.get(a.admin(), "/api/issue-keys/WEB-4").into(t, &four)
	fresh := a.newIssue(a.admin(), a.projectID("WEB"), map[string]any{"title": "No estimate"})
	if !four.Estimated || four.Estimate != 0 || fresh.Estimated {
		t.Errorf("WEB-4 estimated %v at %d, a new issue %v", four.Estimated, four.Estimate, fresh.Estimated)
	}
	mia := a.member()
	// 0 is a value, null takes the estimate away; the history tells the two apart.
	for _, step := range []struct {
		value any
		want  bool
	}{{0, true}, {nil, false}, {3, true}, {nil, false}} {
		var d IssueDetail
		a.get(mia, fmt.Sprintf("/api/issues/%d", fresh.ID)).into(t, &d)
		expect(t, a.send(mia, "PATCH", fmt.Sprintf("/api/issues/%d", fresh.ID), map[string]any{"version": d.Version, "set": map[string]any{"estimate": step.value}}), 200)
		if a.get(mia, fmt.Sprintf("/api/issues/%d", fresh.ID)).into(t, &d); d.Estimated != step.want {
			t.Errorf("after %v: estimated %v", step.value, d.Estimated)
		}
	}
}
