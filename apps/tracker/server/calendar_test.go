package main

import (
	"fmt"
	"testing"
)

type calendarAnswer struct {
	Items     []ScheduleEvent
	Truncated bool
}

func TestCalendarCapsAndVisibility(t *testing.T) {
	a := newApp(t, 300)
	vera, tora, mia := a.viewer(), a.login("tora@northwind.test", "tracker-lead-2"), a.member()
	const month = "from=2026-12-01&to=2026-12-31"
	read := func(token, query string) calendarAnswer {
		t.Helper()
		r := a.get(token, "/api/calendar?"+query)
		expect(t, r, 200)
		var out calendarAnswer
		r.into(t, &out)
		return out
	}
	of := func(c calendarAnswer, match func(ScheduleEvent) bool) (n int) {
		for _, e := range c.Items {
			if match(e) {
				n++
			}
		}
		return n
	}
	must := func(q string, args ...any) {
		t.Helper()
		if _, err := a.store.db.Exec(q, args...); err != nil {
			t.Fatal(err)
		}
	}

	// LAB is private: Tora is a member, Vera is not.
	lab, web := a.count(`SELECT id FROM projects WHERE key='LAB'`), a.count(`SELECT id FROM projects WHERE key='WEB'`)
	must(`INSERT INTO releases(project,name,target_date) VALUES(?,'lab 9.0','2026-12-20')`, lab)
	isLab := func(e ScheduleEvent) bool { return e.Project == "LAB" }
	if of(read(tora, month), isLab) == 0 || of(read(vera, month), isLab) != 0 {
		t.Error("a private project shows for its members only")
	}
	expect(t, a.get(vera, "/api/calendar?projects=LAB&"+month), 404)
	expect(t, a.get(vera, "/api/calendar?projects=WEB,NOPE&"+month), 404)
	if c := read(tora, "projects=LAB&"+month); len(c.Items) == 0 || of(c, isLab) != len(c.Items) {
		t.Errorf("only LAB: %+v", c.Items)
	}
	expect(t, a.get(a.login("gus@fjordbank.test", "tracker-guest-1"), "/api/calendar?"+month), 403)
	expect(t, a.get(vera, "/api/calendar?from=2026-12-01&to=2027-03-01"), 422)
	expect(t, a.get(vera, "/api/calendar?from=x&to=2027-03-01"), 422)

	// Dated issues: mine always, nobody's only when overdue, another person's never.
	me, other := a.count(`SELECT id FROM users WHERE email='mia@northwind.test'`), a.count(`SELECT id FROM users WHERE email='ivar@northwind.test'`)
	must(`UPDATE issues SET due_date='' WHERE type<>'epic'`)
	open := []int{}
	rows, err := a.store.db.Query(`SELECT i.id FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.project=? AND i.type<>'epic' AND w.category<>'done' AND i.deleted_at='' ORDER BY i.id LIMIT 6`, web)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var id int
		_ = rows.Scan(&id)
		open = append(open, id)
	}
	rows.Close()
	due := func(i int, day string, who any) {
		must(`UPDATE issues SET due_date=?,assignee=? WHERE id=?`, day, who, open[i])
	}
	due(0, "2026-12-29", me)
	due(1, "2026-12-02", me)
	due(2, "2026-12-02", nil)
	due(3, "2026-12-29", nil)
	due(4, "2026-12-29", other)
	due(5, "2026-12-03", me)
	must(`UPDATE issues SET deleted_at='2026-12-04T00:00:00Z' WHERE id=?`, open[5])
	got := map[int64]string{}
	for _, e := range read(mia, "projects=web&"+month).Items {
		if e.Kind == "issue" {
			got[e.ID] = e.State
		}
	}
	want := map[int64]string{int64(open[0]): "open", int64(open[1]): "overdue", int64(open[2]): "overdue"}
	if fmt.Sprint(got) != fmt.Sprint(want) {
		t.Errorf("dated issues %v, want %v", got, want)
	}

	for i := 0; i < maxScheduleEvents+5; i++ {
		must(`INSERT INTO releases(project,name,target_date) VALUES(?,?,'2026-12-21')`, web, fmt.Sprintf("many %d", i))
	}
	c := read(mia, month)
	if len(c.Items) != maxScheduleEvents || !c.Truncated {
		t.Errorf("%d events, truncated %v", len(c.Items), c.Truncated)
	}
	for i := 1; i < len(c.Items); i++ {
		if c.Items[i].StartDate < c.Items[i-1].StartDate {
			t.Fatal("the events come by start")
		}
	}
	if c = read(mia, "from=2026-12-22&to=2026-12-31"); c.Truncated {
		t.Error("a period without the many is whole")
	}
}
