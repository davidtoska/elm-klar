package main

import (
	"encoding/json"
	"fmt"
	"testing"
)

// a plain single lesson of a later day: no register, a room and a teacher
func (a *testApp) plainLesson() (id, version int64) {
	id = a.one(`SELECT id FROM lessons WHERE date='2026-12-16' AND status='scheduled' AND room_id IS NOT NULL AND teacher_id IS NOT NULL AND length=1 AND register_status='none' ORDER BY id LIMIT 1`)
	return id, a.one(`SELECT version FROM lessons WHERE id=?`, id)
}

func (a *testApp) patchLesson(id int64, body map[string]any, cookie string) reply {
	return a.do("PATCH", fmt.Sprintf("/api/lessons/%d", id), body, opts{cookie: cookie})
}

func (a *testApp) suggestions(id int64) []map[string]any {
	a.t.Helper()
	r := a.get(fmt.Sprintf("/api/timetable/suggest?lesson=%d&scope=week", id), a.registrar())
	if r.status != 200 {
		a.t.Fatalf("suggest: %d %s", r.status, r.body)
	}
	var out []map[string]any
	for _, s := range r.json()["suggestions"].([]any) {
		out = append(out, s.(map[string]any))
	}
	return out
}

// a suggestion in another period or on another day than the lesson's own; period is a first
// period after a break when snap is set
func (a *testApp) elsewhere(id int64, snap bool) map[string]any {
	a.t.Helper()
	period := a.one(`SELECT p.number FROM lessons l JOIN periods p ON p.id=l.period_id WHERE l.id=?`, id)
	for _, s := range a.suggestions(id) {
		p := int64(s["period"].(float64))
		if s["date"] == "2026-12-16" && p == period {
			continue
		}
		if snap && p != 3 && p != 5 && p != 7 {
			continue
		}
		return s
	}
	a.t.Fatal("no suggestion elsewhere")
	return nil
}

func clashKinds(r reply) []string {
	cur, _ := r.json()["current"].(map[string]any)
	var out []string
	if cur == nil {
		return out
	}
	for _, c := range cur["clashes"].([]any) {
		out = append(out, c.(map[string]any)["kind"].(string))
	}
	return out
}

func has(list []string, k string) bool {
	for _, x := range list {
		if x == k {
			return true
		}
	}
	return false
}

func TestMoveThisLessonOnly(t *testing.T) {
	a := newApp(t, true)
	id, v := a.plainLesson()
	meeting := a.one(`SELECT COALESCE(meeting_id,0) FROM lessons WHERE id=?`, id)
	before := a.count("lessons")
	sug := a.suggestions(id)
	if len(sug) == 0 || len(sug) > 8 {
		t.Fatalf("suggestions: %d", len(sug))
	}
	s := sug[0]
	r := a.patchLesson(id, map[string]any{"version": v, "date": s["date"], "period": s["period"], "roomId": s["roomId"]}, a.registrar())
	if r.status != 200 {
		t.Fatalf("move: %d %s", r.status, r.body)
	}
	if a.one(`SELECT meeting_id FROM lessons WHERE id=?`, id) != meeting || a.count("lessons") != before {
		t.Error("the meeting or the lesson count changed")
	}
	if got := r.json()["status"]; got != "moved" {
		t.Errorf("status %v", got)
	}
	if r = a.patchLesson(id, map[string]any{"version": v, "note": "late"}, a.registrar()); r.status != 409 {
		t.Errorf("a stale version: %d", r.status)
	}
	if r = a.patchLesson(id, map[string]any{"version": v + 1, "note": "x"}, a.ingrid()); r.status != 403 {
		t.Errorf("a teacher: %d", r.status)
	}
}

func TestSoftClashNeedsOverride(t *testing.T) {
	a := newApp(t, true)
	id, v := a.plainLesson()
	s := a.suggestions(id)[0]
	room := int64(s["roomId"].(float64))
	if _, err := a.store.db.Exec(`UPDATE rooms SET capacity=1 WHERE id=?`, room); err != nil {
		t.Fatal(err)
	}
	body := map[string]any{"version": v, "date": s["date"], "period": s["period"], "roomId": room}
	r := a.patchLesson(id, body, a.registrar())
	if r.status != 409 || !has(clashKinds(r), "capacity") {
		t.Fatalf("registrar: %d %s", r.status, r.body)
	}
	if r = a.patchLesson(id, body, a.admin()); r.status != 409 {
		t.Fatalf("administrator with no reason: %d %s", r.status, r.body)
	}
	body["reason"] = "Only a few students come."
	if r = a.patchLesson(id, body, a.admin()); r.status != 200 {
		t.Fatalf("administrator with a reason: %d %s", r.status, r.body)
	}
}

func TestBreakIsNotAPeriod(t *testing.T) {
	a := newApp(t, true)
	id, v := a.plainLesson()
	r := a.patchLesson(id, map[string]any{"version": v, "startsMin": 11*60 + 35}, a.registrar())
	if r.status != 422 || r.json()["code"] != "notAPeriod" {
		t.Errorf("11:35: %d %s", r.status, r.body)
	}
}

func TestStartSnapsToNextPeriod(t *testing.T) {
	a := newApp(t, true)
	id, v := a.plainLesson()
	s := a.elsewhere(id, true)
	r := a.patchLesson(id, map[string]any{"version": v, "date": s["date"], "roomId": s["roomId"], "startsMin": int(s["startsMin"].(float64)) - 10}, a.registrar())
	if r.status != 200 || int(r.json()["period"].(float64)) != int(s["period"].(float64)) {
		t.Errorf("snap: %d %s", r.status, r.body)
	}
}

func TestRegisterTakenBlocksMove(t *testing.T) {
	a := newApp(t, true)
	id, v := a.plainLesson()
	if _, err := a.store.db.Exec(`UPDATE lessons SET register_status='taken' WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	s := a.elsewhere(id, false)
	r := a.patchLesson(id, map[string]any{"version": v, "date": s["date"], "period": s["period"], "roomId": s["roomId"]}, a.registrar())
	if r.status != 409 || !has(clashKinds(r), "registerTaken") {
		t.Errorf("taken: %d %s", r.status, r.body)
	}
}

func TestNoSchoolDayIsAClash(t *testing.T) {
	a := newApp(t, true)
	id, v := a.plainLesson()
	r := a.patchLesson(id, map[string]any{"version": v, "date": "2026-12-24"}, a.registrar())
	if r.status != 409 || !has(clashKinds(r), "noSchool") {
		t.Errorf("24 Dec: %d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM lessons WHERE id=? AND date='2026-12-16'`, id) != 1 {
		t.Error("a refused change moved the lesson")
	}
}

func TestSuggestionsHaveNoHardClash(t *testing.T) {
	a := newApp(t, true)
	id, _ := a.plainLesson()
	sug := a.suggestions(id)
	if len(sug) == 0 {
		t.Fatal("no suggestions")
	}
	for _, s := range sug {
		r := a.do("POST", "/api/timetable/check", map[string]any{"lessonId": id, "date": s["date"], "period": s["period"], "roomId": s["roomId"]}, opts{cookie: a.registrar()})
		if r.status != 200 {
			t.Fatalf("check: %d %s", r.status, r.body)
		}
		for _, c := range r.json()["clashes"].([]any) {
			if c.(map[string]any)["soft"] != true {
				t.Errorf("suggestion %v has a hard clash: %v", s, c)
			}
		}
	}
}

func TestSubstituteMustBeFree(t *testing.T) {
	a := newApp(t, true)
	id, v := a.plainLesson()
	busy := a.one(`SELECT l2.teacher_id FROM lessons l JOIN lessons l2 ON l2.date=l.date AND l2.period_id=l.period_id AND l2.id<>l.id AND l2.teacher_id IS NOT NULL
		AND l2.teacher_id<>COALESCE(l.teacher_id,0) AND l2.status<>'cancelled' WHERE l.id=? LIMIT 1`, id)
	r := a.patchLesson(id, map[string]any{"version": v, "substituteId": busy}, a.registrar())
	if r.status != 409 || !has(clashKinds(r), "teacher") {
		t.Fatalf("busy substitute: %d %s", r.status, r.body)
	}
	date, period := "2026-12-16", a.one(`SELECT p.number FROM lessons l JOIN periods p ON p.id=l.period_id WHERE l.id=?`, id)
	f := a.get(fmt.Sprintf("/api/timetable/free-teachers?date=%s&period=%d&lesson=%d", date, period, id), a.registrar())
	var free []map[string]any
	if _ = json.Unmarshal(f.body, &free); f.status != 200 || len(free) == 0 {
		t.Fatalf("free teachers: %d %s", f.status, f.body)
	}
	freeID := int64(free[0]["id"].(float64))
	if r = a.patchLesson(id, map[string]any{"version": v, "substituteId": freeID}, a.registrar()); r.status != 200 || r.json()["status"] != "substituted" {
		t.Errorf("free substitute: %d %s", r.status, r.body)
	}
}
