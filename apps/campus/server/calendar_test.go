package main

import (
	"fmt"
	"testing"
)

// calendarDay is a school day after the clock day with lessons and no register.
func (a *testApp) calendarDay() string {
	a.t.Helper()
	var day string
	err := a.store.db.QueryRow(`SELECT date FROM lessons WHERE date>'2026-12-14' AND date NOT IN (SELECT date FROM lessons WHERE register_status='taken')
		GROUP BY date HAVING count(*)>5 AND sum(status='cancelled')=0 ORDER BY date LIMIT 1`).Scan(&day)
	if err != nil {
		a.t.Fatal(err)
	}
	return day
}

func eventBody(title, from, to string, noSchool bool) map[string]any {
	return map[string]any{"title": title, "kind": "event", "fromDate": from, "toDate": to, "startsMin": nil, "endsMin": nil,
		"noSchool": noSchool, "audience": "all", "description": ""}
}

func TestNoSchoolDayCancelsLessons(t *testing.T) {
	a := newApp(t, true)
	reg, day := a.registrar(), a.calendarDay()
	lessons := a.one(`SELECT count(*) FROM lessons WHERE date=?`, day)
	body := eventBody("Planning day", day, day, true)
	p := a.do("POST", "/api/calendar/preview", body, opts{cookie: reg})
	if p.status != 200 || p.json()["cancels"] != float64(lessons) || p.json()["registers"] != float64(0) {
		t.Fatalf("preview %d %s, want %d lessons", p.status, p.body, lessons)
	}
	r := a.do("POST", "/api/calendar", body, opts{cookie: reg})
	if r.status != 201 || r.json()["lessonsCancelled"] != float64(lessons) {
		t.Fatalf("create %d %s, want %d cancelled", r.status, r.body, lessons)
	}
	id := int64(r.json()["event"].(map[string]any)["id"].(float64))
	if n := a.one(`SELECT count(*) FROM lessons WHERE date=? AND status='cancelled' AND calendar_event_id=? AND cancel_reason='Planning day'`, day, id); n != lessons {
		t.Errorf("%d lessons carry the event, want %d", n, lessons)
	}
	if n := a.one(`SELECT count(*) FROM klar_audit WHERE action='calendar.create'`); n != 1 {
		t.Errorf("%d audit rows", n)
	}
	// roles: a teacher reads the calendar and writes nothing, a guardian does neither
	for _, x := range []struct {
		method, path string
		body         any
	}{{"POST", "/api/calendar", body}, {"POST", "/api/calendar/preview", body}, {"PUT", fmt.Sprintf("/api/calendar/%d", id), body}, {"DELETE", fmt.Sprintf("/api/calendar/%d", id), map[string]any{"version": 1}}} {
		for name, cookie := range map[string]string{"teacher": a.ingrid(), "guardian": a.kari()} {
			if r := a.do(x.method, x.path, x.body, opts{cookie: cookie}); r.status != 403 {
				t.Errorf("%s %s as %s: %d, want 403", x.method, x.path, name, r.status)
			}
		}
	}
	if r := a.get("/api/calendar?from="+day+"&to="+day, a.ingrid()); r.status != 200 {
		t.Errorf("a teacher reads the calendar: %d", r.status)
	}
	// fields
	for field, change := range map[string]map[string]any{
		"title": {"title": " "}, "toDate": {"toDate": "2026-01-01"}, "kind": {"kind": "party"}, "noSchool": {"startsMin": 540}, "audience": {"audience": "x"},
	} {
		b := eventBody("X", day, day, true)
		for k, v := range change {
			b[k] = v
		}
		r := a.do("POST", "/api/calendar", b, opts{cookie: reg})
		if f, _ := r.json()["fields"].(map[string]any); r.status != 422 || f[field] == nil {
			t.Errorf("%s: %d %s", field, r.status, r.body)
		}
	}
}

func TestNoSchoolDayRefusedWithRegisters(t *testing.T) {
	a := newApp(t, true)
	var day string
	if err := a.store.db.QueryRow(`SELECT date FROM lessons WHERE register_status='taken' ORDER BY date DESC LIMIT 1`).Scan(&day); err != nil {
		t.Fatal(err)
	}
	taken := a.one(`SELECT count(*) FROM lessons WHERE date=? AND register_status='taken'`, day)
	events, cancelled := a.one(`SELECT count(*) FROM calendar_events`), a.one(`SELECT count(*) FROM lessons WHERE status='cancelled'`)
	r := a.do("POST", "/api/calendar", eventBody("Closed", day, day, true), opts{cookie: a.registrar(), lang: "nb"})
	if r.status != 409 || r.json()["code"] != "registersTaken" || r.json()["message"] != fmt.Sprintf("%d timer disse dagene har ført oppmøte, så dagene kan ikke merkes som skolefri.", taken) {
		t.Fatalf("%d %s, want registersTaken with %d", r.status, r.body, taken)
	}
	if a.one(`SELECT count(*) FROM calendar_events`) != events || a.one(`SELECT count(*) FROM lessons WHERE status='cancelled'`) != cancelled {
		t.Error("the refused day left something behind")
	}
	if r = a.do("POST", "/api/calendar", eventBody("Concert", day, day, false), opts{cookie: a.registrar()}); r.status != 201 {
		t.Errorf("an ordinary event on the same day: %d %s", r.status, r.body)
	}
}

func TestNoSchoolDayRestore(t *testing.T) {
	a := newApp(t, true)
	adm, day := a.admin(), a.calendarDay()
	// one lesson has a substitute and one was cancelled by hand: neither may change by the round trip
	sub := a.one(`SELECT id FROM lessons WHERE date=? ORDER BY id LIMIT 1`, day)
	hand := a.one(`SELECT id FROM lessons WHERE date=? ORDER BY id LIMIT 1 OFFSET 1`, day)
	for _, q := range []string{`UPDATE lessons SET status='substituted' WHERE id=` + fmt.Sprint(sub), `UPDATE lessons SET status='cancelled',cancel_reason='Trip' WHERE id=` + fmt.Sprint(hand)} {
		if _, err := a.store.db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	lessons := a.one(`SELECT count(*) FROM lessons WHERE date=?`, day)
	first := a.do("POST", "/api/calendar", eventBody("Storm", day, day, true), opts{cookie: adm}).json()
	if first["lessonsCancelled"] != float64(lessons-1) {
		t.Fatalf("%v cancelled, want %d", first["lessonsCancelled"], lessons-1)
	}
	second := a.do("POST", "/api/calendar", eventBody("Repairs", day, day, true), opts{cookie: adm}).json()
	id := func(j map[string]any) int64 { return int64(j["event"].(map[string]any)["id"].(float64)) }

	// another no-school day still covers the date: nothing comes back
	r := a.do("DELETE", fmt.Sprintf("/api/calendar/%d", id(first)), map[string]any{"version": 1}, opts{cookie: adm})
	if r.status != 200 || r.json()["lessonsRestored"] != float64(0) {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if n := a.one(`SELECT count(*) FROM lessons WHERE date=? AND calendar_event_id=?`, day, id(second)); n != lessons-1 {
		t.Errorf("%d lessons went over to the other day off, want %d", n, lessons-1)
	}
	path := fmt.Sprintf("/api/calendar/%d", id(second))
	body := eventBody("Repairs", day, day, false)
	if r = a.do("PUT", path, body, opts{cookie: adm}); r.status != 422 {
		t.Errorf("no version: %d", r.status)
	}
	body["version"] = 7
	if r = a.do("PUT", path, body, opts{cookie: adm}); r.status != 409 || r.json()["current"] == nil {
		t.Errorf("an old version: %d %s", r.status, r.body)
	}
	body["version"] = 1
	if r = a.do("PUT", path, body, opts{cookie: adm}); r.status != 200 || r.json()["lessonsRestored"] != float64(lessons-1) {
		t.Fatalf("unmark: %d %s, want %d restored", r.status, r.body, lessons-1)
	}
	if a.one(`SELECT count(*) FROM lessons WHERE id=? AND status='substituted'`, sub) != 1 {
		t.Error("the substituted lesson came back as something else")
	}
	if a.one(`SELECT count(*) FROM lessons WHERE id=? AND status='cancelled' AND cancel_reason='Trip'`, hand) != 1 {
		t.Error("the lesson cancelled by hand came back")
	}
	if n := a.one(`SELECT count(*) FROM lessons WHERE date=? AND (calendar_event_id IS NOT NULL OR status_before<>'')`, day); n != 0 {
		t.Errorf("%d lessons keep a trace", n)
	}
	if r = a.do("DELETE", path, map[string]any{"version": 2}, opts{cookie: adm}); r.status != 200 {
		t.Errorf("remove: %d %s", r.status, r.body)
	}
	if r = a.do("DELETE", path, map[string]any{"version": 2}, opts{cookie: adm}); r.status != 404 {
		t.Errorf("remove again: %d", r.status)
	}
}
