package main

import (
	"fmt"
	"strings"
	"testing"
)

// The findings of the recheck of 25 December (campus-r-1 to r-11), one test per rule of the server.

func TestFollowupsPageAndSearchTheWholeQueue(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	student := a.studentID("S-20006")
	for _, reason := range []string{"unexplained", "chronic"} {
		if _, err := a.store.db.Exec(`INSERT OR IGNORE INTO followups(student_id,section_id,reason,status,opened_on) SELECT id,NULL,?,'open','2026-12-14' FROM students`, reason); err != nil {
			t.Fatal(err)
		}
	}
	total := int(a.one(`SELECT count(*) FROM followups WHERE status IN ('open','contacted')`))
	if total <= 50 {
		t.Fatalf("%d follow-ups, the test needs more than a page", total)
	}
	first := a.get("/api/followups", c)
	if got := first.json()["total"].(float64); len(first.items()) != 50 || int(got) != total {
		t.Fatalf("first page: %d items, total %v of %d", len(first.items()), got, total)
	}
	if more := a.get("/api/followups?pageSize=1000", c); len(more.items()) != total {
		t.Fatalf("all: %d items of %d", len(more.items()), total)
	}
	var group string
	a.store.db.QueryRow(`SELECT g.name FROM students s JOIN groups g ON g.id=s.group_id WHERE s.id=?`, student).Scan(&group)
	found := a.get("/api/followups?q=farah+"+group, c)
	if len(found.items()) == 0 {
		t.Fatal("the search on name and group finds nobody")
	}
	for _, it := range found.items() {
		if m := it.(map[string]any); m["student"] != "Yusuf Farah" {
			t.Errorf("the search gives %v", m["student"])
		}
	}
}

func TestSeededOfficeSectionsHaveFinalMarks(t *testing.T) {
	a := newApp(t, true)
	term := a.gradingTerm()
	const with = ` FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE s.term_id=? AND s.grade_status IN ('submitted','approved') AND e.status='enrolled'`
	if a.one(`SELECT count(*)`+with, term) == 0 {
		t.Fatal("no student in a submitted or approved section")
	}
	if n := a.one(`SELECT count(*)`+with+` AND e.final_mark IS NULL`, term); n != 0 {
		t.Errorf("%d students of submitted or approved sections have no final mark", n)
	}
	rows, _ := a.store.db.Query(`SELECT id FROM sections WHERE term_id=? AND grade_status IN ('submitted','approved')`, term)
	var ids []int64
	for rows.Next() {
		var id int64
		rows.Scan(&id)
		ids = append(ids, id)
	}
	rows.Close()
	for _, id := range ids {
		_, list := finalRows(a, id, a.admin())
		for _, r := range list {
			if r["finalMark"] != r["suggestion"] && r["reason"] == "" {
				t.Errorf("section %d: mark %v, suggestion %v and no reason", id, r["finalMark"], r["suggestion"])
			}
		}
	}
}

func TestCloseAndApproveRefuseMissingMarks(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	term := a.gradingTerm()
	english := a.sectionByName("English 9-2") // submitted
	a.store.db.Exec(`UPDATE enrollments SET final_mark=NULL WHERE id=(SELECT min(id) FROM enrollments WHERE section_id=? AND status='enrolled')`, english)
	if r := a.do("POST", fmt.Sprintf("/api/sections/%d/grades/approve", english), nil, opts{cookie: c}); r.status != 409 || r.json()["code"] != "marksMissing" {
		t.Fatalf("approve with a missing mark: %d %s", r.status, r.body)
	}
	a.store.db.Exec(`UPDATE enrollments SET final_mark='4' WHERE final_mark IS NULL AND section_id<>? AND section_id IN (SELECT id FROM sections WHERE term_id=?)`, english, term)
	a.store.db.Exec(`UPDATE sections SET grade_status='approved' WHERE term_id=?`, term)
	st := a.get(fmt.Sprintf("/api/terms/%d/close-status", term), c).json()
	blockers := st["blockers"].([]any)
	if st["ready"] != false || len(blockers) != 1 || blockers[0].(map[string]any)["missing"].(float64) != 1 {
		t.Fatalf("close status: %v", blockers)
	}
	if r := a.do("POST", fmt.Sprintf("/api/terms/%d/close", term), map[string]any{"issuedOn": "2026-12-18", "signatory": "Astrid Lund"}, opts{cookie: c}); r.status != 409 {
		t.Fatalf("close with a missing mark: %d %s", r.status, r.body)
	}
	// migration 18 gives such a section back to the teacher
	if _, err := a.store.db.Exec(unmarkedSectionsSQL); err != nil {
		t.Fatal(err)
	}
	if n := a.one(`SELECT count(*) FROM sections WHERE term_id=? AND grade_status='returned'`, term); n != 1 {
		t.Errorf("%d sections returned, want 1", n)
	}
}

func TestEarlyCloseKeepsTheRegisters(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	term := a.gradingTerm()
	a.store.db.Exec(`UPDATE enrollments SET final_mark='4' WHERE final_mark IS NULL AND section_id IN (SELECT id FROM sections WHERE term_id=?)`, term)
	a.store.db.Exec(`UPDATE sections SET grade_status='approved' WHERE term_id=?`, term)
	st := a.get(fmt.Sprintf("/api/terms/%d/close-status", term), c).json()
	left := a.one(`SELECT count(*) FROM lessons l JOIN sections s ON s.id=l.section_id WHERE s.term_id=? AND l.date>='2026-12-14' AND l.register_status='none' AND l.status<>'cancelled'`, term)
	if st["ready"] != true || st["endsOn"] != "2026-12-25" || left == 0 || int64(st["lessonsLeft"].(float64)) != left {
		t.Fatalf("close status: ends %v, %v lessons left of %d", st["endsOn"], st["lessonsLeft"], left)
	}
	if r := a.do("POST", fmt.Sprintf("/api/terms/%d/close", term), map[string]any{"issuedOn": "2026-12-18", "signatory": "Astrid Lund"}, opts{cookie: c}); r.status != 200 {
		t.Fatalf("close: %d %s", r.status, r.body)
	}
	lesson := a.one(`SELECT l.id FROM lessons l JOIN sections s ON s.id=l.section_id JOIN enrollments e ON e.section_id=s.id
		WHERE l.date='2026-12-14' AND l.register_status='none' AND l.status<>'cancelled' AND s.term_id=? ORDER BY l.id LIMIT 1`, term)
	path := fmt.Sprintf("/api/lessons/%d/register", lesson)
	reg := a.get(path, c).json()
	rows := reg["rows"].([]any)
	if len(rows) == 0 {
		t.Fatal("the register of a lesson that is left has no students after the close")
	}
	var marks []map[string]any
	for _, r := range rows {
		marks = append(marks, map[string]any{"studentId": r.(map[string]any)["studentId"], "status": "present"})
	}
	if r := a.do("PUT", path, map[string]any{"version": reg["lesson"].(map[string]any)["version"], "marks": marks}, opts{cookie: c}); r.status != 200 {
		t.Fatalf("take the register: %d %s", r.status, r.body)
	}
	today := 0
	for _, it := range a.get("/api/portal/children", a.kari()).items() {
		today += len(it.(map[string]any)["today"].([]any))
	}
	if today == 0 {
		t.Error("the portal has no lessons today after the close")
	}
}

func TestGradingWaitsForTheTerm(t *testing.T) {
	a := newApp(t, true)
	id := a.one(`SELECT id FROM terms WHERE name='Term 2 2026/27'`)
	r := a.do("POST", fmt.Sprintf("/api/terms/%d/status", id), map[string]any{"status": "grading", "version": a.one(`SELECT version FROM terms WHERE id=?`, id)}, opts{cookie: a.admin()})
	if r.status != 409 || r.json()["code"] != "termNotStarted" {
		t.Fatalf("grading of a term that has not started: %d %s", r.status, r.body)
	}
}

func TestPublishNothingIsRefused(t *testing.T) {
	a := newApp(t, true)
	term := a.one(`SELECT id FROM terms WHERE id NOT IN (SELECT term_id FROM report_cards) LIMIT 1`)
	if r := a.do("POST", "/api/report-cards/publish", map[string]any{"termId": term}, opts{cookie: a.registrar()}); r.status != 409 || r.json()["code"] != "nothingToPublish" {
		t.Fatalf("publish without drafts: %d %s", r.status, r.body)
	}
}

func TestTooSmallRoomSuggestsOneThatFits(t *testing.T) {
	a := newApp(t, true)
	id, _ := a.plainLesson()
	small := a.one(`SELECT r.id FROM rooms r JOIN lessons l ON l.id=? WHERE r.type='classroom' AND r.id<>l.room_id AND r.active=1
		AND NOT EXISTS (SELECT 1 FROM lessons x WHERE x.date=l.date AND x.room_id=r.id) ORDER BY r.id LIMIT 1`, id)
	if small == 0 {
		t.Fatal("no free classroom")
	}
	a.store.db.Exec(`UPDATE rooms SET capacity=1 WHERE id=?`, small)
	r := a.do("POST", "/api/timetable/check", map[string]any{"lessonId": id, "roomId": small}, opts{cookie: a.admin()}).json()
	if len(r["clashes"].([]any)) == 0 || len(r["suggestions"].([]any)) == 0 {
		t.Fatalf("check: %v", r)
	}
	for i, it := range r["suggestions"].([]any) {
		s := it.(map[string]any)
		if int64(s["roomId"].(float64)) == small || len(s["soft"].([]any)) > 0 {
			t.Errorf("suggestion %d does not solve the clash: %v", i, s)
		}
		if i == 0 && s["date"] != "2026-12-16" {
			t.Errorf("the first suggestion is on another day: %v", s)
		}
	}
}

func TestForeignLessonSaysItIsNotYours(t *testing.T) {
	a := newApp(t, true)
	jonas := a.login("Jonas Berg", roleTeacher, 2)
	staff := a.one(`SELECT id FROM staff WHERE first_name='Jonas' AND last_name='Berg'`)
	lesson := a.one(`SELECT id FROM lessons WHERE teacher_id<>? AND section_id NOT IN (SELECT section_id FROM section_teachers WHERE staff_id=?) ORDER BY id LIMIT 1`, staff, staff)
	r := a.get(fmt.Sprintf("/api/lessons/%d/register", lesson), jonas)
	if r.status != 403 || strings.Contains(string(r.body), "attendance.read") {
		t.Fatalf("a lesson of another teacher: %d %s", r.status, r.body)
	}
}

// ---- the closing test (campus-g1-1 to g1-7): what the server says when it refuses

func TestBulkRefusalNamesTheReason(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	send := func(lang string, body map[string]any) map[string]any {
		r := a.do("POST", "/api/students/bulk", body, opts{cookie: c, lang: lang})
		if r.status != 422 {
			t.Fatalf("%v: %d %s", body, r.status, r.body)
		}
		return r.json()["fields"].(map[string]any)
	}
	group := bulkBody("setGroup", map[string]any{"groupId": a.one(`SELECT id FROM groups WHERE name='9A'`), "ids": []int64{a.aStudentOfYear(10), a.aStudentOfYear(9)}})
	if got := send("en", group)["groupId"]; got != "1 selected student is in another year than the group." {
		t.Error(got)
	}
	if got := send("nb", group)["groupId"]; got != "1 valgt elev går på et annet trinn enn klassen." {
		t.Error(got)
	}
	a.store.db.Exec(`UPDATE students SET status='admitted' WHERE id=?`, a.aStudentOfYear(10))
	status := bulkBody("setStatus", map[string]any{"status": "active", "ids": []int64{a.one(`SELECT id FROM students WHERE status='admitted'`)}})
	if got := send("nb", status)["status"]; got != "1 valgt elev er ferdig, utmeldt eller ikke begynt." {
		t.Error(got)
	}
}

func TestSentencesHaveNoCodeWords(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	id := a.aStudentOfYear(10)
	for _, body := range []map[string]any{
		bulkBody("setStatus", map[string]any{"status": "leave", "ids": []int64{id}}),
		bulkBody("setGroup", map[string]any{"groupId": a.one(`SELECT id FROM groups WHERE name LIKE '10%' AND id<>(SELECT group_id FROM students WHERE id=?)`, id), "ids": []int64{id}}), // a group the student is not in: a bulk change that changes nothing is not logged
	} {
		if r := a.do("POST", "/api/students/bulk", body, opts{cookie: c}); r.status != 200 {
			t.Fatalf("%d %s", r.status, r.body)
		}
	}
	for lang, want := range map[string][]string{"en": {"Group set for several: ", "Status set for several: "}, "nb": {"Klasse satt for flere: ", "Status satt for flere: "}} {
		log := string(a.do("GET", "/api/audit?action=student.bulk", nil, opts{cookie: a.admin(), lang: lang}).body)
		for _, w := range want {
			if !strings.Contains(log, w) {
				t.Errorf("%s: %q is not in %s", lang, w, log)
			}
		}
	}
	// rows written before are said in the same words
	for _, x := range []struct{ action, stored, en, nb string }{
		{"student.bulk", "Bulk setGroup: Chloe Ali", "Group set for several: Chloe Ali", "Klasse satt for flere: Chloe Ali"},
		{"student.bulk", "Bulk setStatus: Selma Aas", "Status set for several: Selma Aas", "Status satt for flere: Selma Aas"},
		{"gradebook.approve", "Grades of English 9-2: approve", "Grades of English 9-2 approved", "Karakterene i English 9-2 godkjent"},
		{"gradebook.return", "Grades of English 9-2: return", "Grades of English 9-2 returned", "Karakterene i English 9-2 sendt tilbake"},
	} {
		if en, nb := sayStored("en", x.action, x.stored), sayStored("nb", x.action, x.stored); en != x.en || nb != x.nb {
			t.Errorf("%q became %q and %q", x.stored, en, nb)
		}
	}
}

func TestSeriesRefusalHasTheDayOfTheReader(t *testing.T) {
	a := newApp(t, true)
	lesson := a.one(`SELECT l.id FROM lessons l JOIN sections s ON s.id=l.section_id WHERE s.name='Norwegian 11-2' AND l.date='2026-12-16' AND l.status='scheduled' LIMIT 1`)
	meeting, version := a.meetingOf(lesson)
	small := a.one(`SELECT id FROM rooms WHERE code='B206'`)
	for lang, want := range map[string]string{"en": "2026-12-16: ", "nb": "16.12.2026: "} {
		r := a.do("PATCH", fmt.Sprintf("/api/meetings/%d", meeting), map[string]any{"version": version, "effectiveFrom": "2026-12-16", "roomId": small}, opts{cookie: a.registrar(), lang: lang})
		if r.status != 409 || r.json()["code"] != "clash" {
			t.Fatalf("%d %s", r.status, r.body)
		}
		first := r.json()["current"].(map[string]any)["clashes"].([]any)[0].(map[string]any)["message"].(string)
		if !strings.HasPrefix(first, want) {
			t.Errorf("%s: %q", lang, first)
		}
	}
}

func TestClosedRegisterSaysWhyInTheReadersLanguage(t *testing.T) {
	a := newApp(t, true)
	c := a.ingrid()
	mine := `SELECT l.id FROM lessons l JOIN section_teachers t ON t.section_id=l.section_id JOIN staff f ON f.id=t.staff_id WHERE f.last_name='Solberg' AND `
	locked, later := a.one(mine+`l.date<='2026-12-05' ORDER BY l.date DESC LIMIT 1`), a.one(mine+`l.date>'2026-12-15' AND l.status='scheduled' ORDER BY l.id LIMIT 1`)
	cancelled := a.one(mine + `l.date>'2026-12-15' AND l.status='scheduled' ORDER BY l.id DESC LIMIT 1`)
	a.store.db.Exec(`UPDATE lessons SET status='cancelled' WHERE id=?`, cancelled)
	for _, x := range []struct {
		id     int64
		en, nb string
	}{
		{locked, "The register is locked after 7 days. The office can change it.", "Fraværslisten er låst etter 7 dager. Kontoret kan endre den."},
		{later, "The lesson has not started.", "Timen har ikke begynt."},
		{cancelled, "The lesson is cancelled.", "Timen er avlyst."},
	} {
		for lang, want := range map[string]string{"en": x.en, "nb": x.nb} {
			if got := a.do("GET", fmt.Sprintf("/api/lessons/%d/register", x.id), nil, opts{cookie: c, lang: lang}).json()["lockReason"]; got != want {
				t.Errorf("lesson %d in %s: %v", x.id, lang, got)
			}
		}
	}
}

// "Compare and choose" is for the pages that compare; the others say that the change was not made.
func TestLateChangeSaysItWasNotSaved(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	section := a.one(`SELECT s.id FROM sections s JOIN terms t ON t.id=s.term_id WHERE t.status IN ('open','grading') AND s.status='open' AND s.waitlist_count>1 LIMIT 1`)
	r := a.do("PUT", fmt.Sprintf("/api/sections/%d/waitlist", section), map[string]any{"version": 999, "order": []int64{}}, opts{cookie: c, lang: "nb"})
	if r.status != 409 || r.json()["message"] != "Noen andre endret gruppen først. Flyttingen din er ikke lagret; listen viser rekkefølgen slik den er nå." {
		t.Errorf("the waiting list: %d %s", r.status, r.body)
	}
	application := a.one(`SELECT id FROM applications WHERE stage='applied' LIMIT 1`)
	r = a.do("POST", fmt.Sprintf("/api/applications/%d/move", application), map[string]any{"version": 999, "stage": "reviewing"}, opts{cookie: c})
	if r.status != 409 || r.json()["message"] != "Someone else changed this application first. Your change was not saved. Look at it as it is now and try again." {
		t.Errorf("a move on the board: %d %s", r.status, r.body)
	}
	r = a.do("PUT", fmt.Sprintf("/api/applications/%d", application), map[string]any{"version": 999}, opts{cookie: c})
	if r.status != 409 || !strings.Contains(string(r.body), "Compare and choose") {
		t.Errorf("the form of an application: %d %s", r.status, r.body)
	}
}
