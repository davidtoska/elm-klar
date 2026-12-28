package main

import (
	"fmt"
	"testing"
)

// A decision is made on what the page showed: with the version of an older look it is refused and nothing is changed.
func TestDecisionsAreMadeOnTheVersionShown(t *testing.T) {
	a := newApp(t, false)
	c := a.admin()
	section := a.sectionByName("English 9-2") // seeded as submitted (F9)
	path := fmt.Sprintf("/api/sections/%d/grades/", section)
	refused := func(what, route string, body map[string]any) {
		t.Helper()
		if r := a.do("POST", route, body, opts{cookie: c}); r.status != 409 || r.json()["code"] != "conflict" {
			t.Errorf("%s with an older version: %d %s", what, r.status, r.body)
		}
	}
	version := func(table string, id int64) int64 { return a.one(`SELECT version FROM `+table+` WHERE id=?`, id) }
	old := version("sections", section)

	r := a.do("POST", path+"return", map[string]any{"version": old, "note": "Look again."}, opts{cookie: c})
	if r.status != 200 {
		t.Fatalf("return: %d %s", r.status, r.body)
	}
	refused("submit", path+"submit", map[string]any{"version": old})
	if r = a.do("POST", path+"submit", map[string]any{"version": version("sections", section)}, opts{cookie: c}); r.status != 200 {
		t.Fatalf("submit: %d %s", r.status, r.body)
	}
	refused("approve", path+"approve", map[string]any{"version": old})
	refused("return", path+"return", map[string]any{"version": old, "note": "Look again."})
	if r = a.do("POST", path+"approve", map[string]any{"version": version("sections", section)}, opts{cookie: c}); r.status != 200 {
		t.Fatalf("approve: %d %s", r.status, r.body)
	}

	student := a.one(`SELECT id FROM students WHERE status='active' ORDER BY id LIMIT 1`)
	leave := func(version int64) map[string]any {
		return map[string]any{"version": version, "date": "2026-12-14", "reason": "Moves away"}
	}
	withdraw := fmt.Sprintf("/api/students/%d/withdraw", student)
	refused("withdraw", withdraw, leave(version("students", student)+1))
	if n := a.one(`SELECT count(*) FROM students WHERE id=? AND status='active'`, student); n != 1 {
		t.Error("a refused withdrawal changed the student")
	}
	if r = a.do("POST", withdraw, leave(version("students", student)), opts{cookie: c}); r.status != 200 {
		t.Fatalf("withdraw: %d %s", r.status, r.body)
	}

	applicant := a.one(`SELECT id FROM applications WHERE stage='interview' AND score IS NOT NULL ORDER BY id LIMIT 1`)
	offer := func(versions ...int64) map[string]any {
		return map[string]any{"ids": []int64{applicant}, "versions": versions, "decisionNote": "Best scores"}
	}
	refused("offer", "/api/applications/offer", offer(version("applications", applicant)+1))
	if r = a.do("POST", "/api/applications/offer", offer(1, 1), opts{cookie: c}); r.status != 422 {
		t.Errorf("two versions for one applicant: %d %s", r.status, r.body)
	}
	if r = a.do("POST", "/api/applications/offer", offer(version("applications", applicant)), opts{cookie: c}); r.status != 200 {
		t.Errorf("offer: %d %s", r.status, r.body)
	}
}
