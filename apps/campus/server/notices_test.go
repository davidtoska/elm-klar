package main

import (
	"fmt"
	"strings"
	"testing"
)

func (a *testApp) emma() int64 {
	return a.one(`SELECT id FROM students WHERE first_name='Emma' AND last_name='Haugen'`)
}

func (a *testApp) checkCounters(label string) {
	a.t.Helper()
	if n := a.one(`SELECT count(*) FROM (SELECT student_id,date,count(*) c,sum(status='absent') a,sum(status='late') l,sum(status='excused') e FROM attendance_marks GROUP BY student_id,date) m
		LEFT JOIN student_days d ON d.student_id=m.student_id AND d.date=m.date
		WHERE d.student_id IS NULL OR d.marks<>m.c OR d.absent<>m.a OR d.late<>m.l OR d.excused<>m.e`); n != 0 {
		a.t.Errorf("%s: %d student days differ from the marks", label, n)
	}
	if n := a.one(`SELECT count(*) FROM lessons l WHERE register_status='taken' AND present_count+absent_count+late_count+excused_count<>(SELECT count(*) FROM attendance_marks WHERE lesson_id=l.id)`); n != 0 {
		a.t.Errorf("%s: %d lessons whose counters differ from their marks", label, n)
	}
}

func (a *testApp) emmaMark() (status string, link int64) {
	a.t.Helper()
	if err := a.store.db.QueryRow(`SELECT status,COALESCE(excused_by_notice_id,0) FROM attendance_marks WHERE student_id=? AND date='2026-12-14'`, a.emma()).Scan(&status, &link); err != nil {
		a.t.Fatal(err)
	}
	return
}

func noticeBody(student int64, from, to string) map[string]any {
	return map[string]any{"studentId": student, "from": from, "to": to, "reason": "illness", "text": "Flu", "reportedBy": "Mother by phone"}
}

func TestNoticeExcusesMarksAlreadyTaken(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	if st, _ := a.emmaMark(); st != "absent" {
		t.Fatalf("Emma starts absent, got %s", st)
	}
	r := a.do("POST", "/api/absence-notices", noticeBody(a.emma(), "2026-12-14", "2026-12-15"), opts{cookie: c})
	if r.status != 201 || r.json()["marksChanged"] != 1.0 {
		t.Fatalf("create: %d %s", r.status, r.body)
	}
	st, link := a.emmaMark()
	if st != "excused" || link == 0 {
		t.Errorf("the mark is %s, link %d", st, link)
	}
	a.checkCounters("after a notice")
	if a.one(`SELECT count(*) FROM klar_audit WHERE action='notice.create'`) != 1 {
		t.Error("one audit row")
	}
}

func TestNoticeChangeAndDeleteGiveMarksBack(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	j := a.do("POST", "/api/absence-notices", noticeBody(a.emma(), "2026-12-14", "2026-12-14"), opts{cookie: c}).json()
	n := j["notice"].(map[string]any)
	id := int64(n["id"].(float64))
	body := noticeBody(a.emma(), "2026-12-15", "2026-12-16")
	body["version"] = n["version"]
	r := a.do("PUT", fmt.Sprintf("/api/absence-notices/%d", id), body, opts{cookie: c})
	if r.status != 200 || r.json()["marksChanged"] != 1.0 {
		t.Fatalf("shrink: %d %s", r.status, r.body)
	}
	if st, link := a.emmaMark(); st != "absent" || link != 0 {
		t.Errorf("after the range moved: %s %d", st, link)
	}
	a.checkCounters("after a change")
	if r = a.do("PUT", fmt.Sprintf("/api/absence-notices/%d", id), body, opts{cookie: c}); r.status != 409 || r.json()["current"] == nil {
		t.Errorf("a stale version: %d", r.status)
	}
	a.do("POST", "/api/absence-notices", noticeBody(a.emma(), "2026-12-14", "2026-12-14"), opts{cookie: c})
	a.do("DELETE", fmt.Sprintf("/api/absence-notices/%d", id), nil, opts{cookie: c})
	if st, _ := a.emmaMark(); st != "excused" {
		t.Errorf("the second notice still covers the day: %s", st)
	}
	second := a.one(`SELECT max(id) FROM absence_notices`)
	r = a.do("DELETE", fmt.Sprintf("/api/absence-notices/%d", second), nil, opts{cookie: c})
	if r.status != 200 || r.json()["marksChanged"] != 1.0 {
		t.Fatalf("delete: %d %s", r.status, r.body)
	}
	if st, _ := a.emmaMark(); st != "absent" {
		t.Errorf("after delete: %s", st)
	}
	a.checkCounters("after a delete")
}

func TestNoticePreviewAndValidation(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	before := a.count("attendance_marks")
	r := a.do("POST", "/api/absence-notices/preview", noticeBody(a.emma(), "2026-12-14", "2026-12-14"), opts{cookie: c, key: "-"})
	if r.status != 200 || r.json()["marksChanged"] != 1.0 || r.json()["excuse"] != 1.0 {
		t.Fatalf("preview: %d %s", r.status, r.body)
	}
	if st, _ := a.emmaMark(); st != "absent" || a.count("attendance_marks") != before {
		t.Error("a preview writes nothing")
	}
	for name, body := range map[string]map[string]any{
		"31 days":      noticeBody(a.emma(), "2026-12-01", "2027-01-05"),
		"backwards":    noticeBody(a.emma(), "2026-12-15", "2026-12-14"),
		"no student":   noticeBody(0, "2026-12-14", "2026-12-14"),
		"unknown kind": {"studentId": a.emma(), "from": "2026-12-14", "to": "2026-12-14", "reason": "boredom"},
	} {
		if r = a.do("POST", "/api/absence-notices", body, opts{cookie: c}); r.status != 422 {
			t.Errorf("%s: %d %s", name, r.status, r.body)
		}
	}
	if r = a.do("POST", "/api/absence-notices", noticeBody(a.emma(), "2026-12-14", "2026-12-14"), opts{cookie: a.ingrid(), lang: "nb"}); r.status != 403 {
		t.Errorf("a teacher may not record a notice: %d", r.status)
	}
	list := a.get("/api/absence-notices?q=Emma", c)
	if list.status != 200 {
		t.Errorf("list: %d", list.status)
	}
	if got := a.get("/api/absence-notices", c).items(); len(got) != 1 {
		t.Errorf("the seeded notice of F6: %d", len(got))
	}
}

func TestStudentAttendanceTabForYusuf(t *testing.T) {
	a := newApp(t, true)
	id := a.studentID("S-20006")
	r := a.get(fmt.Sprintf("/api/students/%d/attendance?week=2026-12-11", id), a.registrar())
	if r.status != 200 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	j := r.json()
	var physics, english map[string]any
	for _, x := range j["courses"].([]any) {
		k := x.(map[string]any)
		switch {
		case strings.HasPrefix(k["section"].(string), "Physics 11"):
			physics = k
		case strings.HasPrefix(k["section"].(string), "English 11"):
			english = k
		}
	}
	if physics == nil || english == nil {
		t.Fatal("Physics 11 and English 11 are among his courses")
	}
	if physics["overLimit"] != true || english["overLimit"] == true {
		t.Errorf("Physics over the limit and English under: %v %v", physics, english)
	}
	wantShare := a.one(`SELECT sum(m.status='absent')*10000/count(*) FROM attendance_marks m JOIN lessons l ON l.id=m.lesson_id WHERE m.student_id=? AND l.section_id=?`, id, int64(physics["sectionId"].(float64)))
	if int64(physics["shareBp"].(float64)) != wantShare {
		t.Errorf("share %v, marks say %d", physics["shareBp"], wantShare)
	}
	week := j["week"].(map[string]any)
	if len(week["marks"].([]any)) == 0 {
		t.Error("the week table has his marks of the week before the clock week")
	}
	if r = a.get(fmt.Sprintf("/api/students/%d/attendance", id), a.ingrid()); r.status != 403 {
		t.Errorf("a teacher who does not teach him: %d", r.status)
	}
	if r = a.get(fmt.Sprintf("/api/students/%d/attendance", id), a.kari()); r.status != 403 {
		t.Errorf("a guardian: %d", r.status)
	}
}

func TestStudentsListAttendanceAndChronicFilter(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	r := a.get("/api/students?chronic=true", c)
	if r.status != 200 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	found := false
	for _, x := range r.items() {
		found = found || x.(map[string]any)["number"] == "S-20006"
	}
	if !found {
		t.Errorf("Yusuf Farah is in the chronic list: %s", r.body)
	}
	all := a.get("/api/students?sort=attendance&dir=asc&pageSize=200", c)
	if all.status != 200 || len(r.items()) >= len(all.items()) {
		t.Errorf("the filter narrows the list: %d of %d (%d)", len(r.items()), len(all.items()), all.status)
	}
	withRate := 0
	for _, x := range all.items() {
		if _, ok := x.(map[string]any)["attendanceBp"]; ok {
			withRate++
		}
	}
	if withRate == 0 {
		t.Error("students with marks carry attendanceBp")
	}
	if r = a.get("/api/students?chronic=maybe", c); r.status != 422 {
		t.Errorf("a bad flag: %d", r.status)
	}
}

func TestRegisterLockedAfterSevenDays(t *testing.T) {
	a := newApp(t, true)
	old := a.one(`SELECT l.id FROM lessons l JOIN section_teachers t ON t.section_id=l.section_id JOIN staff f ON f.id=t.staff_id
		WHERE f.last_name='Solberg' AND l.date<='2026-12-05' AND l.register_status='taken' ORDER BY l.date DESC LIMIT 1`)
	ingrid := a.ingrid()
	body := a.register(old, ingrid).json()
	if body["canTake"] != false || body["lockCode"] != "registerLocked" || body["lockReason"] == "" {
		t.Fatalf("a locked register says why: %v %v", body["canTake"], body["lockReason"])
	}
	marks := allPresent(body["rows"].([]any), nil)
	r := a.putRegister(old, body["lesson"].(map[string]any)["version"], marks, ingrid)
	if r.status != 409 || r.json()["code"] != "registerLocked" {
		t.Errorf("the teacher after the lock: %d %s", r.status, r.body)
	}
	office := a.registrar()
	if a.register(old, office).json()["canTake"] != true {
		t.Error("the office may still amend")
	}
	if r = a.putRegister(old, body["lesson"].(map[string]any)["version"], marks, office); r.status != 200 {
		t.Errorf("the office amends: %d %s", r.status, r.body)
	}
}
