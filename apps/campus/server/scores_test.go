package main

import (
	"fmt"
	"testing"
)

// mathGrid returns the section, its gradebook and the id of "Test 4" (unpublished, empty: F8).
func (a *testApp) mathGrid(c string) (section int64, gb map[string]any, test4 int64) {
	section = a.sectionByName("Mathematics 10-2")
	gb = a.get(fmt.Sprintf("/api/sections/%d/gradebook", section), c).json()
	for _, x := range gb["assessments"].([]any) {
		m := x.(map[string]any)
		if m["title"] == "Test 4" {
			test4 = int64(m["id"].(float64))
		}
	}
	return
}

func studentIDs(gb map[string]any) []int64 {
	var out []int64
	for _, s := range gb["students"].([]any) {
		out = append(out, int64(s.(map[string]any)["studentId"].(float64)))
	}
	return out
}

func (a *testApp) scoreCount(section int64) int {
	return int(a.one(`SELECT count(*) FROM scores WHERE assessment_id IN (SELECT id FROM assessments WHERE section_id=?)`, section))
}

func TestScoresAllOrNothing(t *testing.T) {
	a := newApp(t, true)
	c := a.ingrid()
	section, gb, test4 := a.mathGrid(c)
	ids := studentIDs(gb)
	path := fmt.Sprintf("/api/sections/%d/scores", section)
	before := a.scoreCount(section)
	// the second cell is over the maximum: the first is not written either
	r := a.do("PUT", path, map[string]any{"cells": []map[string]any{
		{"studentId": ids[0], "assessmentId": test4, "pointsX10": 100, "flag": "none"},
		{"studentId": ids[1], "assessmentId": test4, "pointsX10": 9999, "flag": "none"},
	}}, opts{cookie: c})
	f, _ := r.json()["fields"].(map[string]any)
	if r.status != 422 || f["cells.1.pointsX10"] == nil || f["cells.0.pointsX10"] != nil {
		t.Fatalf("over the maximum: %d %s", r.status, r.body)
	}
	if a.scoreCount(section) != before {
		t.Fatal("a refused save wrote a score")
	}
	// a good save: three cells, then the answer is the gradebook with new averages
	cells := []map[string]any{}
	for i := 0; i < 3; i++ {
		cells = append(cells, map[string]any{"studentId": ids[i], "assessmentId": test4, "pointsX10": 100 + i*10, "flag": "none"})
	}
	if r = a.do("PUT", path, map[string]any{"cells": cells}, opts{cookie: c}); r.status != 200 {
		t.Fatalf("save: %d %s", r.status, r.body)
	}
	if a.scoreCount(section) != before+3 || r.json()["students"] == nil {
		t.Fatalf("three scores expected: %d -> %d", before, a.scoreCount(section))
	}
	// a flag without points, and a flag with points where it may not have them
	cells = []map[string]any{{"studentId": ids[3], "assessmentId": test4, "pointsX10": nil, "flag": "missing", "comment": "ill"}}
	if r = a.do("PUT", path, map[string]any{"cells": cells}, opts{cookie: c}); r.status != 200 {
		t.Fatalf("flag only: %d %s", r.status, r.body)
	}
	cells[0]["pointsX10"] = 10
	if r = a.do("PUT", path, map[string]any{"cells": cells}, opts{cookie: c}); r.status != 422 {
		t.Errorf("missing with points: %d", r.status)
	}
	// not Ingrid's section, a student who is not in it, a submitted section
	if r = a.do("PUT", fmt.Sprintf("/api/sections/%d/scores", a.sectionByName("English 9-2")), map[string]any{"cells": cells}, opts{cookie: c}); r.status != 403 {
		t.Errorf("another teacher's section: %d", r.status)
	}
	outsider := a.one(`SELECT id FROM students WHERE id NOT IN (SELECT student_id FROM enrollments WHERE section_id=?) LIMIT 1`, section)
	cells = []map[string]any{{"studentId": outsider, "assessmentId": test4, "pointsX10": 10, "flag": "none"}}
	if r = a.do("PUT", path, map[string]any{"cells": cells}, opts{cookie: c}); r.status != 422 || r.json()["fields"].(map[string]any)["cells.0.studentId"] == nil {
		t.Errorf("a student outside the section: %d %s", r.status, r.body)
	}
	if _, err := a.store.db.Exec(`UPDATE sections SET grade_status='submitted' WHERE id=?`, section); err != nil {
		t.Fatal(err)
	}
	cells = []map[string]any{{"studentId": ids[4], "assessmentId": test4, "pointsX10": 10, "flag": "none"}}
	if r = a.do("PUT", path, map[string]any{"cells": cells}, opts{cookie: c}); r.status != 409 || r.json()["code"] != "gradesSubmitted" {
		t.Errorf("submitted section: %d %s", r.status, r.body)
	}
}

func TestScoreCellConflictReturnsCurrent(t *testing.T) {
	a := newApp(t, true)
	c := a.ingrid()
	section, gb, test4 := a.mathGrid(c)
	ids := studentIDs(gb)
	path := fmt.Sprintf("/api/sections/%d/scores", section)
	cell := func(points int, version any) map[string]any {
		return map[string]any{"studentId": ids[0], "assessmentId": test4, "pointsX10": points, "flag": "none", "version": version}
	}
	if r := a.do("PUT", path, map[string]any{"cells": []map[string]any{cell(100, 0)}}, opts{cookie: c}); r.status != 200 {
		t.Fatalf("new cell: %d %s", r.status, r.body)
	}
	// Jonas Berg co-teaches another section; the administrator stands in for the second writer
	admin := a.admin()
	r := a.do("PUT", path, map[string]any{"cells": []map[string]any{cell(120, 1)}}, opts{cookie: admin})
	if r.status != 200 {
		t.Fatalf("second writer: %d %s", r.status, r.body)
	}
	// the first writer still holds version 1: her save, with another cell that is fine, changes nothing
	other := map[string]any{"studentId": ids[1], "assessmentId": test4, "pointsX10": 50, "flag": "none", "version": 0}
	r = a.do("PUT", path, map[string]any{"cells": []map[string]any{cell(90, 1), other}}, opts{cookie: c})
	if r.status != 409 || r.json()["code"] != "conflict" {
		t.Fatalf("stale cell: %d %s", r.status, r.body)
	}
	current := r.json()["current"].(map[string]any)["cells"].([]any)
	if len(current) != 1 || current[0].(map[string]any)["pointsX10"].(float64) != 120 || current[0].(map[string]any)["version"].(float64) != 2 {
		t.Errorf("current.cells: %v", current)
	}
	if a.one(`SELECT count(*) FROM scores WHERE student_id=? AND assessment_id=?`, ids[1], test4) != 0 {
		t.Error("the other cell was written although the save conflicted")
	}
	// a cell that exists although the client thinks it is new conflicts too
	if r = a.do("PUT", path, map[string]any{"cells": []map[string]any{cell(90, 0)}}, opts{cookie: c}); r.status != 409 {
		t.Errorf("new but stored: %d", r.status)
	}
	// with the current version it saves
	if r = a.do("PUT", path, map[string]any{"cells": []map[string]any{cell(90, 2)}}, opts{cookie: c}); r.status != 200 {
		t.Errorf("resolved: %d %s", r.status, r.body)
	}
}

func TestScoreDecimalsRefused(t *testing.T) {
	a := newApp(t, true)
	c := a.ingrid()
	section, gb, test4 := a.mathGrid(c)
	ids := studentIDs(gb)
	path := fmt.Sprintf("/api/sections/%d/scores", section)
	before := a.scoreCount(section)
	for name, points := range map[string]any{"decimal": 52.5, "negative": -10} {
		r := a.do("PUT", path, map[string]any{"cells": []map[string]any{{"studentId": ids[0], "assessmentId": test4, "pointsX10": points, "flag": "none"}}}, opts{cookie: c})
		if r.status != 422 || r.json()["fields"].(map[string]any)["cells.0.pointsX10"] == nil {
			t.Errorf("%s: %d %s", name, r.status, r.body)
		}
	}
	r := a.do("PUT", path, map[string]any{"cells": []map[string]any{{"studentId": ids[0], "assessmentId": test4, "pointsX10": 52.5, "flag": "none"}}}, opts{cookie: c, lang: "nb"})
	if r.status != 422 || r.json()["fields"].(map[string]any)["cells.0.pointsX10"] != "Poeng har høyst ett desimal." {
		t.Errorf("Norwegian message: %s", r.body)
	}
	if a.scoreCount(section) != before {
		t.Error("a refused value was stored")
	}
}
