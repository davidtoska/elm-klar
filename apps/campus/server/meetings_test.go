package main

import (
	"fmt"
	"testing"
)

// a plain lesson of a weekly meeting, and the room codes to try for it
func (a *testApp) meetingOf(lesson int64) (meeting, version int64) {
	meeting = a.one(`SELECT COALESCE(meeting_id,0) FROM lessons WHERE id=?`, lesson)
	return meeting, a.one(`SELECT version FROM meetings WHERE id=?`, meeting)
}

func (a *testApp) activeRooms() []int64 {
	rows, err := a.store.db.Query(`SELECT id FROM rooms WHERE active=1 ORDER BY id`)
	if err != nil {
		a.t.Fatal(err)
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		_ = rows.Scan(&id)
		out = append(out, id)
	}
	return out
}

// seriesRoom changes the meeting of a lesson from its date to the first room that has no clash
// on any later date, and returns the answer.
func (a *testApp) seriesRoom(lesson int64, from string) (reply, int64) {
	a.t.Helper()
	meeting, version := a.meetingOf(lesson)
	for _, room := range a.activeRooms() {
		r := a.do("PATCH", fmt.Sprintf("/api/meetings/%d", meeting), map[string]any{"version": version, "effectiveFrom": from, "roomId": room}, opts{cookie: a.registrar()})
		if r.status == 200 {
			return r, meeting
		}
		if r.status != 409 {
			a.t.Fatalf("series: %d %s", r.status, r.body)
		}
	}
	a.t.Fatal("no room for the series")
	return reply{}, 0
}

func TestMoveSeriesRegeneratesFuture(t *testing.T) {
	a := newApp(t, true)
	id, _ := a.plainLesson()
	meeting, _ := a.meetingOf(id)
	from := "2026-12-16"
	before := a.one(`SELECT count(*) FROM lessons WHERE meeting_id=? AND date>=? AND status='scheduled' AND register_status='none'`, meeting, from)
	if before < 2 {
		t.Fatalf("the meeting has %d future lessons", before)
	}
	r, _ := a.seriesRoom(id, from)
	body := r.json()
	if int64(body["generated"].(float64)) != before || int64(body["removed"].(float64)) != before {
		t.Errorf("generated %v removed %v, want %d", body["generated"], body["removed"], before)
	}
	if n := a.one(`SELECT count(*) FROM lessons WHERE meeting_id=? AND date>=?`, meeting, from); n != 0 {
		t.Errorf("%d lessons of the old meeting remain", n)
	}
	if a.one(`SELECT count(*) FROM meetings WHERE id=? AND effective_to='2026-12-15'`, meeting) != 1 {
		t.Error("the old meeting did not end the day before")
	}
	newID := int64(body["meeting"].(map[string]any)["id"].(float64))
	if a.one(`SELECT count(*) FROM lessons WHERE meeting_id=?`, newID) != before {
		t.Error("the new meeting has another number of lessons")
	}
	if a.one(`SELECT count(*) FROM lessons l JOIN calendar_events c ON l.date BETWEEN c.from_date AND c.to_date AND c.no_school=1 WHERE l.meeting_id=?`, newID) != 0 {
		t.Error("a lesson on a day without school")
	}
	// a stale version is a conflict
	r2 := a.do("PATCH", fmt.Sprintf("/api/meetings/%d", meeting), map[string]any{"version": 1, "effectiveFrom": "2026-12-23"}, opts{cookie: a.registrar()})
	if r2.status != 409 {
		t.Errorf("stale version: %d", r2.status)
	}
	if r2 = a.do("PATCH", fmt.Sprintf("/api/meetings/%d", newID), map[string]any{"version": 1, "effectiveFrom": "2026-12-23"}, opts{cookie: a.ingrid()}); r2.status != 403 {
		t.Errorf("teacher: %d", r2.status)
	}
}

func TestSeriesKeepsChangedLessons(t *testing.T) {
	a := newApp(t, true)
	id, _ := a.plainLesson()
	meeting, _ := a.meetingOf(id)
	later := a.one(`SELECT id FROM lessons WHERE meeting_id=? AND date>'2026-12-16' AND status='scheduled' ORDER BY date LIMIT 1`, meeting)
	lv := a.one(`SELECT version FROM lessons WHERE id=?`, later)
	if r := a.patchLesson(later, map[string]any{"version": lv, "status": "cancelled", "cancelReason": "Excursion"}, a.registrar()); r.status != 200 {
		t.Fatalf("cancel: %d %s", r.status, r.body)
	}
	r, _ := a.seriesRoom(id, "2026-12-16")
	kept := r.json()["kept"].([]any)
	if len(kept) != 1 {
		t.Fatalf("kept: %v", kept)
	}
	k := kept[0].(map[string]any)
	if int64(k["lessonId"].(float64)) != later || k["reason"] != "cancelled" {
		t.Errorf("kept %v", k)
	}
	if a.one(`SELECT count(*) FROM lessons WHERE id=? AND meeting_id=? AND status='cancelled'`, later, meeting) != 1 {
		t.Error("the cancelled lesson was changed")
	}
}

func TestAddMeetingGeneratesLessons(t *testing.T) {
	a := newApp(t, true)
	id, _ := a.plainLesson()
	section := a.one(`SELECT section_id FROM lessons WHERE id=?`, id)
	room := a.one(`SELECT COALESCE(room_id,0) FROM lessons WHERE id=?`, id)
	meetings, lessons := a.count("meetings"), a.count("lessons")
	// the slot of an existing lesson clashes and changes nothing
	r := a.do("POST", "/api/meetings", map[string]any{"sectionId": section, "effectiveFrom": "2026-12-16", "period": a.one(`SELECT p.number FROM lessons l JOIN periods p ON p.id=l.period_id WHERE l.id=?`, id), "roomId": room}, opts{cookie: a.registrar()})
	if r.status != 409 || len(clashKinds(r)) == 0 {
		t.Fatalf("clash: %d %s", r.status, r.body)
	}
	if a.count("meetings") != meetings || a.count("lessons") != lessons {
		t.Fatal("a refused meeting changed the timetable")
	}
	var made reply
	for day := 21; day <= 25 && made.status != 201; day++ {
		for period := 7; period >= 1 && made.status != 201; period-- {
			made = a.do("POST", "/api/meetings", map[string]any{"sectionId": section, "effectiveFrom": fmt.Sprintf("2026-12-%d", day), "period": period, "roomId": room}, opts{cookie: a.registrar()})
		}
	}
	if made.status != 201 {
		t.Fatalf("no free slot: %d %s", made.status, made.body)
	}
	n := int64(made.json()["generated"].(float64))
	if n < 1 || a.count("meetings") != meetings+1 || int64(a.count("lessons")) != int64(lessons)+n {
		t.Errorf("generated %d, meetings %d, lessons %d (was %d)", n, a.count("meetings"), a.count("lessons"), lessons)
	}
}

func TestDoubleOnlyOnAllowedPairs(t *testing.T) {
	a := newApp(t, true)
	id, v := a.plainLesson()
	for _, period := range []int{2, 4, 6, 7} {
		if r := a.patchLesson(id, map[string]any{"version": v, "period": period, "length": 2}, a.registrar()); r.status != 422 {
			t.Errorf("a double at period %d: %d %s", period, r.status, r.body)
		}
	}
	if r := a.patchLesson(id, map[string]any{"version": v, "length": 3}, a.registrar()); r.status != 422 {
		t.Errorf("length 3: %d", r.status)
	}
	section := a.one(`SELECT section_id FROM lessons WHERE id=?`, id)
	var made reply
	for day := 21; day <= 25 && made.status != 201; day++ {
		for _, period := range []int{5, 3, 1} {
			if made.status == 201 {
				break
			}
			made = a.do("POST", "/api/lessons", map[string]any{"sectionId": section, "date": fmt.Sprintf("2026-12-%d", day), "period": period, "length": 2}, opts{cookie: a.registrar()})
		}
	}
	if made.status != 201 || made.json()["length"].(float64) != 2 {
		t.Fatalf("a double on an allowed pair: %d %s", made.status, made.body)
	}
	if r := a.do("POST", "/api/lessons", map[string]any{"sectionId": section, "date": "2026-12-22", "period": 2, "length": 2}, opts{cookie: a.registrar()}); r.status != 422 {
		t.Errorf("added double at period 2: %d", r.status)
	}
}
