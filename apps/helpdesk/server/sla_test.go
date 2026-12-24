package main

import (
	"testing"
	"time"
)

// The calendars and plans come from the seed, so the tests also prove the seeded data.
const (
	calAlways = 1
	calOslo   = 3
)

func loadCal(t *testing.T, e *env, id int) *Calendar {
	t.Helper()
	cal, err := loadCalendar(e.store.db, id)
	if err != nil {
		t.Fatal(err)
	}
	return cal
}

// oslo is a local wall-clock moment of the desk's zone.
func oslo(t *testing.T, y int, m time.Month, d, h, min int) time.Time {
	t.Helper()
	loc, err := time.LoadLocation("Europe/Oslo")
	if err != nil {
		t.Fatal(err)
	}
	return time.Date(y, m, d, h, min, 0, 0, loc)
}

func TestAddMinutesSkipsNightsAndWeekends(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	cal := loadCal(t, e, calOslo)
	got := cal.addMinutes(oslo(t, 2026, 12, 11, 16, 30), 60)
	if want := oslo(t, 2026, 12, 14, 8, 30); !got.Equal(want) {
		t.Fatalf("Fri 16:30 + 60 = %v, want %v", got.In(cal.loc), want)
	}
	// Started outside the hours: counting begins at the next opening.
	got = cal.addMinutes(oslo(t, 2026, 12, 12, 11, 0), 30)
	if want := oslo(t, 2026, 12, 14, 8, 30); !got.Equal(want) {
		t.Fatalf("Sat 11:00 + 30 = %v, want %v", got.In(cal.loc), want)
	}
	// A whole day and more: 540 minutes is exactly one 08:00-17:00 day.
	got = cal.addMinutes(oslo(t, 2026, 12, 14, 8, 0), 540)
	if want := oslo(t, 2026, 12, 14, 17, 0); !got.Equal(want) {
		t.Fatalf("540 minutes from 08:00 = %v, want %v", got.In(cal.loc), want)
	}
}

func TestAddMinutesSkipsHoliday(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	cal := loadCal(t, e, calOslo)
	got := cal.addMinutes(oslo(t, 2027, 5, 14, 16, 30), 60)
	if want := oslo(t, 2027, 5, 18, 8, 30); !got.Equal(want) {
		t.Fatalf("Fri 14 May 2027 16:30 + 60 = %v, want %v (17 May is a holiday)", got.In(cal.loc), want)
	}
}

func TestMinutesBetweenAcrossDaylightSaving(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	cal := loadCal(t, e, calOslo)
	if got := cal.minutesBetween(oslo(t, 2026, 3, 27, 16, 0), oslo(t, 2026, 3, 30, 9, 0)); got != 120 {
		t.Fatalf("Fri 16:00 to Mon 09:00 = %d, want 120", got)
	}
	if got := cal.minutesBetween(oslo(t, 2026, 12, 14, 9, 0), oslo(t, 2026, 12, 14, 9, 0)); got != 0 {
		t.Fatalf("empty span = %d", got)
	}
	// Pause Fri 16:00, resume Mon 10:00: 60 + 120 business minutes.
	if got := cal.minutesBetween(oslo(t, 2026, 12, 11, 16, 0), oslo(t, 2026, 12, 14, 10, 0)); got != 180 {
		t.Fatalf("paused minutes = %d, want 180", got)
	}
}

func TestAlwaysCalendarIsWallClock(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	cal := loadCal(t, e, calAlways)
	// The clock changes on Sunday 29 March: the day is 23 hours long.
	if got := cal.minutesBetween(oslo(t, 2026, 3, 28, 12, 0), oslo(t, 2026, 3, 29, 12, 0)); got != 1380 {
		t.Fatalf("Sat noon to Sun noon = %d, want 1380", got)
	}
	from := oslo(t, 2026, 12, 12, 23, 0)
	if got := cal.addMinutes(from, 120); !got.Equal(from.Add(2 * time.Hour)) {
		t.Fatalf("24/7 + 120 = %v", got)
	}
}

func TestEasterAndHolidays(t *testing.T) {
	for year, want := range map[int]string{2026: "2026-04-05", 2027: "2027-03-28", 2024: "2024-03-31", 2025: "2025-04-20"} {
		if got := easterSunday(year).Format("2006-01-02"); got != want {
			t.Fatalf("Easter %d = %s, want %s", year, got, want)
		}
	}
	dates := map[string]bool{}
	for _, h := range norwegianHolidays(2026) {
		if dates[h.Date] {
			t.Fatalf("date %s twice", h.Date)
		}
		dates[h.Date] = true
	}
	for _, d := range []string{"2026-01-01", "2026-04-02", "2026-04-03", "2026-04-06", "2026-05-01", "2026-05-14", "2026-05-17", "2026-05-25", "2026-12-25", "2026-12-26"} {
		if !dates[d] {
			t.Fatalf("2026 holidays lack %s", d)
		}
	}
	if len(dates) != 10 {
		t.Fatalf("2026 has %d holidays, want 10", len(dates))
	}
	// 2027: Whit Monday and 17 May are the same day, so one row.
	if n := len(norwegianHolidays(2027)); n != 9 {
		t.Fatalf("2027 has %d holiday dates, want 9", n)
	}
	// The seed writes four years on the two calendars that observe them, none on Always.
	e := newEnv(t)
	for id, want := range map[int]int{1: 0, 2: 4*10 - 1, 3: 4*10 - 1} {
		var n int
		e.store.db.QueryRow(`SELECT COUNT(*) FROM holidays WHERE calendar_id=?`, id).Scan(&n)
		if n != want {
			t.Fatalf("calendar %d has %d holidays, want %d", id, n, want)
		}
	}
}

func TestPlanChoiceByOrganisationAndQueue(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	plans, err := loadSlaPlans(e.store.db)
	if err != nil {
		t.Fatal(err)
	}
	for plan, want := range map[string]string{"enterprise": "Enterprise 24/7", "business": "Business", "standard": "Standard", "": "Standard"} {
		if p := choosePlan(plans, plan, 1); p == nil || p.Name != want {
			t.Fatalf("organisation plan %q chose %v, want %s", plan, p, want)
		}
	}
	// A queue plan placed first wins for its queue only; an inactive plan never wins.
	q2 := 2
	special := SlaPlan{ID: 99, Name: "Billing", Position: 0, Active: true, MatchQueueID: &q2}
	withQueue := append([]SlaPlan{special}, plans...)
	if p := choosePlan(withQueue, "enterprise", 2); p.Name != "Billing" {
		t.Fatalf("queue 2 chose %s", p.Name)
	}
	if p := choosePlan(withQueue, "enterprise", 3); p.Name != "Enterprise 24/7" {
		t.Fatalf("queue 3 chose %s", p.Name)
	}
	withQueue[0].Active = false
	if p := choosePlan(withQueue, "enterprise", 2); p.Name != "Enterprise 24/7" {
		t.Fatalf("inactive plan chose %s", p.Name)
	}
	std := plans[2]
	if tg, ok := std.targetFor("urgent"); !ok || tg.FirstResponseMinutes != 60 || tg.NextResponseMinutes != 120 || tg.ResolutionMinutes != 480 {
		t.Fatalf("standard urgent target %+v", tg)
	}
}

func TestAtRiskAt(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	cal := loadCal(t, e, calOslo)
	start := oslo(t, 2026, 12, 14, 8, 0)
	// Target 60: at risk after 45 elapsed business minutes (15 left).
	if got := cal.atRiskAt(start, 60, 0); !got.Equal(start.Add(45 * time.Minute)) {
		t.Fatalf("target 60 at risk at %v", got.In(cal.loc))
	}
	// Target 480: 96 left, so after 384.
	if got := cal.atRiskAt(start, 480, 0); got.Sub(start) != 384*time.Minute {
		t.Fatalf("target 480 at risk at %v", got.In(cal.loc))
	}
	if cal.minutesBetween(start, cal.atRiskAt(start, 480, 0)) != 384 {
		t.Fatal("target 480 is not 384 business minutes in")
	}
	// Paused minutes move the point later by the same business minutes.
	if got := cal.atRiskAt(start, 60, 180); cal.minutesBetween(start, got) != 225 {
		t.Fatalf("with 180 paused, at risk after %d minutes, want 225", cal.minutesBetween(start, got))
	}
}

func TestSlaPlansRoute(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	var out struct{ Items []SlaPlan }
	if status := c.get("/api/sla/plans", &out); status != 200 || len(out.Items) != 3 {
		t.Fatalf("plans: %d %+v", status, out)
	}
	for _, p := range out.Items {
		if len(p.Targets) != 4 {
			t.Fatalf("plan %s has %d target rows", p.Name, len(p.Targets))
		}
		for i, tg := range p.Targets {
			if tg.Priority != slaPriorityOrder[i] || tg.FirstResponseMinutes < 1 || tg.NextResponseMinutes < tg.FirstResponseMinutes || tg.ResolutionMinutes < tg.NextResponseMinutes {
				t.Fatalf("plan %s target %d: %+v", p.Name, i, tg)
			}
		}
	}
	var cals struct{ Items []calendarJSON }
	if status := c.get("/api/calendars", &cals); status != 200 || len(cals.Items) != 3 {
		t.Fatalf("calendars: %d", status)
	}
	if n := len(cals.Items[2].Hours); n != 5 {
		t.Fatalf("Oslo office has %d hour rows, want 5", n)
	}
}
