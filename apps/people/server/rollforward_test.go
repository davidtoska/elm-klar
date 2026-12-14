package main

import (
	"fmt"
	"testing"
)

// dump is a text of the tables roll-forward may change.
func dump(t *testing.T, s *Server) string {
	t.Helper()
	out := ""
	for _, q := range []string{
		`SELECT group_concat(id||':'||title||':'||status||':'||level||':'||salary_minor||':'||version||':'||COALESCE(manager_id,0),'|') FROM (SELECT * FROM employees ORDER BY id)`,
		`SELECT group_concat(id||':'||effective_from||':'||COALESCE(effective_to,'')||':'||COALESCE(cancelled_at,''),'|') FROM (SELECT * FROM employment_records ORDER BY id)`,
		`SELECT value FROM meta WHERE key='rolled_to'`,
	} {
		out += queryString(t, s.db, q) + "\n"
	}
	return out
}

func TestRollForwardIdempotent(t *testing.T) {
	s, r := setup(t)
	id := pick(t, s, plainNOK)
	if got := postChange(r.hr, id, map[string]any{"effectiveFrom": "2026-12-05", "reason": "promotion", "title": "Later"}); got.status != 201 {
		t.Fatalf("schedule: %d %v", got.status, got.body)
	}
	for _, day := range []string{"2026-12-06", "2026-12-06", "2026-12-20"} {
		atDate(s, day)
		if err := rollForward(s.db, day, s.stamp()); err != nil {
			t.Fatal(err)
		}
	}
	first := dump(t, s)
	if err := rollForward(s.db, "2026-12-20", s.stamp()); err != nil {
		t.Fatal(err)
	}
	if again := dump(t, s); again != first {
		t.Fatalf("a second roll-forward changed something:\n%s\n%s", first, again)
	}
	if queryString(t, s.db, `SELECT title FROM employees WHERE id=?`, id) != "Later" || queryString(t, s.db, `SELECT value FROM meta WHERE key='rolled_to'`) != "2026-12-20" {
		t.Fatal("the due change was not applied or the day was not stored")
	}
	if n := count(s.db, `SELECT version FROM employees WHERE id=?`, id); n < 2 {
		t.Fatalf("version %d", n)
	}
}

func TestRollForwardOnFirstRequestOfNewDay(t *testing.T) {
	s, r := setup(t)
	id := pick(t, s, plainNOK)
	postChange(r.hr, id, map[string]any{"effectiveFrom": "2026-12-02", "reason": "promotion", "title": "Tomorrow"})
	if queryString(t, s.db, `SELECT title FROM employees WHERE id=?`, id) == "Tomorrow" {
		t.Fatal("not yet")
	}
	atDate(s, "2026-12-02") // the clock moves one day, the server is not restarted
	hr := signIn(t, r.hr.base, "hr@people.example", "people-hr-1")
	if got := hr.get(fmt.Sprintf("/api/employees/%d", id)); got.body["title"] != "Tomorrow" {
		t.Fatalf("the first request of the new day: %v", got.body["title"])
	}
	if queryString(t, s.db, `SELECT value FROM meta WHERE key='rolled_to'`) != "2026-12-02" {
		t.Fatal("rolled_to must follow the day")
	}
	// leavers become terminated when the last day has passed
	other := pick(t, s, plainNOK+fmt.Sprintf(" AND id>%d", id))
	if got := hr.write("POST", jobPath(other, "/termination"), map[string]any{"lastDay": "2026-12-03", "reason": "other"}); got.status != 200 {
		t.Fatalf("terminate: %d %v", got.status, got.body)
	}
	atDate(s, "2026-12-05")
	hr = signIn(t, r.hr.base, "hr@people.example", "people-hr-1")
	if got := hr.get(jobPath(other, "")); got.body["status"] != "terminated" || got.body["state"] != "terminated" {
		t.Fatalf("after the last day: %v %v", got.body["status"], got.body["state"])
	}
}
