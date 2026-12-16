package main

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"
)

// A person of a country with a vacation policy of a method, hired before 2024.
func personWith(t *testing.T, s *Server, method string) *leaveEmployee {
	t.Helper()
	var id int64
	err := s.db.QueryRow(`SELECT e.id FROM employees e JOIN leave_policies p ON p.type_code='vacation' AND p.country=e.country
		WHERE p.method=? AND e.status='active' AND e.hire_date<'2024-01-01' AND e.work_days='12345' ORDER BY e.id LIMIT 1`, method).Scan(&id)
	if err != nil {
		t.Skipf("no active person on a %s vacation policy: %v", method, err)
	}
	e, _ := loadLeaveEmployee(s.db, id)
	return e
}

func clearLedger(t *testing.T, s *Server, id int64) {
	t.Helper()
	for _, q := range []string{`DELETE FROM leave_ledger WHERE employee_id=?`, `DELETE FROM leave_days WHERE employee_id=?`} {
		if _, err := s.db.Exec(q, id); err != nil {
			t.Fatal(err)
		}
	}
}

func TestMonthlyAccrualProjection(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	e := personWith(t, s, "monthly")
	clearLedger(t, s, e.ID)
	pc, _ := newPolicyCache(s.db)
	for _, day := range []string{"2026-01-01", "2026-02-01", "2026-03-01"} {
		if err := postDay(s.db, pc, day, s.stamp()); err != nil {
			t.Fatal(err)
		}
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_ledger WHERE employee_id=? AND kind='accrual'`, e.ID); n != 3 {
		t.Fatalf("%d accruals after three months", n)
	}
	a, err := availableFor(s.db, e, "vacation", 2026, "2026-03-15", "2026-12-31", 0)
	if err != nil {
		t.Fatal(err)
	}
	// the projection counts the accruals still to come up to the day asked for
	if a.GrantedC != 3*208 || a.AvailableC != 2500 {
		t.Fatalf("granted %d, available through December %d", a.GrantedC, a.AvailableC)
	}
	if b, _ := availableFor(s.db, e, "vacation", 2026, "2026-03-15", "2026-03-31", 0); b.AvailableC != 3*208 {
		t.Fatalf("available through March %d", b.AvailableC)
	}
}

func TestYearEndCarryAndExpire(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	e := personWith(t, s, "grant")
	p, _ := policyFor(s.db, "vacation", e.Country)
	clearLedger(t, s, e.ID)
	pc, _ := newPolicyCache(s.db)
	if err := postDay(s.db, pc, "2025-01-01", s.stamp()); err != nil {
		t.Fatal(err)
	}
	grant := count(s.db, `SELECT amount_c FROM leave_ledger WHERE employee_id=? AND kind='grant' AND type_code='vacation' AND leave_year=2025`, e.ID)
	if grant == 0 {
		t.Fatal("no grant on 1 January")
	}
	if err := postLedger(s.db, e.ID, "vacation", 2025, "2025-06-01", "taken", -300, 0, "", 0, s.stamp()); err != nil {
		t.Fatal(err)
	}
	if err := postDay(s.db, pc, "2026-01-01", s.stamp()); err != nil {
		t.Fatal(err)
	}
	unused := grant - 300
	wantCarry := min(unused, p.CarryCapC)
	if got := count(s.db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE employee_id=? AND type_code='vacation' AND kind='carry_over' AND leave_year=2026`, e.ID); got != wantCarry {
		t.Errorf("carry_over %d, want %d", got, wantCarry)
	}
	if got := count(s.db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE employee_id=? AND type_code='vacation' AND kind='expired' AND leave_year=2025`, e.ID); got != -(unused - wantCarry) {
		t.Errorf("expired %d, want %d", got, -(unused - wantCarry))
	}
	if got := count(s.db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE employee_id=? AND type_code='vacation' AND leave_year=2025`, e.ID); got != wantCarry {
		t.Errorf("2025 closes at %d, want what carried (%d)", got, wantCarry)
	}
	if count(s.db, `SELECT COUNT(*) FROM leave_ledger WHERE employee_id=? AND kind='grant' AND type_code='vacation' AND leave_year=2026`, e.ID) != 1 {
		t.Error("the new year has no grant")
	}
}

func TestCarryExpiryCountsDaysBeforeExpiry(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	e := personWith(t, s, "monthly")
	p, _ := policyFor(s.db, "vacation", e.Country)
	if p.CarryExpiry == "" {
		t.Skip("the policy has no carry expiry")
	}
	clearLedger(t, s, e.ID)
	if err := postLedger(s.db, e.ID, "vacation", 2026, "2026-01-01", "carry_over", 500, 0, "", 0, s.stamp()); err != nil {
		t.Fatal(err)
	}
	// a leave of three days before the expiry day and two after it
	for _, d := range []string{"2026-02-02", "2026-02-03", "2026-02-04", "2026-04-07", "2026-04-08"} {
		if _, err := s.db.Exec(`INSERT INTO leave_days(request_id,employee_id,day,type_code,department_id,part_c) VALUES(1,?,?,'vacation',1,100)`, e.ID, d); err != nil {
			t.Fatal(err)
		}
	}
	pc, _ := newPolicyCache(s.db)
	day := "2026-" + p.CarryExpiry
	if err := postCarryExpiry(s.db, pc, day, 2026, s.stamp()); err != nil {
		t.Fatal(err)
	}
	if got := count(s.db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE employee_id=? AND kind='carry_expired'`, e.ID); got != -200 {
		t.Fatalf("carry_expired %d, want -200 (500 carried, 300 used before %s)", got, day)
	}
}

func TestAdjustmentNeedsNote(t *testing.T) {
	s, r := setup(t)
	id := pick(t, s, plainNOK)
	body := func(m map[string]any) map[string]any {
		m["employeeId"], m["type"] = id, "vacation"
		return m
	}
	if got := r.hr.write("POST", "/api/leave/adjustments", body(map[string]any{"amountC": 100, "note": " "})); got.status != 422 || fieldOf(got, "note") == "" {
		t.Fatalf("no note: %d %v", got.status, got.body)
	}
	if got := r.hr.write("POST", "/api/leave/adjustments", body(map[string]any{"amountC": 75, "note": "x"})); got.status != 422 || fieldOf(got, "amountC") == "" {
		t.Fatalf("75: %d %v", got.status, got.body)
	}
	if got := r.employee.write("POST", "/api/leave/adjustments", body(map[string]any{"amountC": 100, "note": "x"})); got.status != 403 {
		t.Fatalf("employee: %d", got.status)
	}
	before := count(s.db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE employee_id=? AND type_code='vacation' AND leave_year=2026`, id)
	if got := r.hr.write("POST", "/api/leave/adjustments", body(map[string]any{"amountC": 150, "note": "Sold back a week"})); got.status != 201 {
		t.Fatalf("adjust: %d %v", got.status, got.body)
	}
	if after := count(s.db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE employee_id=? AND type_code='vacation' AND leave_year=2026`, id); after != before+150 {
		t.Fatalf("balance %d -> %d", before, after)
	}
}

func TestBalancesListPagesPeopleFirst(t *testing.T) {
	_, r := setup(t)
	got := r.hr.get("/api/leave/balances?year=2026&pageSize=10&sort=name")
	if got.status != 200 {
		t.Fatalf("%d %v", got.status, got.body)
	}
	list := items(got)
	if len(list) != 10 || got.body["total"].(float64) < 30 {
		t.Fatalf("%d rows of %v", len(list), got.body["total"])
	}
	first := list[0]["balances"].([]any)
	if len(first) == 0 || first[0].(map[string]any)["availableC"] == nil {
		t.Fatalf("a row has no balances: %v", list[0])
	}
	if got := r.hr.get("/api/leave/balances?sort=availableC"); got.status == 200 {
		t.Fatal("sorting on an amount must be refused")
	}
	if got := r.employee.get("/api/leave/balances"); got.status != 403 {
		t.Fatalf("employee: %d", got.status)
	}
	// the preview of the company and of oneself
	if got := r.hr.get("/api/leave/year-end-preview?year=2026"); got.status != 200 || len(items(got)) == 0 {
		t.Fatalf("company preview: %d %v", got.status, got.body)
	}
	if got := r.employee.get("/api/leave/year-end-preview?year=2026"); got.status != 403 {
		t.Fatalf("employee company preview: %d", got.status)
	}
	if got := r.employee.get("/api/leave/year-end-preview?year=2026&employee=me"); got.status != 200 {
		t.Fatalf("own preview: %d %v", got.status, got.body)
	}
}

func TestRollForwardAcrossNewYear(t *testing.T) {
	s, r := setup(t)
	e := personWith(t, s, "grant")
	prev := count(s.db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE employee_id=? AND type_code='vacation' AND leave_year=2026`, e.ID)
	p, _ := policyFor(s.db, "vacation", e.Country)
	preview := r.hr.get(fmt.Sprintf("/api/leave/year-end-preview?year=2026&employee=%d", e.ID))
	if preview.status != 200 {
		t.Fatalf("preview %d %v", preview.status, preview.body)
	}
	var line map[string]any
	for _, x := range items(preview) {
		if x["type"] == "vacation" {
			line = x
		}
	}
	atDate(s, "2026-12-30")
	if err := rollForward(s.db, "2026-12-30", s.stamp()); err != nil {
		t.Fatal(err)
	}
	atDate(s, "2027-01-02")
	if err := rollForward(s.db, "2027-01-02", s.stamp()); err != nil {
		t.Fatal(err)
	}
	carry := count(s.db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE employee_id=? AND type_code='vacation' AND kind='carry_over' AND leave_year=2027`, e.ID)
	if want := max(0, min(prev, p.CarryCapC)); carry != want {
		t.Fatalf("carried %d, want %d", carry, want)
	}
	if line != nil && int(line["carryC"].(float64)) != carry {
		t.Fatalf("the preview said %v, the year end posted %d", line["carryC"], carry)
	}
	if count(s.db, `SELECT COUNT(*) FROM leave_ledger WHERE employee_id=? AND kind='grant' AND type_code='vacation' AND leave_year=2027`, e.ID) != 1 {
		t.Fatal("no grant for 2027")
	}
	snapshot := count(s.db, `SELECT COUNT(*) FROM leave_ledger`)
	if err := rollForward(s.db, "2027-01-02", s.stamp()); err != nil {
		t.Fatal(err)
	}
	if count(s.db, `SELECT COUNT(*) FROM leave_ledger`) != snapshot {
		t.Fatal("a second roll-forward posted rows")
	}
	if got := ledgerProblems(t, s, "2027-01-02"); len(got) > 0 {
		t.Fatalf("problems after the year end: %v", got[0])
	}
}

// The volume of the full seed (plan 3.4): over 100 000 leave days, the whole seed in
// under 15 seconds and the file under 80 MB. The numbers go to the log.
func TestFullSeedLeaveVolume(t *testing.T) {
	if testing.Short() {
		t.Skip("the full seed takes several seconds")
	}
	path := filepath.Join(t.TempDir(), "p.sqlite")
	db, err := openDB(path)
	if err != nil {
		t.Fatal(err)
	}
	start := time.Now()
	if err := seedDemo(db, testClock, fullSeed); err != nil {
		t.Fatal(err)
	}
	took := time.Since(start)
	days, ledger, reqs := count(db, `SELECT COUNT(*) FROM leave_days`), count(db, `SELECT COUNT(*) FROM leave_ledger`), count(db, `SELECT COUNT(*) FROM leave_requests`)
	db.Close()
	st, _ := os.Stat(path)
	t.Logf("seed %s, %d requests, %d leave_days, %d ledger rows, %d MB", took.Round(time.Millisecond), reqs, days, ledger, st.Size()>>20)
	if days < 100000 {
		t.Errorf("only %d leave_days", days)
	}
	if took > 15*time.Second || st.Size() > 80<<20 {
		t.Errorf("over the budget: %s, %d bytes", took, st.Size())
	}
}
