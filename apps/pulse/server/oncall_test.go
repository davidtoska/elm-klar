package main

import (
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// On-call tests (plan section 9). The clock is Sunday 13 December 2026 12:00 UTC; Aisha Rahman is on
// call for Payments primary until Monday 09:00 Oslo (08:00 UTC), then Marcus Lindqvist.

func utc(y int, m time.Month, d, h, min int) time.Time {
	return time.Date(y, m, d, h, min, 0, 0, time.UTC)
}

func ms(t time.Time) int64 { return t.UnixMilli() }

type shiftsReply struct {
	Layers []struct {
		LayerID int64     `json:"layerId"`
		Shifts  []spanOut `json:"shifts"`
	} `json:"layers"`
	Final []spanOut    `json:"final"`
	Gaps  []warningOut `json:"gaps"`
}

func (x *testServer) shifts(role string, schedule int, from, to time.Time) shiftsReply {
	x.t.Helper()
	w := x.get(role, fmt.Sprintf("/api/schedules/%d/shifts?from=%d&to=%d", schedule, ms(from), ms(to)))
	expect(x.t, w, 200)
	var r shiftsReply
	decodeBody(x.t, w, &r)
	return r
}

func (x *testServer) nowFor(schedule string) nowEntry {
	x.t.Helper()
	w := x.get("viewer", "/api/oncall/now")
	expect(x.t, w, 200)
	var r struct {
		Items []nowEntry `json:"items"`
	}
	decodeBody(x.t, w, &r)
	for _, e := range r.Items {
		if e.ScheduleName == schedule {
			return e
		}
	}
	x.t.Fatalf("no schedule %q", schedule)
	return nowEntry{}
}

func dailyLayer(name string, members []int64, from, to *int) map[string]any {
	l := map[string]any{"name": name, "rrule": "FREQ=DAILY;INTERVAL=1", "handoffMinute": 0, "startsOn": "2026-12-01", "members": members}
	if from != nil {
		l["restrictFrom"], l["restrictTo"] = *from, *to
	}
	return l
}

func scheduleBodyFor(layers ...map[string]any) map[string]any {
	return map[string]any{"name": "Test rota", "teamId": 3, "timeZone": "Europe/Oslo", "description": "", "layers": layers}
}

func TestOnCallLayers(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	// Seeded: Aisha now, Marcus next, for Payments primary.
	e := x.nowFor("Payments primary")
	if e.Current == nil || e.Current.User.Name != "Aisha Rahman" || e.Current.EndsAt != ms(utc(2026, 12, 14, 8, 0)) {
		t.Fatalf("now: %+v", e.Current)
	}
	if e.Next == nil || e.Next.User.Name != "Marcus Lindqvist" {
		t.Fatalf("next: %+v", e.Next)
	}
	// A higher layer wins inside its window: 10:00-12:00 Oslo is Jonas, the rest Aisha (user ids 4 and 5).
	a, b := 10*60, 12*60
	w := x.send("lead", "POST", "/api/schedules", scheduleBodyFor(dailyLayer("Base", []int64{4}, nil, nil), dailyLayer("Mornings", []int64{5}, &a, &b)))
	expect(t, w, 201)
	id := int(asMap(t, w)["id"].(float64))
	r := x.shifts("lead", id, utc(2026, 12, 14, 0, 0), utc(2026, 12, 15, 0, 0))
	var jonas time.Duration
	for _, s := range r.Final {
		if s.User != nil && s.User.ID == 5 {
			jonas += time.Duration(s.EndsAt-s.StartsAt) * time.Millisecond
			if s.StartsAt != ms(utc(2026, 12, 14, 9, 0)) {
				t.Errorf("Jonas starts at %d", s.StartsAt)
			}
		}
	}
	if jonas != 2*time.Hour || len(r.Gaps) != 0 {
		t.Fatalf("Jonas %v, gaps %v", jonas, r.Gaps)
	}
}

func TestOverrideWins(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	w := x.send("lead", "POST", "/api/schedules/1/overrides", map[string]any{"userId": 5, "startsAt": ms(utc(2026, 12, 13, 18, 0)), "endsAt": ms(utc(2026, 12, 14, 6, 0)), "reason": "Cover"})
	expect(t, w, 201)
	r := x.shifts("viewer", 1, utc(2026, 12, 13, 12, 0), utc(2026, 12, 14, 12, 0))
	users := []string{}
	for _, s := range r.Final {
		users = append(users, fmt.Sprintf("%s/%v", s.User.Name, s.OverrideID != nil))
	}
	want := "Aisha Rahman/false Jonas Økland/true Aisha Rahman/false Marcus Lindqvist/false"
	if strings.Join(users, " ") != want {
		t.Fatalf("%v", users)
	}
}

func TestOverrideOverlap422(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	body := func(from, to time.Time) map[string]any {
		return map[string]any{"userId": 5, "startsAt": ms(from), "endsAt": ms(to), "reason": ""}
	}
	expect(t, x.send("lead", "POST", "/api/schedules/1/overrides", body(utc(2026, 12, 15, 8, 0), utc(2026, 12, 15, 12, 0))), 201)
	before := x.count("overrides")
	w := x.send("lead", "POST", "/api/schedules/1/overrides", body(utc(2026, 12, 15, 10, 0), utc(2026, 12, 15, 14, 0)))
	expect(t, w, 422)
	m := asMap(t, w)
	if m["code"] != "overlap" || m["fields"].(map[string]any)["startsAt"] == nil || x.count("overrides") != before {
		t.Fatal(w.Body.String())
	}
	// Whole quarters of an hour only.
	expect(t, x.send("lead", "POST", "/api/schedules/1/overrides", body(utc(2026, 12, 16, 8, 7), utc(2026, 12, 16, 9, 0))), 422)
	// Next to each other is fine.
	expect(t, x.send("lead", "POST", "/api/schedules/1/overrides", body(utc(2026, 12, 15, 12, 0), utc(2026, 12, 15, 13, 0))), 201)
}

func TestShiftAcrossClockChange(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	longest := func(from, to time.Time) time.Duration {
		var d time.Duration
		for _, l := range x.shifts("viewer", 2, from, to).Layers {
			for _, s := range l.Shifts {
				d = max(d, time.Duration(s.EndsAt-s.StartsAt)*time.Millisecond)
			}
		}
		return d
	}
	if d := longest(utc(2026, 10, 24, 0, 0), utc(2026, 10, 27, 0, 0)); d != 25*time.Hour {
		t.Fatalf("25 October: %v", d)
	}
	if d := longest(utc(2026, 3, 28, 0, 0), utc(2026, 3, 31, 0, 0)); d != 24*time.Hour {
		t.Fatalf("29 March longest: %v", d)
	}
	short := false
	for _, l := range x.shifts("viewer", 2, utc(2026, 3, 28, 0, 0), utc(2026, 3, 31, 0, 0)).Layers {
		for _, s := range l.Shifts {
			short = short || time.Duration(s.EndsAt-s.StartsAt)*time.Millisecond == 23*time.Hour
		}
	}
	if !short {
		t.Fatal("no 23-hour shift on 29 March")
	}
}

func TestRestrictedLayer(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	r := x.shifts("viewer", 3, utc(2026, 12, 14, 0, 0), utc(2026, 12, 15, 0, 0))
	var people []spanOut
	for _, s := range r.Final {
		if s.User != nil {
			people = append(people, s)
		}
	}
	if len(people) != 1 || people[0].StartsAt != ms(utc(2026, 12, 14, 7, 0)) || people[0].EndsAt != ms(utc(2026, 12, 14, 15, 0)) {
		t.Fatalf("%+v", people)
	}
	if len(r.Gaps) != 2 {
		t.Fatalf("gaps %+v", r.Gaps)
	}
	// At noon someone is on, until 16:00 local (15:00 UTC); then nobody, and the next person is tomorrow.
	if e := x.nowFor("Fulfilment business hours"); e.Current == nil || e.Current.EndsAt != ms(utc(2026, 12, 13, 15, 0)) || e.Next == nil || e.Next.StartsAt != ms(utc(2026, 12, 14, 7, 0)) {
		t.Fatalf("%+v", e)
	}
}

func TestCoverageGap(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	if r := x.shifts("viewer", 3, utc(2026, 12, 14, 0, 0), utc(2026, 12, 21, 0, 0)); len(r.Gaps) == 0 {
		t.Fatal("no gaps over a week of office hours")
	}
	a, b := 8*60, 16*60
	w := x.send("lead", "POST", "/api/schedules", scheduleBodyFor(dailyLayer("Office", []int64{4}, &a, &b)))
	expect(t, w, 201)
	if warns, _ := asMap(t, w)["warnings"].([]any); len(warns) == 0 {
		t.Fatalf("a schedule with a gap is saved with warnings: %s", w.Body.String())
	}
}

func TestRRuleSubset(t *testing.T) {
	t.Parallel()
	good := map[string]int{"FREQ=DAILY;INTERVAL=1": 1, "FREQ=DAILY": 1, "FREQ=DAILY;INTERVAL=3": 3, "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO": 14, "RRULE:FREQ=WEEKLY;BYDAY=FR": 7}
	for text, days := range good {
		if got, _, _, err := parseRRule(text); err != nil || got != days {
			t.Errorf("%s: %d %v", text, got, err)
		}
	}
	for _, text := range []string{"FREQ=MONTHLY;INTERVAL=1", "FREQ=WEEKLY;INTERVAL=1", "FREQ=WEEKLY;BYDAY=MO,TU", "FREQ=DAILY;COUNT=3", "FREQ=DAILY;INTERVAL=0", "FREQ=DAILY;INTERVAL=x", "", "INTERVAL=2", "FREQ=DAILY;BYDAY=MO"} {
		if _, _, _, err := parseRRule(text); err == nil {
			t.Errorf("%q accepted", text)
		}
	}
	x := newTestServer(t)
	layer := dailyLayer("Base", []int64{4}, nil, nil)
	layer["rrule"] = "FREQ=MONTHLY;INTERVAL=1"
	w := x.send("lead", "POST", "/api/schedules", scheduleBodyFor(layer))
	expect(t, w, 422)
	if asMap(t, w)["fields"].(map[string]any)["layers.0.rrule"] == nil {
		t.Fatal(w.Body.String())
	}
	layer["rrule"], layer["startsOn"] = "FREQ=WEEKLY;INTERVAL=1;BYDAY=MO", "2026-12-15" // a Tuesday
	w = x.send("lead", "POST", "/api/schedules", scheduleBodyFor(layer))
	expect(t, w, 422)
	if asMap(t, w)["fields"].(map[string]any)["layers.0.startsOn"] == nil {
		t.Fatal(w.Body.String())
	}
	layer["startsOn"], layer["periodDays"] = "2026-12-14", 7 // the client never sends the period
	expect(t, x.send("lead", "POST", "/api/schedules", scheduleBodyFor(layer)), 400)
}

func TestEngineerOnlyOwnOverride(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	marcus := map[string]any{"userId": 5, "startsAt": ms(utc(2026, 12, 14, 12, 0)), "endsAt": ms(utc(2026, 12, 15, 12, 0)), "reason": ""}
	before := x.count("overrides")
	expect(t, x.send("engineer", "POST", "/api/schedules/1/overrides", marcus), 403)
	if x.count("overrides") != before {
		t.Fatal("a refused override was stored")
	}
	// Taking the shift oneself is allowed; so is a lead moving anyone, and admin anywhere.
	marcus["userId"] = 4
	expect(t, x.send("engineer", "POST", "/api/schedules/1/overrides", marcus), 201)
	expect(t, x.send("viewer", "POST", "/api/schedules/1/overrides", marcus), 403)
	expect(t, x.send("comms", "POST", "/api/schedules/1/overrides", marcus), 403)
	// Another team's schedule: the lead of Payments may not, the admin may.
	other := map[string]any{"userId": 10, "startsAt": ms(utc(2026, 12, 20, 8, 0)), "endsAt": ms(utc(2026, 12, 20, 9, 0)), "reason": ""}
	w := x.send("lead", "POST", "/api/schedules/3/overrides", other)
	expect(t, w, 403)
	if asMap(t, w)["code"] != "notYourTeam" {
		t.Fatal(w.Body.String())
	}
	expect(t, x.send("admin", "POST", "/api/schedules/3/overrides", other), 201)
}

func TestGiveAwayOwnShift(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	body := map[string]any{"userId": 5, "startsAt": ms(utc(2026, 12, 13, 18, 0)), "endsAt": ms(utc(2026, 12, 14, 6, 0)), "reason": "Dinner"}
	w := x.send("engineer", "POST", "/api/schedules/1/overrides", body)
	expect(t, w, 201)
	var notes int
	if err := x.store.db.QueryRow(`SELECT COUNT(*) FROM klar_notifications WHERE user_id=5 AND kind='oncall.override' AND params->>'change'='created' AND params->>'schedule'<>'' AND params->>'by'<>'' AND params->>'from'<params->>'to'`).Scan(&notes); err != nil || notes != 1 {
		t.Fatalf("Jonas was told %d times (%v)", notes, err)
	}
	// Now still Aisha; the evening is Jonas's; Aisha may take it back by removing the override.
	if e := x.nowFor("Payments primary"); e.Current.User.Name != "Aisha Rahman" {
		t.Fatalf("%+v", e.Current)
	}
	r := x.shifts("engineer", 1, utc(2026, 12, 13, 19, 0), utc(2026, 12, 13, 20, 0))
	if len(r.Final) != 1 || r.Final[0].User.Name != "Jonas Økland" {
		t.Fatalf("%+v", r.Final)
	}
	id := int(asMap(t, w)["id"].(float64))
	expect(t, x.send("engineer", "DELETE", fmt.Sprintf("/api/overrides/%d", id), nil), 200)
	// Giving away a stretch that is not wholly hers is refused.
	body["endsAt"] = ms(utc(2026, 12, 14, 12, 0))
	expect(t, x.send("engineer", "POST", "/api/schedules/1/overrides", body), 403)
}

func TestPolicyNow(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	w := x.get("viewer", "/api/policies/1/now")
	expect(t, w, 200)
	var p policyOut
	decodeBody(t, w, &p)
	if len(p.Levels) != 4 || p.Levels[0].User == nil || p.Levels[0].User.Name != "Aisha Rahman" || p.Levels[2].User.Name != "Marcus Lindqvist" {
		t.Fatalf("%s", w.Body.String())
	}
	if p.Services == 0 {
		t.Error("no service uses the Payments policy")
	}
	// Validation: levels and delays.
	bad := map[string]any{"name": "X", "teamId": 3, "repeat": 0, "levels": []any{}}
	expect(t, x.send("lead", "POST", "/api/policies", bad), 422)
	bad["levels"] = []any{map[string]any{"delayMinutes": 0, "targetKind": "user", "userId": 4}}
	w = x.send("lead", "POST", "/api/policies", bad)
	expect(t, w, 422)
	if asMap(t, w)["fields"].(map[string]any)["levels.0.delayMinutes"] == nil {
		t.Fatal(w.Body.String())
	}
	bad["levels"] = []any{map[string]any{"delayMinutes": 5, "targetKind": "schedule", "scheduleId": 1}}
	expect(t, x.send("lead", "POST", "/api/policies", bad), 201)
	expect(t, x.send("engineer", "POST", "/api/policies", bad), 403)
}

func TestMineIcs(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	w := x.get("engineer", "/api/oncall/mine.ics")
	expect(t, w, 200)
	body := w.Body.String()
	if !strings.HasPrefix(w.Header().Get("Content-Type"), "text/calendar") || !strings.HasPrefix(body, "BEGIN:VCALENDAR\r\n") ||
		!strings.Contains(body, "SUMMARY:On call: Payments primary") || !strings.Contains(body, "DTEND:20261214T080000Z") {
		t.Fatalf("%s", body)
	}
	mine := x.get("engineer", "/api/oncall/mine")
	expect(t, mine, 200)
	items := asMap(t, mine)["items"].([]any)
	if len(items) == 0 || items[0].(map[string]any)["scheduleName"] != "Payments primary" {
		t.Fatal(mine.Body.String())
	}
	expect(t, x.get("engineer", "/api/oncall/mine?from=1&to=99999999999999"), 422)
	_ = httptest.NewRecorder
}
