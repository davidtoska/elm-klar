package main

import (
	"fmt"
	"testing"
)

func formID(t *testing.T, s *Server, cycle, employee int64, kind string) int64 {
	t.Helper()
	var id int64
	if err := s.db.QueryRow(`SELECT id FROM review_forms WHERE cycle_id=? AND employee_id=? AND kind=?`, cycle, employee, kind).Scan(&id); err != nil {
		t.Fatalf("no %s form of employee %d in cycle %d: %v", kind, employee, cycle, err)
	}
	return id
}

func fullForm() map[string]any {
	rows := []map[string]any{}
	for _, c := range competencies {
		rows = append(rows, map[string]any{"competency": c, "rating": 4, "comment": "Good."})
	}
	return map[string]any{"overall": 4, "summary": "A solid half year.", "strengths": "Care.", "growth": "Planning.", "competencies": rows}
}

func newCycle(t *testing.T, r roles, audience string) int64 {
	t.Helper()
	got := r.hr.write("POST", "/api/review-cycles", map[string]any{"name": "Test cycle", "periodFrom": "2027-01-01", "periodTo": "2027-06-30",
		"selfDue": "2027-07-10", "managerDue": "2027-07-20", "calibrationDue": "2027-07-30", "audience": audience})
	if got.status != 201 {
		t.Fatalf("create cycle: %d %s", got.status, got.raw)
	}
	return int64(got.body["id"].(float64))
}

func stepCycle(r roles, id int64, force bool) reply {
	return r.hr.write("POST", fmt.Sprintf("/api/review-cycles/%d/advance", id), map[string]any{"force": force})
}

func TestLaunchCreatesFormsForAudience(t *testing.T) {
	s, r := setup(t)
	audience := "employmentType=permanent"
	id := newCycle(t, r, audience)
	got := r.hr.get(fmt.Sprintf("/api/review-cycles/%d", id))
	cycle := got.body["cycle"].(map[string]any)
	if got := stepCycle(r, id, false); got.status != 200 || got.body["status"] != "self" {
		t.Fatalf("launch: %d %s", got.status, got.raw)
	}
	want := count(s.db, `SELECT COUNT(*) FROM employees WHERE employment_type='permanent' AND status<>'terminated' AND hire_date<=?`, "2026-12-01")
	// The number before the launch is the number of people who get a form: nobody who has left.
	if cycle["audienceCount"] != float64(want) {
		t.Fatalf("audience count %v, want %d", cycle["audienceCount"], want)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM review_forms WHERE cycle_id=? AND kind='self'`, id); n != want || n == 0 {
		t.Fatalf("self forms %d, want %d", n, want)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM review_forms f JOIN employees e ON e.id=f.employee_id WHERE f.cycle_id=? AND f.kind='manager' AND e.manager_id IS NULL`, id); n != 0 {
		t.Fatalf("%d manager forms for people without a manager", n)
	}
	if bad := r.hr.write("POST", "/api/review-cycles", map[string]any{"name": "x", "periodFrom": "2027-01-01", "periodTo": "2027-06-30",
		"selfDue": "2027-07-10", "managerDue": "2027-07-20", "calibrationDue": "2027-07-30", "audience": "salary=5"}); bad.status != 422 || fieldOf(bad, "audience") == "" {
		t.Fatalf("unknown audience filter: %d %s", bad.status, bad.raw)
	}
	if got := r.employee.write("POST", "/api/review-cycles", map[string]any{}); got.status != 403 {
		t.Fatalf("employee created a cycle: %d", got.status)
	}
}

// A page that is behind says which phase it is at, and moves the cycle past no phase it never showed.
func TestACycleMovesOnFromThePhaseThatWasSeen(t *testing.T) {
	_, r := setup(t)
	path := fmt.Sprintf("/api/review-cycles/%d/advance", newCycle(t, r, ""))
	for _, want := range []struct{ from, now string }{{"draft", "self"}, {"self", "manager"}} {
		if got := r.hr.write("POST", path, map[string]any{"force": false, "from": want.from}); got.status != 200 || got.body["status"] != want.now {
			t.Fatalf("on from %s: %d %s", want.from, got.status, got.raw)
		}
		if got := r.hr.write("POST", path, map[string]any{"force": true, "from": want.from}); got.status != 409 || got.body["code"] != "wrongPhase" {
			t.Fatalf("on from %s again: %d %s", want.from, got.status, got.raw)
		}
	}
}

func TestPhasesForwardOnly(t *testing.T) {
	_, r := setup(t)
	id := newCycle(t, r, "")
	for _, want := range []string{"self", "manager", "calibration", "shared", "closed"} {
		got := stepCycle(r, id, true)
		if got.status != 200 || got.body["status"] != want {
			t.Fatalf("advance to %s: %d %s", want, got.status, got.raw)
		}
	}
	if got := stepCycle(r, id, true); got.status != 409 {
		t.Fatalf("advance past closed: %d", got.status)
	}
	put := r.hr.write("PUT", fmt.Sprintf("/api/review-cycles/%d", id), map[string]any{"name": "Again", "periodFrom": "2027-01-01", "periodTo": "2027-06-30",
		"selfDue": "2027-07-10", "managerDue": "2027-07-20", "calibrationDue": "2027-07-30"})
	if put.status != 409 || put.body["code"] != "wrongPhase" {
		t.Fatalf("edit after launch: %d %s", put.status, put.raw)
	}
}

func TestAdvanceNeedsForce(t *testing.T) {
	s, r := setup(t)
	id := newCycle(t, r, "")
	stepCycle(r, id, false)
	stepCycle(r, id, false)
	got := stepCycle(r, id, false)
	if got.status != 409 || got.body["code"] != "unfinishedForms" {
		t.Fatalf("advance with unfinished forms: %d %s", got.status, got.raw)
	}
	if f, _ := got.body["fields"].(map[string]any); f["unfinished"] == nil || f["unfinished"] == "0" {
		t.Fatalf("the count is missing: %s", got.raw)
	}
	if got := stepCycle(r, id, true); got.status != 200 || got.body["status"] != "calibration" {
		t.Fatalf("forced advance: %d %s", got.status, got.raw)
	}
	if count(s.db, `SELECT COUNT(*) FROM review_results WHERE cycle_id=?`, id) == 0 {
		t.Fatal("entering calibration made no results")
	}
}

func TestLateSelfFormAccepted(t *testing.T) {
	s, r := setup(t)
	me := myEmployeeID(t, r.employee)
	id := newCycle(t, r, "")
	stepCycle(r, id, false)
	stepCycle(r, id, false) // manager phase
	form := formID(t, s, id, me, "self")
	if got := r.employee.write("POST", fmt.Sprintf("/api/review-forms/%d/submit", form), fullForm()); got.status != 200 || got.body["status"] != "submitted" {
		t.Fatalf("late self form: %d %s", got.status, got.raw)
	}
	stepCycle(r, id, true) // calibration
	other := formID(t, s, id, myEmployeeID(t, r.manager), "self")
	if got := r.manager.write("POST", fmt.Sprintf("/api/review-forms/%d/submit", other), fullForm()); got.status != 409 {
		t.Fatalf("self form in calibration: %d %s", got.status, got.raw)
	}
}

func TestManagerFormHiddenUntilShared(t *testing.T) {
	s, r := setup(t)
	me := myEmployeeID(t, r.employee)
	open := formID(t, s, 4, me, "manager") // calibration
	if got := r.employee.get(fmt.Sprintf("/api/review-forms/%d", open)); got.status != 404 {
		t.Fatalf("manager form in an open cycle: %d", got.status)
	}
	shared := formID(t, s, 3, me, "manager") // closed
	if got := r.employee.get(fmt.Sprintf("/api/review-forms/%d", shared)); got.status != 200 || got.body["authorName"] == nil {
		t.Fatalf("manager form in a closed cycle: %d %s", got.status, got.raw)
	}
	self := formID(t, s, 3, me, "self")
	got := r.employee.get(fmt.Sprintf("/api/review-forms/%d", self))
	if got.status != 200 || got.body["counterpart"] == nil || got.body["final"].(float64) < 1 {
		t.Fatalf("self form beside the manager form: %d %s", got.status, got.raw)
	}
}

func TestSubmitLocksForm(t *testing.T) {
	s, r := setup(t)
	me := myEmployeeID(t, r.employee)
	form := formID(t, s, 5, me, "self")
	path := fmt.Sprintf("/api/review-forms/%d", form)
	if got := r.employee.write("PUT", path, map[string]any{"overall": 3, "summary": "Draft text."}); got.status != 200 || got.body["summary"] != "Draft text." {
		t.Fatalf("save draft: %d %s", got.status, got.raw)
	}
	early := r.employee.write("POST", path+"/submit", map[string]any{"overall": 3})
	if early.status != 422 || fieldOf(early, "competencies.0.rating") == "" {
		t.Fatalf("early submit: %d %s", early.status, early.raw)
	}
	if got := r.employee.write("POST", path+"/submit", fullForm()); got.status != 200 || got.body["status"] != "submitted" {
		t.Fatalf("submit: %d %s", got.status, got.raw)
	}
	if got := r.employee.write("PUT", path, fullForm()); got.status != 409 || got.body["code"] != "alreadySubmitted" {
		t.Fatalf("edit after submit: %d %s", got.status, got.raw)
	}
	if got := r.manager.write("PUT", path, fullForm()); got.status != 403 && got.status != 404 {
		t.Fatalf("another person wrote the form: %d", got.status)
	}
}

func TestAcknowledge(t *testing.T) {
	_, r := setup(t)
	me := myEmployeeID(t, r.employee)
	if got := r.employee.write("POST", fmt.Sprintf("/api/review-results/5/%d/acknowledge", me), nil); got.status != 404 && got.status != 409 {
		t.Fatalf("acknowledge before sharing: %d", got.status)
	}
	if got := r.manager.write("POST", fmt.Sprintf("/api/review-results/3/%d/acknowledge", me), nil); got.status != 403 {
		t.Fatalf("acknowledge for another: %d", got.status)
	}
	if got := r.employee.write("POST", fmt.Sprintf("/api/review-results/3/%d/acknowledge", me), nil); got.status != 200 || got.body["acknowledgedAt"] == nil {
		t.Fatalf("acknowledge: %d %s", got.status, got.raw)
	}
	mine := r.employee.get("/api/reviews/mine")
	if mine.status != 200 || len(mine.body["results"].([]any)) == 0 {
		t.Fatalf("mine: %d %s", mine.status, mine.raw)
	}
}

func TestEmployeeReviewsScope(t *testing.T) {
	_, r := setup(t)
	me := myEmployeeID(t, r.employee)
	got := r.employee.get(fmt.Sprintf("/api/employees/%d/reviews", me))
	if got.status != 200 || len(items(got)) == 0 {
		t.Fatalf("own reviews: %d %s", got.status, got.raw)
	}
	for _, c := range items(got) {
		if c["cycleStatus"] == "calibration" && c["managerFormId"].(float64) != 0 {
			t.Fatalf("the manager form of an open cycle is listed: %v", c)
		}
	}
	if got := r.employee.get("/api/employees/1/reviews"); got.status != 403 {
		t.Fatalf("someone else's reviews: %d", got.status)
	}
	if got := r.hr.get(fmt.Sprintf("/api/employees/%d/reviews", me)); got.status != 200 {
		t.Fatalf("hr: %d", got.status)
	}
}
