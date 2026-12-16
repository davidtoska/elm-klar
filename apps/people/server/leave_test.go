package main

import (
	"fmt"
	"net/url"
	"testing"
)

// resetEmployee makes one person a known case: a country, a work pattern, a birth
// date, hired long ago, no leave, and the grants of last and this year.
func resetEmployee(t *testing.T, s *Server, id int64, country, workDays, birth string) *leaveEmployee {
	t.Helper()
	steps := []struct {
		sql  string
		args []any
	}{
		{`UPDATE employees SET country=?,work_days=?,birth_date=?,hire_date='2015-03-01' WHERE id=?`, []any{country, workDays, birth, id}},
		{`UPDATE employment_records SET work_days=? WHERE employee_id=?`, []any{workDays, id}},
		{`DELETE FROM leave_ledger WHERE employee_id=?`, []any{id}},
		{`DELETE FROM leave_days WHERE employee_id=?`, []any{id}},
		{`DELETE FROM leave_comments WHERE request_id IN (SELECT id FROM leave_requests WHERE employee_id=?)`, []any{id}},
		{`DELETE FROM approval_approvers WHERE step_id IN (SELECT s.id FROM approval_steps s JOIN leave_requests r ON r.id=s.subject_id WHERE s.subject='leave' AND r.employee_id=?)`, []any{id}},
		{`DELETE FROM approval_steps WHERE subject='leave' AND subject_id IN (SELECT id FROM leave_requests WHERE employee_id=?)`, []any{id}},
		{`DELETE FROM leave_requests WHERE employee_id=?`, []any{id}},
	}
	for _, st := range steps {
		if _, err := s.db.Exec(st.sql, st.args...); err != nil {
			t.Fatal(err)
		}
	}
	e, err := loadLeaveEmployee(s.db, id)
	if err != nil {
		t.Fatal(err)
	}
	for _, typ := range []string{"vacation", "care"} {
		p, _ := policyFor(s.db, typ, country)
		for _, y := range []int{2025, 2026} {
			if err := postLedger(s.db, id, typ, y, fmt.Sprintf("%d-01-01", y), "grant", entitlementC(e, p, y), 0, "", 0, "2026-01-01T00:00:00Z"); err != nil {
				t.Fatal(err)
			}
		}
	}
	return e
}

// previewOf asks the preview as one client.
func previewOf(c *client, typ, from, to string, extra ...string) reply {
	path := "/api/leave/preview?type=" + typ + "&startDate=" + from + "&endDate=" + to
	for _, x := range extra {
		path += "&" + x
	}
	return c.get(path)
}

func requestBody(typ, from, to string) map[string]any {
	return map[string]any{"type": typ, "startDate": from, "endDate": to, "reason": "Planned"}
}

func amountOf(r reply) int { return int(r.body["amountC"].(float64)) }

// employeeClient signs in as the demo employee (Maja Lunde, id 20) after resetting her.
func employeeClient(t *testing.T) (*Server, roles, *leaveEmployee) {
	s, r := setup(t)
	e := resetEmployee(t, s, 20, "NO", "12345", "1985-05-05")
	return s, r, e
}

func TestWorkingDaysSkipWeekendsAndHolidays(t *testing.T) {
	_, r, _ := employeeClient(t)
	// Friday 14 May 2027 to Tuesday 18 May: Saturday, Sunday and Monday 17 May (Constitution Day) fall away.
	got := previewOf(r.employee, "vacation", "2027-05-14", "2027-05-18")
	if got.status != 200 || amountOf(got) != 200 {
		t.Fatalf("preview: %d %s", got.status, got.raw)
	}
	hols := got.body["holidays"].([]any)
	if len(hols) != 1 || hols[0].(map[string]any)["day"] != "2027-05-17" {
		t.Fatalf("holidays inside: %v", hols)
	}
	if got.body["projected"] != true {
		t.Fatal("a request in 2027 counts against the projected entitlement")
	}
	if none := previewOf(r.employee, "vacation", "2027-05-15", "2027-05-16"); fieldOf(none, "endDate") == "" {
		t.Fatalf("a weekend has no working days: %s", none.raw)
	}
}

func TestPartTimePatternCountsOnlyWorkDays(t *testing.T) {
	s, r, _ := employeeClient(t)
	resetEmployee(t, s, 20, "NO", "123", "1985-05-05")
	got := previewOf(r.employee, "vacation", "2027-03-01", "2027-03-05")
	if amountOf(got) != 300 || got.body["workDays"] != "123" {
		t.Fatalf("Monday to Wednesday: %s", got.raw)
	}
}

func TestHalfDays(t *testing.T) {
	_, r, _ := employeeClient(t)
	got := previewOf(r.employee, "vacation", "2027-03-01", "2027-03-05", "halfStart=true", "halfEnd=true")
	if amountOf(got) != 400 {
		t.Fatalf("two half days of five: %s", got.raw)
	}
	one := previewOf(r.employee, "vacation", "2027-03-02", "2027-03-02", "halfStart=true")
	if amountOf(one) != 50 {
		t.Fatalf("one half day: %s", one.raw)
	}
	sick := previewOf(r.employee, "sick", "2026-11-30", "2026-11-30", "halfStart=true")
	if fieldOf(sick, "halfStart") == "" {
		t.Fatalf("sick leave has no half days: %s", sick.raw)
	}
	made := r.employee.write("POST", "/api/leave/requests", map[string]any{"type": "vacation", "startDate": "2027-03-01", "endDate": "2027-03-05", "halfStart": true})
	if made.status != 201 || int(made.body["amountC"].(float64)) != 450 || int(made.body["days"].(float64)) != 5 {
		t.Fatalf("create with a half day: %d %s", made.status, made.raw)
	}
}

func TestOverlapRefused(t *testing.T) {
	_, r, _ := employeeClient(t)
	if got := r.employee.write("POST", "/api/leave/requests", requestBody("vacation", "2027-03-01", "2027-03-05")); got.status != 201 {
		t.Fatalf("first: %d %s", got.status, got.raw)
	}
	got := r.employee.write("POST", "/api/leave/requests", requestBody("vacation", "2027-03-03", "2027-03-04"))
	if got.status != 422 || fieldOf(got, "startDate") == "" {
		t.Fatalf("overlap: %d %s", got.status, got.raw)
	}
	if fieldOf(r.employee.sendWith("POST", "/api/leave/requests", requestBody("vacation", "2027-03-03", "2027-03-04"), "nb-overlap", map[string]string{"Accept-Language": "nb"}), "startDate") == fieldOf(got, "startDate") {
		t.Fatal("the overlap message is not in Norwegian")
	}
}

func TestNoticeAndMaxDays(t *testing.T) {
	s, r, _ := employeeClient(t)
	if got := previewOf(r.employee, "parental", "2026-12-10", "2026-12-11"); fieldOf(got, "startDate") == "" {
		t.Fatalf("parental leave needs 28 days notice: %s", got.raw)
	}
	if got := previewOf(r.employee, "parental", "2027-02-01", "2027-02-02"); len(got.body["fields"].(map[string]any)) != 0 {
		t.Fatalf("parental leave with notice: %s", got.raw)
	}
	if _, err := s.db.Exec(`UPDATE leave_policies SET max_days=3 WHERE type_code='unpaid'`); err != nil {
		t.Fatal(err)
	}
	if got := previewOf(r.employee, "unpaid", "2027-02-01", "2027-02-05", "reason=Study"); fieldOf(got, "endDate") == "" {
		t.Fatalf("over max_days: %s", got.raw)
	}
	if got := previewOf(r.employee, "unpaid", "2027-02-01", "2027-02-02"); fieldOf(got, "reason") == "" {
		t.Fatalf("unpaid needs a reason: %s", got.raw)
	}
}

func TestBalanceCountsPending(t *testing.T) {
	s, r, e := employeeClient(t)
	before, err := availableFor(s.db, e, "vacation", 2026, "2026-12-01", "2026-12-31", 0)
	if err != nil || before.AvailableC != 2500 || before.PendingC != 0 {
		t.Fatalf("before: %+v %v", before, err)
	}
	if got := r.employee.write("POST", "/api/leave/requests", requestBody("vacation", "2026-12-14", "2026-12-18")); got.status != 201 || got.body["status"] != "pending" {
		t.Fatalf("create: %d %s", got.status, got.raw)
	}
	after, _ := availableFor(s.db, e, "vacation", 2026, "2026-12-01", "2026-12-31", 0)
	if after.PendingC != 500 || after.AvailableC != 2000 || after.BalanceC != 2500 {
		t.Fatalf("a pending request uses the balance: %+v", after)
	}
	cards := r.employee.get("/api/leave/balances/me?year=2026")
	if cards.status != 200 || len(cards.body["items"].([]any)) != 5 {
		t.Fatalf("cards: %d %s", cards.status, cards.raw)
	}
	over := previewOf(r.employee, "vacation", "2026-12-21", "2027-01-29")
	if over.status != 200 {
		t.Fatal(over.raw)
	}
}

func TestRequestInNextLeaveYearUsesProjectedGrant(t *testing.T) {
	s, r, e := employeeClient(t)
	got := previewOf(r.employee, "vacation", "2027-03-01", "2027-03-05")
	if got.body["projected"] != true {
		t.Fatalf("projected: %s", got.raw)
	}
	year := got.body["years"].([]any)[0].(map[string]any)
	a, _ := availableFor(s.db, e, "vacation", 2027, "2026-12-01", "2027-12-31", 0)
	// 2 500 granted + 1 200 carried (the cap) against 500 asked
	if int(year["availableC"].(float64)) != a.AvailableC || a.AvailableC != 3700 || int(year["afterC"].(float64)) != 3200 || !a.Projected {
		t.Fatalf("projected year %v, availableFor %+v", year, a)
	}
}

func TestProjectedCarryIsCapped(t *testing.T) {
	s, _, e := employeeClient(t)
	a, _ := availableFor(s.db, e, "vacation", 2027, "2026-12-01", "", 0)
	if a.CarriedC != 1200 {
		t.Fatalf("carry %d, want the cap 1200", a.CarriedC)
	}
	if _, err := s.db.Exec(`UPDATE leave_policies SET carry_cap_c=500 WHERE type_code='vacation' AND country='NO'`); err != nil {
		t.Fatal(err)
	}
	if a, _ = availableFor(s.db, e, "vacation", 2027, "2026-12-01", "", 0); a.CarriedC != 500 || a.AvailableC != 3000 {
		t.Fatalf("a lower cap: %+v", a)
	}
}

func TestRequestAcrossYearEndSplits(t *testing.T) {
	s, r, e := employeeClient(t)
	prev := previewOf(r.employee, "vacation", "2026-12-28", "2027-01-05")
	years := prev.body["years"].([]any)
	// 28 to 31 December and 4 and 5 January; 1 January is a holiday
	if amountOf(prev) != 600 || len(years) != 2 || int(years[0].(map[string]any)["amountC"].(float64)) != 400 || int(years[1].(map[string]any)["amountC"].(float64)) != 200 {
		t.Fatalf("split: %s", prev.raw)
	}
	made := r.employee.write("POST", "/api/leave/requests", requestBody("care", "2026-12-28", "2027-01-05"))
	if made.status != 201 || made.body["status"] != "approved" {
		t.Fatalf("care is registered: %d %s", made.status, made.raw)
	}
	rows := count(s.db, `SELECT COUNT(*) FROM leave_ledger WHERE employee_id=? AND kind='taken' AND request_id=?`, e.ID, int64(made.body["id"].(float64)))
	a26 := count(s.db, `SELECT -amount_c FROM leave_ledger WHERE employee_id=20 AND kind='taken' AND leave_year=2026`)
	a27 := count(s.db, `SELECT -amount_c FROM leave_ledger WHERE employee_id=20 AND kind='taken' AND leave_year=2027 AND effective='2027-01-04'`)
	if rows != 2 || a26 != 400 || a27 != 200 {
		t.Fatalf("taken rows %d, 2026: %d, 2027: %d", rows, a26, a27)
	}
}

func TestLeaveRulesOnFourDates(t *testing.T) {
	s, r, _ := employeeClient(t)
	type kase struct {
		name, typ string
		from, to  int // days from today
		bad       string
	}
	table := []kase{
		{"two weeks ahead", "vacation", 14, 18, ""},
		{"last week", "vacation", -10, -3, ""},
		{"too far back", "vacation", -31, -28, "startDate"},
		{"sick in three days", "sick", 3, 3, "startDate"},
		{"more than the balance", "vacation", 14, 174, "endDate"},
	}
	for _, today := range []string{"2026-06-10", "2026-12-13", "2026-12-31", "2027-01-02"} {
		atDate(s, today)
		c := signIn(t, r.employee.base, "employee@people.example", "people-employee-1") // sessions last 12 hours
		base, _ := parseDate(today)
		for _, k := range table {
			from, to := base.AddDate(0, 0, k.from).Format(dateLayout), base.AddDate(0, 0, k.to).Format(dateLayout)
			got := previewOf(c, k.typ, from, to)
			fields := got.body["fields"].(map[string]any)
			if got.status != 200 || (k.bad == "" && len(fields) != 0) || (k.bad != "" && fields[k.bad] == nil) {
				t.Errorf("%s on %s (%s to %s): %d %s", k.name, today, from, to, got.status, got.raw)
			}
		}
	}
	atDate(s, "2026-12-01")
}

func TestSickSelfCertificationLimits(t *testing.T) {
	s, r, _ := employeeClient(t)
	short := previewOf(r.employee, "sick", "2026-11-30", "2026-12-02")
	if short.body["needsCertificate"] != false || short.body["status"] != "approved" {
		t.Fatalf("three days are self-certified: %s", short.raw)
	}
	if long := previewOf(r.employee, "sick", "2026-11-23", "2026-11-26"); long.body["needsCertificate"] != true {
		t.Fatalf("four days need a certificate: %s", long.raw)
	}
	for _, day := range []string{"2026-11-02", "2026-11-04", "2026-11-06", "2026-11-09"} {
		if got := r.employee.write("POST", "/api/leave/requests", map[string]any{"type": "sick", "startDate": day, "endDate": day}); got.status != 201 || got.body["needsCertificate"] != false {
			t.Fatalf("spell %s: %d %s", day, got.status, got.raw)
		}
	}
	fifth := previewOf(r.employee, "sick", "2026-11-11", "2026-11-11")
	if sc, _ := fifth.body["selfCert"].(map[string]any); sc == nil || sc["spells"] != float64(4) || sc["maxSpells"] != float64(4) || sc["maxDays"] != float64(3) {
		t.Fatalf("the self-certification count: %s", fifth.raw)
	}
	if vac := previewOf(r.employee, "vacation", "2027-03-01", "2027-03-02"); vac.body["selfCert"] != nil {
		t.Fatalf("only sick leave counts spells: %s", vac.raw)
	}
	if fifth.body["needsCertificate"] != true {
		t.Fatalf("a fifth spell in twelve months needs a certificate: %s", fifth.raw)
	}
	if got := r.hr.get("/api/leave/requests?certificate=missing&scope=all"); got.status != 200 {
		t.Fatalf("certificate filter: %d", got.status)
	}
	_ = s
}

func TestPreviewEqualsCreate(t *testing.T) {
	_, r, _ := employeeClient(t)
	prev := previewOf(r.employee, "vacation", "2027-03-01", "2027-03-05")
	made := r.employee.write("POST", "/api/leave/requests", requestBody("vacation", "2027-03-01", "2027-03-05"))
	if made.status != 201 || int(made.body["amountC"].(float64)) != amountOf(prev) || made.body["status"] != prev.body["status"] {
		t.Fatalf("preview %s, created %s", prev.raw, made.raw)
	}
	bad := requestBody("vacation", "2027-03-02", "2027-03-03") // overlaps the one just made
	pf := previewOf(r.employee, "vacation", "2027-03-02", "2027-03-03", "reason=Planned").body["fields"].(map[string]any)
	got := r.employee.write("POST", "/api/leave/requests", bad)
	if got.status != 422 || len(pf) != 1 || fieldOf(got, "startDate") != pf["startDate"] {
		t.Fatalf("the preview and create disagree: %v and %s", pf, got.raw)
	}
	other := previewOf(r.employee, "vacation", "2027-04-05", "2027-04-09", "employeeId=21")
	if other.status != 403 {
		t.Fatalf("a preview for another person needs leave.override: %d", other.status)
	}
	_ = url.QueryEscape
}
