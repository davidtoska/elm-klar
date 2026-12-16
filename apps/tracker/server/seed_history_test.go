package main

import (
	"sort"
	"testing"
	"time"
)

// statusLife is what the activity history says about one issue: when it was created and every
// status and sprint it entered, in order.
type statusLife struct {
	created  string
	estimate int
	status   []timedValue
	sprint   []timedValue
}

type timedValue struct{ at, old, new string }

// valueAt is the last value entered before the moment (at < moment), or first when none.
func valueAt(changes []timedValue, moment, first string) string {
	v := first
	for _, c := range changes {
		if c.at >= moment {
			break
		}
		v = c.new
	}
	return v
}

func lifeOf(t *testing.T, a *app, project string) (map[int64]*statusLife, map[string]string, string) {
	t.Helper()
	cats := map[string]string{}
	initial := ""
	rows, err := a.store.db.Query(`SELECT w.key,w.category,w.is_initial FROM workflow_statuses w JOIN projects p ON p.id=w.project WHERE p.key=?`, project)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var k, c string
		var first int
		rows.Scan(&k, &c, &first)
		cats[k] = c
		if first == 1 {
			initial = k
		}
	}
	rows.Close()
	lives := map[int64]*statusLife{}
	rows, err = a.store.db.Query(`SELECT i.id,i.created_at,i.estimate FROM issues i JOIN projects p ON p.id=i.project WHERE p.key=?`, project)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		l := &statusLife{}
		var id int64
		rows.Scan(&id, &l.created, &l.estimate)
		lives[id] = l
	}
	rows.Close()
	rows, err = a.store.db.Query(`SELECT a.issue,a.field,a.old_value,a.new_value,a.at FROM activity a JOIN issues i ON i.id=a.issue JOIN projects p ON p.id=i.project WHERE p.key=? AND a.field IN('status','sprint') ORDER BY a.at,a.id`, project)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var id int64
		var field string
		var v timedValue
		rows.Scan(&id, &field, &v.old, &v.new, &v.at)
		if field == "status" {
			lives[id].status = append(lives[id].status, v)
		} else {
			lives[id].sprint = append(lives[id].sprint, v)
		}
	}
	rows.Close()
	return lives, cats, initial
}

// TestSeedHistoryAgreesWithSnapshots recomputes WEB's project_days and the sprint_days of WEB's
// last closed and active sprints from the activity history alone.
func TestSeedHistoryAgreesWithSnapshots(t *testing.T) {
	a := smallApp(t)
	lives, cats, initial := lifeOf(t, a, "WEB")
	rows, err := a.store.db.Query(`SELECT d.day,d.todo,d.doing,d.done,d.created,d.closed FROM project_days d JOIN projects p ON p.id=d.project WHERE p.key='WEB' ORDER BY d.day`)
	if err != nil {
		t.Fatal(err)
	}
	type pday struct {
		day string
		v   projectDay
	}
	var days []pday
	for rows.Next() {
		var d pday
		rows.Scan(&d.day, &d.v.todo, &d.v.doing, &d.v.done, &d.v.created, &d.v.closed)
		days = append(days, d)
	}
	rows.Close()
	if len(days) != 120 {
		t.Fatalf("WEB has %d project_days, want 120 (the history window)", len(days))
	}
	for _, d := range days {
		start, _ := time.ParseInLocation("2006-01-02", d.day, oslo)
		from, to := stamp(start), stamp(start.AddDate(0, 0, 1))
		var want projectDay
		for _, l := range lives {
			if l.created >= to {
				continue
			}
			if l.created >= from {
				want.created++
			}
			want.count(cats[valueAt(l.status, to, initial)], 1)
			for _, c := range l.status {
				if c.at >= from && c.at < to && cats[c.new] == "done" && cats[c.old] != "done" {
					want.closed++
				}
			}
		}
		if want != d.v {
			t.Fatalf("WEB on %s: project_days %+v, the activity says %+v", d.day, d.v, want)
		}
	}

	checked := 0
	srows, err := a.store.db.Query(`SELECT s.id,s.name,s.end_date,s.closed_at FROM sprints s JOIN projects p ON p.id=s.project WHERE p.key='WEB' AND s.state<>'planned' ORDER BY s.start_date DESC LIMIT 2`)
	if err != nil {
		t.Fatal(err)
	}
	type sp struct {
		id                  int64
		name, end, closedAt string
	}
	var sprints []sp
	for srows.Next() {
		var x sp
		srows.Scan(&x.id, &x.name, &x.end, &x.closedAt)
		sprints = append(sprints, x)
	}
	srows.Close()
	for _, x := range sprints {
		rows, err := a.store.db.Query(`SELECT day,remaining,completed,scope,open_issues FROM sprint_days WHERE sprint=? ORDER BY day`, x.id)
		if err != nil {
			t.Fatal(err)
		}
		n := 0
		for rows.Next() {
			var day string
			var got sprintDay
			rows.Scan(&day, &got.remaining, &got.completed, &got.scope, &got.open)
			start, _ := time.ParseInLocation("2006-01-02", day, oslo)
			moment := stamp(start.AddDate(0, 0, 1))
			if day == x.end && x.closedAt != "" {
				moment = x.closedAt // the last day is the state at the close
			}
			var members []sprintMember
			for _, l := range lives {
				if l.created < moment && valueAt(l.sprint, moment, "") == x.name {
					members = append(members, sprintMember{l.estimate, cats[valueAt(l.status, moment, initial)] == "done"})
				}
			}
			if want := sprintDayOf(members); want != got {
				t.Errorf("%s on %s: sprint_days %+v, the activity says %+v", x.name, day, got, want)
			}
			n++
		}
		rows.Close()
		if n == 0 {
			t.Errorf("%s has no sprint_days", x.name)
		}
		checked++
	}
	if checked != 2 {
		t.Fatalf("checked %d sprints", checked)
	}
}

// TestSeedSprintIssuesAgree: every closed sprint's totals are the sums of its rows, and every
// issue's newest activity carries its version.
func TestSeedSprintIssuesAgree(t *testing.T) {
	a := smallApp(t)
	if n := a.count(`SELECT count(*) FROM sprints WHERE state='closed'`); n < 10 {
		t.Fatalf("%d closed sprints", n)
	}
	if n := a.count(`SELECT count(*) FROM sprints s WHERE s.state='closed' AND (
 s.committed_points<>COALESCE((SELECT sum(points_at_start) FROM sprint_issues WHERE sprint=s.id AND committed=1),0) OR
 s.committed_issues<>(SELECT count(*) FROM sprint_issues WHERE sprint=s.id AND committed=1) OR
 s.completed_points<>COALESCE((SELECT sum(points_at_end) FROM sprint_issues WHERE sprint=s.id AND outcome='completed'),0))`); n != 0 {
		t.Errorf("%d closed sprints disagree with their sprint_issues", n)
	}
	if n := a.count(`SELECT count(*) FROM sprints WHERE state='closed' AND committed_points>0`); n < 10 {
		t.Errorf("only %d closed sprints have a commitment", n)
	}
	if n := a.count(`SELECT count(*) FROM sprint_issues r JOIN sprints s ON s.id=r.sprint WHERE s.state='closed' AND r.outcome=''`); n != 0 {
		t.Errorf("%d rows of closed sprints have no outcome", n)
	}
	if n := a.count(`SELECT count(*) FROM issues i WHERE i.version<>(SELECT max(version_after) FROM activity WHERE issue=i.id)`); n != 0 {
		t.Errorf("%d issues have a version other than their newest activity's", n)
	}
	if n := a.count(`SELECT count(*) FROM issues i WHERE i.updated_at<>(SELECT max(at) FROM activity WHERE issue=i.id AND version_after>0)`); n != 0 {
		t.Errorf("%d issues were updated without an activity row", n)
	}
	// The issue's sprint is the one its newest sprint change names.
	if n := a.count(`SELECT count(*) FROM issues i LEFT JOIN sprints s ON s.id=i.sprint WHERE COALESCE(s.name,'')<>COALESCE((SELECT new_value FROM activity WHERE issue=i.id AND field='sprint' ORDER BY at DESC, id DESC LIMIT 1),'')`); n != 0 {
		t.Errorf("%d issues are in another sprint than their history says", n)
	}
	// Carried issues and scope added after the start both happen.
	if a.count(`SELECT count(*) FROM sprint_issues WHERE outcome='carried'`) == 0 || a.count(`SELECT count(*) FROM sprint_issues r JOIN sprints s ON s.id=r.sprint WHERE s.state='closed' AND r.committed=0`) == 0 {
		t.Error("no carried issue or no scope added after a start")
	}
}

// TestSeedRespectsWipToday: no limited status is over its limit in the work in play at today.
func TestSeedRespectsWipToday(t *testing.T) {
	a := smallApp(t)
	if n := a.count(`SELECT count(*) FROM (SELECT i.project,i.status,count(*) c FROM issues i WHERE i.deleted_at = '' AND i.triaged_at<>''
 AND (i.sprint IN (SELECT id FROM sprints WHERE state='active') OR NOT EXISTS(SELECT 1 FROM sprints WHERE project=i.project AND state='active')) GROUP BY 1,2) x
 JOIN workflow_statuses w ON w.project=x.project AND w.key=x.status WHERE w.wip_limit IS NOT NULL AND x.c>w.wip_limit`); n != 0 {
		t.Errorf("%d statuses are over their limit at today", n)
	}
	if a.count(`SELECT count(*) FROM klar_audit WHERE summary LIKE 'WIP limit set:%'`) == 0 {
		t.Error("no audit row explains when the limits started to bind")
	}
}

// TestDemoScriptData: every demo fixture of plan section 3 (today is 16 Dec 2026, a Wednesday).
func TestDemoScriptData(t *testing.T) {
	demoScriptData(t, smallApp(t), false)
	if !testing.Short() {
		demoScriptData(t, newApp(t, fullSeed.Issues), true)
	}
}

func demoScriptData(t *testing.T, a *app, full bool) {
	t.Helper()
	issue := func(key string) string {
		return `(SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE p.key||'-'||i.number='` + key + `')`
	}
	open := ` JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status AND w.category<>'done'`
	// WEB's active sprint: exactly five in review, all entered on the last working day (15 Dec).
	if n := a.count(`SELECT count(*) FROM issues i JOIN sprints s ON s.id=i.sprint JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND s.state='active' AND i.status='review' AND i.triaged_at<>''`); n != 5 {
		t.Errorf("WEB's active sprint has %d issues in review, want 5", n)
	}
	if n := a.count(`SELECT count(*) FROM activity a JOIN issues i ON i.id=a.issue JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND a.field='status' AND a.new_value='review' AND a.at>='2026-12-10T23:00:00Z'`); n != 5 {
		t.Errorf("%d WEB moves into review in the last three working days, want the five fixtures", n)
	}
	// API is between sprints.
	var last, next int64
	var closedAt string
	if err := a.store.db.QueryRow(`SELECT s.id,s.closed_at FROM sprints s JOIN projects p ON p.id=s.project WHERE p.key='API' AND s.state='closed' ORDER BY s.end_date DESC LIMIT 1`).Scan(&last, &closedAt); err != nil {
		t.Fatal(err)
	}
	if osloDate(mustTime(t, closedAt)) != "2026-12-15" {
		t.Errorf("API's last sprint closed %s, not on the last working day", closedAt)
	}
	if n := a.count(`SELECT count(*) FROM sprint_issues WHERE sprint=? AND outcome='carried'`, last); n != 3 {
		t.Errorf("API's last sprint carried %d issues, want 3", n)
	}
	if n := a.count(`SELECT count(*) FROM sprint_issues WHERE sprint=? AND committed=0`, last); n == 0 {
		t.Error("API's last sprint had no scope added after its start")
	}
	if err := a.store.db.QueryRow(`SELECT s.id FROM sprints s JOIN projects p ON p.id=s.project WHERE p.key='API' AND s.state='planned' AND s.start_date='2026-12-16'`).Scan(&next); err != nil {
		t.Fatal("API's next sprint does not start today:", err)
	}
	if n := a.count(`SELECT count(*) FROM issues WHERE sprint=?`, next); n != 14 {
		t.Errorf("API's next sprint holds %d issues, want 14", n)
	}
	if n := a.count(`SELECT count(*) FROM issues WHERE sprint=? AND has_estimate=0`, next); n != 2 {
		t.Errorf("API's next sprint has %d issues without an estimate, want 2", n)
	}
	if n := a.count(`SELECT count(*) FROM sprint_capacity c WHERE c.sprint=? AND c.points<(SELECT sum(estimate) FROM issues WHERE sprint=c.sprint AND assignee=c.user)`, next); n != 1 {
		t.Errorf("%d people are over capacity in API's next sprint, want 1", n)
	}
	for _, key := range []string{"WEB", "MOB"} {
		if n := a.count(`SELECT count(*) FROM sprints s JOIN projects p ON p.id=s.project WHERE p.key=? AND s.state<>'closed' AND NOT EXISTS(SELECT 1 FROM sprint_capacity WHERE sprint=s.id)`, key); n != 0 {
			t.Errorf("%s has %d running or planned sprints without capacity rows", key, n)
		}
	}
	// Mia.
	mia := a.count(`SELECT id FROM users WHERE email='mia@northwind.test'`)
	if n := a.count(`SELECT count(*) FROM notifications WHERE user=? AND read_at='' AND dismissed_at=''`, mia); n != 2 {
		t.Errorf("Mia has %d unread notifications, want 2", n)
	}
	bugs := `FROM issues i JOIN projects p ON p.id=i.project` + open + ` WHERE p.key='WEB' AND i.type='bug' AND i.assignee=? AND i.triaged_at<>'' AND i.deleted_at = ''`
	if n := a.count(`SELECT count(*) `+bugs, mia); n != 6 {
		t.Errorf("Mia has %d open WEB bugs, want 6", n)
	}
	if n := a.count(`SELECT count(*) `+bugs+` AND i.sprint IN (SELECT id FROM sprints WHERE state='active')`, mia); n != 3 {
		t.Errorf("%d of Mia's bugs are in the active sprint, want 3", n)
	}
	if n := a.count(`SELECT count(*) `+bugs+` AND EXISTS(SELECT 1 FROM issue_labels il JOIN labels l ON l.id=il.label WHERE il.issue=i.id AND l.name='customer')`, mia); n != 3 {
		t.Errorf("%d of Mia's bugs have the label customer, want 3", n)
	}
	if a.count(`SELECT count(*) FROM saved_views v JOIN projects p ON p.id=v.project WHERE v.user=? AND v.name='My open WEB bugs' AND p.key='WEB'`, mia) != 1 {
		t.Error(`Mia has no saved view "My open WEB bugs"`)
	}
	if full {
		if a.count(`SELECT count(*) `+bugs+` AND i.id=`+issue("WEB-311")+` AND i.status='todo'`, mia) != 1 {
			t.Error("WEB-311 is not Mia's open bug in To do")
		}
		if a.count(`SELECT count(*) FROM issues i`+open+` WHERE i.id=`+issue("API-87")) != 1 {
			t.Error("API-87 is not open")
		}
	}
	if a.count(`SELECT count(*) FROM issues i`+open+` WHERE i.id=`+issue("WEB-12")) != 1 {
		t.Error("WEB-12 is not open")
	}
	// The guests' open requests.
	for email, want := range map[string]int{"gus@fjordbank.test": 5, "hanne@nordkraft.test": 4, "liam@bergenmedia.test": 3} {
		if n := a.count(`SELECT count(*) FROM issues i JOIN users u ON u.id=i.reporter JOIN projects p ON p.id=i.project`+open+` WHERE u.email=? AND p.key='SUP'`, email); n != want {
			t.Errorf("%s has %d open SUP requests, want %d", email, n, want)
		}
	}
	// Every demo user who signs in has something unread.
	if n := a.count(`SELECT count(*) FROM users u WHERE u.password_hash<>'' AND u.role<>'guest' AND NOT EXISTS(SELECT 1 FROM notifications n WHERE n.user=u.id AND n.read_at='')`); n != 0 {
		t.Errorf("%d demo users have no unread notification", n)
	}
}

func mustTime(t *testing.T, v string) time.Time {
	t.Helper()
	at, err := time.Parse(time.RFC3339, v)
	if err != nil {
		t.Fatal(err)
	}
	return at
}

// TestSmallSeedSize: the small seed stays small and quick (plan section 3: 2 000 activity rows or
// fewer, under one second) and the row counts per table go into the log for the report.
func TestSmallSeedSize(t *testing.T) {
	started := time.Now()
	a := newFreshApp(t, smallSeed.Issues)
	took := time.Since(started)
	var names []string
	rows, err := a.store.db.Query(`SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var n string
		rows.Scan(&n)
		names = append(names, n)
	}
	rows.Close()
	sort.Strings(names)
	for _, n := range names {
		t.Logf("%s %d", n, a.count(`SELECT count(*) FROM `+n))
	}
	t.Logf("seeded in %v", took)
	if n := a.count(`SELECT count(*) FROM activity`); n > 2000 {
		t.Errorf("%d activity rows, want 2 000 or fewer", n)
	}
	if took > 3*time.Second { // under 1 s alone; the margin is for five lanes building at once
		t.Errorf("the small seed took %v", took)
	}
}
