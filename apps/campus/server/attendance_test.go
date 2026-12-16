package main

import (
	"fmt"
	"path/filepath"
	"testing"
	"time"
)

// dueLesson is Mathematics 10-2 on the clock day, whose register the seed never takes.
func (a *testApp) dueLesson() int64 {
	return a.one(`SELECT l.id FROM lessons l JOIN sections s ON s.id=l.section_id WHERE s.name='Mathematics 10-2' AND l.date='2026-12-14' AND l.register_status='none' ORDER BY l.id LIMIT 1`)
}

func (a *testApp) register(id int64, cookie string) reply {
	return a.get(fmt.Sprintf("/api/lessons/%d/register", id), cookie)
}

func (a *testApp) putRegister(id int64, version any, marks []map[string]any, cookie string) reply {
	return a.do("PUT", fmt.Sprintf("/api/lessons/%d/register", id), map[string]any{"version": version, "marks": marks}, opts{cookie: cookie})
}

// allPresent turns the rows of a register answer into marks, with changes by row index.
func allPresent(rows []any, set map[int]map[string]any) []map[string]any {
	var marks []map[string]any
	for i, r := range rows {
		row := r.(map[string]any)
		m := map[string]any{"studentId": row["studentId"], "status": row["status"], "note": row["note"]}
		for k, v := range set[i] {
			m[k] = v
		}
		marks = append(marks, m)
	}
	return marks
}

func TestRegisterDefaultsAndNotices(t *testing.T) {
	a := newApp(t, true)
	r := a.register(a.dueLesson(), a.ingrid())
	if r.status != 200 {
		t.Fatalf("register: %d %s", r.status, r.body)
	}
	body := r.json()
	rows := body["rows"].([]any)
	if len(rows) < 3 {
		t.Fatalf("%d rows", len(rows))
	}
	excused := 0
	for i, x := range rows {
		row := x.(map[string]any)
		switch row["status"] {
		case "present":
		case "excused":
			excused++
			if i < 3 || row["noticeId"] == nil || row["note"] != "illness" {
				t.Errorf("row %d: the noticed student is not among the first three and carries the reason: %v", i, row)
			}
		default:
			t.Errorf("row %d starts as %v", i, row["status"])
		}
	}
	if excused != 1 {
		t.Errorf("%d excused by a notice, want 1", excused)
	}
	if body["canTake"] != true {
		t.Error("the teacher of the section can take the register")
	}
}

func TestRegisterSaveCounters(t *testing.T) {
	a := newApp(t, true)
	id, ingrid := a.dueLesson(), a.ingrid()
	body := a.register(id, ingrid).json()
	rows := body["rows"].([]any)
	version := body["lesson"].(map[string]any)["version"]
	marks := allPresent(rows, map[int]map[string]any{0: {"status": "absent"}, 2: {"status": "late", "minutesLate": 10}})
	r := a.putRegister(id, version, marks, ingrid)
	if r.status != 200 {
		t.Fatalf("save: %d %s", r.status, r.body)
	}
	j := r.json()
	if j["absent"] != 1.0 || j["late"] != 1.0 || j["excused"] != 1.0 || j["present"] != float64(len(rows)-3) {
		t.Errorf("counts %v", j)
	}
	if a.one(`SELECT count(*) FROM attendance_marks WHERE lesson_id=?`, id) != int64(len(rows)) {
		t.Error("every row is stored")
	}
	if a.one(`SELECT present_count+absent_count+late_count+excused_count FROM lessons WHERE id=?`, id) != int64(len(rows)) {
		t.Error("counters add up to the marks")
	}
	day := a.get("/api/attendance/day?date=2026-12-14", ingrid).json()
	taken := false
	for _, x := range day["items"].([]any) {
		l := x.(map[string]any)
		if l["id"] == float64(id) {
			taken = l["state"] == "taken"
		}
	}
	if !taken {
		t.Error("the day list says taken")
	}
	if a.one(`SELECT count(*) FROM klar_audit WHERE action='register.save'`) != 1 {
		t.Error("one audit row")
	}
}

func TestRegisterStudentSetMustMatch(t *testing.T) {
	a := newApp(t, true)
	id, ingrid := a.dueLesson(), a.ingrid()
	body := a.register(id, ingrid).json()
	marks := allPresent(body["rows"].([]any), nil)
	r := a.putRegister(id, body["lesson"].(map[string]any)["version"], marks[1:], ingrid)
	if r.status != 422 || r.json()["fields"].(map[string]any)["marks"] == nil {
		t.Errorf("a missing student: %d %s", r.status, r.body)
	}
	marks[0]["studentId"] = 999999
	r = a.putRegister(id, body["lesson"].(map[string]any)["version"], marks, ingrid)
	if r.status != 422 {
		t.Errorf("an extra student: %d %s", r.status, r.body)
	}
}

func TestRegisterMinutesOnlyWhenLate(t *testing.T) {
	a := newApp(t, true)
	id, ingrid := a.dueLesson(), a.ingrid()
	body := a.register(id, ingrid).json()
	marks := allPresent(body["rows"].([]any), map[int]map[string]any{0: {"minutesLate": 5}})
	r := a.putRegister(id, body["lesson"].(map[string]any)["version"], marks, ingrid)
	if r.status != 422 || r.json()["fields"].(map[string]any)["marks.0.minutesLate"] == nil {
		t.Errorf("minutes on a present student: %d %s", r.status, r.body)
	}
	marks = allPresent(body["rows"].([]any), map[int]map[string]any{0: {"status": "late", "minutesLate": 60}})
	if r = a.putRegister(id, body["lesson"].(map[string]any)["version"], marks, ingrid); r.status != 422 {
		t.Errorf("60 minutes: %d", r.status)
	}
}

func TestRegisterBeforeLessonRefused(t *testing.T) {
	a := newApp(t, true)
	id, version := a.plainLesson() // 16 Dec, two days after the clock day
	r := a.register(id, a.registrar())
	if r.status != 200 || r.json()["canTake"] != false {
		t.Fatalf("a later lesson cannot be taken: %d %s", r.status, r.body)
	}
	rows := r.json()["rows"].([]any)
	r = a.putRegister(id, version, allPresent(rows, nil), a.registrar())
	if r.status != 409 || r.json()["code"] != "lessonNotStarted" {
		t.Errorf("before the lesson: %d %s", r.status, r.body)
	}
}

func TestRegisterConflict(t *testing.T) {
	a := newApp(t, true)
	id, ingrid := a.dueLesson(), a.ingrid()
	body := a.register(id, ingrid).json()
	version := body["lesson"].(map[string]any)["version"]
	marks := allPresent(body["rows"].([]any), nil)
	if r := a.putRegister(id, version, marks, ingrid); r.status != 200 {
		t.Fatalf("first save %d %s", r.status, r.body)
	}
	r := a.putRegister(id, version, marks, ingrid)
	if r.status != 409 || r.json()["current"] == nil {
		t.Errorf("stale save: %d %s", r.status, r.body)
	}
}

func TestStudentDaysMatchMarks(t *testing.T) {
	a := newApp(t, true)
	check := func(when string) {
		if n := a.one(`SELECT count(*) FROM (SELECT student_id,date,count(*) c,sum(status='absent') a,sum(status='late') l,sum(status='excused') e FROM attendance_marks GROUP BY student_id,date) m
			LEFT JOIN student_days d ON d.student_id=m.student_id AND d.date=m.date
			WHERE d.student_id IS NULL OR d.marks<>m.c OR d.absent<>m.a OR d.late<>m.l OR d.excused<>m.e`); n != 0 {
			t.Errorf("%s: %d student days differ from the marks", when, n)
		}
		if n := a.one(`SELECT count(*) FROM lessons l WHERE register_status='taken' AND present_count+absent_count+late_count+excused_count<>(SELECT count(*) FROM attendance_marks WHERE lesson_id=l.id)`); n != 0 {
			t.Errorf("%s: %d lessons whose counters differ from the marks", when, n)
		}
	}
	check("seed")
	if n := a.count("attendance_marks"); n == 0 || n > 450 {
		t.Errorf("the small seed has %d marks, want 1 to 450", n)
	}
	id, ingrid := a.dueLesson(), a.ingrid()
	body := a.register(id, ingrid).json()
	marks := allPresent(body["rows"].([]any), map[int]map[string]any{1: {"status": "absent"}})
	if r := a.putRegister(id, body["lesson"].(map[string]any)["version"], marks, ingrid); r.status != 200 {
		t.Fatalf("save %d %s", r.status, r.body)
	}
	check("after a save")
}

func TestMyDayOnAWeekend(t *testing.T) {
	sunday := time.Date(2026, 12, 13, 11, 0, 0, 0, schoolZone)
	srv, err := newServer(filepath.Join(t.TempDir(), "campus.sqlite"), func() time.Time { return sunday }, true, "")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { srv.app.Close() })
	if err = seedDemo(srv.store, schoolToday(testNow), smallSeed); err != nil {
		t.Fatal(err)
	}
	a := &testApp{t: t, store: srv.store, srv: srv}
	j := a.get("/api/my-day", a.ingrid()).json()
	if j["today"] != false || j["date"] != "2026-12-11" {
		t.Errorf("the latest school day, not the weekend: %v %v", j["date"], j["today"])
	}
	items := j["items"].([]any)
	if len(items) == 0 {
		t.Fatal("Ingrid taught that Friday")
	}
	for _, x := range items {
		if x.(map[string]any)["state"] == "later" {
			t.Error("a past day has no later lessons")
		}
	}
}

func TestTeacherSeesOnlyOwnSectionsRegister(t *testing.T) {
	a := newApp(t, true)
	other := a.one(`SELECT l.id FROM lessons l JOIN sections s ON s.id=l.section_id WHERE l.date='2026-12-14' AND l.status='scheduled'
		AND NOT EXISTS (SELECT 1 FROM section_teachers t JOIN staff f ON f.id=t.staff_id WHERE t.section_id=s.id AND f.last_name='Solberg')
		AND l.teacher_id IS NOT (SELECT staff_id FROM users WHERE name='Ingrid Solberg') ORDER BY l.id LIMIT 1`)
	ingrid := a.ingrid()
	if r := a.register(other, ingrid); r.status != 403 {
		t.Errorf("another teacher's register: %d", r.status)
	}
	day := a.get("/api/attendance/day?date=2026-12-14", ingrid).json()
	for _, x := range day["items"].([]any) {
		if x.(map[string]any)["id"] == float64(other) {
			t.Error("another teacher's lesson on Ingrid's day list")
		}
	}
	if r := a.register(other, a.registrar()); r.status != 200 {
		t.Errorf("the office reads every register: %d", r.status)
	}
}

func TestGuardianHasNoRegisters(t *testing.T) {
	a := newApp(t, true)
	kari := a.kari()
	for _, p := range []string{"/api/attendance/day", fmt.Sprintf("/api/lessons/%d/register", a.dueLesson()), "/api/my-day", "/api/dashboard/registersMissing"} {
		if r := a.get(p, kari); r.status != 403 {
			t.Errorf("%s as guardian: %d", p, r.status)
		}
	}
}
