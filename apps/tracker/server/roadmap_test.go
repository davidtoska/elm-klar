package main

import (
	"fmt"
	"testing"
	"time"
)

// epicWorld makes a project with one estimated issue of 4 points outside any epic (so the median is 4).
func epicWorld(t *testing.T) (*app, func(title, due string) int64, func(epic int64, estimate int, closedDaysAgo int)) {
	a := newApp(t, 100)
	_ = a.store.db.QueryRow(`SELECT 1`).Scan(new(int))
	must := func(q string, args ...any) int64 {
		t.Helper()
		r, err := a.store.db.Exec(q, args...)
		if err != nil {
			t.Fatal(err)
		}
		id, _ := r.LastInsertId()
		return id
	}
	must(`UPDATE issues SET deleted_at='2026-01-01T00:00:00Z' WHERE project=4`)
	n := 9000
	add := func(kind, title string, estimate int, due string, parent any, closed time.Time) int64 {
		n++
		has, status, closedAt := 1, "todo", ""
		if estimate < 0 {
			has, estimate = 0, 0
		}
		if !closed.IsZero() {
			status, closedAt = "done", stamp(closed)
		}
		return must(`INSERT INTO issues(project,number,type,title,status,priority,reporter,estimate,has_estimate,due_date,parent,closed_at,created_at,updated_at) VALUES(4,?,?,?,?,2,1,?,?,?,?,?,'2026-06-01T08:00:00Z','2026-06-01T08:00:00Z')`,
			n, kind, title, status, estimate, has, due, parent, closedAt)
	}
	add("task", "the median", 4, "", nil, time.Time{})
	now := time.Now()
	return a, func(title, due string) int64 { return add("epic", title, -1, due, nil, time.Time{}) },
		func(epic int64, estimate int, closedDaysAgo int) {
			var closed time.Time
			if closedDaysAgo >= 0 {
				closed = now.AddDate(0, 0, -closedDaysAgo)
			}
			add("story", "child", estimate, "", epic, closed)
		}
}

func roadmapOf(t *testing.T, a *app, token, project string) map[string]RoadmapEpic {
	t.Helper()
	r := a.get(token, "/api/projects/"+project+"/roadmap")
	expect(t, r, 200)
	var answer struct{ Items []RoadmapEpic }
	r.into(t, &answer)
	out := map[string]RoadmapEpic{}
	for _, e := range answer.Items {
		out[e.Title] = e
	}
	return out
}

func TestRoadmapProjectionAndRisk(t *testing.T) {
	a, epic, child := epicWorld(t)
	today := time.Now().In(oslo)
	soon, far := ymd(today.AddDate(0, 0, 7)), ymd(today.AddDate(1, 0, 0))

	// 30 points closed in the 42 days is one point a working day; 20 points are left: 20 working days.
	late := epic("late", soon)
	child(late, 30, 5)
	child(late, 20, -1)
	fine := epic("fine", far)
	child(fine, 30, 5)
	child(fine, 20, -1)
	stalled := epic("stalled", far)
	child(stalled, 30, 60) // closed too long ago to count
	child(stalled, 5, -1)
	// Only unestimated children: each counts as the median (4).
	guess := epic("unestimated", "")
	child(guess, -1, 3)
	child(guess, -1, -1)
	epic("empty", soon)

	got := roadmapOf(t, a, a.admin(), "LAB")
	want := ymd(addWorkingDays(mustDate(t, ymd(today)), 20))
	if e := got["late"]; e.Projected != want || e.Risk != "atRisk" || e.Slip == nil || *e.Slip <= 0 {
		t.Errorf("late: %+v, want the projection %s", e, want)
	}
	if e := got["fine"]; e.Projected != want || e.Risk != "" || e.Slip == nil || *e.Slip >= 0 {
		t.Errorf("fine: %+v", e)
	}
	if e := got["stalled"]; e.Risk != "stalled" || e.Projected != "" {
		t.Errorf("stalled: %+v", e)
	}
	// 4 points closed over 30 days and 4 left: 30 working days.
	if e := got["unestimated"]; e.Projected != ymd(addWorkingDays(mustDate(t, ymd(today)), 30)) || e.NotEstimated != 2 {
		t.Errorf("unestimated: %+v", e)
	}
	if e := got["empty"]; e.Risk != "" || e.Projected != "" {
		t.Errorf("empty: %+v", e)
	}
	// The late epic makes the project at risk.
	var d ProjectDetail
	a.get(a.admin(), "/api/projects/LAB").into(t, &d)
	if d.Health != "atRisk" {
		t.Errorf("health %q, want atRisk", d.Health)
	}
	// Private projects and guests.
	expect(t, a.get(a.viewer(), "/api/projects/WEB/roadmap"), 200)
	expect(t, a.get(a.as(roleGuest), "/api/projects/SUP/roadmap"), 403)
	if a.count(`SELECT count(*) FROM project_members WHERE project=4 AND user=(SELECT id FROM users WHERE email='vera@northwind.test')`) == 0 {
		expect(t, a.get(a.viewer(), "/api/projects/LAB/roadmap"), 404)
	}
}

func mustDate(t *testing.T, s string) time.Time {
	t.Helper()
	d, ok := parseDate(s)
	if !ok {
		t.Fatalf("not a date: %q", s)
	}
	return d
}

func TestRoadmapCaps(t *testing.T) {
	a, epic, child := epicWorld(t)
	today := time.Now().In(oslo)
	for i := 0; i < maxRoadmapEpics+5; i++ {
		id := epic(fmt.Sprintf("epic %03d", i), ymd(today.AddDate(0, 0, i)))
		child(id, 3, -1)
	}
	r := a.get(a.admin(), "/api/projects/LAB/roadmap")
	expect(t, r, 200)
	var answer struct {
		Items     []RoadmapEpic
		Truncated bool
	}
	r.into(t, &answer)
	if len(answer.Items) != maxRoadmapEpics || !answer.Truncated {
		t.Fatalf("%d epics, truncated %v", len(answer.Items), answer.Truncated)
	}
	from, to := ymd(today), ymd(today.AddDate(0, 0, 30))
	r = a.get(a.admin(), "/api/projects/WEB/schedule?from="+from+"&to="+to)
	expect(t, r, 200)
	var plan struct{ Items []ScheduleEvent }
	r.into(t, &plan)
	sprints := 0
	for _, e := range plan.Items {
		if e.StartDate > to || e.EndDate < from {
			t.Errorf("%+v is outside the period", e)
		}
		if e.Kind == "sprint" {
			sprints++
		}
	}
	if sprints == 0 {
		t.Error("WEB has sprints in the next month")
	}
	expect(t, a.get(a.admin(), "/api/projects/WEB/schedule?from="+from+"&to="+ymd(today.AddDate(0, 0, 90))), 422)
	expect(t, a.get(a.admin(), "/api/projects/WEB/schedule?from=x&to="+to), 422)
	events := make([]ScheduleEvent, maxScheduleEvents+1)
	if cut, more := capEvents(events); len(cut) != maxScheduleEvents || !more {
		t.Errorf("%d events after the cap, more %v", len(cut), more)
	}
}

func TestSeedRoadmapHasEveryKindOfEpic(t *testing.T) {
	a := newApp(t, 330)
	kinds := map[string]string{} // at risk, stalled, and one that ends before its due date
	early := ""
	for _, e := range roadmapOf(t, a, a.admin(), "WEB") {
		t.Logf("%s %q %s due %s projected %s closed %s risk %q children %d/%d", e.Key, e.Title, e.Category, e.DueDate, e.Projected, e.ClosedDate, e.Risk, e.DoneChildren, e.Children)
		kinds[e.Risk] = e.Key
		if e.Slip != nil && *e.Slip < 0 {
			early = e.Key
		}
	}
	if kinds["atRisk"] == "" || kinds["stalled"] == "" || early == "" {
		t.Errorf("WEB shows %v, early %q", kinds, early)
	}
}
