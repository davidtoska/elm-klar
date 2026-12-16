package main

import (
	"fmt"
	"testing"
)

func (a *testApp) sectionByName(name string) int64 {
	return a.one(`SELECT s.id FROM sections s JOIN terms t ON t.id=s.term_id WHERE s.name=? AND t.status='grading'`, name)
}

func setupBody(gb map[string]any) map[string]any {
	cats := []map[string]any{}
	for _, k := range gb["categories"].([]any) {
		m := k.(map[string]any)
		cats = append(cats, map[string]any{"id": m["id"], "version": m["version"], "name": m["name"], "weight": m["weight"], "dropLowest": m["dropLowest"]})
	}
	ass := []map[string]any{}
	for _, x := range gb["assessments"].([]any) {
		m := x.(map[string]any)
		idx := 0
		for i, k := range cats {
			if k["id"] == m["categoryId"] {
				idx = i
			}
		}
		ass = append(ass, map[string]any{"id": m["id"], "version": m["version"], "title": m["title"], "category": idx,
			"maxPointsX10": m["maxPointsX10"], "dueOn": m["dueOn"], "counts": m["counts"], "published": m["published"]})
	}
	return map[string]any{"categories": cats, "assessments": ass}
}

func TestWeightsMustSumTo100(t *testing.T) {
	a := newApp(t, true)
	c := a.ingrid()
	id := a.sectionByName("Mathematics 10-2")
	path := fmt.Sprintf("/api/sections/%d/gradebook/setup", id)
	gb := a.get(fmt.Sprintf("/api/sections/%d/gradebook", id), c).json()
	body := setupBody(gb)
	body["categories"].([]map[string]any)[0]["weight"] = 30
	r := a.do("PUT", path, body, opts{cookie: c})
	if r.status != 422 || r.json()["fields"].(map[string]any)["categories"] == nil {
		t.Fatalf("weights over 100: %d %s", r.status, r.body)
	}
	// a bad row is named with its position, and every bad field comes at once
	body["categories"].([]map[string]any)[1]["name"] = ""
	body["categories"].([]map[string]any)[2]["weight"] = 101
	r = a.do("PUT", path, body, opts{cookie: c})
	f := r.json()["fields"].(map[string]any)
	if r.status != 422 || f["categories.1.name"] == nil || f["categories.2.weight"] == nil {
		t.Errorf("row errors: %d %s", r.status, r.body)
	}
	body = setupBody(gb)
	if r = a.do("PUT", path, body, opts{cookie: c}); r.status != 200 {
		t.Fatalf("unchanged setup: %d %s", r.status, r.body)
	}
	// the old versions are stale now
	if r = a.do("PUT", path, body, opts{cookie: c}); r.status != 409 || r.json()["code"] != "conflict" {
		t.Errorf("stale versions: %d %s", r.status, r.body)
	}
	// another teacher's section is not Ingrid's to change
	other := a.sectionByName("English 9-2")
	if r = a.do("PUT", fmt.Sprintf("/api/sections/%d/gradebook/setup", other), map[string]any{"categories": []any{}, "assessments": []any{}}, opts{cookie: c}); r.status != 403 {
		t.Errorf("a section Ingrid does not teach: %d", r.status)
	}
}

func TestAssessmentLimits(t *testing.T) {
	a := newApp(t, true)
	c := a.ingrid()
	id := a.sectionByName("Mathematics 10-2")
	path := fmt.Sprintf("/api/sections/%d/gradebook/setup", id)
	body := map[string]any{"categories": []map[string]any{{"name": "Tests", "weight": 100, "dropLowest": 0}}}
	ass := func(n int, max int) []map[string]any {
		out := []map[string]any{}
		for i := 0; i < n; i++ {
			out = append(out, map[string]any{"title": fmt.Sprintf("T%d", i), "category": 0, "maxPointsX10": max, "counts": true, "published": true})
		}
		return out
	}
	body["assessments"] = ass(1, 2001)
	if r := a.do("PUT", path, body, opts{cookie: c}); r.status != 422 || r.json()["fields"].(map[string]any)["assessments.0.maxPointsX10"] == nil {
		t.Errorf("2001 tenths: %d %s", r.status, r.body)
	}
	body["assessments"] = ass(1, 9)
	if r := a.do("PUT", path, body, opts{cookie: c}); r.status != 422 {
		t.Errorf("9 tenths: %d", r.status)
	}
	body["assessments"] = ass(51, 100)
	if r := a.do("PUT", path, body, opts{cookie: c}); r.status != 422 || r.json()["fields"].(map[string]any)["assessments.50.category"] == nil {
		t.Errorf("51 in one category: %d %s", r.status, r.body)
	}
	// the old assessments carry scores: removing them needs the confirmation
	body["assessments"] = ass(50, 2000)
	if r := a.do("PUT", path, body, opts{cookie: c}); r.status != 409 || r.json()["code"] != "hasScores" {
		t.Fatalf("scores would go: %d %s", r.status, r.body)
	}
	body["confirmDelete"] = true
	if r := a.do("PUT", path, body, opts{cookie: c}); r.status != 200 {
		t.Fatalf("50 assessments of 200 points: %d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM scores WHERE assessment_id IN (SELECT id FROM assessments WHERE section_id=?)`, id) != 0 || a.one(`SELECT count(*) FROM assessments WHERE section_id=?`, id) != 50 {
		t.Error("the removed assessments take their scores along")
	}
}

func TestGradebookGetHasPercentAndMark(t *testing.T) {
	a := newApp(t, true)
	c := a.ingrid()
	id := a.sectionByName("Mathematics 10-2")
	r := a.get(fmt.Sprintf("/api/sections/%d/gradebook", id), c)
	if r.status != 200 {
		t.Fatalf("gradebook: %d %s", r.status, r.body)
	}
	gb := r.json()
	students := gb["students"].([]any)
	if len(students) == 0 || len(gb["assessments"].([]any)) != 6 || gb["weightSum"].(float64) != 100 {
		t.Fatalf("gradebook shape: %d students, %v", len(students), gb["weightSum"])
	}
	for _, s := range students {
		m := s.(map[string]any)
		if m["percentBp"] == nil || m["mark"] == "" || m["shownTenths"] == nil {
			t.Errorf("a student without percent or mark: %v", m)
		}
	}
	// F8: Test 4 is not published and has no score; every other assessment is scored
	if a.one(`SELECT count(*) FROM assessments WHERE section_id=? AND title='Test 4' AND published=0 AND (SELECT count(*) FROM scores WHERE assessment_id=assessments.id)=0`, id) != 1 ||
		a.one(`SELECT count(*) FROM assessments x WHERE section_id=? AND title<>'Test 4' AND (SELECT count(*) FROM scores WHERE assessment_id=x.id)=0`, id) != 0 {
		t.Error("F8")
	}
	// F9
	for name, status := range map[string]string{"Mathematics 10-2": "open", "Physics 11-1": "returned", "English 9-2": "submitted"} {
		if a.one(`SELECT count(*) FROM sections WHERE name=? AND grade_status=? AND term_id=(SELECT id FROM terms WHERE status='grading')`, name, status) != 1 {
			t.Errorf("F9: %s is not %s", name, status)
		}
	}
	// the list and the student tab agree with the gradebook
	list := a.get("/api/gradebooks", c)
	if list.status != 200 || len(list.items()) == 0 {
		t.Fatalf("gradebooks: %d %s", list.status, list.body)
	}
	first := students[0].(map[string]any)
	g := a.get(fmt.Sprintf("/api/students/%d/grades", int64(first["studentId"].(float64))), c)
	if g.status != 200 {
		t.Fatalf("grades: %d %s", g.status, g.body)
	}
	found := false
	for _, s := range g.json()["sections"].([]any) {
		m := s.(map[string]any)
		if m["sectionId"].(float64) == float64(id) {
			found = true
			if m["percentBp"] != first["percentBp"] || m["mark"] != first["mark"] {
				t.Errorf("the student tab says %v/%v, the gradebook %v/%v", m["percentBp"], m["mark"], first["percentBp"], first["mark"])
			}
		}
	}
	if !found {
		t.Error("the student's tab lacks Mathematics 10-2")
	}
	if r = a.get(fmt.Sprintf("/api/sections/%d/gradebook", a.sectionByName("English 9-2")), c); r.status != 403 {
		t.Errorf("a teacher reads another teacher's gradebook: %d", r.status)
	}
}
