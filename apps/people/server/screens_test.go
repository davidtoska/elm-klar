package main

import (
	"fmt"
	"os"
	"strings"
	"testing"
)

// What a screen says has to agree with what the server does: the rules a person met as a
// wrong text, a button that is always refused, or a figure in the wrong currency.

var inNorwegian = map[string]string{"Accept-Language": "nb"}

// A salary is measured against a band in its own currency. DKK has no bands of its own: the
// NOK band is converted at the rate of the pay round (1.50). EUR has neither band nor rate.
func TestBandIsInTheCurrencyOfTheSalary(t *testing.T) {
	s, r := setup(t)
	var id int64
	if err := s.db.QueryRow(`SELECT id FROM employees WHERE currency='DKK' AND status='active' ORDER BY id LIMIT 1`).Scan(&id); err != nil {
		t.Fatal(err)
	}
	band := r.hr.get(fmt.Sprintf("/api/employees/%d/records", id)).body["band"].(map[string]any)
	want := count(s.db, `SELECT CAST(b.mid_minor/1.5/100 AS INTEGER)*100 FROM salary_bands b JOIN employees e ON e.job_family=b.job_family AND e.level=b.level WHERE e.id=? AND b.currency='NOK'`, id)
	if band["currency"] != "DKK" || band["convertedFrom"] != "NOK" || int(band["midMinor"].(float64)) != want {
		t.Errorf("band %v, want a midpoint of %d in DKK", band, want)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM employees e JOIN `+allBands+` b ON b.job_family=e.job_family AND b.level=e.level AND b.currency=e.currency
		WHERE e.id=? AND e.salary_minor BETWEEN b.min_minor*70/100 AND b.max_minor*130/100`, id); n != 1 {
		t.Error("the seeded salary is not near its own band")
	}
	exec(t, s, `UPDATE employees SET currency='EUR' WHERE id=?`, id)
	if got := r.hr.get(fmt.Sprintf("/api/employees/%d/records", id)).body["band"]; got != nil {
		t.Errorf("a salary in EUR has the band %v", got)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM `+allBands+` WHERE currency IN ('NOK','SEK','GBP')`); n != count(s.db, `SELECT COUNT(*) FROM salary_bands`) {
		t.Errorf("%d bands of the currencies that have their own", n)
	}
}

func exec(t *testing.T, s *Server, sql string, args ...any) {
	t.Helper()
	if _, err := s.db.Exec(sql, args...); err != nil {
		t.Fatal(err)
	}
}

// The first records of a person who has not started are the hire itself.
func TestHireRecordCannotBeCancelled(t *testing.T) {
	s, r := setup(t)
	for kind, table := range map[string]string{"job": "employment_records", "pay": "compensation_records"} {
		id := count(s.db, `SELECT id FROM `+table+` WHERE employee_id=27 AND reason='hire'`)
		got := r.hr.write("DELETE", fmt.Sprintf("/api/employees/27/changes/%d?kind=%s", id, kind), map[string]any{})
		if got.status != 409 || got.body["code"] != "notScheduled" {
			t.Errorf("%s: %d %s", kind, got.status, got.raw)
		}
		if n := count(s.db, `SELECT COUNT(*) FROM `+table+` WHERE id=? AND cancelled_at IS NULL`, id); n != 1 {
			t.Errorf("%s: the hire record is gone", kind)
		}
	}
}

// can says what the routes would answer.
func TestAbilitiesAgreeWithTheRoutes(t *testing.T) {
	s, r := setup(t)
	left := int64(count(s.db, `SELECT MIN(id) FROM employees WHERE status='terminated' AND id>28`))
	viewers := map[string]*client{"employee": r.employee, "manager": r.manager, "hr": r.hr}
	for _, name := range []string{"payroll", "auditor", "director"} {
		viewers[name] = r.as(name)
	}
	for name, c := range viewers {
		for _, id := range []int64{20, 21, 27, 60, left} {
			record := c.get(fmt.Sprintf("/api/employees/%d", id))
			if record.status == 404 && id == left {
				continue // somebody who has left is shown only to those who handle the record
			}
			can := record.body["can"].(map[string]any)
			for key, path := range map[string]string{"leave": "leave-balances", "reviews": "reviews", "activity": "trail"} {
				if got := c.get(fmt.Sprintf("/api/employees/%d/%s", id, path)).status == 200; got != can[key] {
					t.Errorf("%s on %d: can.%s is %v, the route says %v", name, id, key, can[key], got)
				}
			}
			absence := c.write("POST", "/api/leave/requests", map[string]any{"type": "care", "startDate": "", "endDate": "", "employeeId": id})
			if got := absence.status == 422; id != myEmployeeID(t, c) && got != can["reportAbsence"] {
				t.Errorf("%s on %d: can.reportAbsence is %v, the route says %d", name, id, can["reportAbsence"], absence.status)
			}
			if id == left && (can["proposeChange"] == true || can["reportAbsence"] == true || can["confirmPrinted"] == true) {
				t.Errorf("%s may act on somebody who has left: %v", name, can)
			}
		}
	}
	own := func(c *client, id int) any {
		return c.get(fmt.Sprintf("/api/employees/%d", id)).body["can"].(map[string]any)["confirmPrinted"]
	}
	if own(r.employee, 20) != true || own(r.employee, 21) != false || own(r.manager, 20) != true || own(viewers["payroll"], 20) != true || own(viewers["auditor"], 20) != false {
		t.Error("who may issue a confirmation")
	}
}

// Payroll holds compensation.change without employment.change: a pay change of one person.
func TestPayrollChangesPayOnly(t *testing.T) {
	_, r := setup(t)
	payroll := r.as("payroll")
	body := map[string]any{"effectiveFrom": "2026-12-01", "payReason": "market", "outsideBand": true, "bonusPercent": 11}
	if got := payroll.write("POST", "/api/employees/11/changes", body); got.status != 201 && got.status != 200 {
		t.Errorf("a pay change by payroll: %d %s", got.status, got.raw)
	}
	body["title"], body["reason"] = "Another title", "promotion"
	if got := payroll.write("POST", "/api/employees/11/changes", body); got.status != 403 {
		t.Errorf("a new title by payroll: %d", got.status)
	}
}

// A group over the limit says why, in both languages, and how many it has.
func TestCalendarNamesTheLimit(t *testing.T) {
	s, r := setup(t)
	exec(t, s, `UPDATE employees SET department_id=2 WHERE status<>'terminated'`)
	n := count(s.db, `SELECT COUNT(*) FROM employees WHERE status<>'terminated'`)
	if n <= calendarMaxPeople {
		s2, ts := newTestServer(t, 200)
		s, r = s2, signInRoles(t, ts.URL)
		exec(t, s, `UPDATE employees SET department_id=2 WHERE status<>'terminated'`)
		n = count(s.db, `SELECT COUNT(*) FROM employees WHERE status<>'terminated'`)
	}
	path := "/api/leave/calendar?scope=department&department=2"
	en, nb := r.hr.get(path), r.hr.sendWith("GET", path, nil, "", inNorwegian)
	if en.status != 422 || en.body["code"] != "groupTooLarge" || !strings.Contains(fmt.Sprint(en.body["message"]), fmt.Sprintf("%d people", n)) {
		t.Errorf("%d %s", en.status, en.raw)
	}
	if !strings.Contains(fmt.Sprint(nb.body["message"]), fmt.Sprintf("%d personer", n)) {
		t.Errorf("Norwegian: %s", nb.raw)
	}
}

// A sick leave without a last day is an absence on the days ahead too.
func TestOpenSickLeaveReachesAhead(t *testing.T) {
	s, r := setup(t)
	exec(t, s, `DELETE FROM leave_days WHERE employee_id=20`)
	exec(t, s, `UPDATE leave_requests SET status='cancelled',is_open=0 WHERE employee_id=20`)
	id, _ := openSick(t, r.employee, map[string]any{"startDate": "2026-12-01", "endDate": ""})
	find := func(rows any, key string, want any) map[string]any {
		for _, row := range rows.([]any) {
			if m := row.(map[string]any); m[key] == want {
				return m
			}
		}
		return nil
	}
	cal := r.manager.get("/api/leave/calendar?scope=team&from=2027-01-01&to=2027-01-31")
	if a := find(cal.body["absences"], "requestId", float64(id)); a == nil || a["open"] != true {
		t.Errorf("January does not show the open spell: %v", a)
	}
	home := r.manager.get("/api/me/home/team")
	if m := find(home.body["items"], "id", float64(20)); m == nil || m["awayOpen"] != true || m["awayUntil"] != "" {
		t.Errorf("home: %v", m)
	}
	if next := r.employee.get("/api/me/home/me").body["nextLeave"].(map[string]any); next["open"] != true {
		t.Errorf("my next leave: %v", next)
	}
	// Jonas Berg is on the same team.
	mate := count(s.db, `SELECT id FROM employees WHERE manager_id=21 AND id<>20 AND status='active' ORDER BY id LIMIT 1`)
	seen := r.hr.get(fmt.Sprintf("/api/leave/preview?type=vacation&startDate=2027-02-01&endDate=2027-02-02&employeeId=%d", mate))
	if m := find(seen.body["teammates"], "name", "Maja Lunde"); m == nil || m["open"] != true {
		t.Errorf("the preview does not name her: %v", seen.body["teammates"])
	}
}

// Nobody is absent from a job before it starts or after it ends.
func TestLeaveStaysInsideTheEmployment(t *testing.T) {
	s, r := setup(t)
	hire := r.as("newhire")
	sick := map[string]any{"type": "sick", "startDate": "2026-12-01", "endDate": ""}
	got := hire.write("POST", "/api/leave/requests", sick)
	if got.status != 422 || !strings.Contains(fieldOf(got, "startDate"), "2026-12-10") {
		t.Errorf("sick before the first day: %d %s", got.status, got.raw)
	}
	nb := hire.sendWith("POST", "/api/leave/requests", sick, "inside-nb", inNorwegian)
	if !strings.Contains(fieldOf(nb, "startDate"), "Ansettelsen starter 10.12.2026") {
		t.Errorf("Norwegian: %s", nb.raw)
	}
	exec(t, s, `UPDATE employees SET termination_date='2027-02-10' WHERE id=20`)
	late := r.employee.write("POST", "/api/leave/requests", map[string]any{"type": "vacation", "startDate": "2027-02-08", "endDate": "2027-02-12"})
	if late.status != 422 || !strings.Contains(fieldOf(late, "endDate"), "2027-02-10") {
		t.Errorf("past the last day: %d %s", late.status, late.raw)
	}
}

// Days in a Norwegian sentence have a decimal comma.
func TestHalfDaysInNorwegian(t *testing.T) {
	if got := fmtDaysNB(2850); got != "28,5" {
		t.Error(got)
	}
	if got := dayNB("2026-12-23"); got != "23.12.2026" {
		t.Error(got)
	}
}

// Whoever marked a follow-up as done takes it back while the person is away.
func TestFollowUpIsReopened(t *testing.T) {
	s, r := setup(t)
	exec(t, s, `DELETE FROM sick_followups`)
	exec(t, s, `DELETE FROM leave_days WHERE employee_id=20`)
	exec(t, s, `UPDATE leave_requests SET status='cancelled',is_open=0 WHERE employee_id=20`)
	id, _ := openSick(t, r.employee, map[string]any{"startDate": "2026-12-01", "endDate": ""})
	exec(t, s, `INSERT INTO sick_followups(id,request_id,kind,assignee_id,due_day,created_at) VALUES(900,?,'plan',21,'2026-12-29','2026-12-01T08:00:00Z')`, id)
	waiting := func() int { return len(items(r.manager.get("/api/inbox?pageSize=100"))) }
	before := waiting()
	if got := r.manager.write("POST", "/api/leave/follow-ups/900/reopen", map[string]any{}); got.status != 409 {
		t.Errorf("an open one: %d", got.status)
	}
	if got := r.manager.write("POST", "/api/leave/follow-ups/900/done", map[string]any{"note": "Talked"}); got.status != 200 {
		t.Fatalf("done: %d %s", got.status, got.raw)
	}
	if got := r.as("director").write("POST", "/api/leave/follow-ups/900/reopen", map[string]any{}); got.status != 404 {
		t.Errorf("by somebody else: %d", got.status)
	}
	got := r.manager.write("POST", "/api/leave/follow-ups/900/reopen", map[string]any{})
	if got.status != 200 || got.body["status"] != "open" || waiting() != before {
		t.Errorf("reopened: %d %s, %d lines, %d before", got.status, got.raw, waiting(), before)
	}
}

// A cancelled request waits for nobody, and only those with a part in it may comment.
func TestCancelledRequestWaitsForNobody(t *testing.T) {
	_, r := setup(t)
	made := r.employee.write("POST", "/api/leave/requests", map[string]any{"type": "vacation", "startDate": "2027-03-01", "endDate": "2027-03-03"})
	path := fmt.Sprintf("/api/leave/requests/%v", made.body["id"])
	if got := r.employee.get(path); got.body["flow"] == "cancelled" || got.body["canComment"] != true {
		t.Errorf("before: %v %v", got.body["flow"], got.body["canComment"])
	}
	r.employee.write("POST", path+"/cancel", map[string]any{})
	if got := r.employee.get(path); got.body["flow"] != "cancelled" {
		t.Errorf("flow %v", got.body["flow"])
	}
	auditor := r.as("auditor")
	if got := auditor.get(path); got.status != 200 || got.body["canComment"] != false || got.body["canDecide"] != false {
		t.Errorf("auditor: %d %v", got.status, got.body)
	}
	if got := auditor.write("POST", path+"/comments", map[string]any{"body": "Hello"}); got.status != 403 {
		t.Errorf("a comment of the auditor: %d", got.status)
	}
}

// The history tells the same story as the records, and nothing in the demo is ahead of now.
func TestSeededHistoryAgreesWithTheRecords(t *testing.T) {
	s, r := setup(t)
	for field, where := range map[string]string{
		"title":  `SELECT COUNT(*) FROM history h WHERE h.field='title' AND NOT EXISTS (SELECT 1 FROM employment_records r WHERE r.employee_id=h.employee_id AND r.title=h.new_value AND r.effective_from=substr(h.at,1,10))`,
		"salary": `SELECT COUNT(*) FROM history h WHERE h.field='salary' AND NOT EXISTS (SELECT 1 FROM compensation_records r WHERE r.employee_id=h.employee_id AND CAST(r.salary_minor AS TEXT)=h.new_value AND r.effective_from=substr(h.at,1,10))`,
		"phone":  `SELECT COUNT(*) FROM (SELECT employee_id,new_value,MAX(at) FROM history WHERE field='phone' GROUP BY employee_id) h JOIN employees e ON e.id=h.employee_id WHERE e.phone<>h.new_value`,
		"twice":  `SELECT COUNT(*) FROM (SELECT 1 FROM history GROUP BY employee_id,field,old_value,new_value HAVING COUNT(*)>1 AND field IN ('title','salary','created'))`,
	} {
		if n := count(s.db, where); n != 0 {
			t.Errorf("%s: %d rows of the history that the records do not know", field, n)
		}
	}
	if count(s.db, `SELECT COUNT(*) FROM history WHERE field='salary'`) == 0 || count(s.db, `SELECT COUNT(*) FROM history WHERE field='title'`) == 0 {
		t.Error("no change of title or salary in the history")
	}
	for _, table := range []string{"history.at", "leave_requests.created_at", "leave_comments.created_at", "employment_records.created_at"} {
		name, column, _ := strings.Cut(table, ".")
		if n := count(s.db, `SELECT COUNT(*) FROM `+name+` WHERE `+column+`>?`, "2026-12-01T10:00:00Z"); n != 0 {
			t.Errorf("%s: %d rows later than now", table, n)
		}
	}
	// The newest change is first, and a change made now is there.
	r.hr.write("POST", "/api/employees/11/changes", map[string]any{"effectiveFrom": "2026-12-01", "reason": "promotion", "title": "Principal Engineer"})
	first := items(r.hr.get("/api/employees/11/history"))[0]
	if first["field"] != "title" || first["new"] != "Principal Engineer" || first["actor"] != "Kari Moen" {
		t.Errorf("the change made now: %v", first)
	}
}

// The names of the permissions in the client are those of the page Roles and permissions.
func TestClientNamesEveryPermission(t *testing.T) {
	raw, err := os.ReadFile("../src/Copy/Permission.elm")
	if err != nil {
		t.Fatal(err)
	}
	for _, p := range permissionTable {
		if row := fmt.Sprintf(`( "%s", "%s", "%s" )`, p.Key, p.Label, p.LabNb); !strings.Contains(string(raw), row) {
			t.Errorf("Copy/Permission.elm lacks %s", row)
		}
	}
}
