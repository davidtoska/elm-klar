package main

import (
	"fmt"
	"testing"
)

// yusufSection is the section of the term in grading, matching the pattern, that Yusuf Farah (S-20006)
// attends. The seed puts him in Physics 11-2 (his group 11B), not in Physics 11-1 as the plan's wording has it.
func (a *testApp) yusufSection(pattern string) int64 {
	return a.one(`SELECT s.id FROM sections s JOIN terms t ON t.id=s.term_id JOIN enrollments e ON e.section_id=s.id
		WHERE s.name LIKE ? AND t.status='grading' AND e.status='enrolled' AND e.student_id=?`, pattern, a.studentID("S-20006"))
}

func finalRows(a *testApp, section int64, cookie string) (map[string]any, []map[string]any) {
	book := a.get(fmt.Sprintf("/api/sections/%d/final-grades", section), cookie).json()
	var rows []map[string]any
	for _, r := range book["rows"].([]any) {
		rows = append(rows, r.(map[string]any))
	}
	return book, rows
}

// sendAll builds a PUT body that keeps every row as stored and takes the suggestion where there is no mark.
func sendAll(rows []map[string]any) []map[string]any {
	var out []map[string]any
	for _, r := range rows {
		mark := r["finalMark"]
		if mark == "" {
			mark = r["suggestion"]
		}
		out = append(out, map[string]any{"studentId": r["studentId"], "finalMark": mark, "reason": r["reason"], "comment": r["comment"], "version": r["version"]})
	}
	return out
}

func TestAbsenceLimitGivesIV(t *testing.T) {
	a := newApp(t, false)
	c := a.admin()
	physics := a.yusufSection("Physics 11%")
	_, rows := finalRows(a, physics, c)
	found := false
	for _, r := range rows {
		if r["lastName"] == "Farah" && r["firstName"] == "Yusuf" {
			found = true
			if r["suggestion"] != "IV" || r["overAbsenceLimit"] != true || r["absenceBp"].(float64) <= 1000 {
				t.Errorf("Yusuf in Physics: %v", r)
			}
		} else if r["overAbsenceLimit"] == true {
			t.Errorf("another student over the limit: %v", r)
		}
	}
	if !found {
		t.Fatal("Yusuf Farah is not in Physics 11-1")
	}
	// courseAbsence counts absent marks only
	of, err := sectionAbsence(a.store.db, physics, "2100-01-01")
	if err != nil {
		t.Fatal(err)
	}
	yusuf := of[a.studentID("S-20006")]
	absent, held, bp := yusuf.absent, yusuf.held, yusuf.bp
	if held == 0 || bp != absent*10000/held {
		t.Errorf("courseAbsence: %d of %d = %d", absent, held, bp)
	}
}

func TestOverrideNeedsReason(t *testing.T) {
	a := newApp(t, false)
	c := a.admin()
	section := a.yusufSection("Physics 11%")
	_, rows := finalRows(a, section, c)
	body := sendAll(rows)
	path := fmt.Sprintf("/api/sections/%d/final-grades", section)
	var yusuf int
	for i, r := range rows {
		if r["lastName"] == "Farah" {
			yusuf = i
		}
	}
	body[yusuf]["finalMark"] = "3" // suggestion is IV
	body[yusuf]["reason"] = ""
	r := a.do("PUT", path, map[string]any{"rows": body}, opts{cookie: c})
	f, _ := r.json()["fields"].(map[string]any)
	if r.status != 422 || f[fmt.Sprintf("rows.%d.finalOverrideReason", yusuf)] == nil {
		t.Fatalf("no reason: %d %s", r.status, r.body)
	}
	body[yusuf]["reason"] = "Documented illness"
	if r = a.do("PUT", path, map[string]any{"rows": body}, opts{cookie: c}); r.status != 200 {
		t.Fatalf("with reason: %d %s", r.status, r.body)
	}
	// a stale version is a conflict that carries the stored rows
	if r = a.do("PUT", path, map[string]any{"rows": body}, opts{cookie: c}); r.status != 409 {
		t.Errorf("stale versions: %d %s", r.status, r.body)
	}
}

func TestSubmitNeedsEveryMark(t *testing.T) {
	a := newApp(t, false)
	c := a.admin()
	section := a.yusufSection("Physics 11%")
	submit := fmt.Sprintf("/api/sections/%d/grades/submit", section)
	book, rows := finalRows(a, section, c)
	if r := a.do("POST", submit, nil, opts{cookie: c}); r.status != 422 {
		t.Fatalf("no marks yet: %d %s", r.status, r.body)
	}
	_ = book
	if r := a.do("PUT", fmt.Sprintf("/api/sections/%d/final-grades", section), map[string]any{"rows": sendAll(rows)}, opts{cookie: c}); r.status != 200 {
		t.Fatalf("save: %d %s", r.status, r.body)
	}
	r := a.do("POST", submit, nil, opts{cookie: c})
	if r.status != 200 || r.json()["gradeStatus"] != "submitted" || r.json()["editable"] != false {
		t.Fatalf("submit: %d %s", r.status, r.body)
	}
}

func TestSubmittedIsReadOnly(t *testing.T) {
	a := newApp(t, false)
	c := a.admin()
	section := a.sectionByName("English 9-2") // seeded as submitted (F9)
	_, rows := finalRows(a, section, c)
	r := a.do("PUT", fmt.Sprintf("/api/sections/%d/final-grades", section), map[string]any{"rows": sendAll(rows)}, opts{cookie: c})
	if r.status != 409 || r.json()["code"] != "gradesSubmitted" {
		t.Errorf("final grades of a submitted section: %d %s", r.status, r.body)
	}
	if r = a.do("POST", fmt.Sprintf("/api/sections/%d/grades/submit", section), nil, opts{cookie: c}); r.status != 409 {
		t.Errorf("second submit: %d %s", r.status, r.body)
	}
	gb := a.get(fmt.Sprintf("/api/sections/%d/gradebook", section), c).json()
	if gb["editable"] != false || gb["lockedReason"] != "gradesSubmitted" {
		t.Errorf("gradebook of a submitted section: %v %v", gb["editable"], gb["lockedReason"])
	}
}
