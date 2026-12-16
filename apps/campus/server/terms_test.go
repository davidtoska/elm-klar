package main

import (
	"fmt"
	"testing"
)

func (a *testApp) gradingTerm() int64 {
	return a.one(`SELECT id FROM terms WHERE status='grading' ORDER BY starts_on DESC LIMIT 1`)
}

func TestSubmitApproveReturn(t *testing.T) {
	a := newApp(t, false)
	c := a.admin()
	english := a.sectionByName("English 9-2") // seeded as submitted (F9)
	base := fmt.Sprintf("/api/sections/%d/grades/", english)
	list := a.get("/api/grades/approvals", c).json()
	found := false
	for _, it := range list["items"].([]any) {
		m := it.(map[string]any)
		if m["name"] == "English 9-2" {
			found = len(m["distribution"].([]any)) == 7 && len(m["lastDistribution"].([]any)) == 7
		}
	}
	if !found || list["counts"].(map[string]any)["submitted"].(float64) < 1 {
		t.Fatalf("approvals list: %v", list)
	}
	if r := a.do("POST", base+"return", map[string]any{"note": " "}, opts{cookie: c}); r.status != 422 || r.json()["fields"].(map[string]any)["note"] == nil {
		t.Fatalf("return without a note: %d %s", r.status, r.body)
	}
	if r := a.do("POST", base+"return", map[string]any{"note": "Check the lab marks"}, opts{cookie: c}); r.status != 200 || r.json()["gradeStatus"] != "returned" {
		t.Fatalf("return: %d %s", r.status, r.body)
	}
	if gb := a.get(fmt.Sprintf("/api/sections/%d/gradebook", english), c).json(); gb["gradeNote"] != "Check the lab marks" || gb["editable"] != true {
		t.Errorf("returned gradebook: %v %v", gb["gradeNote"], gb["editable"])
	}
	if r := a.do("POST", base+"approve", nil, opts{cookie: c}); r.status != 409 {
		t.Errorf("approve of a returned section: %d %s", r.status, r.body)
	}
	a.store.db.Exec(`UPDATE sections SET grade_status='submitted' WHERE id=?`, english)
	if r := a.do("POST", base+"approve", nil, opts{cookie: c}); r.status != 200 || r.json()["gradeStatus"] != "approved" {
		t.Fatalf("approve: %d %s", r.status, r.body)
	}
	if r := a.do("POST", base+"approve", nil, opts{cookie: a.ingrid()}); r.status != 403 {
		t.Errorf("a teacher approves: %d", r.status)
	}
	if n := a.get("/api/dashboard/sectionsToApprove", c).json()["value"]; n == nil {
		t.Error("no tile")
	}
}

func TestTermStatusSteps(t *testing.T) {
	a := newApp(t, false)
	c := a.admin()
	id := a.gradingTerm()
	a.store.db.Exec(`UPDATE terms SET status='planned' WHERE id=?`, id)
	path := fmt.Sprintf("/api/terms/%d/status", id)
	version := a.one(`SELECT version FROM terms WHERE id=?`, id)
	if r := a.do("POST", path, map[string]any{"status": "grading", "version": version}, opts{cookie: c}); r.status != 409 || r.json()["code"] != "invalidTransition" {
		t.Fatalf("skip a step: %d %s", r.status, r.body)
	}
	if r := a.do("POST", path, map[string]any{"status": "open", "version": version}, opts{cookie: c}); r.status != 200 || r.json()["status"] != "open" {
		t.Fatalf("open: %d %s", r.status, r.body)
	}
	if r := a.do("POST", path, map[string]any{"status": "grading", "version": version}, opts{cookie: c}); r.status != 409 || r.json()["code"] != "conflict" {
		t.Fatalf("stale version: %d %s", r.status, r.body)
	}
	if r := a.do("POST", path, map[string]any{"status": "grading", "version": version + 1}, opts{cookie: c}); r.status != 200 {
		t.Fatalf("grading: %d %s", r.status, r.body)
	}
	if r := a.do("POST", path, map[string]any{"status": "closed", "version": version + 2}, opts{cookie: c}); r.status != 409 {
		t.Fatalf("closed by hand: %d %s", r.status, r.body)
	}
	if r := a.do("POST", path, map[string]any{"status": "open", "version": version + 2}, opts{cookie: a.ingrid()}); r.status != 403 {
		t.Fatalf("teacher: %d", r.status)
	}
}

func TestTermCloseNeedsAllApproved(t *testing.T) {
	a := newApp(t, false)
	c := a.admin()
	term := a.gradingTerm()
	path := fmt.Sprintf("/api/terms/%d/close", term)
	body := map[string]any{"issuedOn": "2026-12-18", "signatory": "Astrid Lund", "publish": false}
	st := a.get(fmt.Sprintf("/api/terms/%d/close-status", term), c).json()
	if st["ready"] != false || len(st["blockers"].([]any)) == 0 {
		t.Fatalf("close status: %v", st)
	}
	before := a.count("report_cards")
	r := a.do("POST", path, body, opts{cookie: c})
	cur, _ := r.json()["current"].(map[string]any)
	if r.status != 409 || r.json()["code"] != "sectionsNotApproved" || cur == nil || len(cur["sections"].([]any)) == 0 {
		t.Fatalf("close with open sections: %d %s", r.status, r.body)
	}
	if a.count("report_cards") != before || a.oneString(fmt.Sprintf(`SELECT status FROM terms WHERE id=%d`, term)) != "grading" {
		t.Error("a refused close changed something")
	}
	bad := map[string]any{"issuedOn": "soon", "signatory": ""}
	if r = a.do("POST", path, bad, opts{cookie: c}); r.status != 422 {
		t.Fatalf("bad body: %d %s", r.status, r.body)
	} else if f := r.json()["fields"].(map[string]any); f["issuedOn"] == nil || f["signatory"] == nil {
		t.Errorf("fields: %v", f)
	}
}

func TestCloseWritesFinalsAndReportCards(t *testing.T) {
	a := newApp(t, false)
	c := a.admin()
	term := a.gradingTerm()
	a.store.db.Exec(`UPDATE sections SET grade_status='approved' WHERE term_id=?`, term)
	a.store.db.Exec(`UPDATE enrollments SET final_mark='4',final_percent_bp=6000 WHERE status='enrolled' AND final_mark IS NULL
		AND section_id IN (SELECT id FROM sections WHERE term_id=?)`, term)
	enrolled := a.one(`SELECT count(*) FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE s.term_id=? AND e.status='enrolled' AND s.status<>'cancelled'`, term)
	students := a.one(`SELECT count(DISTINCT e.student_id) FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE s.term_id=? AND e.status='enrolled' AND s.status<>'cancelled'`, term)
	path := fmt.Sprintf("/api/terms/%d/close", term)
	r := a.do("POST", path, map[string]any{"issuedOn": "2026-12-18", "signatory": "Astrid Lund", "publish": false}, opts{cookie: c})
	if r.status != 200 || r.json()["status"] != "closed" {
		t.Fatalf("close: %d %s", r.status, r.body)
	}
	if n := a.one(`SELECT count(*) FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE s.term_id=? AND e.status='completed'`, term); n != enrolled {
		t.Errorf("completed %d of %d", n, enrolled)
	}
	if n := a.one(`SELECT count(*) FROM report_cards WHERE term_id=? AND status='draft' AND signatory='Astrid Lund'`, term); n != students {
		t.Errorf("cards %d for %d students", n, students)
	}
	if n := a.one(`SELECT count(*) FROM report_card_lines l JOIN report_cards rc ON rc.id=l.report_card_id WHERE rc.term_id=?`, term); n != enrolled {
		t.Errorf("lines %d for %d enrolments", n, enrolled)
	}
	if a.one(`SELECT count(*) FROM report_card_lines WHERE mark='' OR course_code=''`) != 0 {
		t.Error("a line has no mark or course")
	}
	if a.one(`SELECT count(*) FROM report_cards WHERE term_id=? AND lessons_total>0`, term) == 0 {
		t.Error("no card has lessons counted")
	}
	if r = a.do("POST", path, map[string]any{"issuedOn": "2026-12-18", "signatory": "A"}, opts{cookie: c}); r.status != 409 || r.json()["code"] != "termClosed" {
		t.Errorf("close twice: %d %s", r.status, r.body)
	}
	if r = a.do("POST", fmt.Sprintf("/api/sections/%d/grades/approve", a.one(`SELECT id FROM sections WHERE term_id=? LIMIT 1`, term)), nil, opts{cookie: c}); r.status != 409 {
		t.Errorf("approve in a closed term: %d", r.status)
	}
}
