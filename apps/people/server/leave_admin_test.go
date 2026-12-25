package main

import (
	"fmt"
	"testing"
)

func policyOf(t *testing.T, r roles, typ, country string) map[string]any {
	t.Helper()
	list := r.hr.get("/api/leave/policies")
	if list.status != 200 {
		t.Fatalf("policies: %d %s", list.status, list.raw)
	}
	for _, p := range items(list) {
		if p["type"] == typ && p["country"] == country {
			return p
		}
	}
	t.Fatalf("no policy %s %s", typ, country)
	return nil
}

func policyBody(p map[string]any, annual float64) map[string]any {
	return map[string]any{"annualC": annual, "extraFromAge": p["extraFromAge"], "extraC": p["extraC"], "carryCapC": p["carryCapC"], "carryExpiry": p["carryExpiry"],
		"halfDays": p["halfDays"], "minNoticeDays": p["minNoticeDays"], "maxDays": p["maxDays"], "negativeLimitC": p["negativeLimitC"], "version": p["version"]}
}

func TestPolicyBelowStatutoryWarns(t *testing.T) {
	_, r := setup(t)
	p := policyOf(t, r, "vacation", "NO")
	path := fmt.Sprintf("/api/leave/policies/%d", int(p["id"].(float64)))
	if got := r.employee.write("PUT", path, policyBody(p, 2500)); got.status != 403 {
		t.Fatalf("employee: %d", got.status)
	}
	bad := policyBody(p, 2500)
	bad["carryCapC"] = -100
	if got := r.hr.write("PUT", path, bad); got.status != 422 || fieldOf(got, "carryCapC") == "" {
		t.Fatalf("negative cap: %d %s", got.status, got.raw)
	}
	bad = policyBody(p, 2500)
	bad["carryExpiry"] = "13-45"
	if got := r.hr.write("PUT", path, bad); got.status != 422 || fieldOf(got, "carryExpiry") == "" {
		t.Fatalf("expiry: %d %s", got.status, got.raw)
	}
	below := int(p["statutoryMinC"].(float64)) - 100
	got := r.hr.write("PUT", path, policyBody(p, float64(below)))
	if got.status != 200 || len(got.body["warnings"].([]any)) != 1 {
		t.Fatalf("below the minimum: %d %s", got.status, got.raw)
	}
	if v := got.body["policy"].(map[string]any)["version"].(float64); v != p["version"].(float64)+1 {
		t.Fatalf("version %v", v)
	}
	// The old version is a conflict.
	if again := r.hr.write("PUT", path, policyBody(p, 2500)); again.status != 409 {
		t.Fatalf("stale: %d", again.status)
	}
	fresh := policyOf(t, r, "vacation", "NO")
	if ok := r.hr.write("PUT", path, policyBody(fresh, float64(below)+100)); ok.status != 200 || len(ok.body["warnings"].([]any)) != 0 {
		t.Fatalf("at the minimum: %d %s", ok.status, ok.raw)
	}
}

func TestBulkAdjustmentAllOrNothing(t *testing.T) {
	s, r := setup(t)
	before := count(s.db, `SELECT COUNT(*) FROM leave_ledger`)
	body := map[string]any{"ids": []int{10001, 10002, 10003}, "type": "vacation", "amountC": 100, "note": "Goodwill"}
	ids := []int64{}
	rows, err := s.db.Query(`SELECT id FROM employees WHERE status<>'terminated' ORDER BY id LIMIT 3`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var id int64
		_ = rows.Scan(&id)
		ids = append(ids, id)
	}
	rows.Close()
	body["ids"] = ids
	if got := r.employee.write("POST", "/api/leave/adjustments/bulk", body); got.status != 403 {
		t.Fatalf("employee: %d", got.status)
	}
	// One unknown person refuses all three.
	body["ids"] = append(append([]int64{}, ids...), 999999)
	if got := r.hr.write("POST", "/api/leave/adjustments/bulk", body); got.status != 404 {
		t.Fatalf("unknown: %d %s", got.status, got.raw)
	}
	body["note"] = ""
	body["ids"] = ids
	if got := r.hr.write("POST", "/api/leave/adjustments/bulk", body); got.status != 422 || fieldOf(got, "note") == "" {
		t.Fatalf("no note: %d %s", got.status, got.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_ledger`); n != before {
		t.Fatalf("a refused request wrote %d rows", n-before)
	}
	body["note"] = "Goodwill"
	got := r.hr.write("POST", "/api/leave/adjustments/bulk", body)
	if got.status != 200 || int(got.body["count"].(float64)) != 3 {
		t.Fatalf("bulk: %d %s", got.status, got.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_ledger`); n != before+3 {
		t.Fatalf("rows: %d", n-before)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='adjust.bulk' AND summary LIKE '%Goodwill%'`); n != 1 {
		t.Fatalf("audit rows: %d", n)
	}
	if csv := r.hr.get("/api/leave/balances/export.csv?year=2026"); csv.status != 200 || len(csv.raw) < 100 {
		t.Fatalf("csv: %d", csv.status)
	}
}

func TestNewHolidayReturnsDays(t *testing.T) {
	s, r := setup(t)
	var req, emp int64
	var day, country string
	err := s.db.QueryRow(`SELECT d.request_id,d.employee_id,d.day,e.country FROM leave_days d JOIN employees e ON e.id=d.employee_id
		JOIN leave_requests q ON q.id=d.request_id WHERE q.status='approved' AND d.type_code='vacation' ORDER BY d.day DESC LIMIT 1`).Scan(&req, &emp, &day, &country)
	if err != nil {
		t.Fatal(err)
	}
	reversals := count(s.db, `SELECT COUNT(*) FROM leave_ledger WHERE kind='reversal'`)
	if got := r.manager.write("POST", "/api/holidays", map[string]any{"country": country, "day": day, "nameEn": "Founders day"}); got.status != 403 {
		t.Fatalf("manager: %d", got.status)
	}
	got := r.hr.write("POST", "/api/holidays", map[string]any{"country": country, "day": day, "nameEn": "Founders day"})
	if got.status != 201 || got.body["requests"].(float64) < 1 || got.body["returnedC"].(float64) < 1 {
		t.Fatalf("add: %d %s", got.status, got.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_ledger WHERE kind='reversal'`); n <= reversals {
		t.Fatalf("no reversal rows: %d", n)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_days WHERE request_id=? AND day=? AND employee_id=?`, req, day, emp); n != 0 {
		t.Fatalf("the day is still taken")
	}
	if dup := r.hr.write("POST", "/api/holidays", map[string]any{"country": country, "day": day, "nameEn": "Again"}); dup.status != 422 || fieldOf(dup, "day") == "" {
		t.Fatalf("duplicate: %d", dup.status)
	}
	if del := r.hr.write("DELETE", fmt.Sprintf("/api/holidays/%s/%s", country, day), nil); del.status != 204 {
		t.Fatalf("delete: %d %s", del.status, del.raw)
	}
}

// TestAuditorReadsTheLedger: who may see all leave reads the ledger behind a balance, without
// the right to ask for leave; the adjustments stay with leave.manage.
func TestAuditorReadsTheLedger(t *testing.T) {
	_, r := setup(t)
	auditor := r.as("auditor")
	if got := auditor.get("/api/leave/ledger?employee=20"); got.status != 200 || len(items(got)) == 0 {
		t.Fatalf("the ledger: %d %s", got.status, got.raw)
	}
	if got := r.employee.get("/api/leave/ledger?employee=21"); got.status != 403 {
		t.Fatalf("someone else's ledger: %d", got.status)
	}
	for path, body := range map[string]any{
		"/api/leave/adjustments":      map[string]any{"employeeId": 20, "type": "vacation", "amountC": 100, "note": "x"},
		"/api/leave/adjustments/bulk": map[string]any{"employeeIds": []int{20}, "type": "vacation", "amountC": 100, "note": "x"},
	} {
		if got := auditor.write("POST", path, body); got.status != 403 {
			t.Errorf("%s: %d", path, got.status)
		}
	}
}
