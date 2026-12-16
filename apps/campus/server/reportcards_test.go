package main

import (
	"fmt"
	"testing"
)

// closeGrading approves every section of the grading term and closes it with draft cards.
func (a *testApp) closeGrading() int64 {
	term := a.gradingTerm()
	a.store.db.Exec(`UPDATE sections SET grade_status='approved' WHERE term_id=?`, term)
	a.store.db.Exec(`UPDATE enrollments SET final_mark='4',final_percent_bp=6000 WHERE status='enrolled' AND final_mark IS NULL
		AND section_id IN (SELECT id FROM sections WHERE term_id=?)`, term)
	r := a.do("POST", fmt.Sprintf("/api/terms/%d/close", term), map[string]any{"issuedOn": "2026-12-18", "signatory": "Astrid Lund", "publish": false}, opts{cookie: a.admin()})
	if r.status != 200 {
		a.t.Fatalf("close: %d %s", r.status, r.body)
	}
	return term
}

func (a *testApp) cardOf(student, term int64) int64 {
	return a.one(`SELECT id FROM report_cards WHERE student_id=? AND term_id=?`, student, term)
}

func TestPublishedCardIsSnapshot(t *testing.T) {
	a := newApp(t, false)
	c := a.admin()
	emma := a.emma()
	card := a.one(`SELECT r.id FROM report_cards r JOIN terms t ON t.id=r.term_id WHERE r.student_id=? AND t.status='closed' ORDER BY t.starts_on DESC LIMIT 1`, emma)
	path := fmt.Sprintf("/api/report-cards/%d", card)
	before := a.get(path, c).json()
	if before["status"] != "published" || len(before["lines"].([]any)) == 0 || before["publishedAt"] == nil {
		t.Fatalf("seeded card: %v", before)
	}
	a.store.db.Exec(`UPDATE courses SET title='Renamed course'`)
	a.store.db.Exec(`UPDATE staff SET last_name='Renamed'`)
	after := a.get(path, c).json()
	b, x := fmt.Sprint(before["lines"]), fmt.Sprint(after["lines"])
	if b != x {
		t.Errorf("lines changed after a rename:\n%s\n%s", b, x)
	}
	if r := a.do("PUT", path, map[string]any{"homeroomComment": "x", "version": after["version"]}, opts{cookie: c}); r.status != 409 || r.json()["code"] != "cardPublished" {
		t.Errorf("comment on a published card: %d %s", r.status, r.body)
	}
	for _, f := range []string{"?term=0", ""} {
		if r := a.get("/api/report-cards"+f, c); r.status != 200 {
			t.Errorf("list %q: %d", f, r.status)
		}
	}
	if a.one(`SELECT count(*) FROM report_cards WHERE status='published'`) == 0 {
		t.Error("no published cards seeded")
	}
}

func TestCardAbsenceDaysAndLessons(t *testing.T) {
	a := newApp(t, false)
	term := a.closeGrading()
	student := a.one(`SELECT student_id FROM report_cards WHERE term_id=? ORDER BY lessons_total DESC LIMIT 1`, term)
	card := a.get(fmt.Sprintf("/api/report-cards/%d", a.cardOf(student, term)), a.admin()).json()
	ab := card["absence"].(map[string]any)
	var from, to string
	a.store.db.QueryRow(`SELECT starts_on,ends_on FROM terms WHERE id=?`, term).Scan(&from, &to)
	lessons := a.one(`SELECT count(*) FROM attendance_marks WHERE student_id=? AND date BETWEEN ? AND ?`, student, from, to)
	absent := a.one(`SELECT count(*) FROM attendance_marks WHERE student_id=? AND date BETWEEN ? AND ? AND status='absent'`, student, from, to)
	excused := a.one(`SELECT count(*) FROM attendance_marks WHERE student_id=? AND date BETWEEN ? AND ? AND status='excused'`, student, from, to)
	if int64(ab["lessons"].(float64)) != lessons || int64(ab["absentLessons"].(float64)) != absent || int64(ab["excusedLessons"].(float64)) != excused {
		t.Errorf("absence %v against %d/%d/%d", ab, lessons, absent, excused)
	}
	days := a.one(`SELECT count(*) FROM student_days WHERE student_id=? AND date BETWEEN ? AND ? AND marks>0 AND absent+excused=marks`, student, from, to)
	if int64(ab["days"].(float64)) != days {
		t.Errorf("days %v against %d", ab["days"], days)
	}
	if lessons == 0 {
		t.Error("the chosen student has no lessons counted")
	}
}

func TestHomeroomTeacherWritesComment(t *testing.T) {
	a := newApp(t, false)
	term := a.closeGrading()
	ingrid := a.ingrid()
	own := a.one(`SELECT r.id FROM report_cards r JOIN students s ON s.id=r.student_id JOIN groups g ON g.id=s.group_id WHERE r.term_id=? AND g.name='10B' LIMIT 1`, term)
	other := a.one(`SELECT r.id FROM report_cards r JOIN students s ON s.id=r.student_id JOIN groups g ON g.id=s.group_id WHERE r.term_id=? AND g.name<>'10B' LIMIT 1`, term)
	put := func(id int64, text string, cookie string) reply {
		v := a.get(fmt.Sprintf("/api/report-cards/%d", id), a.admin()).json()["version"]
		return a.do("PUT", fmt.Sprintf("/api/report-cards/%d", id), map[string]any{"homeroomComment": text, "version": v}, opts{cookie: cookie})
	}
	if r := put(own, "A steady term.", ingrid); r.status != 200 || r.json()["homeroomComment"] != "A steady term." {
		t.Fatalf("own group: %d %s", r.status, r.body)
	}
	if r := a.get(fmt.Sprintf("/api/report-cards/%d", own), ingrid); r.status != 200 || r.json()["homeroomComment"] != "A steady term." {
		t.Errorf("read own: %d", r.status)
	}
	if r := put(other, "Not mine", ingrid); r.status != 403 {
		t.Errorf("other group write: %d %s", r.status, r.body)
	}
	if r := a.get(fmt.Sprintf("/api/report-cards/%d", other), ingrid); r.status != 403 {
		t.Errorf("other group read: %d", r.status)
	}
	if r := put(own, "Office edit", a.registrar()); r.status != 200 {
		t.Errorf("office: %d %s", r.status, r.body)
	}
	if r := a.do("PUT", fmt.Sprintf("/api/report-cards/%d", own), map[string]any{"homeroomComment": "stale", "version": 1}, opts{cookie: ingrid}); r.status != 409 {
		t.Errorf("stale version: %d", r.status)
	}
	if r := a.do("POST", "/api/report-cards/publish", map[string]any{"termId": term}, opts{cookie: ingrid}); r.status != 403 {
		t.Errorf("a teacher publishes: %d", r.status)
	}
	list := a.get(fmt.Sprintf("/api/report-cards?term=%d", term), ingrid).json()
	if g := list["groups"].([]any); len(g) != 1 {
		t.Errorf("a homeroom teacher sees %d groups", len(g))
	}
	gid := a.one(`SELECT id FROM groups WHERE name='10B'`)
	r := a.do("POST", "/api/report-cards/publish", map[string]any{"termId": term, "groupId": gid}, opts{cookie: a.registrar()})
	if r.status != 200 || r.json()["published"].(float64) == 0 {
		t.Fatalf("publish group: %d %s", r.status, r.body)
	}
	if a.one(`SELECT status='published' FROM report_cards WHERE id=?`, own) != 1 || a.one(`SELECT status='draft' FROM report_cards WHERE id=?`, other) != 1 {
		t.Error("publish touched the wrong cards")
	}
}

func TestGradesReportMatchesEnrolments(t *testing.T) {
	a := newApp(t, false)
	c := a.admin()
	term := a.one(`SELECT id FROM terms WHERE status='closed' ORDER BY starts_on DESC LIMIT 1`)
	rep := a.get(fmt.Sprintf("/api/reports/grades?term=%d", term), c).json()
	marks := a.one(`SELECT count(*) FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE s.term_id=? AND s.status<>'cancelled' AND e.status IN ('enrolled','completed') AND e.final_mark IS NOT NULL`, term)
	tot := rep["total"].(map[string]any)
	if int64(tot["marks"].(float64)) != marks || marks == 0 {
		t.Fatalf("total %v against %d", tot["marks"], marks)
	}
	sum := 0.0
	for _, sec := range rep["sections"].([]any) {
		sum += sec.(map[string]any)["marks"].(float64)
	}
	if int64(sum) != marks {
		t.Errorf("sections add up to %v of %d", sum, marks)
	}
	iv := a.one(`SELECT count(*) FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE s.term_id=? AND e.final_mark='IV' AND s.status<>'cancelled'`, term)
	if want := int(iv * 10000 / marks); int(tot["ivShareBp"].(float64)) != want {
		t.Errorf("IV share %v, want %d", tot["ivShareBp"], want)
	}
	dept := a.one(`SELECT department_id FROM courses ORDER BY id LIMIT 1`)
	one := a.get(fmt.Sprintf("/api/reports/grades?term=%d&department=%d", term, dept), c).json()["total"].(map[string]any)
	if one["marks"].(float64) > tot["marks"].(float64) {
		t.Error("a department has more marks than the school")
	}
	if r := a.get(fmt.Sprintf("/api/reports/grades.csv?term=%d", term), c); r.status != 200 || len(r.body) < 50 {
		t.Errorf("csv: %d", r.status)
	}
	if r := a.get("/api/reports/grades", a.ingrid()); r.status != 403 {
		t.Errorf("teacher: %d", r.status)
	}
}
