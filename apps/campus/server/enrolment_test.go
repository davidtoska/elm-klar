package main

import (
	"fmt"
	"path/filepath"
	"strings"
	"testing"
)

// openSection is the id of a section of the open term (Term 2) by name.
func (a *testApp) openSection(name string) int64 {
	a.t.Helper()
	return a.one(`SELECT s.id FROM sections s JOIN terms t ON t.id=s.term_id WHERE s.name=? AND t.status='open'`, name)
}

func (a *testApp) sectionRow(id int64) map[string]any {
	a.t.Helper()
	r := a.get(fmt.Sprintf("/api/sections/%d", id), a.registrar())
	if r.status != 200 {
		a.t.Fatalf("section %d: %d %s", id, r.status, r.body)
	}
	return r.json()
}

// newSectionFor adds a course of the student's year (with the given prerequisite rows) and a
// Term 2 section of it in the block the caller names; "" picks a block the student has free.
func (a *testApp) newSectionFor(student int64, block string, capacity int, prerequisites []map[string]any) int64 {
	a.t.Helper()
	year := a.one(`SELECT year_level FROM students WHERE id=?`, student)
	term := a.one(`SELECT id FROM terms WHERE status='open'`)
	if block == "" {
		for _, b := range []string{"A", "B", "C", "D", "E", "F", "G"} {
			if a.one(`SELECT count(*) FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE e.student_id=? AND s.term_id=? AND s.block=? AND e.status='enrolled'`, student, term, b) == 0 {
				block = b
				break
			}
		}
	}
	dept := a.one(`SELECT id FROM departments ORDER BY id LIMIT 1`)
	a.keys++
	code := fmt.Sprintf("TST%d", a.keys)
	r := a.do("POST", "/api/courses", map[string]any{"code": code, "title": "Test course " + code, "departmentId": dept, "yearLevel": year,
		"kind": "elective", "credits": 1, "weeklyLessons": 4, "doubleLesson": false, "requiresRoomType": "", "description": "",
		"prerequisites": prerequisites}, opts{cookie: a.registrar()})
	if r.status != 201 {
		a.t.Fatalf("course: %d %s", r.status, r.body)
	}
	res, err := a.store.db.Exec(`INSERT INTO sections(course_id,term_id,name,block,capacity,status) VALUES(?,?,?,?,?,'open')`,
		int64(r.json()["id"].(float64)), term, code+"-1", block, capacity)
	if err != nil {
		a.t.Fatal(err)
	}
	id, _ := res.LastInsertId()
	return id
}

// aStudentOfYear is an active student of the year in no Term 2 section of the given block.
func (a *testApp) aStudentOfYear(year int) int64 {
	return a.one(`SELECT id FROM students WHERE year_level=? AND status='active' ORDER BY id DESC LIMIT 1`, year)
}

func rosterOf(a *testApp, section int64) map[string]any {
	a.t.Helper()
	r := a.get(fmt.Sprintf("/api/sections/%d/roster", section), a.registrar())
	if r.status != 200 {
		a.t.Fatalf("roster: %d %s", r.status, r.body)
	}
	return r.json()
}

func TestEnrolFullSectionWaits(t *testing.T) {
	a := newApp(t, true)
	reg := a.registrar()
	student := a.aStudentOfYear(10)
	other := a.one(`SELECT id FROM students WHERE year_level=10 AND status='active' AND id<>? ORDER BY id DESC LIMIT 1`, student)
	sec := a.newSectionFor(student, "", 1, nil)
	// the other student fills the only place (any block: a clash would block, so use the same block for both only if free)
	a.store.db.Exec(`INSERT INTO enrollments(section_id,student_id,status,enrolled_at) VALUES(?,?,'enrolled','2027-01-04T08:00:00Z')`, sec, other)
	if err := recount(a.store.db, sec); err != nil {
		t.Fatal(err)
	}
	path := fmt.Sprintf("/api/sections/%d/roster", sec)
	check := a.do("POST", path+"/check", map[string]any{"add": []int64{student}}, opts{cookie: reg, key: "-"})
	v := check.items()
	if check.status != 200 || len(v) != 1 || v[0].(map[string]any)["outcome"] != "wait" || v[0].(map[string]any)["position"] != float64(1) {
		t.Fatalf("check: %d %s", check.status, check.body)
	}
	version := a.sectionRow(sec)["version"]
	r := a.do("PUT", path, map[string]any{"version": version, "add": []int64{student}}, opts{cookie: reg})
	if r.status != 200 || len(r.json()["waiting"].([]any)) != 1 || len(r.json()["enrolled"].([]any)) != 1 {
		t.Fatalf("apply: %d %s", r.status, r.body)
	}
	if row := a.sectionRow(sec); row["enrolled"] != float64(1) || row["waiting"] != float64(1) {
		t.Fatalf("counts %v", row)
	}
}

func TestPrerequisiteBlocksAndOverride(t *testing.T) {
	a := newApp(t, true)
	student := a.aStudentOfYear(11)
	// a prerequisite nobody of Year 11 has completed: Drama for Year 12 with mark 6
	needs := a.one(`SELECT id FROM courses WHERE year_level=12 ORDER BY id LIMIT 1`)
	sec := a.newSectionFor(student, "", 5, []map[string]any{{"courseId": needs, "minMark": 6, "allowConcurrent": false}})
	path := fmt.Sprintf("/api/sections/%d/roster", sec)
	version := a.sectionRow(sec)["version"]
	r := a.do("PUT", path, map[string]any{"version": version, "add": []int64{student}}, opts{cookie: a.registrar()})
	key := fmt.Sprintf("add.%d", student)
	if r.status != 422 || r.json()["fields"].(map[string]any)[key] == nil {
		t.Fatalf("registrar without override: %d %s", r.status, r.body)
	}
	admin := a.admin()
	r = a.do("PUT", path, map[string]any{"version": version, "add": []int64{student}, "overrides": map[string]string{fmt.Sprint(student): ""}}, opts{cookie: admin})
	if r.status != 422 {
		t.Fatalf("override without a reason: %d %s", r.status, r.body)
	}
	r = a.do("PUT", path, map[string]any{"version": version, "add": []int64{student}, "overrides": map[string]string{fmt.Sprint(student): "Took the course abroad"}}, opts{cookie: admin})
	if r.status != 200 {
		t.Fatalf("override: %d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM enrollments WHERE section_id=? AND student_id=? AND status='enrolled' AND override_reason='Took the course abroad'`, sec, student) != 1 {
		t.Fatal("the override reason is on the row")
	}
	if a.one(`SELECT count(*) FROM enrollment_events ev JOIN enrollments e ON e.id=ev.enrollment_id WHERE e.section_id=? AND ev.kind='override'`, sec) != 1 {
		t.Fatal("the override is in the history")
	}
}

func TestStudentClashBlocks(t *testing.T) {
	a := newApp(t, true)
	student := a.aStudentOfYear(10)
	term := a.one(`SELECT id FROM terms WHERE status='open'`)
	var block string
	if err := a.store.db.QueryRow(`SELECT s.block FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE e.student_id=? AND s.term_id=? AND e.status='enrolled' LIMIT 1`, student, term).Scan(&block); err != nil {
		t.Fatal(err)
	}
	sec := a.newSectionFor(student, block, 5, nil)
	r := a.do("POST", fmt.Sprintf("/api/sections/%d/roster/check", sec), map[string]any{"add": []int64{student}}, opts{cookie: a.registrar(), key: "-"})
	v := r.items()[0].(map[string]any)
	if v["outcome"] != "blocked" || v["reasons"].([]any)[0] != "clash" || v["overridable"] != false {
		t.Fatalf("%s", r.body)
	}
	version := a.sectionRow(sec)["version"]
	if r = a.do("PUT", fmt.Sprintf("/api/sections/%d/roster", sec), map[string]any{"version": version, "add": []int64{student},
		"overrides": map[string]string{fmt.Sprint(student): "please"}}, opts{cookie: a.admin()}); r.status != 422 {
		t.Fatalf("a clash cannot be overridden: %d %s", r.status, r.body)
	}
}

// chemistry returns F3's section and its roster.
func chemistry(a *testApp) (int64, map[string]any) {
	sec := a.openSection("Chemistry 11-1")
	return sec, rosterOf(a, sec)
}

func dropFirstEnrolled(a *testApp, roster map[string]any) reply {
	a.t.Helper()
	first := roster["enrolled"].([]any)[0].(map[string]any)
	return a.do("POST", fmt.Sprintf("/api/enrolments/%d/drop", int64(first["id"].(float64))), map[string]any{"version": first["version"]}, opts{cookie: a.registrar()})
}

func TestDropPromotesFirstWaiting(t *testing.T) {
	a := newApp(t, true)
	sec, roster := chemistry(a)
	waiting := roster["waiting"].([]any)
	if len(waiting) != 3 || waiting[0].(map[string]any)["lastName"] != "Lie" {
		t.Fatalf("F3: %v", waiting)
	}
	r := dropFirstEnrolled(a, roster)
	promoted := r.json()["promoted"].([]any)
	if r.status != 200 || len(promoted) != 1 || promoted[0].(map[string]any)["name"] != "Jonas Lie" {
		t.Fatalf("%d %s", r.status, r.body)
	}
	after := rosterOf(a, sec)
	if len(after["waiting"].([]any)) != 2 || after["waiting"].([]any)[0].(map[string]any)["position"] != float64(1) {
		t.Fatalf("the waiting list closes up: %v", after["waiting"])
	}
	if a.one(`SELECT count(*) FROM enrollment_events ev JOIN enrollments e ON e.id=ev.enrollment_id JOIN students s ON s.id=e.student_id
		WHERE e.section_id=? AND s.last_name='Lie' AND ev.kind='promoted' AND e.status='enrolled'`, sec) != 1 {
		t.Fatal("Jonas is enrolled with a promoted event")
	}
	if r = dropFirstEnrolled(a, roster); r.status != 409 {
		t.Fatalf("a stale drop: %d", r.status)
	}
}

// campus-f2-1: with nobody waiting the answer held null, which the client could not read.
func TestDropWithoutWaitingListAnswersAnEmptyList(t *testing.T) {
	a := newApp(t, true)
	section := a.one(`SELECT s.id FROM sections s JOIN terms t ON t.id=s.term_id WHERE t.status='open' AND s.waitlist_count=0 AND s.enrolled_count>1 AND s.enrolled_count<=s.capacity ORDER BY s.id LIMIT 1`)
	r := dropFirstEnrolled(a, rosterOf(a, section))
	if list, ok := r.json()["promoted"].([]any); r.status != 200 || !ok || len(list) != 0 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	student := a.one(`SELECT e.student_id FROM enrollments e WHERE e.section_id=? AND e.status='enrolled' ORDER BY e.id LIMIT 1`, section)
	r = a.do("POST", fmt.Sprintf("/api/students/%d/withdraw/preview", student), map[string]any{}, opts{cookie: a.registrar()})
	if _, ok := r.json()["promotions"].([]any); r.status != 200 || !ok {
		t.Fatalf("the preview of a withdrawal: %d %s", r.status, r.body)
	}
}

func TestPromotionSkipsClashing(t *testing.T) {
	a := newApp(t, true)
	sec, roster := chemistry(a)
	dropFirstEnrolled(a, roster)
	roster = rosterOf(a, sec)
	r := dropFirstEnrolled(a, roster)
	promoted := r.json()["promoted"].([]any)
	if r.status != 200 || len(promoted) != 2 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	for _, p := range promoted {
		if p.(map[string]any)["skipped"] != true {
			t.Fatalf("both who wait clash: %s", r.body)
		}
	}
	row := a.sectionRow(sec)
	if row["waiting"] != float64(2) || row["enrolled"].(float64) != row["capacity"].(float64)-1 {
		t.Fatalf("the place stays free and both keep waiting: %v", row)
	}
	if a.one(`SELECT count(*) FROM enrollment_events ev JOIN enrollments e ON e.id=ev.enrollment_id WHERE e.section_id=? AND ev.kind='skipped'`, sec) != 2 {
		t.Fatal("skipped events")
	}
}

func TestCapacityRaisePromotes(t *testing.T) {
	a := newApp(t, true)
	sec, _ := chemistry(a)
	row := a.sectionRow(sec)
	body := map[string]any{"version": row["version"], "capacity": row["capacity"].(float64) + 1, "status": row["status"]}
	r := a.do("PUT", fmt.Sprintf("/api/sections/%d", sec), body, opts{cookie: a.registrar()})
	if r.status != 200 || r.json()["enrolled"] != row["capacity"].(float64)+1 || r.json()["promoted"].([]any)[0].(map[string]any)["name"] != "Jonas Lie" {
		t.Fatalf("%d %s", r.status, r.body)
	}
	body["capacity"] = 1
	body["version"] = r.json()["version"]
	if r = a.do("PUT", fmt.Sprintf("/api/sections/%d", sec), body, opts{cookie: a.registrar()}); r.status != 422 {
		t.Fatalf("under the enrolled count: %d", r.status)
	}
	if r = a.do("PUT", fmt.Sprintf("/api/sections/%d", sec), map[string]any{"version": row["version"], "capacity": 40, "status": "open"}, opts{cookie: a.registrar()}); r.status != 409 {
		t.Fatalf("stale version: %d", r.status)
	}
}

func TestRosterCheckThenApply(t *testing.T) {
	a := newApp(t, true)
	first := a.aStudentOfYear(12)
	sec := a.newSectionFor(first, "", 1, nil)
	block := ""
	_ = a.store.db.QueryRow(`SELECT block FROM sections WHERE id=?`, sec).Scan(&block)
	term := a.one(`SELECT id FROM terms WHERE status='open'`)
	second := a.one(`SELECT id FROM students WHERE year_level=12 AND status='active' AND id<>? AND id NOT IN
		(SELECT e.student_id FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE s.term_id=? AND s.block=? AND e.status='enrolled') LIMIT 1`, first, term, block)
	if second == 0 {
		t.Skip("no second Year 12 student has the block free")
	}
	path := fmt.Sprintf("/api/sections/%d/roster", sec)
	events := a.count("enrollment_events")
	check := a.do("POST", path+"/check", map[string]any{"add": []int64{first, second}}, opts{cookie: a.registrar(), key: "-"})
	v := check.items()
	if check.status != 200 || v[0].(map[string]any)["outcome"] != "enrol" || v[1].(map[string]any)["outcome"] != "wait" || v[1].(map[string]any)["position"] != float64(1) {
		t.Fatalf("%d %s", check.status, check.body)
	}
	if a.count("enrollment_events") != events {
		t.Fatal("the check saved something")
	}
	r := a.do("PUT", path, map[string]any{"version": a.sectionRow(sec)["version"], "add": []int64{first, second}}, opts{cookie: a.registrar()})
	if r.status != 200 || len(r.json()["enrolled"].([]any)) != 1 || len(r.json()["waiting"].([]any)) != 1 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if r = a.do("PUT", path, map[string]any{"version": 1, "add": []int64{}}, opts{cookie: a.registrar()}); r.status != 409 {
		t.Fatalf("stale roster version: %d", r.status)
	}
}

func TestClosedTermRefuses(t *testing.T) {
	a := newApp(t, true)
	var eid, version, sec int64
	if err := a.store.db.QueryRow(`SELECT e.id,e.version,e.section_id FROM enrollments e JOIN sections s ON s.id=e.section_id JOIN terms t ON t.id=s.term_id
		WHERE t.status='closed' LIMIT 1`).Scan(&eid, &version, &sec); err != nil {
		t.Fatal(err)
	}
	r := a.do("POST", fmt.Sprintf("/api/enrolments/%d/drop", eid), map[string]any{"version": version}, opts{cookie: a.registrar()})
	if r.status != 409 || r.json()["code"] != "termClosed" {
		t.Fatalf("drop: %d %s", r.status, r.body)
	}
	r = a.do("PUT", fmt.Sprintf("/api/sections/%d/roster", sec), map[string]any{"version": a.sectionRow(sec)["version"], "add": []int64{}}, opts{cookie: a.registrar()})
	if r.status != 409 || r.json()["code"] != "termClosed" {
		t.Fatalf("roster: %d %s", r.status, r.body)
	}
}

// countsMatchRows checks 3.2 on a whole database: counts equal rows, nobody over capacity,
// waiting positions 1..n.
func countsMatchRows(t *testing.T, a *testApp) {
	t.Helper()
	if n := a.one(`SELECT count(*) FROM sections s WHERE enrolled_count<>(SELECT count(*) FROM enrollments e WHERE e.section_id=s.id AND e.status IN ('enrolled','completed'))
		OR waitlist_count<>(SELECT count(*) FROM enrollments e WHERE e.section_id=s.id AND e.status='waitlisted')`); n != 0 {
		t.Errorf("%d sections whose counts differ from their rows", n)
	}
	if n := a.one(`SELECT count(*) FROM sections WHERE enrolled_count>capacity`); n != 0 {
		t.Errorf("%d sections over capacity", n)
	}
	if n := a.one(`SELECT count(*) FROM sections s WHERE waitlist_count>0 AND (SELECT MAX(waitlist_position) FROM enrollments e WHERE e.section_id=s.id AND e.status='waitlisted')<>waitlist_count`); n != 0 {
		t.Errorf("%d waiting lists with gaps", n)
	}
	if a.one(`SELECT count(*) FROM enrollments WHERE status='waitlisted'`) == 0 || a.one(`SELECT count(*) FROM enrollments WHERE status='completed' AND final_mark IS NOT NULL`) == 0 {
		t.Error("the seed has waiting lists and final marks")
	}
}

func TestEnrolmentCountsMatchRows(t *testing.T) {
	countsMatchRows(t, newApp(t, true))
	if testing.Short() {
		return
	}
	store, err := openStore(filepath.Join(t.TempDir(), "full.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer store.db.Close()
	if err = seedDemo(store, schoolToday(testNow), fullSeed); err != nil {
		t.Fatal(err)
	}
	countsMatchRows(t, &testApp{t: t, store: store})
}

// TestMoveKeepsScoresAndPlace: a move to another section of the course keeps the enrolment date and the
// override reason, leaves the old row as history and promotes the next student of the old section. The
// scores part waits for S15, which adds scores.
func TestMoveKeepsScoresAndPlace(t *testing.T) {
	a := newApp(t, true)
	student := a.aStudentOfYear(10)
	first := a.newSectionFor(student, "", 5, nil)
	var course, term int64
	if err := a.store.db.QueryRow(`SELECT course_id,term_id FROM sections WHERE id=?`, first).Scan(&course, &term); err != nil {
		t.Fatal(err)
	}
	res, err := a.store.db.Exec(`INSERT INTO sections(course_id,term_id,name,block,capacity,status) VALUES(?,?,?,?,?,'open')`,
		course, term, "MOVE-2", "A", 5, "open")
	if err != nil {
		t.Fatal(err)
	}
	second, _ := res.LastInsertId()
	// the student has the section's block free by construction; MOVE-2 is block A, which may clash: use a free one
	for _, b := range []string{"A", "B", "C", "D", "E", "F", "G"} {
		if a.one(`SELECT count(*) FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE e.student_id=? AND s.term_id=? AND s.block=? AND e.status='enrolled' AND s.id<>?`, student, term, b, first) == 0 {
			a.store.db.Exec(`UPDATE sections SET block=? WHERE id=?`, b, second)
			break
		}
	}
	reg := a.registrar()
	v := a.sectionRow(first)["version"]
	if r := a.do("PUT", fmt.Sprintf("/api/sections/%d/roster", first), map[string]any{"version": v, "add": []int64{student}}, opts{cookie: reg}); r.status != 200 {
		t.Fatalf("enrol: %d %s", r.status, r.body)
	}
	a.store.db.Exec(`UPDATE enrollments SET enrolled_at='2026-08-01T08:00:00Z' WHERE section_id=? AND student_id=?`, first, student)
	eid := a.one(`SELECT id FROM enrollments WHERE section_id=? AND student_id=?`, first, student)
	// S15: both sections have "Quiz 1" and "Quiz 2"; the student has a score for Quiz 1 only
	var quiz1 int64
	for _, sec := range []int64{first, second} {
		res, err := a.store.db.Exec(`INSERT INTO grade_categories(section_id,name,weight) VALUES(?,'Quizzes',100)`, sec)
		if err != nil {
			t.Fatal(err)
		}
		cat, _ := res.LastInsertId()
		for _, title := range []string{"Quiz 1", "Quiz 2"} {
			res, err = a.store.db.Exec(`INSERT INTO assessments(section_id,category_id,title,max_points_x10) VALUES(?,?,?,100)`, sec, cat, title)
			if err != nil {
				t.Fatal(err)
			}
			if id, _ := res.LastInsertId(); sec == first && title == "Quiz 1" {
				quiz1 = id
			}
		}
	}
	if _, err := a.store.db.Exec(`INSERT INTO scores(assessment_id,student_id,points_x10,flag) VALUES(?,?,75,'none')`, quiz1, student); err != nil {
		t.Fatal(err)
	}
	r := a.do("POST", fmt.Sprintf("/api/enrolments/%d/move", eid), map[string]any{"version": 1, "sectionId": first}, opts{cookie: reg})
	if r.status != 422 {
		t.Fatalf("the same section: %d %s", r.status, r.body)
	}
	r = a.do("POST", fmt.Sprintf("/api/enrolments/%d/move", eid), map[string]any{"version": a.one(`SELECT version FROM enrollments WHERE id=?`, eid), "sectionId": second}, opts{cookie: reg})
	if r.status != 200 {
		t.Fatalf("move: %d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM enrollments WHERE student_id=? AND section_id=? AND status='enrolled' AND enrolled_at='2026-08-01T08:00:00Z'`, student, second) != 1 ||
		a.one(`SELECT count(*) FROM enrollments WHERE id=? AND status='dropped'`, eid) != 1 ||
		a.one(`SELECT count(*) FROM enrollment_events WHERE kind='moved' AND enrollment_id IN (SELECT id FROM enrollments WHERE student_id=? AND section_id IN (?,?))`, student, first, second) != 2 {
		t.Fatal("the new row keeps the date, the old one is history, both have an event")
	}
	// the score moves to the assessment with the same title and stays on the old one as history
	if a.one(`SELECT count(*) FROM scores sc JOIN assessments x ON x.id=sc.assessment_id WHERE sc.student_id=? AND x.section_id=? AND x.title='Quiz 1' AND sc.points_x10=75`, student, second) != 1 ||
		a.one(`SELECT count(*) FROM scores sc JOIN assessments x ON x.id=sc.assessment_id WHERE sc.student_id=? AND x.section_id=?`, student, second) != 1 ||
		a.one(`SELECT count(*) FROM scores WHERE student_id=? AND assessment_id=?`, student, quiz1) != 1 {
		t.Fatal("the score is copied to Quiz 1 of the target and stays on the old row")
	}
	countsMatchRows(t, a)
	// a section of another course is refused
	other := a.one(`SELECT id FROM sections WHERE course_id<>? AND term_id=? LIMIT 1`, course, term)
	eid2 := a.one(`SELECT id FROM enrollments WHERE section_id=? AND student_id=?`, second, student)
	if r = a.do("POST", fmt.Sprintf("/api/enrolments/%d/move", eid2), map[string]any{"version": a.one(`SELECT version FROM enrollments WHERE id=?`, eid2), "sectionId": other}, opts{cookie: reg}); r.status != 422 {
		t.Fatalf("another course: %d %s", r.status, r.body)
	}
}

// TestWithdrawDropsAndPromotes: the preview names who moves up, withdrawing drops the rows, promotes and ends portal access.
func TestWithdrawDropsAndPromotes(t *testing.T) {
	a := newApp(t, true)
	sec, roster := chemistry(a)
	first := roster["enrolled"].([]any)[0].(map[string]any)
	student := int64(first["studentId"].(float64))
	reg := a.registrar()
	path := fmt.Sprintf("/api/students/%d/withdraw", student)
	pre := a.do("POST", path+"/preview", map[string]any{"date": "2026-12-14", "reason": ""}, opts{cookie: reg, key: "-"})
	if pre.status != 200 || !strings.Contains(string(pre.body), "Jonas Lie") {
		t.Fatalf("preview: %d %s", pre.status, pre.body)
	}
	if r := a.do("POST", path, map[string]any{"date": "2026-12-14", "reason": ""}, opts{cookie: reg}); r.status != 422 {
		t.Fatalf("a reason is needed: %d %s", r.status, r.body)
	}
	r := a.do("POST", path, map[string]any{"date": "2026-12-14", "reason": "Moved abroad"}, opts{cookie: reg})
	if r.status != 200 {
		t.Fatalf("withdraw: %d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM students WHERE id=? AND status='withdrawn' AND left_on='2026-12-14'`, student) != 1 ||
		a.one(`SELECT count(*) FROM enrollments e JOIN sections s ON s.id=e.section_id JOIN terms t ON t.id=s.term_id WHERE e.student_id=? AND e.status IN ('enrolled','waitlisted') AND t.status<>'closed'`, student) != 0 ||
		a.one(`SELECT count(*) FROM student_guardians WHERE student_id=? AND portal_access=1`, student) != 0 {
		t.Fatal("withdrawn, dropped, portal access ended")
	}
	if a.one(`SELECT count(*) FROM enrollments e JOIN students s ON s.id=e.student_id WHERE e.section_id=? AND s.last_name='Lie' AND e.status='enrolled'`, sec) != 1 {
		t.Fatal("Jonas Lie moved up")
	}
	countsMatchRows(t, a)
	if r = a.do("POST", path, map[string]any{"date": "2026-12-14", "reason": "again"}, opts{cookie: reg}); r.status != 409 {
		t.Fatalf("twice: %d", r.status)
	}
}

// TestBulkStatusOnlyLeaveOrActive: the bulk route sets leave or active and nothing else; a withdrawn student is refused.
func TestBulkStatusOnlyLeaveOrActive(t *testing.T) {
	a := newApp(t, true)
	reg := a.registrar()
	student := a.aStudentOfYear(10)
	for _, status := range []string{"withdrawn", "graduated", ""} {
		if r := a.do("POST", "/api/students/bulk", map[string]any{"action": "setStatus", "status": status, "ids": []int64{student}}, opts{cookie: reg}); r.status != 422 {
			t.Fatalf("%q: %d %s", status, r.status, r.body)
		}
	}
	if r := a.do("POST", "/api/students/bulk", map[string]any{"action": "setStatus", "status": "leave", "ids": []int64{student}}, opts{cookie: reg}); r.status != 200 {
		t.Fatalf("leave: %d %s", r.status, r.body)
	}
	a.store.db.Exec(`UPDATE students SET status='withdrawn' WHERE id=?`, student)
	if r := a.do("POST", "/api/students/bulk", map[string]any{"action": "setStatus", "status": "active", "ids": []int64{student}}, opts{cookie: reg}); r.status != 422 {
		t.Fatalf("a withdrawn student stays withdrawn: %d %s", r.status, r.body)
	}
}
