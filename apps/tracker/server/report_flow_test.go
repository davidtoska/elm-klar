package main

import (
	"fmt"
	"math"
	"testing"
	"time"
)

type flowAnswer struct {
	From, To string
	Days     []FlowDay
}

// atSeedDay sets the server's clock inside the day the seed is made for.
func (a *app) atSeedDay() time.Time {
	now := time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC)
	a.server().now = func() time.Time { return now }
	return now
}

func TestFlowSumsEqualIssueCount(t *testing.T) {
	a := newApp(t, 600)
	a.atSeedDay()
	viewer := a.viewer()
	total := func(q string) int {
		var list issueList
		a.get(viewer, "/api/issues?pageSize=1&"+q).into(t, &list)
		return list.Total
	}
	for _, key := range []string{"WEB", "API", "SUP"} {
		var f flowAnswer
		r := a.get(viewer, "/api/reports/flow?project="+key+"&from=2026-11-01&to=2026-12-31")
		expect(t, r, 200)
		r.into(t, &f)
		if len(f.Days) != 46 || f.Days[0].Date != "2026-11-01" || f.Days[45].Date != "2026-12-16" {
			t.Fatalf("%s: %d days, %+v", key, len(f.Days), f.Days[0])
		}
		last := f.Days[45]
		if last.Todo+last.Doing != total("project="+key+"&category=open") || last.Doing != total("project="+key+"&category=doing") || last.Done != total("project="+key+"&category=done") {
			t.Errorf("%s: the last day %+v is not the list", key, last)
		}
		// each earlier day holds what was created up to it
		for i, d := range f.Days[:45] {
			if i > 0 && d.Todo+d.Doing+d.Done != f.Days[i-1].Todo+f.Days[i-1].Doing+f.Days[i-1].Done+d.Created {
				t.Errorf("%s %s: %+v after %+v", key, d.Date, d, f.Days[i-1])
			}
		}
	}
	// A move and a delete show at once.
	lead := a.lead()
	id := a.newIssue(lead, a.projectID("WEB"), map[string]any{"title": "Flow probe"}).ID
	read := func() FlowDay {
		var f flowAnswer
		a.get(viewer, "/api/reports/flow?project=WEB&from=2026-12-16").into(t, &f)
		return f.Days[len(f.Days)-1]
	}
	with := read()
	expect(t, a.send(lead, "DELETE", fmt.Sprintf("/api/issues/%d", id), nil), 204)
	if without := read(); without.Todo != with.Todo-1 || without.Created != with.Created-1 {
		t.Errorf("deleted: %+v, was %+v", without, with)
	}
	for q, status := range map[string]int{"": 422, "project=WEB&from=x": 422, "project=WEB&from=2023-01-01": 422, "project=NOPE": 404, "project=LAB": 404} {
		expect(t, a.get(viewer, "/api/reports/flow?"+q), status)
	}
	for _, path := range []string{"flow", "cycle-time", "aging"} {
		expect(t, a.get(a.as(roleGuest), "/api/reports/"+path+"?project=SUP"), 403)
		for _, role := range []string{roleViewer, roleMember, roleLead, roleAdmin} {
			expect(t, a.get(a.as(role), "/api/reports/"+path+"?project=WEB"), 200)
		}
		expect(t, a.get(viewer, "/api/reports/"+path+"?project=LAB"), 404)
	}
}

func TestProjectDaysCatchUp(t *testing.T) {
	a := newApp(t, 100)
	if err := catchUpSnapshots(a.store.db, time.Date(2026, 12, 19, 9, 0, 0, 0, time.UTC)); err != nil {
		t.Fatal(err)
	}
	if n := a.count(`SELECT count(*) FROM project_days d JOIN projects p ON p.id=d.project WHERE p.key='WEB' AND d.day BETWEEN '2026-12-16' AND '2026-12-18'`); n != 3 {
		t.Fatalf("%d days after three nights", n)
	}
	before := a.count(`SELECT count(*) FROM project_days`)
	if err := catchUpSnapshots(a.store.db, time.Date(2026, 12, 19, 10, 0, 0, 0, time.UTC)); err != nil {
		t.Fatal(err)
	}
	if a.count(`SELECT count(*) FROM project_days`) != before {
		t.Fatal("the same day was written twice")
	}
}

type cycleAnswer struct {
	Points      []CyclePoint
	Count       int
	Truncated   bool
	Median, P85 float64
	Weeks       []CycleWeek
}

func TestCycleTimePercentiles(t *testing.T) {
	a := newApp(t, 100)
	now := a.atSeedDay()
	admin := a.admin()
	expect(t, a.send(admin, "POST", "/api/projects", map[string]any{"key": "CYC", "name": "Cycle"}), 201)
	project := a.projectID("CYC")
	done := ""
	if err := a.store.db.QueryRow(`SELECT key FROM workflow_statuses WHERE project=? AND category='done'`, project).Scan(&done); err != nil {
		t.Fatal(err)
	}
	insert := func(number, days int, closed time.Time, resolution, typ string) {
		t.Helper()
		if _, err := a.store.db.Exec(`INSERT INTO issues(project,number,type,title,status,priority,reporter,created_at,updated_at,resolution,started_at,closed_at,triaged_at) VALUES(?,?,?,'Cycle',?,2,1,?,?,?,?,?,?)`,
			project, number, typ, done, stamp(closed), stamp(closed), resolution, stamp(closed.AddDate(0, 0, -days)), stamp(closed), stamp(closed)); err != nil {
			t.Fatal(err)
		}
	}
	read := func() cycleAnswer {
		t.Helper()
		var ans cycleAnswer
		r := a.get(admin, "/api/reports/cycle-time?project=CYC")
		expect(t, r, 200)
		r.into(t, &ans)
		return ans
	}
	if ans := read(); ans.Count != 0 || ans.Median != 0 || len(ans.Points) != 0 {
		t.Fatalf("empty: %+v", ans)
	}
	// 1 to 20 days: the middle is 10, 17 of 20 stayed within 17 days.
	for i := 1; i <= 20; i++ {
		insert(100+i, 21-i, now.AddDate(0, 0, -i), "done", "task")
	}
	insert(200, 90, now, "duplicate", "task")
	insert(201, 90, now, "done", "epic")
	insert(202, 90, now.AddDate(0, 0, -cycleDays), "done", "task") // outside the 60 days, inside the year
	ans := read()
	if ans.Count != 20 || ans.Median != 10 || ans.P85 != 17 || ans.Truncated {
		t.Fatalf("%+v", ans)
	}
	in := 0
	for _, w := range ans.Weeks {
		in += w.Count
		if d, _ := parseDate(w.Start); d.Weekday() != time.Monday || w.High < w.Median {
			t.Errorf("week %+v", w)
		}
	}
	if in != 21 {
		t.Errorf("%d issues in the weeks, want 21", in)
	}
	for i := 0; i < maxCyclePoints; i++ {
		insert(1000+i, 5, now, "done", "bug")
	}
	if ans = read(); ans.Count != 420 || len(ans.Points) != maxCyclePoints || !ans.Truncated || ans.Median != 5 {
		t.Fatalf("capped: %d of %d, median %v", len(ans.Points), ans.Count, ans.Median)
	}
}

func TestAgingWip(t *testing.T) {
	a := newApp(t, 600)
	now := a.atSeedDay()
	viewer := a.viewer()
	var ans struct {
		Items       []AgingIssue
		Total, Over int
		P85         float64
	}
	r := a.get(viewer, "/api/reports/aging?project=WEB")
	expect(t, r, 200)
	r.into(t, &ans)
	want := a.count(`SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.project=? AND w.category='doing' AND i.type<>'epic' AND i.deleted_at=''`, a.projectID("WEB"))
	if ans.Total != want || len(ans.Items) != min(want, maxAging) || want == 0 {
		t.Fatalf("%d of %d in progress", ans.Total, want)
	}
	over := 0
	for i, it := range ans.Items {
		if i > 0 && it.Days > ans.Items[i-1].Days {
			t.Errorf("%s is out of order", it.Key)
		}
		if it.StatusDays > it.Days+0.1 {
			t.Errorf("%s: longer in its status than in progress: %+v", it.Key, it)
		}
		if it.Over != (it.Days > ans.P85) {
			t.Errorf("%s: %+v against %v", it.Key, it, ans.P85)
		}
		if it.Over {
			over++
		}
		var started string
		if err := a.store.db.QueryRow(`SELECT started_at FROM issues i JOIN projects p ON p.id=i.project WHERE p.key||'-'||i.number=?`, it.Key).Scan(&started); err != nil {
			t.Fatal(err)
		}
		at, _ := time.Parse(time.RFC3339, started)
		if math.Abs(now.Sub(at).Hours()/24-it.Days) > 0.06 {
			t.Errorf("%s: %v days since %s", it.Key, it.Days, started)
		}
	}
	if over != ans.Over {
		t.Errorf("%d over, the answer says %d", over, ans.Over)
	}
}

func TestTrashListAndPurge(t *testing.T) {
	a := newApp(t, 100)
	ivar, tora, admin := a.lead(), a.tora(), a.admin()
	web, lab := a.projectID("WEB"), a.projectID("LAB")
	var list struct {
		Items []TrashRow
		Total int
	}
	read := func(token, q string) []TrashRow {
		t.Helper()
		r := a.get(token, "/api/trash"+q)
		expect(t, r, 200)
		r.into(t, &list)
		return list.Items
	}
	if len(read(admin, "")) != 0 {
		t.Fatalf("the trash starts with %+v", list.Items)
	}
	epic := a.newIssue(ivar, web, map[string]any{"title": "Trash epic", "type": "epic"}).ID
	child := a.newIssue(ivar, web, map[string]any{"title": "Trash child", "parentId": epic}).ID
	secret := a.newIssue(tora, lab, map[string]any{"title": "Trash secret"}).ID
	expect(t, a.send(ivar, "POST", fmt.Sprintf("/api/issues/%d/comments", child), map[string]any{"body": "Goes with it"}), 201)
	path := func(id int64) string { return fmt.Sprintf("/api/trash/%d", id) }
	expect(t, a.send(admin, "DELETE", path(child), nil), 404) // not in the trash
	for _, id := range []int64{child, epic} {
		expect(t, a.send(ivar, "DELETE", fmt.Sprintf("/api/issues/%d", id), nil), 204)
	}
	expect(t, a.send(tora, "DELETE", fmt.Sprintf("/api/issues/%d", secret), nil), 204)

	if got := read(admin, "?sort=title&dir=asc"); len(got) != 3 || got[0].Title != "Trash child" || got[0].DeletedBy != "Ivar Berg" || got[0].DeletedAt == "" {
		t.Fatalf("admin: %+v", got)
	}
	if got := read(ivar, ""); len(got) != 2 {
		t.Fatalf("Ivar sees a private project's trash: %+v", got)
	}
	if got := read(admin, "?project=LAB"); len(got) != 1 || got[0].Title != "Trash secret" {
		t.Fatalf("LAB: %+v", got)
	}
	if got := read(admin, "?q=epic"); len(got) != 1 {
		t.Fatalf("search: %+v", got)
	}
	expect(t, a.get(admin, "/api/trash?sort=nope"), 422)
	expect(t, a.get(admin, "/api/trash?nope=1"), 422)
	for _, role := range []string{roleGuest, roleViewer, roleMember} {
		expect(t, a.get(a.as(role), "/api/trash"), 403)
		expect(t, a.send(a.as(role), "DELETE", path(child), nil), 403)
	}
	expect(t, a.send(ivar, "DELETE", path(child), nil), 403)

	// An epic is not purged while an issue points at it, and a child does not come back before it.
	code := func(r reply) string {
		var p problemBody
		r.into(t, &p)
		return p.Code
	}
	if r := a.send(admin, "DELETE", path(epic), nil); r.Status != 409 || code(r) != "hasChildren" {
		t.Fatalf("epic: %d %s", r.Status, r.Raw)
	}
	if r := a.send(ivar, "POST", fmt.Sprintf("/api/issues/%d/restore", child), nil); r.Status != 409 || code(r) != "parentDeleted" {
		t.Fatalf("restore: %d %s", r.Status, r.Raw)
	}
	expect(t, a.send(admin, "DELETE", path(child), nil), 204)
	if a.count(`SELECT count(*) FROM issues WHERE id=?`, child)+a.count(`SELECT count(*) FROM comments WHERE issue=?`, child)+a.count(`SELECT count(*) FROM activity WHERE issue=?`, child) != 0 {
		t.Fatal("something of the purged issue is left")
	}
	expect(t, a.send(ivar, "POST", fmt.Sprintf("/api/issues/%d/restore", epic), nil), 200)
	if got := read(ivar, ""); len(got) != 0 {
		t.Fatalf("after: %+v", got)
	}
	if a.count(`SELECT count(*) FROM klar_audit WHERE action='purge' AND entity='issue' AND entity_id=?`, child) != 1 {
		t.Fatal("the purge is not in the audit log")
	}
}
