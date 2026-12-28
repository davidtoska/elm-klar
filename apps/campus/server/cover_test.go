package main

import (
	"fmt"
	"testing"
)

const coverDay = "2026-12-14"

func (a *testApp) coverOf(date string) map[string]any {
	a.t.Helper()
	r := a.get("/api/cover?date="+date, a.registrar())
	if r.status != 200 {
		a.t.Fatalf("cover: %d %s", r.status, r.body)
	}
	return r.json()
}

func TestCoverListsUncoveredLessons(t *testing.T) {
	a := newApp(t, true)
	j := a.coverOf(coverDay)
	if n := len(j["absent"].([]any)); n != 2 {
		t.Fatalf("%d teachers away on the clock day, want 2", n)
	}
	if u := j["uncovered"].(float64); u != 1 {
		t.Errorf("%v lessons without cover, want 1", u)
	}
	if v := a.get("/api/dashboard/lessonsWithoutCover", a.registrar()).json()["value"]; v != float64(1) {
		t.Errorf("tile %v, want 1", v)
	}
	if r := a.get("/api/dashboard/lessonsWithoutCover", a.ingrid()); r.status != 403 {
		t.Errorf("teacher on the tile: %d, want 403", r.status)
	}
	if r := a.get("/api/cover?date="+coverDay, a.ingrid()); r.status != 403 {
		t.Errorf("teacher on cover: %d, want 403", r.status)
	}
	// a new absence lists the teacher's lessons; assigning one covers it and tells the substitute
	jonas := a.one(`SELECT teacher_id FROM lessons WHERE date=? AND status='scheduled' AND teacher_id IS NOT NULL AND substitute_id IS NULL AND teacher_id NOT IN (SELECT staff_id FROM staff_absences) ORDER BY teacher_id LIMIT 1`, coverDay)
	r := a.do("POST", "/api/staff-absences", map[string]any{"staffId": jonas, "from": coverDay, "to": coverDay, "reason": "illness"}, opts{cookie: a.registrar()})
	if r.status != 201 {
		t.Fatalf("absence: %d %s", r.status, r.body)
	}
	if r := a.do("POST", "/api/staff-absences", map[string]any{"staffId": jonas, "from": coverDay, "to": coverDay, "reason": "illness"}, opts{cookie: a.registrar()}); r.status != 422 {
		t.Errorf("a second absence on the same day: %d, want 422", r.status)
	}
	if r := a.do("POST", "/api/staff-absences", map[string]any{"staffId": jonas, "from": "2026-12-20", "to": "2026-12-19", "reason": "illness"}, opts{cookie: a.registrar()}); r.status != 422 {
		t.Errorf("to before from: %d, want 422", r.status)
	}
	j = a.coverOf(coverDay)
	var mine map[string]any
	for _, l := range j["lessons"].([]any) {
		m := l.(map[string]any)
		if m["teacherId"] == float64(jonas) && m["covered"] == false && len(m["free"].([]any)) > 0 {
			mine = m
			break
		}
	}
	if mine == nil {
		t.Fatal("the absent teacher has no lesson that needs cover and has a free teacher")
	}
	free := mine["free"].([]any)
	if len(free) == 0 {
		t.Fatalf("nobody free for %v", mine["section"])
	}
	sub := free[0].(map[string]any)["id"]
	for _, f := range free { // prefer a teacher with an account, who gets the bell
		if a.one(`SELECT count(*) FROM users WHERE staff_id=?`, int64(f.(map[string]any)["id"].(float64))) > 0 {
			sub = f.(map[string]any)["id"]
			break
		}
	}
	hasUser := a.one(`SELECT count(*) FROM users WHERE staff_id=?`, int64(sub.(float64))) > 0
	p := a.do("PATCH", fmt.Sprintf("/api/lessons/%v", mine["lessonId"]), map[string]any{"lessonId": mine["lessonId"], "version": mine["version"], "substituteId": sub}, opts{cookie: a.registrar()})
	if p.status != 200 {
		t.Fatalf("assign: %d %s", p.status, p.body)
	}
	if u := a.coverOf(coverDay)["uncovered"].(float64); u != j["uncovered"].(float64)-1 {
		t.Errorf("uncovered after assigning: %v", u)
	}
	if n := a.one(`SELECT count(*) FROM klar_notifications WHERE kind='coverAssigned' AND entity='lesson' AND entity_id=?`, int64(mine["lessonId"].(float64))); hasUser && n != 1 {
		t.Errorf("%d notifications for the substitute, want 1", n)
	}
	// the absence can be changed with its version and deleted
	id := int64(r.json()["id"].(float64))
	if r := a.do("PUT", fmt.Sprintf("/api/staff-absences/%d", id), map[string]any{"version": 1, "from": coverDay, "to": "2026-12-15", "reason": "course"}, opts{cookie: a.registrar()}); r.status != 200 {
		t.Errorf("update: %d %s", r.status, r.body)
	}
	if r := a.do("PUT", fmt.Sprintf("/api/staff-absences/%d", id), map[string]any{"version": 1, "from": coverDay, "to": "2026-12-15", "reason": "course"}, opts{cookie: a.registrar()}); r.status != 409 {
		t.Errorf("stale update: %d, want 409", r.status)
	}
	if r := a.do("DELETE", fmt.Sprintf("/api/staff-absences/%d", id), nil, opts{cookie: a.registrar()}); r.status != 200 {
		t.Errorf("delete: %d %s", r.status, r.body)
	}
}

func TestFreeTeachersRanked(t *testing.T) {
	a := newApp(t, true)
	// every offered teacher is free that period and not away; the same department comes first, then load
	for _, l := range a.coverOf(coverDay)["lessons"].([]any) {
		m := l.(map[string]any)
		free := m["free"].([]any)
		seenOther, last := false, -1.0
		for i, f := range free {
			x := f.(map[string]any)
			id := int64(x["id"].(float64))
			if n := a.one(`SELECT count(*) FROM lessons o JOIN periods op ON op.id=o.period_id JOIN lessons me ON me.id=? JOIN periods mp ON mp.id=me.period_id
				WHERE o.date=me.date AND o.id<>me.id AND o.status<>'cancelled' AND COALESCE(o.substitute_id,o.teacher_id)=?
				AND op.number<mp.number+me.length AND mp.number<op.number+o.length`, int64(m["lessonId"].(float64)), id); n != 0 {
				t.Errorf("%v offered for %v with %d lessons at the same time", x["name"], m["section"], n)
			}
			if n := a.one(`SELECT count(*) FROM staff_absences WHERE staff_id=? AND ?  BETWEEN from_date AND to_date`, id, coverDay); n != 0 {
				t.Errorf("%v is away and still offered", x["name"])
			}
			same := x["sameDepartment"] == true || x["sameDepartment"] == float64(1)
			if same && seenOther {
				t.Errorf("another department before the same one at %d", i)
			}
			if !same {
				seenOther = true
			}
			if same == !seenOther && x["load"].(float64) < last && i > 0 && !seenOther {
				t.Errorf("load goes down inside the department: %v after %v", x["load"], last)
			}
			if !seenOther {
				last = x["load"].(float64)
			}
		}
	}
	// the plain route agrees: nobody away is listed
	away := a.one(`SELECT staff_id FROM staff_absences ORDER BY id LIMIT 1`)
	for _, f := range a.get("/api/timetable/free-teachers?date="+coverDay+"&period=3", a.registrar()).items() {
		if int64(f.(map[string]any)["id"].(float64)) == away {
			t.Error("a teacher who is away is among the free teachers")
		}
	}
}
