package main

import (
	"database/sql"
	"fmt"
	"regexp"
	"testing"
)

const testToday = "2026-12-01"

func jobPath(id int64, suffix string) string { return fmt.Sprintf("/api/employees/%d%s", id, suffix) }

func postChange(c *client, id int64, body map[string]any) reply {
	return c.write("POST", jobPath(id, "/changes"), body)
}

func queryString(t *testing.T, db *sql.DB, q string, args ...any) string {
	t.Helper()
	var s sql.NullString
	if err := db.QueryRow(q, args...).Scan(&s); err != nil && err != sql.ErrNoRows {
		t.Fatal(err)
	}
	return s.String
}

// openFrom is the start of the open job or pay record.
func openFrom(t *testing.T, s *Server, table string, id int64) string {
	return queryString(t, s.db, `SELECT effective_from FROM `+table+` WHERE employee_id=? AND effective_to IS NULL AND cancelled_at IS NULL`, id)
}

// pick finds an employee id by a condition on the employees table.
func pick(t *testing.T, s *Server, where string) int64 {
	t.Helper()
	var id int64
	if err := s.db.QueryRow(`SELECT id FROM employees e WHERE ` + where + ` ORDER BY id LIMIT 1`).Scan(&id); err != nil {
		t.Fatalf("no employee where %s: %v", where, err)
	}
	return id
}

const plainNOK = `id>28 AND status='active' AND currency='NOK' AND termination_date='' AND hire_date<'2026-10-01' AND NOT EXISTS (SELECT 1 FROM employees c WHERE c.manager_id=e.id)
	AND NOT EXISTS (SELECT 1 FROM employment_records r WHERE r.employee_id=e.id AND r.effective_from>'2026-12-01') AND (SELECT MAX(effective_from) FROM employment_records r WHERE r.employee_id=e.id)<'2026-11-25'
	AND (SELECT MAX(effective_from) FROM compensation_records r WHERE r.employee_id=e.id)<'2026-11-25'`

func TestBackfillGivesEveryEmployeeOneOpenRecord(t *testing.T) {
	db := b1Database(t)
	for _, q := range []string{
		`INSERT INTO departments(id,name) VALUES(1,'D')`,
		`INSERT INTO employees(id,number,first_name,last_name,email,title,department_id,status,location,employment_type,hire_date,salary,currency,updated_at) VALUES(1,'E1','A','B','a@b.example','T',1,'active','Oslo','permanent','2020-01-01',500000,'NOK','x')`,
		`INSERT INTO employees(id,number,first_name,last_name,email,title,department_id,status,location,employment_type,hire_date,salary,currency,updated_at) VALUES(2,'E2','C','D','c@d.example','T',1,'terminated','Stockholm','permanent','2021-01-01',600000,'SEK','x')`,
	} {
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	if err := migrate(db); err != nil {
		t.Fatal(err)
	}
	for _, table := range []string{jobTable, payTable} {
		for id := 1; id <= 2; id++ {
			if n := count(db, `SELECT COUNT(*) FROM `+table+` WHERE employee_id=? AND effective_to IS NULL AND cancelled_at IS NULL`, id); n != 1 {
				t.Fatalf("%s: employee %d has %d open records", table, id, n)
			}
		}
	}
	if count(db, `SELECT COUNT(*) FROM locations WHERE name='Stockholm' AND country='SE' AND currency='SEK'`) != 1 {
		t.Fatal("locations were not derived from the employees")
	}
	if count(db, `SELECT COUNT(*) FROM salary_bands`) != 168 {
		t.Fatal("168 salary bands expected")
	}
}

func TestSalaryMinorBackfill(t *testing.T) {
	db := b1Database(t)
	if _, err := db.Exec(`INSERT INTO departments(id,name) VALUES(1,'D')`); err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec(`INSERT INTO employees(id,number,first_name,last_name,email,title,department_id,status,location,employment_type,hire_date,salary,updated_at) VALUES(1,'E1','A','B','a@b.example','T',1,'active','Oslo','permanent','2020-01-01',512000,'x')`); err != nil {
		t.Fatal(err)
	}
	if err := migrate(db); err != nil {
		t.Fatal(err)
	}
	if count(db, `SELECT salary_minor FROM employees WHERE id=1`) != 51200000 || count(db, `SELECT salary_minor FROM compensation_records WHERE employee_id=1`) != 51200000 {
		t.Fatal("salary was not turned into minor units on the snapshot and the open pay record")
	}
}

func TestChangeClosesOpenRecord(t *testing.T) {
	s, r := setup(t)
	id := pick(t, s, plainNOK)
	from := openFrom(t, s, jobTable, id)
	day := dayAfter(from)
	got := postChange(r.hr, id, map[string]any{"effectiveFrom": day, "reason": "promotion", "title": "Principal Wizard", "level": 5})
	if got.status != 201 {
		t.Fatalf("change: %d %v", got.status, got.body)
	}
	if queryString(t, s.db, `SELECT effective_to FROM employment_records WHERE employee_id=? AND effective_from=?`, id, from) != from {
		t.Fatal("the old record must end the day before the new one starts")
	}
	if openFrom(t, s, jobTable, id) != day {
		t.Fatal("the new record must be the open one")
	}
	if queryString(t, s.db, `SELECT title FROM employees WHERE id=?`, id) != "Principal Wizard" {
		t.Fatal("a change that has started must update the snapshot")
	}
	if got := r.employee.write("POST", jobPath(id, "/changes"), map[string]any{"effectiveFrom": day, "title": "x", "reason": "promotion"}); got.status != 403 {
		t.Fatalf("an employee changed a job: %d", got.status)
	}
}

func TestFutureChangeWaitsForRollForward(t *testing.T) {
	s, r := setup(t)
	id := pick(t, s, plainNOK)
	before := queryString(t, s.db, `SELECT title FROM employees WHERE id=?`, id)
	day := "2026-12-11"
	if got := postChange(r.hr, id, map[string]any{"effectiveFrom": day, "reason": "promotion", "title": "Future Title"}); got.status != 201 || got.body["scheduled"] != true {
		t.Fatalf("schedule: %d %v", got.status, got.body)
	}
	if queryString(t, s.db, `SELECT title FROM employees WHERE id=?`, id) != before {
		t.Fatal("a scheduled change must not touch the snapshot yet")
	}
	atDate(s, day)
	hr := signIn(t, r.hr.base, "hr@people.example", "people-hr-1")
	if got := hr.get(jobPath(id, "")); got.body["title"] != "Future Title" {
		t.Fatalf("the first request of the day must roll forward: %v", got.body["title"])
	}
}

func TestSecondScheduledChangeRefused(t *testing.T) {
	s, r := setup(t)
	id := pick(t, s, plainNOK)
	if got := postChange(r.hr, id, map[string]any{"effectiveFrom": "2026-12-11", "reason": "transfer", "title": "A"}); got.status != 201 {
		t.Fatalf("first: %d %v", got.status, got.body)
	}
	got := postChange(r.hr, id, map[string]any{"effectiveFrom": "2026-12-21", "reason": "transfer", "title": "B"})
	if got.status != 422 || got.body["code"] != "changeAlreadyScheduled" || fieldOf(got, "effectiveFrom") == "" {
		t.Fatalf("second: %d %v", got.status, got.body)
	}
}

func TestCancelScheduledReopensPrevious(t *testing.T) {
	s, r := setup(t)
	id := pick(t, s, plainNOK)
	prev := openFrom(t, s, jobTable, id)
	postChange(r.hr, id, map[string]any{"effectiveFrom": "2026-12-11", "reason": "transfer", "title": "A"})
	var rid int64
	s.db.QueryRow(`SELECT id FROM employment_records WHERE employee_id=? AND effective_from='2026-12-11'`, id).Scan(&rid)
	if got := r.hr.write("DELETE", fmt.Sprintf("%s?kind=job", jobPath(id, fmt.Sprintf("/changes/%d", rid))), nil); got.status != 204 {
		t.Fatalf("cancel: %d %v", got.status, got.body)
	}
	if openFrom(t, s, jobTable, id) != prev {
		t.Fatal("the previous record must be open again")
	}
	if count(s.db, `SELECT COUNT(*) FROM employment_records WHERE id=? AND cancelled_at IS NOT NULL`, rid) != 1 {
		t.Fatal("the cancelled record must stay, marked")
	}
	var current int64
	s.db.QueryRow(`SELECT id FROM employment_records WHERE employee_id=? AND effective_from=?`, id, prev).Scan(&current)
	if got := r.hr.write("DELETE", fmt.Sprintf("%s?kind=job", jobPath(id, fmt.Sprintf("/changes/%d", current))), nil); got.status != 409 {
		t.Fatalf("cancelling a record that has started: %d", got.status)
	}
	if got := postChange(r.hr, id, map[string]any{"effectiveFrom": "2026-12-21", "reason": "transfer", "title": "B"}); got.status != 201 {
		t.Fatalf("after the cancel a new change fits: %d %v", got.status, got.body)
	}
}

func TestCorrectionUpdatesInPlace(t *testing.T) {
	s, r := setup(t)
	id := pick(t, s, plainNOK)
	from := openFrom(t, s, jobTable, id)
	records := count(s.db, `SELECT COUNT(*) FROM employment_records WHERE employee_id=?`, id)
	if got := postChange(r.hr, id, map[string]any{"effectiveFrom": from, "reason": "promotion", "title": "X"}); got.status != 422 || got.body["code"] != "correctionNeeded" {
		t.Fatalf("same day, not a correction: %d %v", got.status, got.body)
	}
	if got := postChange(r.hr, id, map[string]any{"effectiveFrom": from, "reason": "correction", "title": "Corrected Title"}); got.status != 201 {
		t.Fatalf("correction: %d %v", got.status, got.body)
	}
	if count(s.db, `SELECT COUNT(*) FROM employment_records WHERE employee_id=?`, id) != records {
		t.Fatal("a correction must not add a record")
	}
	if queryString(t, s.db, `SELECT title FROM employment_records WHERE employee_id=? AND effective_to IS NULL`, id) != "Corrected Title" ||
		count(s.db, `SELECT COUNT(*) FROM history WHERE employee_id=? AND field='title' AND new_value='Corrected Title'`, id) != 1 {
		t.Fatal("the record and the history must show the correction")
	}
}

func TestChangeBeforeLatestRefused(t *testing.T) {
	s, r := setup(t)
	id := pick(t, s, `id>28 AND status='active' AND termination_date='' AND (SELECT COUNT(*) FROM employment_records r WHERE r.employee_id=e.id)>1 AND hire_date<'2026-01-01'
		AND NOT EXISTS (SELECT 1 FROM employment_records r WHERE r.employee_id=e.id AND r.effective_from>'2026-12-01')`)
	before := dayBefore(openFrom(t, s, jobTable, id))
	got := postChange(r.hr, id, map[string]any{"effectiveFrom": before, "reason": "promotion", "title": "Old"})
	if got.status != 422 || got.body["code"] != "effectiveBeforeLatest" || fieldOf(got, "effectiveFrom") == "" {
		t.Fatalf("before the latest record: %d %v", got.status, got.body)
	}
	if got := postChange(r.hr, id, map[string]any{"effectiveFrom": "1990-01-01", "reason": "promotion", "title": "Old"}); got.status != 422 {
		t.Fatalf("before the hire date: %d", got.status)
	}
}

func TestManagerCycleRefused(t *testing.T) {
	_, r := setup(t)
	if got := postChange(r.hr, 21, map[string]any{"effectiveFrom": "2026-12-01", "reason": "reorganisation", "managerId": 20}); got.status != 422 || fieldOf(got, "managerId") == "" {
		t.Fatalf("a report as manager: %d %v", got.status, got.body)
	}
	if got := postChange(r.hr, 21, map[string]any{"effectiveFrom": "2026-12-01", "reason": "reorganisation", "managerId": 21}); got.status != 422 || fieldOf(got, "managerId") == "" {
		t.Fatalf("oneself as manager: %d %v", got.status, got.body)
	}
}

func TestOutsideBandNeedsFlag(t *testing.T) {
	s, r := setup(t)
	id := pick(t, s, plainNOK)
	day := dayAfter(openFrom(t, s, payTable, id))
	huge := map[string]any{"effectiveFrom": day, "reason": "merit", "salaryMinor": 900000000}
	if got := postChange(r.hr, id, huge); got.status != 422 || fieldOf(got, "salaryMinor") == "" {
		t.Fatalf("outside the band: %d %v", got.status, got.body)
	} else if text := fieldOf(got, "salaryMinor"); !regexp.MustCompile(`between NOK [\d,]*\d,\d{3} and NOK [\d,]*\d,\d{3} for`).MatchString(text) {
		t.Fatalf("amounts are written as on the page: %q", text)
	}
	nb := r.hr.sendWith("POST", jobPath(id, "/changes"), huge, "band-nb", map[string]string{"Accept-Language": "nb"})
	if text := fieldOf(nb, "salaryMinor"); !regexp.MustCompile("mellom [\\d\u00a0]+\u00a0NOK og [\\d\u00a0]+\u00a0NOK for").MatchString(text) {
		t.Fatalf("and in Norwegian: %q", text)
	}
	huge["outsideBand"] = true
	if got := postChange(r.hr, id, huge); got.status != 201 {
		t.Fatalf("with the flag: %d %v", got.status, got.body)
	}
	if count(s.db, `SELECT salary_minor FROM employees WHERE id=?`, id) != 900000000 {
		t.Fatal("the pay snapshot must follow")
	}
	cut := map[string]any{"effectiveFrom": dayAfter(day), "reason": "market", "salaryMinor": 40000000, "outsideBand": true}
	if got := postChange(r.hr, id, cut); got.status != 422 || fieldOf(got, "note") == "" {
		t.Fatalf("a decrease needs a note: %d %v", got.status, got.body)
	}
	cut["note"] = "Role change agreed"
	if got := postChange(r.hr.payroll(t), id, cut); got.status != 201 {
		t.Fatalf("payroll may change pay: %d %v", got.status, got.body)
	}
}

// payroll signs in as the payroll user on the same server.
func (c *client) payroll(t *testing.T) *client {
	return signIn(t, c.base, "payroll@people.example", "people-payroll-1")
}

func TestAsOfReturnsRecordOfThatDay(t *testing.T) {
	s, r := setup(t)
	id := pick(t, s, `id>28 AND status='active' AND termination_date='' AND (SELECT COUNT(*) FROM employment_records r WHERE r.employee_id=e.id)>1 AND (SELECT COUNT(*) FROM compensation_records r WHERE r.employee_id=e.id)>1`)
	var hire, firstTitle string
	s.db.QueryRow(`SELECT hire_date FROM employees WHERE id=?`, id).Scan(&hire)
	s.db.QueryRow(`SELECT title FROM employment_records WHERE employee_id=? ORDER BY effective_from LIMIT 1`, id).Scan(&firstTitle)
	first := r.hr.get(jobPath(id, "?asOf="+hire))
	if first.status != 200 || first.body["title"] != firstTitle {
		t.Fatalf("as of the hire date: %d %v (want %s)", first.status, first.body["title"], firstTitle)
	}
	now := r.hr.get(jobPath(id, ""))
	if now.body["title"] == firstTitle || first.body["salaryMinor"] == now.body["salaryMinor"] {
		t.Fatalf("the first and the current record must differ: %v %v", first.body, now.body)
	}
	if got := r.hr.get(jobPath(id, "?asOf=1990-01-01")); got.status != 422 || fieldOf(got, "asOf") == "" {
		t.Fatalf("before hire: %d", got.status)
	}
}

func TestReportsAsOf(t *testing.T) {
	_, r := setup(t)
	reports := func(asOf string) int {
		got := r.hr.get(jobPath(21, "/reports?asOf="+asOf))
		if got.status != 200 {
			t.Fatalf("reports: %d %v", got.status, got.body)
		}
		return int(got.body["total"].(float64))
	}
	if now := r.hr.get(jobPath(21, "/reports")); int(now.body["total"].(float64)) != 8 {
		t.Fatalf("the manager leads 8: %v", now.body["total"])
	}
	if reports(testToday) != 8 {
		t.Fatalf("as of today: %d", reports(testToday))
	}
	if got := postChange(r.hr, 20, map[string]any{"effectiveFrom": "2026-12-15", "reason": "reorganisation", "managerId": 22}); got.status != 201 {
		t.Fatalf("move: %d %v", got.status, got.body)
	}
	if reports(testToday) != 8 || reports("2026-12-15") != 7 {
		t.Fatalf("as of: today %d, on the 15th %d", reports(testToday), reports("2026-12-15"))
	}
}

func TestRecordChainsHaveNoGapOrOverlap(t *testing.T) {
	sizes := []seedSize{smallSeed}
	if !testing.Short() {
		sizes = append(sizes, fullSeed)
	}
	for _, size := range sizes {
		s, _ := newTestServer(t, size.employees)
		for _, table := range []string{jobTable, payTable} {
			rows, err := s.db.Query(`SELECT employee_id,effective_from,COALESCE(effective_to,'') FROM ` + table + ` WHERE cancelled_at IS NULL ORDER BY employee_id,effective_from,id`)
			if err != nil {
				t.Fatal(err)
			}
			prevEmp, prevTo, opens, employees := int64(0), "", 0, 0
			for rows.Next() {
				var emp int64
				var from, to string
				rows.Scan(&emp, &from, &to)
				if emp != prevEmp {
					if prevEmp != 0 && opens != 1 {
						t.Fatalf("%s: employee %d has %d open records", table, prevEmp, opens)
					}
					prevEmp, opens, employees, prevTo = emp, 0, employees+1, ""
				} else if prevTo == "" || dayAfter(prevTo) != from {
					t.Fatalf("%s: employee %d has a gap or overlap before %s (previous ends %q)", table, emp, from, prevTo)
				}
				if to == "" {
					opens++
				}
				prevTo = to
			}
			rows.Close()
			if opens != 1 || employees != count(s.db, `SELECT COUNT(*) FROM employees`) {
				t.Fatalf("%s: %d employees with records, last has %d open", table, employees, opens)
			}
		}
	}
}

func TestTerminationNeedsSuccessor(t *testing.T) {
	s, r := setup(t)
	path := jobPath(21, "/termination")
	body := map[string]any{"lastDay": "2026-12-08", "reason": "resignation"}
	got := r.hr.write("POST", path, body)
	if got.status != 422 || got.body["code"] != "successorRequired" || fieldOf(got, "successorId") == "" {
		t.Fatalf("no successor: %d %v", got.status, got.body)
	}
	body["successorId"] = 22
	if got := r.hr.write("POST", path, body); got.status != 200 || int(got.body["reportsMoved"].(float64)) != 8 {
		t.Fatalf("terminate: %d %v", got.status, got.body)
	}
	if r.hr.get(jobPath(21, "")).body["state"] != "leaving" {
		t.Fatal("a person with a future last day is leaving")
	}
	if count(s.db, `SELECT COUNT(*) FROM employment_records WHERE note='termination:21' AND manager_id=22 AND effective_from='2026-12-09'`) != 8 {
		t.Fatal("the reports must get a record under the successor from the day after")
	}
	if count(s.db, `SELECT COUNT(*) FROM employees WHERE manager_id=21`) != 8 {
		t.Fatal("the reports move on the day, not before")
	}
	if got := r.hr.write("DELETE", path, nil); got.status != 200 {
		t.Fatalf("undo: %d %v", got.status, got.body)
	}
	if count(s.db, `SELECT COUNT(*) FROM employment_records WHERE note='termination:21' AND cancelled_at IS NULL`) != 0 || r.hr.get(jobPath(21, "")).body["state"] == "leaving" {
		t.Fatal("undo must cancel the successor records and clear the last day")
	}
	// past last day: terminated at once, and still one open job record
	body["lastDay"] = "2026-11-25"
	if got := r.hr.write("POST", path, body); got.status != 200 {
		t.Fatalf("past last day: %d %v", got.status, got.body)
	}
	if queryString(t, s.db, `SELECT status FROM employees WHERE id=21`) != "terminated" || openFrom(t, s, jobTable, 21) != "2026-11-26" ||
		queryString(t, s.db, `SELECT reason FROM employment_records WHERE employee_id=21 AND effective_to IS NULL AND cancelled_at IS NULL`) != "termination" {
		t.Fatal("a terminated employee keeps one open record, the termination record")
	}
	if count(s.db, `SELECT COUNT(*) FROM employees WHERE manager_id=22 AND id IN (SELECT employee_id FROM employment_records WHERE note='termination:21' AND cancelled_at IS NULL)`) != 8 {
		t.Fatal("the reports' snapshot must follow when the day has passed")
	}
	if got := postChange(r.hr, 21, map[string]any{"effectiveFrom": testToday, "reason": "transfer", "title": "x"}); got.status != 422 || got.body["code"] != "employeeTerminated" {
		t.Fatalf("a change to a terminated employee: %d %v", got.status, got.body)
	}
}

func TestTerminationCancelsScheduledChange(t *testing.T) {
	s, r := setup(t)
	if count(s.db, `SELECT COUNT(*) FROM employment_records WHERE employee_id=10 AND effective_from>'2026-12-01'`) != 1 {
		t.Fatal("the seed must schedule a promotion for number 10010")
	}
	got := r.hr.write("POST", jobPath(10, "/termination"), map[string]any{"lastDay": "2026-12-20", "reason": "retirement", "successorId": 22})
	if got.status != 200 || got.body["cancelledRecords"].(float64) < 2 {
		t.Fatalf("terminate: %d %v", got.status, got.body)
	}
	if count(s.db, `SELECT COUNT(*) FROM employment_records WHERE employee_id=10 AND effective_from>'2026-12-20' AND effective_from<'2027-02-01' AND cancelled_at IS NULL AND reason<>'termination'`) != 0 ||
		count(s.db, `SELECT COUNT(*) FROM compensation_records WHERE employee_id=10 AND effective_from>'2026-12-20' AND cancelled_at IS NULL`) != 0 {
		t.Fatal("scheduled records after the last day must be cancelled")
	}
}

func TestEmployeeConflictReturnsCurrent(t *testing.T) {
	_, r := setup(t)
	got := r.employee.write("PUT", jobPath(20, ""), map[string]any{"phone": "+47 111 11 111", "version": 77})
	cur, _ := got.body["current"].(map[string]any)
	if got.status != 409 || cur == nil || cur["id"] != float64(20) || cur["version"] == float64(77) {
		t.Fatalf("conflict: %d %v", got.status, got.body)
	}
}

func TestEmergencyContactRows(t *testing.T) {
	s, r := setup(t)
	ver := func() any { return r.employee.get(jobPath(20, "")).body["version"] }
	got := r.employee.write("PUT", jobPath(20, ""), map[string]any{"contacts.2.name": "Per Hansen", "contacts.2.relation": "Friend", "contacts.2.phone": "+47 222 22 222", "version": ver()})
	if got.status != 200 || count(s.db, `SELECT COUNT(*) FROM emergency_contacts WHERE employee_id=20 AND position=2 AND name='Per Hansen'`) != 1 {
		t.Fatalf("add a contact: %d %v", got.status, got.body)
	}
	if got := r.employee.write("PUT", jobPath(20, ""), map[string]any{"contacts.2.phone": "", "version": ver()}); got.status != 422 || fieldOf(got, "contacts.2.phone") == "" {
		t.Fatalf("a name without a phone: %d %v", got.status, got.body)
	}
	if got := r.employee.write("PUT", jobPath(20, ""), map[string]any{"contacts.2.name": "", "contacts.2.phone": "", "contacts.2.relation": "", "version": ver()}); got.status != 200 ||
		count(s.db, `SELECT COUNT(*) FROM emergency_contacts WHERE employee_id=20 AND position=2`) != 0 {
		t.Fatalf("remove a contact: %d %v", got.status, got.body)
	}
}
