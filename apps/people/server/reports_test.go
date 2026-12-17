package main

import (
	"math"
	"testing"
	"time"
)

func reportClients(t *testing.T) (*Server, *client, *client) {
	t.Helper()
	s, ts := newTestServer(t, smallSeed.employees)
	return s, signIn(t, ts.URL, "hr@people.example", "people-hr-1"), signIn(t, ts.URL, "manager@people.example", "people-manager-1")
}

func monthsOf(r reply) []map[string]any {
	out := []map[string]any{}
	for _, x := range r.body["months"].([]any) {
		out = append(out, x.(map[string]any))
	}
	return out
}

func TestTurnoverDefinition(t *testing.T) {
	s, hr, manager := reportClients(t)
	if got := manager.get("/api/reports/workforce"); got.status != 403 {
		t.Fatalf("manager reads the workforce report: %d", got.status)
	}
	if got := manager.get("/api/reports/absence"); got.status != 403 {
		t.Fatalf("manager reads the absence report: %d", got.status)
	}
	got := hr.get("/api/reports/workforce")
	months := monthsOf(got)
	if got.status != 200 || len(months) != 24 {
		t.Fatalf("workforce: %d, %d months", got.status, len(months))
	}
	last := months[23]
	today := s.today()
	// J16: the last point is the headcount of Home
	if int(last["headcount"].(float64)) != s.headcountAt(s.db, today) {
		t.Fatalf("last headcount %v, home %d", last["headcount"], s.headcountAt(s.db, today))
	}
	// the turnover of the last month by hand: leavers in 12 months over the average month-end headcount
	leavers := count(s.db, `SELECT COUNT(*) FROM employees WHERE termination_date>='2026-01-01' AND termination_date<=?`, today)
	sum := 0
	for m := 1; m <= 12; m++ {
		end := map[int]string{1: "2026-01-31", 2: "2026-02-28", 3: "2026-03-31", 4: "2026-04-30", 5: "2026-05-31", 6: "2026-06-30", 7: "2026-07-31", 8: "2026-08-31", 9: "2026-09-30", 10: "2026-10-31", 11: "2026-11-30", 12: today}[m]
		sum += s.headcountAt(s.db, end)
	}
	want := math.Round(float64(leavers)/(float64(sum)/12)*1000) / 10
	if last["turnover"].(float64) != want {
		t.Fatalf("turnover %v, by hand %v", last["turnover"], want)
	}
	// leavers split in voluntary and involuntary add up
	for _, m := range months {
		if m["leavers"].(float64) != m["voluntary"].(float64)+m["involuntary"].(float64) {
			t.Fatalf("split of %v", m)
		}
	}
	if by := hr.get("/api/reports/workforce?by=colour"); by.status != 422 || fieldOf(by, "by") == "" {
		t.Fatalf("by=colour: %d", by.status)
	}
	if loc := hr.get("/api/reports/workforce?by=location"); loc.status != 200 || len(loc.body["groups"].([]any)) == 0 {
		t.Fatalf("by location: %d", loc.status)
	}
}

func TestFirstYearAttrition(t *testing.T) {
	s, hr, _ := reportClients(t)
	if _, err := s.db.Exec(`UPDATE employees SET hire_date='2026-02-01',termination_date='2026-09-30',termination_reason='resignation',status='terminated' WHERE id=(SELECT MIN(id) FROM employees WHERE status<>'terminated')`); err != nil {
		t.Fatal(err)
	}
	if _, err := s.db.Exec(`UPDATE employees SET hire_date='2020-02-01',termination_date='2026-10-31',termination_reason='dismissal',status='terminated' WHERE id=(SELECT MAX(id) FROM employees WHERE status<>'terminated')`); err != nil {
		t.Fatal(err)
	}
	got := hr.get("/api/reports/workforce?from=2026-01-01&to=2026-12-01")
	fy := got.body["firstYear"].(map[string]any)
	want := count(s.db, `SELECT COUNT(*) FROM employees WHERE termination_date>='2026-01-01' AND termination_date<=date(hire_date,'+12 months')`)
	if int(fy["leavers"].(float64)) != want || want < 1 {
		t.Fatalf("first year %v, by hand %d", fy, want)
	}
	if int(fy["totalLeavers"].(float64)) <= want {
		t.Fatalf("total leavers %v must exceed first-year %d", fy["totalLeavers"], want)
	}
}

func TestPossibleDaysFollowThePattern(t *testing.T) {
	// two calendar weeks, 1 to 14 December 2025 (Monday to Sunday): a part-timer on Monday to Wednesday has 6
	if n := possibleDays("123", "2020-01-01", "", "2025-12-01", "2025-12-14"); n != 6 {
		t.Fatalf("part-timer: %d", n)
	}
	if n := possibleDays("12345", "2020-01-01", "", "2025-12-01", "2025-12-14"); n != 10 {
		t.Fatalf("full-timer: %d", n)
	}
	// hired on the Thursday of the first week, left on the Tuesday of the second
	if n := possibleDays("12345", "2025-12-04", "2025-12-09", "2025-12-01", "2025-12-14"); n != 4 {
		t.Fatalf("hired and left inside the period: %d", n)
	}
}

func TestPossibleByMonthMatchesPerDayCount(t *testing.T) {
	s, _, _ := reportClients(t)
	emps, err := s.loadReportEmps(s.db)
	if err != nil {
		t.Fatal(err)
	}
	months := []month{}
	for i := 0; i < 24; i++ {
		f := time.Date(2025, time.Month(1+i), 1, 0, 0, 0, 0, time.UTC)
		last := f.AddDate(0, 1, -1)
		months = append(months, month{f.Format("2006-01"), f.Format("2006-01-02"), last.Format("2006-01-02")})
	}
	// a partial first and last month, as `from` and `to` inside months give
	months[0].First = "2025-01-15"
	months[23].Last = "2026-12-10"
	got := possibleByMonth(emps, months)
	for i, m := range months {
		want := 0
		for k := range emps {
			e := &emps[k]
			want += possibleDays(e.workDays, e.hire, e.term, m.First, m.Last) * 100
		}
		if got[i] != want {
			t.Fatalf("%s: %d, per day %d", m.Key, got[i], want)
		}
	}
}

func TestAbsenceRateDefinition(t *testing.T) {
	s, hr, _ := reportClients(t)
	got := hr.get("/api/reports/absence")
	months := monthsOf(got)
	if got.status != 200 || len(months) != 24 {
		t.Fatalf("absence: %d, %d months", got.status, len(months))
	}
	first := months[0]["month"].(string) + "-01"
	sum := 0
	for _, m := range months {
		sum += int(m["sickC"].(float64))
	}
	want := count(s.db, `SELECT COALESCE(SUM(part_c),0) FROM leave_days WHERE type_code='sick' AND day>=? AND day<=?`, first, s.today())
	if sum != want || want == 0 {
		t.Fatalf("sick days %d, leave_days %d", sum, want)
	}
	possible := 0
	rows, err := s.db.Query(`SELECT work_days,hire_date,termination_date FROM employees`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var wd, hire, term string
		if err := rows.Scan(&wd, &hire, &term); err != nil {
			t.Fatal(err)
		}
		possible += possibleDays(wd, hire, term, first, s.today()) * 100
	}
	rows.Close()
	tiles := got.body["tiles"].(map[string]any)
	if int(tiles["possibleC"].(float64)) != possible {
		t.Fatalf("possible days %v, by hand %d", tiles["possibleC"], possible)
	}
	if r := math.Round(float64(want)/float64(possible)*1000) / 10; tiles["rate"].(float64) != r {
		t.Fatalf("rate %v, by hand %v", tiles["rate"], r)
	}
	// the table by department and type adds up to the same sick days
	tableSick := 0
	for _, r := range got.body["rows"].([]any) {
		row := r.(map[string]any)
		if row["type"] == "sick" {
			tableSick += int(row["daysC"].(float64))
		}
	}
	if tableSick != want {
		t.Fatalf("table sick days %d, want %d", tableSick, want)
	}
}

func TestReportViewAuditedOncePerDay(t *testing.T) {
	s, hr, _ := reportClients(t)
	for i := 0; i < 3; i++ {
		hr.get("/api/reports/workforce")
	}
	hr.get("/api/reports/absence")
	if n := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='report.view' AND summary LIKE '%workforce%'`); n != 1 {
		t.Fatalf("workforce audit rows: %d", n)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='report.view'`); n != 2 {
		t.Fatalf("audit rows: %d", n)
	}
	atDate(s, "2026-12-02")
	hr = signIn(t, hr.base, "hr@people.example", "people-hr-1")
	if r := hr.get("/api/reports/workforce"); r.status != 200 {
		t.Fatalf("next day: %d %s", r.status, r.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='report.view' AND summary LIKE '%workforce%'`); n != 2 {
		t.Fatalf("next day: %d", n)
	}
}
