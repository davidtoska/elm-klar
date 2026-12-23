package main

import "testing"

func TestNextSprintSuggestion(t *testing.T) {
	cases := []struct{ start, end, today, wantStart, wantEnd string }{
		{"2026-12-07", "2026-12-18", "2026-12-16", "2026-12-21", "2027-01-01"}, // Friday to Monday, same length
		{"2026-01-05", "2026-01-16", "2026-12-16", "2026-12-16", "2026-12-27"}, // long ago: never before today
		{"", "", "2026-12-16", "2026-12-21", "2027-01-01"},                     // the first sprint: two weeks from Monday
	}
	for _, c := range cases {
		if s, e := nextSprintPeriod(c.start, c.end, c.today); s != c.wantStart || e != c.wantEnd {
			t.Errorf("after %s..%s: %s..%s, want %s..%s", c.start, c.end, s, e, c.wantStart, c.wantEnd)
		}
	}
	if got := nextSprintName("WEB", "WEB Sprint 9"); got != "WEB Sprint 10" {
		t.Errorf("name %q", got)
	}
	if got := nextSprintName("LAB", ""); got != "LAB Sprint 1" {
		t.Errorf("first name %q", got)
	}
	a := newApp(t, 300)
	var n NextSprint
	r := a.get(a.lead(), "/api/projects/WEB/next-sprint")
	expect(t, r, 200)
	r.into(t, &n)
	last := ""
	_ = a.store.db.QueryRow(`SELECT end_date FROM sprints WHERE project=1 ORDER BY end_date DESC LIMIT 1`).Scan(&last)
	if n.StartDate <= last || n.Name == "" || n.EndDate <= n.StartDate {
		t.Fatalf("suggestion %+v after %s", n, last)
	}
	// A lead of another project and a member may not plan here; a guest does not learn the project exists.
	expect(t, a.get(a.tora(), "/api/projects/WEB/next-sprint"), 403)
	expect(t, a.get(a.member(), "/api/projects/WEB/next-sprint"), 403)
	expect(t, a.get(a.as(roleGuest), "/api/projects/WEB/next-sprint"), 403)
	expect(t, a.get(a.admin(), "/api/projects/NOPE/next-sprint"), 404)
}
