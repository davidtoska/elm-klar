package main

import (
	"fmt"
	"path/filepath"
	"testing"
)

func ledgerOf(s *Server, req int64) int {
	return count(s.db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE request_id=? AND kind IN ('taken','reversal')`, req)
}

func TestCancelBeforeStart(t *testing.T) {
	s, r, _ := employeeClient(t)
	care := r.employee.write("POST", "/api/leave/requests", requestBody("care", "2027-02-01", "2027-02-02"))
	if care.status != 201 || care.body["status"] != "approved" {
		t.Fatalf("care leave: %d %s", care.status, care.raw)
	}
	id := int64(care.body["id"].(float64))
	if ledgerOf(s, id) != -200 {
		t.Fatalf("taken: %d", ledgerOf(s, id))
	}
	path := fmt.Sprintf("/api/leave/requests/%d/cancel", id)
	if got := r.manager.write("POST", path, map[string]any{}); got.status != 403 && got.status != 404 {
		t.Fatalf("a manager cancelled an employee's leave: %d", got.status)
	}
	got := r.employee.write("POST", path, map[string]any{})
	if got.status != 200 || got.body["status"] != "cancelled" {
		t.Fatalf("cancel: %d %s", got.status, got.raw)
	}
	if ledgerOf(s, id) != 0 || count(s.db, `SELECT COUNT(*) FROM leave_days WHERE request_id=?`, id) != 0 {
		t.Fatal("the days did not come back")
	}
	if again := r.employee.write("POST", path, map[string]any{}); again.status != 409 || again.body["code"] != "notCancellable" {
		t.Fatalf("second cancel: %d %s", again.status, again.raw)
	}
	pending := r.employee.write("POST", "/api/leave/requests", requestBody("vacation", "2027-03-01", "2027-03-05"))
	pid := int64(pending.body["id"].(float64))
	if got := r.employee.write("POST", fmt.Sprintf("/api/leave/requests/%d/cancel", pid), map[string]any{}); got.body["status"] != "cancelled" || ledgerOf(s, pid) != 0 {
		t.Fatalf("cancel pending: %s", got.raw)
	}
	if p := ledgerProblems(t, s, s.today()); len(p) > 0 {
		t.Fatal(p[0])
	}
}

func TestShortenAfterStartKeepsInvariant(t *testing.T) {
	s, r, _ := employeeClient(t)
	// Monday 30 November to Friday 4 December; today is Tuesday 1 December
	made := r.employee.write("POST", "/api/leave/requests", requestBody("care", "2026-11-30", "2026-12-04"))
	if made.status != 201 {
		t.Fatalf("care: %d %s", made.status, made.raw)
	}
	id := int64(made.body["id"].(float64))
	path := fmt.Sprintf("/api/leave/requests/%d/cancel", id)
	if got := r.employee.write("POST", path, map[string]any{}); got.status != 409 || got.body["code"] != "alreadyStarted" {
		t.Fatalf("started leave is not cancelled by the employee: %d %s", got.status, got.raw)
	}
	got := r.hr.write("POST", path, map[string]any{"note": "Back early"})
	if got.status != 200 || got.body["status"] != "approved" || got.body["endDate"] != "2026-11-30" || int(got.body["amountC"].(float64)) != 100 {
		t.Fatalf("shorten: %d %s", got.status, got.raw)
	}
	if ledgerOf(s, id) != -100 || count(s.db, `SELECT COUNT(*) FROM leave_days WHERE request_id=?`, id) != 1 {
		t.Fatalf("after shortening: ledger %d", ledgerOf(s, id))
	}
	if count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='shorten' AND entity='leave' AND entity_id=?`, id) != 1 {
		t.Fatal("the shortening is not audited")
	}
	if p := ledgerProblems(t, s, s.today()); len(p) > 0 {
		t.Fatal(p[0])
	}
}

func TestTerminationCancelsFutureLeave(t *testing.T) {
	s, r, _ := employeeClient(t)
	vac := r.employee.write("POST", "/api/leave/requests", requestBody("vacation", "2027-03-01", "2027-03-05"))
	care := r.employee.write("POST", "/api/leave/requests", requestBody("care", "2027-04-05", "2027-04-06"))
	span := r.employee.write("POST", "/api/leave/requests", requestBody("care", "2026-12-14", "2026-12-18"))
	if vac.status != 201 || care.status != 201 || span.status != 201 {
		t.Fatalf("setup: %s %s %s", vac.raw, care.raw, span.raw)
	}
	got := r.hr.write("POST", "/api/employees/20/termination", map[string]any{"lastDay": "2026-12-16", "reason": "resignation"})
	if got.status != 200 && got.status != 201 {
		t.Fatalf("terminate: %d %s", got.status, got.raw)
	}
	status := func(r reply) string {
		return lookupName(s.db, `SELECT status FROM leave_requests WHERE id=?`, int64(r.body["id"].(float64)))
	}
	if status(vac) != "cancelled" || status(care) != "cancelled" || status(span) != "approved" {
		t.Fatalf("statuses %s %s %s", status(vac), status(care), status(span))
	}
	if end := lookupName(s.db, `SELECT end_date FROM leave_requests WHERE id=?`, int64(span.body["id"].(float64))); end != "2026-12-16" {
		t.Fatalf("the leave over the last day ends on %s", end)
	}
	if p := ledgerProblems(t, s, s.today()); len(p) > 0 {
		t.Fatal(p[0])
	}
}

func TestLeaveListDetailAndEdit(t *testing.T) {
	_, r, _ := employeeClient(t)
	made := r.employee.write("POST", "/api/leave/requests", requestBody("vacation", "2027-03-01", "2027-03-05"))
	id := int64(made.body["id"].(float64))
	one := fmt.Sprintf("/api/leave/requests/%d", id)
	if got := r.employee.get(one); got.status != 200 || got.body["request"] == nil || len(got.body["trail"].([]any)) != 1 {
		t.Fatalf("detail: %d %s", got.status, got.raw)
	}
	if got := r.manager.get(one); got.status != 200 {
		t.Fatalf("a manager sees a report's request: %d", got.status)
	}
	if got := r.employee.get("/api/leave/requests?scope=all"); got.status != 403 {
		t.Fatalf("an employee lists everyone's: %d", got.status)
	}
	if got := r.hr.get("/api/leave/requests?status=pending&type=vacation,care&sort=days&dir=desc&pageSize=3"); got.status != 200 || len(items(got)) != 3 {
		t.Fatalf("hr list: %d %s", got.status, got.raw)
	}
	if got := r.hr.get("/api/leave/requests?type=nope"); got.status != 422 || fieldOf(got, "type") == "" {
		t.Fatalf("unknown type: %d", got.status)
	}
	// Edit: the version is checked and the facts are checked again.
	edit := map[string]any{"type": "vacation", "startDate": "2027-03-01", "endDate": "2027-03-03", "version": 1}
	got := r.employee.write("PUT", one, edit)
	if got.status != 200 || int(got.body["amountC"].(float64)) != 300 || int(got.body["version"].(float64)) != 2 {
		t.Fatalf("edit: %d %s", got.status, got.raw)
	}
	stale := r.employee.write("PUT", one, edit)
	if stale.status != 409 || stale.body["code"] != "conflict" || stale.body["current"] == nil {
		t.Fatalf("stale edit: %d %s", stale.status, stale.raw)
	}
	if bad := r.manager.write("PUT", one, map[string]any{"type": "vacation", "startDate": "2027-03-01", "endDate": "2027-03-02", "version": 2}); bad.status != 403 {
		t.Fatalf("a manager edited a report's request: %d", bad.status)
	}
	if h := r.hr.get("/api/holidays?country=NO&year=2027"); h.status != 200 || len(items(h)) < 8 {
		t.Fatalf("holidays: %d %s", h.status, h.raw)
	}
	if ty := r.employee.get("/api/leave/types"); ty.status != 200 || len(items(ty)) != 5 {
		t.Fatalf("types: %d %s", ty.status, ty.raw)
	}
	if lg := r.employee.get("/api/leave/ledger?year=2026"); lg.status != 200 || len(items(lg)) < 2 {
		t.Fatalf("ledger: %d %s", lg.status, lg.raw)
	}
	if lg := r.employee.get("/api/leave/ledger?year=2026&employee=21"); lg.status != 403 {
		t.Fatalf("someone else's ledger: %d", lg.status)
	}
	if b := r.manager.get("/api/employees/20/leave-balances?year=2026"); b.status != 200 {
		t.Fatalf("a manager reads a report's balances: %d", b.status)
	}
	if b := r.employee.get("/api/employees/21/leave-balances"); b.status != 403 {
		t.Fatalf("an employee reads the manager's balances: %d", b.status)
	}
}

func TestLeaveWorksWithoutDemoSeed(t *testing.T) {
	db, err := openDB(filepath.Join(t.TempDir(), "p.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if n := count(db, `SELECT COUNT(*) FROM leave_types`); n != 5 {
		t.Fatalf("%d leave types", n)
	}
	if n := count(db, `SELECT COUNT(*) FROM leave_policies`); n != 20 {
		t.Fatalf("%d policies, want 5 types in 4 countries", n)
	}
	p, err := policyFor(db, "vacation", "GB")
	if err != nil || p.Method != "monthly" || p.CarryExpiry != "03-31" {
		t.Fatalf("GB vacation: %+v %v", p, err)
	}
	if p, err = policyFor(db, "sick", "XX"); err != nil || p.Country != "NO" || p.SelfcertMaxDays != 3 {
		t.Fatalf("an unknown country follows Norway: %+v %v", p, err)
	}
}
