package main

import (
	"fmt"
	"testing"
)

func TestGrantProRata(t *testing.T) {
	p := &leavePolicy{Method: "grant", AnnualC: 2500, ExtraFromAge: 60, ExtraC: 500}
	at := func(hire string) int {
		return entitlementC(&leaveEmployee{HireDate: hire, WorkDays: "12345", BirthDate: "1990-01-01"}, p, 2026)
	}
	for hire, want := range map[string]int{
		"2025-06-01": 2500, // hired in an earlier year: the whole grant
		"2026-01-01": 2500, // from the first day of the year
		"2026-07-01": 1250, // six whole months left, from the first
		"2026-07-15": 1050, // five whole months: 1 041.6 rounded to a half day
		"2026-12-01": 200,  // one month: 208 rounded to 200
		"2027-02-01": 0,    // not hired yet
	} {
		if got := at(hire); got != want {
			t.Errorf("hired %s: %d, want %d", hire, got, want)
		}
	}
	monthly := &leavePolicy{Method: "monthly", AnnualC: 2500}
	sum := 0
	for m := 1; m <= 12; m++ {
		sum += accrualC(2500, m)
	}
	if sum != 2500 || accrualC(2500, 1) != 208 || accrualC(2500, 12) != 212 || accruedThrough(2500, 6) != 1248 || monthly.Method != "monthly" {
		t.Fatalf("monthly accrual: %d", sum)
	}
}

func TestGrantScaledByWorkPatternAndAge(t *testing.T) {
	p := &leavePolicy{Method: "grant", AnnualC: 2500, ExtraFromAge: 60, ExtraC: 500}
	e := &leaveEmployee{HireDate: "2010-01-01", WorkDays: "12345", BirthDate: "1965-03-03"}
	if got := entitlementC(e, p, 2026); got != 3000 {
		t.Fatalf("aged 61: %d, want 3000", got)
	}
	if got := entitlementC(e, p, 2024); got != 2500 {
		t.Fatalf("aged 59: %d, want 2500", got)
	}
	e.WorkDays = "123"
	if got := entitlementC(e, p, 2026); got != 1800 {
		t.Fatalf("aged 61 on three days: %d, want 1800", got)
	}
	e.BirthDate = "1990-01-01"
	if got := entitlementC(e, p, 2026); got != 1500 {
		t.Fatalf("three days a week: %d, want 1500", got)
	}
	// the seed's people: 10007 works Monday to Wednesday, and the grants of this year are in the ledger
	s, _ := newTestServer(t, smallSeed.employees)
	seven, _ := loadLeaveEmployee(s.db, 7)
	pol, _ := policyFor(s.db, "vacation", seven.Country)
	if seven.WorkDays != "123" {
		t.Skip("named person 10007 changed")
	}
	posted := count(s.db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE employee_id=7 AND type_code='vacation' AND leave_year=2026 AND kind IN ('grant','accrual')`)
	if want := entitlementC(seven, pol, 2026); posted != want {
		t.Fatalf("10007 was granted %d, the rule says %d", posted, want)
	}
}

// ledgerProblems checks the invariants of plan 3.2 over a whole database: the
// ledger's taken and reversal rows equal minus the approved requests, and
// nobody's balance is below the negative limit.
func ledgerProblems(t *testing.T, s *Server, today string) []string {
	t.Helper()
	var problems []string
	rows, err := s.db.Query(`SELECT e.id,t.code,
		COALESCE((SELECT SUM(amount_c) FROM leave_ledger l WHERE l.employee_id=e.id AND l.type_code=t.code AND l.kind IN ('taken','reversal')),0),
		COALESCE((SELECT SUM(amount_c) FROM leave_requests r WHERE r.employee_id=e.id AND r.kind=t.code AND r.status='approved'),0),
		COALESCE((SELECT SUM(part_c) FROM leave_days d WHERE d.employee_id=e.id AND d.type_code=t.code),0)
		FROM employees e, leave_types t`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var id int64
		var typ string
		var ledger, approved, days int
		if err := rows.Scan(&id, &typ, &ledger, &approved, &days); err != nil {
			t.Fatal(err)
		}
		if ledger != -approved || days != approved {
			problems = append(problems, fmt.Sprintf("employee %d %s: ledger %d, approved %d, days %d", id, typ, ledger, approved, days))
		}
	}
	rows.Close()
	var year int
	fmt.Sscanf(today[:4], "%d", &year)
	prows, err := s.db.Query(`SELECT e.id FROM employees e WHERE e.status<>'terminated'`)
	if err != nil {
		t.Fatal(err)
	}
	var ids []int64
	for prows.Next() {
		var id int64
		prows.Scan(&id)
		ids = append(ids, id)
	}
	prows.Close()
	for _, id := range ids {
		e, _ := loadLeaveEmployee(s.db, id)
		for _, typ := range []string{"vacation", "care"} {
			p, _ := policyFor(s.db, typ, e.Country)
			for _, y := range []int{year, year + 1} {
				a, err := availableFor(s.db, e, typ, y, today, fmt.Sprintf("%d-12-31", y), 0)
				if err != nil {
					t.Fatal(err)
				}
				if a.AvailableC < -p.NegativeLimitC {
					problems = append(problems, fmt.Sprintf("employee %d %s %d: available %d", id, typ, y, a.AvailableC))
				}
			}
		}
	}
	return problems
}

func TestLedgerEqualsApprovedRequests(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	if n := count(s.db, `SELECT COUNT(*) FROM leave_ledger WHERE kind='grant'`); n < 50 {
		t.Fatalf("only %d grants in the seed", n)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_ledger WHERE kind='taken'`); n < 20 {
		t.Fatalf("only %d taken rows in the seed", n)
	}
	if got := ledgerProblems(t, s, s.today()); len(got) > 0 {
		t.Fatalf("%d problems, first: %v", len(got), got[0])
	}
	for _, st := range []string{"pending", "approved", "rejected", "cancelled"} {
		if count(s.db, `SELECT COUNT(*) FROM leave_requests WHERE status=?`, st) == 0 {
			t.Errorf("the small seed has no %s request", st)
		}
	}
	if count(s.db, `SELECT COUNT(*) FROM leave_requests WHERE reason LIKE '=%'`) != 1 {
		t.Error("the request whose reason starts with = is missing")
	}
	if count(s.db, `SELECT COUNT(*) FROM leave_requests WHERE status='pending' AND start_date=?`, s.today()) != 1 {
		t.Error("the pending request that starts today is missing")
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_requests WHERE employee_id=20 AND status='pending' AND kind='vacation'`); n != 1 {
		t.Errorf("Maja's pending vacation: %d", n)
	}
}
