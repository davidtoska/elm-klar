package main

import (
	"fmt"
	"testing"
)

// stepSection asks for a status with the version and capacity the section has now.
func (a *testApp) stepSection(id int64, status string) reply {
	row := a.sectionRow(id)
	return a.do("PUT", fmt.Sprintf("/api/sections/%d", id), map[string]any{"version": row["version"], "capacity": row["capacity"], "status": status}, opts{cookie: a.registrar()})
}

func TestCancelSectionFreesStudentsAndLessons(t *testing.T) {
	a := newApp(t, true)
	id := a.one(`SELECT s.id FROM sections s JOIN terms t ON t.id=s.term_id WHERE t.status='grading' AND s.enrolled_count>1
		AND EXISTS (SELECT 1 FROM lessons l WHERE l.section_id=s.id AND l.register_status='taken' AND l.status<>'cancelled')
		AND EXISTS (SELECT 1 FROM lessons l WHERE l.section_id=s.id AND l.register_status='none' AND l.date>'2026-12-14') ORDER BY s.id LIMIT 1`)
	enrolled := a.one(`SELECT count(*) FROM enrollments WHERE section_id=? AND status='enrolled'`, id)
	open := a.one(`SELECT count(*) FROM lessons WHERE section_id=? AND register_status='none' AND status<>'cancelled'`, id)
	taken := a.one(`SELECT count(*) FROM lessons WHERE section_id=? AND register_status='taken' AND status<>'cancelled'`, id)
	if enrolled == 0 || open == 0 || taken == 0 {
		t.Fatalf("the fixture needs students (%d) and lessons with (%d) and without (%d) a register", enrolled, taken, open)
	}
	if got := a.sectionRow(id)["openLessons"]; got != float64(open) {
		t.Fatalf("openLessons %v, want %d", got, open)
	}
	// one of the lessons falls on a no-school day: removing that day must not bring it back
	day := ""
	if err := a.store.db.QueryRow(`SELECT MAX(date) FROM lessons WHERE section_id=? AND register_status='none' AND status<>'cancelled'`, id).Scan(&day); err != nil {
		t.Fatal(err)
	}
	ev := a.do("POST", "/api/calendar", map[string]any{"title": "Planning", "kind": "event", "fromDate": day, "toDate": day, "noSchool": true, "audience": "all"}, opts{cookie: a.registrar()})
	if ev.status != 201 {
		t.Fatalf("no-school day: %d %s", ev.status, ev.body)
	}
	if r := a.stepSection(id, "cancelled"); r.status != 200 || r.json()["status"] != "cancelled" || r.json()["enrolled"] != 0.0 || r.json()["openLessons"] != 0.0 {
		t.Fatalf("cancel: %d %s", r.status, r.body)
	}
	if n := a.one(`SELECT count(*) FROM enrollment_events ev JOIN enrollments e ON e.id=ev.enrollment_id WHERE e.section_id=? AND ev.kind='dropped' AND ev.note='The section was cancelled.'`, id); n != enrolled {
		t.Errorf("%d events for %d students", n, enrolled)
	}
	if n := a.one(`SELECT count(*) FROM lessons WHERE section_id=? AND status='cancelled' AND cancel_reason='The section was cancelled.' AND calendar_event_id IS NULL`, id); n < open {
		t.Errorf("%d lessons cancelled, want at least %d", n, open)
	}
	if n := a.one(`SELECT count(*) FROM lessons WHERE section_id=? AND register_status='taken' AND status<>'cancelled'`, id); n != taken {
		t.Errorf("%d lessons with a register stand, want %d", n, taken)
	}
	if n := a.one(`SELECT count(*) FROM lessons WHERE calendar_event_id IS NOT NULL AND section_id=?`, id); n != 0 {
		t.Errorf("%d lessons still belong to a no-school day", n)
	}

	// nothing brings a lesson back
	lesson := a.one(`SELECT id FROM lessons WHERE section_id=? AND status='cancelled' LIMIT 1`, id)
	version := a.one(`SELECT version FROM lessons WHERE id=?`, lesson)
	if r := a.patchLesson(lesson, map[string]any{"version": version, "status": "scheduled"}, a.registrar()); r.status != 409 || r.json()["code"] != "sectionCancelled" {
		t.Errorf("restore: %d %s", r.status, r.body)
	}
	if r := a.do("POST", "/api/lessons", map[string]any{"sectionId": id, "date": "2026-12-15", "period": 7}, opts{cookie: a.registrar()}); r.status != 409 || r.json()["code"] != "sectionCancelled" {
		t.Errorf("extra lesson: %d %s", r.status, r.body)
	}
	if r := a.do("POST", "/api/meetings", map[string]any{"sectionId": id, "effectiveFrom": "2026-12-15", "weekday": 2, "period": 7, "length": 1}, opts{cookie: a.registrar()}); r.status != 409 || r.json()["code"] != "sectionCancelled" {
		t.Errorf("weekly meeting: %d %s", r.status, r.body)
	}
}

func TestCloseSectionEmptiesTheWaitingList(t *testing.T) {
	a := newApp(t, true)
	id, _ := chemistry(a)
	before := a.sectionRow(id)
	if before["waiting"] == 0.0 || before["enrolled"] == 0.0 {
		t.Fatalf("the fixture has a roster and a waiting list: %v", before)
	}
	lessons := a.one(`SELECT count(*) FROM lessons WHERE section_id=? AND status<>'cancelled'`, id)
	r := a.stepSection(id, "closed")
	if r.status != 200 || r.json()["status"] != "closed" || r.json()["waiting"] != 0.0 || r.json()["enrolled"] != before["enrolled"] {
		t.Fatalf("close: %d %s", r.status, r.body)
	}
	if n := a.one(`SELECT count(*) FROM lessons WHERE section_id=? AND status<>'cancelled'`, id); n != lessons {
		t.Errorf("%d lessons stand, want %d", n, lessons)
	}
}

func TestSectionStepsHaveNoWayBack(t *testing.T) {
	a := newApp(t, true)
	id, _ := chemistry(a)
	if r := a.stepSection(id, "planned"); r.status != 409 || r.json()["code"] != "invalidTransition" {
		t.Errorf("open to planned: %d %s", r.status, r.body)
	}
	if r := a.stepSection(id, "cancelled"); r.status != 200 {
		t.Fatalf("cancel: %d %s", r.status, r.body)
	}
	for _, to := range []string{"open", "planned", "closed"} {
		if r := a.stepSection(id, to); r.status != 409 || r.json()["code"] != "invalidTransition" {
			t.Errorf("cancelled to %s: %d %s", to, r.status, r.body)
		}
	}
	row := a.sectionRow(id)
	if r := a.do("PUT", fmt.Sprintf("/api/sections/%d", id), map[string]any{"version": row["version"], "capacity": 30, "status": "cancelled"}, opts{cookie: a.registrar()}); r.status != 409 {
		t.Errorf("capacity of a cancelled section: %d %s", r.status, r.body)
	}
}

// campus-f1-8: the students of a term that has not started were enrolled before today, not on its first day.
func TestSeededEnrolmentEventsAreInThePast(t *testing.T) {
	a := newApp(t, true)
	if n := a.one(`SELECT count(*) FROM enrollment_events WHERE at>?`, formatMoment(testNow)); n != 0 {
		t.Errorf("%d enrolment events after now", n)
	}
	if n := a.one(`SELECT count(*) FROM enrollments WHERE enrolled_at>?`, formatMoment(testNow)); n != 0 {
		t.Errorf("%d enrolments after now", n)
	}
}
