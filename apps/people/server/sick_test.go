package main

import (
	"fmt"
	"testing"
	"time"
)

// The five tests of S28. The people are the seed's: Maja (20) reports to Henrik (21).

// moveClock sets the server's day, lets the next request roll the database forward, and
// signs the three people in again (the old sessions may have ended by then).
func moveClock(t *testing.T, s *Server, r roles, day time.Time) roles {
	t.Helper()
	s.now = func() time.Time { return day }
	return signInRoles(t, r.employee.base)
}

func openSick(t *testing.T, c *client, body map[string]any) (int64, map[string]any) {
	t.Helper()
	body["type"] = "sick"
	r := c.write("POST", "/api/leave/requests", body)
	if r.status != 201 {
		t.Fatalf("register: %d %v", r.status, r.body)
	}
	return int64(r.body["id"].(float64)), r.body
}

// checkSickLedger is the ledger invariant for one request.
func checkSickLedger(t *testing.T, s *Server, id int64) {
	t.Helper()
	amount := count(s.db, `SELECT amount_c FROM leave_requests WHERE id=?`, id)
	ledger := count(s.db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE request_id=?`, id)
	days := count(s.db, `SELECT COALESCE(SUM(part_c),0) FROM leave_days WHERE request_id=?`, id)
	if amount != -ledger || amount != days {
		t.Errorf("request %d: amount %d, ledger %d, days %d", id, amount, ledger, days)
	}
}

func spell(t *testing.T, c *client, id int64) map[string]any {
	t.Helper()
	r := c.get(fmt.Sprintf("/api/leave/requests/%d", id))
	if r.status != 200 {
		t.Fatalf("read %d: %d %v", id, r.status, r.body)
	}
	return r.body["spell"].(map[string]any)
}

func TestOpenSickSpellGrowsDaily(t *testing.T) {
	s, r := setup(t) // Tuesday 1 December 2026
	id, body := openSick(t, r.employee, map[string]any{"startDate": "2026-12-01", "endDate": ""})
	if body["open"] != true || body["endDate"] != "2026-12-01" || body["amountC"] != float64(100) || body["status"] != "approved" {
		t.Fatalf("registered: %v", body)
	}
	r = moveClock(t, s, r, testClock.AddDate(0, 0, 7)) // Tuesday the week after
	if sp := spell(t, r.employee, id); sp["day"] != float64(8) || sp["employerDays"] != float64(16) {
		t.Errorf("spell: %v", sp)
	}
	got := r.employee.get(fmt.Sprintf("/api/leave/requests/%d", id)).body["request"].(map[string]any)
	if got["endDate"] != "2026-12-08" || got["amountC"] != float64(600) || got["needsCertificate"] != true {
		t.Errorf("after a week: %v", got)
	}
	checkSickLedger(t, s, id)
	// A blank last day opens a sick leave only.
	if x := r.employee.write("POST", "/api/leave/requests", map[string]any{"type": "vacation", "startDate": "2027-02-01", "endDate": ""}); x.status != 422 {
		t.Errorf("a vacation without a last day: %d", x.status)
	}
	if x := r.employee.write("POST", "/api/leave/requests", map[string]any{"type": "sick", "startDate": "2026-12-09", "endDate": ""}); x.status != 422 {
		t.Errorf("an open spell from tomorrow: %d", x.status)
	}
}

func TestReturnClosesSpell(t *testing.T) {
	s, r := setup(t)
	id, _ := openSick(t, r.employee, map[string]any{"startDate": "2026-12-01"})
	r = moveClock(t, s, r, testClock.AddDate(0, 0, 3)) // Friday 4 December
	path := fmt.Sprintf("/api/leave/requests/%d/return", id)
	r.employee.get("/api/me")
	for _, day := range []string{"", "2026-11-30", "2026-12-05"} {
		if x := r.employee.write("POST", path, map[string]any{"lastDay": day}); x.status != 422 {
			t.Errorf("last day %q: %d", day, x.status)
		}
	}
	for name, c := range map[string]*client{"payroll": r.as("payroll"), "auditor": r.as("auditor"), "director": r.as("director")} {
		want := map[string]int{"payroll": 404, "auditor": 403, "director": 200}[name]
		if name == "director" {
			continue // a manager further up may; the last one to try, below
		}
		if x := c.write("POST", path, map[string]any{"lastDay": "2026-12-02"}); x.status != want {
			t.Errorf("%s: %d, want %d", name, x.status, want)
		}
	}
	x := r.as("director").write("POST", path, map[string]any{"lastDay": "2026-12-02"})
	if x.status != 200 {
		t.Fatalf("return: %d %v", x.status, x.body)
	}
	got := x.body["request"].(map[string]any)
	if got["open"] != false || got["endDate"] != "2026-12-02" || got["amountC"] != float64(200) || got["needsCertificate"] != false {
		t.Errorf("closed: %v", got)
	}
	checkSickLedger(t, s, id)
	if x := r.employee.write("POST", path, map[string]any{"lastDay": "2026-12-02"}); x.status != 409 {
		t.Errorf("a second return: %d", x.status)
	}
	r = moveClock(t, s, r, testClock.AddDate(0, 0, 6))
	got = r.employee.get(fmt.Sprintf("/api/leave/requests/%d", id)).body["request"].(map[string]any)
	if got["endDate"] != "2026-12-02" {
		t.Errorf("a closed spell grew: %v", got)
	}
}

func TestGradedSickLeaveCountsPart(t *testing.T) {
	s, r := setup(t)
	id, body := openSick(t, r.employee, map[string]any{"startDate": "2026-11-30", "gradePercent": 60})
	if body["amountC"] != float64(120) || body["gradePercent"] != float64(60) {
		t.Fatalf("graded: %v", body)
	}
	r = moveClock(t, s, r, testClock.AddDate(0, 0, 1))
	r.employee.get("/api/me")
	if n := count(s.db, `SELECT amount_c FROM leave_requests WHERE id=?`, id); n != 180 {
		t.Errorf("a day later: %d", n)
	}
	checkSickLedger(t, s, id)
	for _, c := range []struct {
		typ   string
		grade int
	}{{"sick", 10}, {"sick", 101}, {"care", 50}} {
		x := r.employee.write("POST", "/api/leave/requests", map[string]any{"type": c.typ, "startDate": "2026-12-02", "endDate": "2026-12-02", "gradePercent": c.grade})
		fields, _ := x.body["fields"].(map[string]any)
		if x.status != 422 || fields["gradePercent"] == nil {
			t.Errorf("%s at %d %%: %d %v", c.typ, c.grade, x.status, x.body)
		}
	}
}

func TestManagerRegistersForReport(t *testing.T) {
	s, r := setup(t)
	maja := map[string]any{"employeeId": 20, "startDate": "2026-12-01"}
	id, body := openSick(t, r.manager, maja)
	if body["employeeId"] != float64(20) || body["registeredByName"] != "Henrik Solberg" {
		t.Errorf("registered: %v", body)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM `+allNotices+` WHERE employee_id=20 AND kind='leave.registered' AND entity_id=?`, id); n != 1 {
		t.Errorf("%d notifications to the person", n)
	}
	if sp := spell(t, r.manager, id); sp["canReturn"] != true {
		t.Errorf("the manager cannot close it: %v", sp)
	}
	if x := r.manager.get("/api/leave/preview?employeeId=20&type=care&startDate=2026-12-03&endDate=2026-12-03"); x.status != 200 {
		t.Errorf("preview for a report: %d", x.status)
	}
	// Vacation is the person's own to ask for, a report's report is not a direct report,
	// and nobody else may register for others.
	refused := []struct {
		who  string
		c    *client
		body map[string]any
	}{
		{"manager, vacation", r.manager, map[string]any{"employeeId": 20, "type": "vacation", "startDate": "2027-02-01", "endDate": "2027-02-02"}},
		{"director, a report's report", r.as("director"), map[string]any{"employeeId": 20, "type": "sick", "startDate": "2026-12-01"}},
		{"employee", r.employee, map[string]any{"employeeId": 21, "type": "sick", "startDate": "2026-12-01"}},
		{"payroll", r.as("payroll"), map[string]any{"employeeId": 20, "type": "sick", "startDate": "2026-12-01"}},
	}
	for _, c := range refused {
		if x := c.c.write("POST", "/api/leave/requests", c.body); x.status != 403 {
			t.Errorf("%s: %d %v", c.who, x.status, x.body)
		}
	}
}

func TestFollowUpTasksAtFourAndSevenWeeks(t *testing.T) {
	s, r := setup(t)
	id, _ := openSick(t, r.employee, map[string]any{"startDate": "2026-12-01", "gradePercent": 50})
	open := func() []map[string]any {
		var out []map[string]any
		for _, x := range r.manager.get("/api/inbox?pageSize=200").body["items"].([]any) {
			it := x.(map[string]any)
			if f, ok := it["followUp"].(map[string]any); ok && f["requestId"] == float64(id) {
				out = append(out, f)
			}
		}
		return out
	}
	r = moveClock(t, s, r, testClock.AddDate(0, 0, 26)) // day 27
	if got := open(); len(got) != 0 {
		t.Fatalf("day 27: %v", got)
	}
	r = moveClock(t, s, r, testClock.AddDate(0, 0, 27)) // day 28
	got := open()
	if len(got) != 1 || got[0]["kind"] != "plan" || got[0]["dueDay"] != "2026-12-28" || got[0]["day"] != float64(28) {
		t.Fatalf("day 28: %v", got)
	}
	r = moveClock(t, s, r, testClock.AddDate(0, 0, 48)) // day 49
	if got = open(); len(got) != 2 || got[1]["kind"] != "meeting" {
		t.Fatalf("day 49: %v", got)
	}
	path := fmt.Sprintf("/api/leave/follow-ups/%v/done", got[0]["id"])
	for name, c := range map[string]*client{"employee": r.employee, "payroll": r.as("payroll"), "auditor": r.as("auditor")} {
		if x := c.write("POST", path, map[string]any{"note": ""}); x.status != 403 {
			t.Errorf("%s: %d", name, x.status)
		}
	}
	if x := r.as("director").write("POST", path, map[string]any{"note": ""}); x.status != 404 {
		t.Errorf("another manager: %d", x.status)
	}
	if x := r.manager.write("POST", path, map[string]any{"note": "Two days at home until February"}); x.status != 200 || x.body["status"] != "done" {
		t.Fatalf("done: %d %v", x.status, x.body)
	}
	if x := r.manager.write("POST", path, map[string]any{"note": ""}); x.status != 409 {
		t.Errorf("done twice: %d", x.status)
	}
	if got = open(); len(got) != 1 {
		t.Errorf("after one is done: %v", got)
	}
	// Back at work: the meeting falls away.
	if x := r.manager.write("POST", fmt.Sprintf("/api/leave/requests/%d/return", id), map[string]any{"lastDay": "2027-01-17"}); x.status != 200 {
		t.Fatalf("return: %d %v", x.status, x.body)
	}
	if got = open(); len(got) != 0 {
		t.Errorf("after the return: %v", got)
	}
	checkSickLedger(t, s, id)
}
