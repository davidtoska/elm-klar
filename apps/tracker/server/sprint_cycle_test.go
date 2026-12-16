package main

import (
	"encoding/json"
	"fmt"
	"testing"
	"time"
)

func (a *app) sprintOf(project, state string, last bool) int64 {
	order := "ASC"
	if last {
		order = "DESC"
	}
	var id int64
	err := a.store.db.QueryRow(`SELECT s.id FROM sprints s JOIN projects p ON p.id=s.project WHERE p.key=? AND s.state=? ORDER BY s.id `+order+` LIMIT 1`, project, state).Scan(&id)
	if err != nil {
		a.t.Fatalf("no %s sprint in %s: %v", state, project, err)
	}
	return id
}

func (a *app) report(token string, id int64) SprintReport {
	a.t.Helper()
	r := a.get(token, fmt.Sprintf("/api/sprints/%d/report", id))
	expect(a.t, r, 200)
	var rep SprintReport
	r.into(a.t, &rep)
	return rep
}

func (a *app) issueVersion(id int64) int {
	return a.count(`SELECT version FROM issues WHERE id=?`, id)
}

func (a *app) startSprint(token string, id int64) reply {
	return a.send(token, "POST", fmt.Sprintf("/api/sprints/%d/start", id), nil)
}

func TestSprintStartFreezesCommitment(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	id := a.sprintOf("API", "planned", false)
	want := a.count(`SELECT COALESCE(sum(estimate),0) FROM issues WHERE sprint=? AND deleted_at=''`, id)
	n := a.count(`SELECT count(*) FROM issues WHERE sprint=? AND deleted_at=''`, id)
	// an empty sprint does not start
	empty := a.send(admin, "POST", "/api/sprints", map[string]any{"projectId": a.projectID("API"), "name": "Empty", "startDate": "2027-03-01", "endDate": "2027-03-14"})
	expect(t, empty, 201)
	var e SprintRow
	empty.into(t, &e)
	r := a.startSprint(admin, e.ID)
	expect(t, r, 409)
	var p problemBody
	r.into(t, &p)
	if p.Code != "sprintEmpty" {
		t.Fatalf("code %q", p.Code)
	}

	expect(t, a.startSprint(admin, id), 200)
	if got := a.count(`SELECT committed_points FROM sprints WHERE id=?`, id); got != want {
		t.Fatalf("committed %d, issues add up to %d", got, want)
	}
	if got := a.count(`SELECT count(*) FROM sprint_issues WHERE sprint=? AND committed=1`, id); got != n {
		t.Fatalf("%d committed rows for %d issues", got, n)
	}
	var one int64
	_ = a.store.db.QueryRow(`SELECT issue FROM sprint_issues WHERE sprint=? AND committed=1 AND points_at_start>0 LIMIT 1`, id).Scan(&one)
	expect(t, a.patch(admin, one, a.issueVersion(one), map[string]any{"estimate": 21}), 200)
	rep := a.report(admin, id)
	if rep.Committed != want || rep.Sprint.Committed != want {
		t.Fatalf("the commitment moved to %d after a re-estimate", rep.Committed)
	}
}

func TestSprintCloseCarriesOver(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	active := a.sprintOf("WEB", "active", false)
	next := a.sprintOf("WEB", "planned", false)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/sprints/%d/close", active), map[string]any{"moveOpenTo": next}), 200)
	carried := a.count(`SELECT count(*) FROM sprint_issues WHERE sprint=? AND outcome='carried'`, active)
	if carried == 0 {
		t.Fatal("the seeded active sprint has open work: it should be carried")
	}
	if a.count(`SELECT count(*) FROM sprint_issues WHERE sprint=? AND outcome=''`, active) != 0 {
		t.Fatal("every row of a closed sprint has an outcome")
	}
	if got := a.count(`SELECT count(*) FROM sprint_issues r JOIN issues i ON i.id=r.issue WHERE r.sprint=? AND r.outcome='carried' AND i.sprint=?`, active, next); got != carried {
		t.Fatalf("%d of %d carried issues are in the next sprint", got, carried)
	}
	if a.count(`SELECT count(*) FROM sprint_issues WHERE sprint=? AND removed_at=''`, next) < carried {
		t.Fatal("the next sprint has no rows for the carried issues")
	}
	var pts int
	pts = a.count(`SELECT COALESCE(sum(points_at_end),0) FROM sprint_issues WHERE sprint=? AND outcome='completed'`, active)
	if a.count(`SELECT completed_points FROM sprints WHERE id=?`, active) != pts {
		t.Fatal("completed points are not stored")
	}
}

func TestClosedSprintIsReadOnly(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	id := a.sprintOf("API", "closed", true)
	expect(t, a.send(admin, "PUT", fmt.Sprintf("/api/sprints/%d", id), map[string]any{"name": "Late"}), 409)
	expect(t, a.startSprint(admin, id), 409)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/sprints/%d/close", id), nil), 409)
	var issue int64
	_ = a.store.db.QueryRow(`SELECT id FROM issues WHERE project=? AND sprint IS NULL AND deleted_at='' LIMIT 1`, a.projectID("API")).Scan(&issue)
	r := a.patch(admin, issue, a.issueVersion(issue), map[string]any{"sprintId": id})
	if r.Status != 422 && r.Status != 409 {
		t.Fatalf("a closed sprint took an issue: %d", r.Status)
	}
	if a.report(admin, id).Sprint.State != "closed" {
		t.Fatal("not closed")
	}
	if a.report(admin, id).CanManage {
		t.Fatal("a closed sprint offers write controls")
	}
}

func TestOneActiveSprint(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	planned := a.sprintOf("WEB", "planned", false)
	r := a.startSprint(admin, planned)
	expect(t, r, 409)
	var p problemBody
	r.into(t, &p)
	if p.Code != "sprintActive" {
		t.Fatalf("code %q", p.Code)
	}
}

func TestSprintReportStableAfterClose(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	active := a.sprintOf("WEB", "active", false)
	next := a.sprintOf("WEB", "planned", false)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/sprints/%d/close", active), map[string]any{"moveOpenTo": next}), 200)
	before := a.get(admin, fmt.Sprintf("/api/sprints/%d/report", active)).Raw
	var done, open int64
	_ = a.store.db.QueryRow(`SELECT issue FROM sprint_issues WHERE sprint=? AND outcome='completed' AND points_at_end>0 LIMIT 1`, active).Scan(&done)
	_ = a.store.db.QueryRow(`SELECT issue FROM sprint_issues WHERE sprint=? AND outcome='completed' AND issue<>? LIMIT 1`, active, done).Scan(&open)
	expect(t, a.patch(admin, done, a.issueVersion(done), map[string]any{"estimate": 13}), 200)
	if open != 0 {
		expect(t, a.send(admin, "DELETE", fmt.Sprintf("/api/issues/%d", open), nil), 204)
	}
	after := a.get(admin, fmt.Sprintf("/api/sprints/%d/report", active)).Raw
	var x, y SprintReport
	_ = json.Unmarshal(before, &x)
	_ = json.Unmarshal(after, &y)
	x.Today, y.Today = "", ""
	bx, _ := json.Marshal(x.Items)
	by, _ := json.Marshal(y.Items)
	if string(bx) != string(by) || x.Completed != y.Completed || x.Committed != y.Committed || len(x.Days) != len(y.Days) {
		t.Fatalf("the closed report changed:\n%s\n%s", bx, by)
	}
}

func TestScopeAddedAfterStart(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	id := a.sprintOf("API", "planned", false)
	expect(t, a.startSprint(admin, id), 200)
	var issue int64
	_ = a.store.db.QueryRow(`SELECT id FROM issues WHERE project=? AND sprint IS NULL AND deleted_at='' AND type<>'epic' LIMIT 1`, a.projectID("API")).Scan(&issue)
	expect(t, a.patch(admin, issue, a.issueVersion(issue), map[string]any{"sprintId": id}), 200)
	rep := a.report(admin, id)
	if rep.AddedN != 1 {
		t.Fatalf("added after start: %d", rep.AddedN)
	}
	found := false
	for _, it := range rep.Items {
		if it.ID == issue && it.Group == 3 {
			found = true
		}
	}
	if !found {
		t.Fatal("the new issue is not under 'added after start'")
	}
	if a.count(`SELECT committed FROM sprint_issues WHERE sprint=? AND issue=?`, id, issue) != 0 {
		t.Fatal("an issue added later is not part of the commitment")
	}
	// taking it out again shows under removed
	expect(t, a.patch(admin, issue, a.issueVersion(issue), map[string]any{"sprintId": nil}), 200)
	if a.report(admin, id).RemovedN != 1 {
		t.Fatal("the removed issue is not counted")
	}
}

func TestSnapshotDayIsIdempotent(t *testing.T) {
	a := newApp(t, 600)
	id := a.sprintOf("WEB", "active", false)
	var start string
	_ = a.store.db.QueryRow(`SELECT start_date FROM sprints WHERE id=?`, id).Scan(&start)
	if err := snapshotDay(a.store.db, start); err != nil {
		t.Fatal(err)
	}
	n := a.count(`SELECT count(*) FROM sprint_days WHERE sprint=?`, id)
	rem := a.count(`SELECT remaining FROM sprint_days WHERE sprint=? AND day=?`, id, start)
	if err := snapshotDay(a.store.db, start); err != nil {
		t.Fatal(err)
	}
	if a.count(`SELECT count(*) FROM sprint_days WHERE sprint=?`, id) != n || a.count(`SELECT remaining FROM sprint_days WHERE sprint=? AND day=?`, id, start) != rem {
		t.Fatal("a second snapshot of the same day changed the rows")
	}
}

func TestBurndownTodayIsLive(t *testing.T) {
	a := newApp(t, 600)
	id := a.sprintOf("WEB", "active", false)
	var start string
	_ = a.store.db.QueryRow(`SELECT start_date FROM sprints WHERE id=?`, id).Scan(&start)
	d, _ := parseDate(start)
	a.h.(*Server).now = func() time.Time { return d.AddDate(0, 0, 3).Add(12 * time.Hour) }
	admin := a.admin()
	rep := a.report(admin, id)
	if rep.Today != d.AddDate(0, 0, 3).Format("2006-01-02") {
		t.Fatalf("today is %s", rep.Today)
	}
	last := rep.Days[3]
	if last.Day != rep.Today || last.Remaining == nil || *last.Remaining != rep.Remaining {
		t.Fatalf("the last point %+v is not the remaining tile %d", last, rep.Remaining)
	}
	var issue int64
	var target string
	_ = a.store.db.QueryRow(`SELECT i.id,t.to_status FROM sprint_issues r JOIN issues i ON i.id=r.issue JOIN workflow_transitions t ON t.project=i.project AND t.from_status=i.status JOIN workflow_statuses d ON d.project=i.project AND d.key=t.to_status AND d.category='done' WHERE r.sprint=? AND r.removed_at='' AND i.estimate>0 AND i.deleted_at='' LIMIT 1`, id).Scan(&issue, &target)
	if issue == 0 {
		t.Skip("no open todo issue")
	}
	expect(t, a.patch(admin, issue, a.issueVersion(issue), map[string]any{"status": target}), 200)
	again := a.report(admin, id)
	if again.Remaining >= rep.Remaining {
		t.Fatalf("remaining did not fall: %d -> %d", rep.Remaining, again.Remaining)
	}
	l := again.Days[3]
	if l.Remaining == nil || *l.Remaining != again.Remaining {
		t.Fatalf("the burndown did not follow: %+v vs %d", l, again.Remaining)
	}
}

func TestSprintNotifiesMembers(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	id := a.sprintOf("API", "planned", false)
	before := a.count(`SELECT count(*) FROM notifications WHERE kind='sprint'`)
	expect(t, a.startSprint(admin, id), 200)
	if a.count(`SELECT count(*) FROM notifications WHERE kind='sprint'`) <= before {
		t.Fatal("nobody was told that the sprint started")
	}
	if a.count(`SELECT count(*) FROM notifications WHERE kind='sprint' AND user=(SELECT id FROM users WHERE email='ada@northwind.test')`) != 0 {
		t.Fatal("the actor is not notified")
	}
}

func TestSnapshotTickerCatchesUp(t *testing.T) {
	a := newApp(t, 600)
	id := a.sprintOf("WEB", "active", false)
	var start string
	_ = a.store.db.QueryRow(`SELECT start_date FROM sprints WHERE id=?`, id).Scan(&start)
	d, _ := parseDate(start)
	if _, err := a.store.db.Exec(`DELETE FROM sprint_days WHERE sprint=?`, id); err != nil {
		t.Fatal(err)
	}
	clock := d.AddDate(0, 0, 4).Add(12 * time.Hour)
	stop := make(chan struct{})
	done := make(chan error, 1)
	go runSnapshotTicker(a.store.db, func() time.Time { return clock }, time.Hour, stop, done)
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(10 * time.Second):
		t.Fatal("the ticker did not run")
	}
	close(stop)
	if n := a.count(`SELECT count(*) FROM sprint_days WHERE sprint=?`, id); n != 4 {
		t.Fatalf("the ticker wrote %d days, want the 4 days that have ended", n)
	}
}

func TestSprintWriteChecksVersion(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	id := a.sprintOf("WEB", "planned", false)
	path := fmt.Sprintf("/api/sprints/%d", id)
	v := a.count(`SELECT version FROM sprints WHERE id=?`, id)
	expect(t, a.send(admin, "PUT", path, map[string]any{"name": "No version"}), 422)
	expect(t, a.send(admin, "PUT", path, map[string]any{"name": "Old", "version": v + 5}), 409)
	r := a.send(admin, "PUT", path, map[string]any{"name": "Renamed", "version": v})
	expect(t, r, 200)
	var got SprintRow
	r.into(t, &got)
	if got.Name != "Renamed" || got.Version != v+1 {
		t.Fatalf("after the write: %+v", got)
	}
	expect(t, a.send(admin, "PUT", path, map[string]any{"name": "Again", "version": v}), 409)
}
