package main

import (
	"fmt"
	"testing"
)

// The pay round (S22). The seed has one open round. Erik (payroll) runs it, Kari (23) and
// Astrid (22) approve it, Henrik (manager) fills the lines of his people.

func openRound(t *testing.T, s *Server) (int64, string) {
	t.Helper()
	id := int64(count(s.db, `SELECT id FROM merit_rounds WHERE status='draft'`))
	if id == 0 {
		t.Fatal("the seed has no open round")
	}
	return id, fmt.Sprintf("/api/pay/rounds/%d", id)
}

func setLine(c *client, path string, s *Server, round, id int64, add int) reply {
	var cur, version int
	_ = s.db.QueryRow(`SELECT current_minor,version FROM merit_lines WHERE round_id=? AND employee_id=?`, round, id).Scan(&cur, &version)
	return c.write("PUT", path+"/lines", map[string]any{"rows": []any{map[string]any{"employeeId": id, "proposedMinor": cur + add, "note": "Good year", "version": version}}})
}

func TestManagerEditsOnlyOwnLines(t *testing.T) {
	s, r := setup(t)
	id, path := openRound(t, s)
	if got := r.employee.get("/api/pay/rounds"); got.status != 403 {
		t.Fatalf("employee: %d", got.status)
	}
	if got := r.as("auditor").get(path); got.status != 404 {
		t.Fatalf("auditor: %d", got.status)
	}
	got := r.manager.get(path)
	if got.status != 200 {
		t.Fatalf("manager: %d %v", got.status, got.body)
	}
	for _, sh := range got.body["sheets"].([]any) {
		sheet := r.manager.get(fmt.Sprintf("%s?department=%v", path, sh.(map[string]any)["id"]))
		for _, l := range sheet.body["lines"].([]any) {
			if person := int64(l.(map[string]any)["employeeId"].(float64)); !isAbove(s.db, 21, person) {
				t.Fatalf("the manager sees %d", person)
			}
		}
	}
	// Another manager's sheet: a department without anyone below Henrik.
	other := count(s.db, `SELECT department_id FROM merit_lines WHERE round_id=? AND department_id NOT IN (SELECT department_id FROM employees WHERE id IN (WITH RECURSIVE down(id) AS (SELECT id FROM employees WHERE manager_id=21 UNION SELECT e.id FROM employees e JOIN down ON e.manager_id=down.id) SELECT id FROM down)) LIMIT 1`, id)
	if got := r.manager.get(fmt.Sprintf("%s?department=%d", path, other)); got.status != 404 {
		t.Fatalf("another sheet: %d", got.status)
	}
	if got := setLine(r.manager, path, s, id, 22, 100_00); got.status != 404 {
		t.Fatalf("a line above: %d", got.status)
	}
	if got := setLine(r.manager, path, s, id, 21, 100_00); got.status != 404 {
		t.Fatalf("the manager's own line: %d", got.status)
	}
	if got := setLine(r.hr, path, s, id, 23, 100_00); got.status != 403 || got.body["code"] != "ownLine" {
		t.Fatalf("HR's own line: %d %v", got.status, got.body)
	}
	if got := setLine(r.manager, path, s, id, 20, 1000_00); got.status != 200 || got.body["changed"].(float64) != 1 {
		t.Fatalf("own report: %d %v", got.status, got.body)
	}
	raised := count(s.db, `SELECT current_minor FROM merit_lines WHERE round_id=? AND employee_id=20`, id) + 2000_00
	stale := map[string]any{"rows": []any{map[string]any{"employeeId": 20, "proposedMinor": raised, "version": 1}}}
	if got := r.hr.write("PUT", path+"/lines", stale); got.status != 409 {
		t.Fatalf("a stale line: %d %s", got.status, got.raw)
	}
	if got := setLine(r.manager, path, s, id, 20, -100); got.status != 422 {
		t.Fatalf("a cut: %d", got.status)
	}
	if got := r.manager.write("POST", path+"/submit", nil); got.status != 403 {
		t.Fatalf("a manager submits: %d", got.status)
	}
	if got := r.manager.write("POST", "/api/pay/rounds", map[string]any{"name": "X", "effectiveDate": "2027-09-01", "budgetPercent": 3}); got.status != 403 {
		t.Fatalf("a manager opens a round: %d", got.status)
	}
}

func TestRoundSuggestedFromGuide(t *testing.T) {
	s, _ := setup(t)
	if _, err := s.db.Exec(`UPDATE review_results SET final=4 WHERE employee_id=20 AND cycle_id=(SELECT id FROM review_cycles WHERE status='closed' ORDER BY period_to DESC,id DESC LIMIT 1)`); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct{ percent, want int }{{80, 500}, {100, 400}, {120, 250}} {
		if _, err := s.db.Exec(`UPDATE employees SET salary_minor=(SELECT mid_minor*?/100 FROM salary_bands b WHERE b.job_family=employees.job_family AND b.level=employees.level AND b.currency='NOK'),currency='NOK' WHERE id=20`, c.percent); err != nil {
			t.Fatal(err)
		}
		id, err := makeRound(s.db, "Test", "2027-05-01", 300, 24, s.stamp())
		if err != nil {
			t.Fatal(err)
		}
		if got := count(s.db, `SELECT suggested_bp FROM merit_lines WHERE round_id=? AND employee_id=20 AND rating=4`, id); got != c.want {
			t.Fatalf("at %d %% of the midpoint: %d, want %d", c.percent, got, c.want)
		}
	}
}

func TestRoundOverBudget(t *testing.T) {
	s, r := setup(t)
	id, path := openRound(t, s)
	payroll := r.as("payroll")
	if got := payroll.write("POST", path+"/submit", nil); got.status != 422 || got.body["code"] != "nothingToSubmit" {
		t.Fatalf("empty: %d %v", got.status, got.body)
	}
	// One currency over its budget is enough, whatever the others have left.
	if _, err := s.db.Exec(`UPDATE merit_lines SET proposed_minor=current_minor*2,note='x' WHERE round_id=? AND currency='SEK'`, id); err != nil {
		t.Fatal(err)
	}
	got := payroll.write("POST", path+"/submit", nil)
	if got.status != 422 || got.body["code"] != "overBudget" {
		t.Fatalf("over: %d %v", got.status, got.body)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM approval_steps WHERE subject='merit'`); n != 0 {
		t.Fatal("nothing is sent")
	}
	// Outside the band without a note.
	if _, err := s.db.Exec(`UPDATE merit_lines SET proposed_minor=current_minor,note='' WHERE round_id=?`, id); err != nil {
		t.Fatal(err)
	}
	if _, err := s.db.Exec(`UPDATE salary_bands SET max_minor=mid_minor,min_minor=1 WHERE 1=1`); err != nil {
		t.Fatal(err)
	}
	if _, err := s.db.Exec(`UPDATE merit_lines SET proposed_minor=current_minor+100 WHERE round_id=? AND employee_id IN (SELECT e.id FROM employees e JOIN salary_bands b ON b.job_family=e.job_family AND b.level=e.level AND b.currency=e.currency AND e.salary_minor>b.max_minor)`, id); err != nil {
		t.Fatal(err)
	}
	if got := payroll.write("POST", path+"/submit", nil); got.status != 422 || got.body["code"] != "noteNeeded" {
		t.Fatalf("no note: %d %v", got.status, got.body)
	}
}

func TestRoundApplyCreatesRecords(t *testing.T) {
	s, r := setup(t)
	id, path := openRound(t, s)
	payroll, director := r.as("payroll"), r.as("director")
	for _, person := range []int64{20, 8} {
		if got := setLine(payroll, path, s, id, person, 1000_00); got.status != 200 {
			t.Fatalf("line %d: %d %v", person, got.status, got.body)
		}
	}
	if got := payroll.write("POST", path+"/apply", nil); got.status != 409 {
		t.Fatalf("apply a draft: %d", got.status)
	}
	if got := payroll.write("POST", path+"/submit", nil); got.status != 200 || got.body["status"] != "submitted" {
		t.Fatalf("submit: %d %v", got.status, got.body)
	}
	if got := setLine(payroll, path, s, id, 20, 500_00); got.status != 409 {
		t.Fatalf("edit after submit: %d", got.status)
	}
	yes := map[string]any{"approve": true}
	if got := director.write("POST", path+"/decision", yes); got.status != 403 {
		t.Fatalf("the second approver first: %d", got.status)
	}
	if got := payroll.write("POST", path+"/decision", yes); got.status != 403 {
		t.Fatalf("whoever sent it: %d", got.status)
	}
	if !inboxHas(r.hr, "merit", float64(id)) || inboxHas(director, "merit", float64(id)) {
		t.Fatal("it waits in HR's Inbox first")
	}
	if got := r.hr.write("POST", path+"/decision", map[string]any{"approve": false, "comment": "Look at 8 again"}); got.status != 200 || got.body["status"] != "rejected" {
		t.Fatalf("reject: %d %v", got.status, got.body)
	}
	if got := payroll.write("POST", path+"/submit", nil); got.status != 200 {
		t.Fatalf("submit again: %d %v", got.status, got.body)
	}
	for _, c := range []*client{r.hr, director} {
		if got := c.write("POST", path+"/decision", yes); got.status != 200 {
			t.Fatalf("approve: %d %v", got.status, got.body)
		}
	}
	if got := director.write("POST", path+"/apply", nil); got.status != 403 {
		t.Fatalf("the director applies: %d", got.status)
	}
	if _, err := s.db.Exec(`UPDATE employees SET status='terminated' WHERE id=8`); err != nil {
		t.Fatal(err)
	}
	got := payroll.write("POST", path+"/apply", nil)
	if got.status != 200 || got.body["applied"].(float64) != 1 || len(got.body["skipped"].([]any)) != 1 {
		t.Fatalf("apply: %d %v", got.status, got.body)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM compensation_records c JOIN merit_rounds m ON m.id=? AND c.effective_from=m.effective_date WHERE c.employee_id=20 AND c.reason='merit' AND c.cancelled_at IS NULL`, id); n != 1 {
		t.Fatalf("the record of 20: %d", n)
	}
	if got := payroll.write("POST", path+"/apply", nil); got.status != 409 {
		t.Fatalf("apply twice: %d", got.status)
	}
	if got := payroll.write("POST", "/api/pay/rounds", map[string]any{"name": "Next", "effectiveDate": "2027-09-01", "budgetPercent": 3.5}); got.status != 201 || got.body["budgetBp"].(float64) != 350 {
		t.Fatalf("the next round: %d %v", got.status, got.body)
	}
	if got := payroll.write("POST", "/api/pay/rounds", map[string]any{"name": "Another", "effectiveDate": "2027-10-01", "budgetPercent": 3}); got.status != 409 {
		t.Fatalf("two open rounds: %d", got.status)
	}
}
