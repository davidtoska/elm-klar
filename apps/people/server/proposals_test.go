package main

import (
	"fmt"
	"testing"
)

// Proposals (S27). Henrik (21) leads person 8, Astrid (22) is his manager, Kari (23) is HR
// and Erik (24) is Payroll.

func freeForProposal(t *testing.T, s *Server, id int64) *employeeRecord {
	t.Helper()
	if _, err := s.db.Exec(`UPDATE employees SET status='active',termination_date='' WHERE id IN (?,22,23,24)`, id); err != nil {
		t.Fatal(err)
	}
	e, err := loadEmployee(s.db, id)
	if err != nil {
		t.Fatal(err)
	}
	return e
}

func inboxHas(c *client, kind string, id any) bool {
	for _, x := range c.get("/api/inbox?pageSize=200").body["items"].([]any) {
		if i := x.(map[string]any); i["kind"] == kind && i["id"] == id {
			return true
		}
	}
	return false
}

func propose(t *testing.T, r roles, id int64, body map[string]any) map[string]any {
	t.Helper()
	got := r.manager.write("POST", fmt.Sprintf("/api/employees/%d/change-requests", id), body)
	if got.status != 201 {
		t.Fatalf("propose: %d %v", got.status, got.body)
	}
	return got.body
}

func TestManagerProposalRunsScheduleChangeOnApproval(t *testing.T) {
	s, r := setup(t)
	e := freeForProposal(t, s, 8)
	auditor, payroll := r.as("auditor"), r.as("payroll")
	body := map[string]any{"effectiveFrom": "2027-03-01", "reason": "promotion", "payReason": "promotion", "title": "Principal", "salaryMinor": e.SalaryMinor + 100_00, "outsideBand": true, "note": "Leads the team"}
	for name, c := range map[string]*client{"employee": r.employee, "auditor": auditor, "payroll": payroll} {
		if got := c.write("POST", "/api/employees/8/change-requests", body); got.status != 403 {
			t.Fatalf("%s may not propose: %d", name, got.status)
		}
	}
	if got := r.manager.write("POST", "/api/employees/22/change-requests", body); got.status != 403 {
		t.Fatalf("a manager may not propose for their own manager: %d", got.status)
	}
	// The preview names the currency of the proposed salary, and still not the pay in force.
	preview := r.manager.get("/api/employees/8/change-preview?effectiveFrom=2027-01-01&reason=promotion&payReason=promotion&salaryMinor=90000000")
	if preview.status != 200 || preview.body["currency"] != "GBP" || preview.body["pay"] != nil {
		t.Fatalf("preview: %d %s", preview.status, preview.raw)
	}
	p := propose(t, r, 8, body)
	path := fmt.Sprintf("/api/change-requests/%v", p["id"])
	// The proposer sees which side of the band, not the pay in force.
	if p["band"] != "inside" && p["band"] != "outside" {
		t.Fatalf("band: %v", p["band"])
	}
	for _, x := range p["diff"].([]any) {
		if d := x.(map[string]any); d["kind"] == "pay" && d["old"] != "" {
			t.Fatalf("the proposer sees the pay in force: %v", d)
		}
	}
	if got := r.manager.write("POST", "/api/employees/8/change-requests", body); got.status != 409 || got.body["code"] != "proposalPending" {
		t.Fatalf("a second proposal: %d %v", got.status, got.body)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM employment_records WHERE employee_id=8 AND effective_from='2027-03-01'`); n != 0 {
		t.Fatal("a proposal changes nothing")
	}
	for name, c := range map[string]*client{"employee": r.employee, "auditor": auditor, "payroll": payroll} {
		if got := c.get(path); got.status != 404 {
			t.Fatalf("%s must not find the proposal: %d", name, got.status)
		}
	}
	director, hr := r.as("director"), r.hr
	if got := hr.write("POST", path+"/decision", map[string]any{"approve": true}); got.status != 409 || got.body["code"] != "notYourTurn" {
		t.Fatalf("HR before the director: %d %v", got.status, got.body)
	}
	if got := r.manager.write("POST", path+"/decision", map[string]any{"approve": true}); got.status != 403 {
		t.Fatalf("the proposer decides: %d", got.status)
	}
	if !inboxHas(director, "change", p["id"]) || inboxHas(hr, "change", p["id"]) {
		t.Fatal("it waits for the director first")
	}
	if got := director.write("POST", path+"/decision", map[string]any{"approve": true}); got.status != 200 || got.body["status"] != "pending" {
		t.Fatalf("director: %d %v", got.status, got.body)
	}
	if inboxHas(director, "change", p["id"]) || !inboxHas(hr, "change", p["id"]) {
		t.Fatal("then it waits for HR")
	}
	if got := hr.write("POST", path+"/decision", map[string]any{"approve": true}); got.status != 200 || got.body["status"] != "approved" {
		t.Fatalf("hr: %d %v", got.status, got.body)
	}
	job := count(s.db, `SELECT COUNT(*) FROM employment_records WHERE employee_id=8 AND effective_from='2027-03-01' AND title='Principal' AND cancelled_at IS NULL`)
	pay := count(s.db, `SELECT COUNT(*) FROM compensation_records WHERE employee_id=8 AND effective_from='2027-03-01' AND salary_minor=? AND cancelled_at IS NULL`, e.SalaryMinor+100_00)
	if job != 1 || pay != 1 {
		t.Fatalf("scheduled: job %d pay %d", job, pay)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM `+allNotices+` WHERE employee_id=21 AND kind='proposal.approved'`); n != 1 {
		t.Fatalf("the proposer is told once: %d", n)
	}
}

func TestProposalRefusedLaterStaysPending(t *testing.T) {
	s, r := setup(t)
	freeForProposal(t, s, 8)
	p := propose(t, r, 8, map[string]any{"effectiveFrom": "2027-03-01", "reason": "promotion", "title": "Principal"})
	path := fmt.Sprintf("/api/change-requests/%v", p["id"])
	if got := r.as("director").write("POST", path+"/decision", map[string]any{"approve": true}); got.status != 200 {
		t.Fatalf("director: %d %v", got.status, got.body)
	}
	if got := r.hr.write("POST", "/api/employees/8/changes", map[string]any{"effectiveFrom": "2027-02-01", "reason": "transfer", "title": "Analyst"}); got.status != 201 {
		t.Fatalf("a direct change: %d %v", got.status, got.body)
	}
	if got := r.hr.get(path); got.body["problem"] == "" {
		t.Fatal("the approver is told that it cannot be applied now")
	}
	got := r.hr.write("POST", path+"/decision", map[string]any{"approve": true})
	if got.status != 409 || got.body["code"] != "changeAlreadyScheduled" {
		t.Fatalf("the last approval: %d %v", got.status, got.body)
	}
	after := r.hr.get(path)
	if after.body["status"] != "pending" || after.body["canDecide"] != true {
		t.Fatalf("it stays pending: %v", after.body)
	}
	if got := r.hr.write("POST", path+"/decision", map[string]any{"approve": false}); got.status != 422 {
		t.Fatalf("a rejection needs a reason: %d", got.status)
	}
	if got := r.hr.write("POST", path+"/decision", map[string]any{"approve": false, "comment": "Another change came first"}); got.status != 200 || got.body["status"] != "rejected" {
		t.Fatalf("reject: %d %v", got.status, got.body)
	}
	if got := r.manager.write("POST", path+"/cancel", nil); got.status != 409 {
		t.Fatalf("withdraw after the decision: %d", got.status)
	}
}

func TestBankChangeWaitsForPayroll(t *testing.T) {
	s, r := setup(t)
	e := freeForProposal(t, s, 20)
	auditor, payroll := r.as("auditor"), r.as("payroll")
	send := func(account string) reply {
		return r.employee.write("PUT", "/api/employees/20", map[string]any{"bankAccount": account, "phone": "+47 400 11 222", "version": r.employee.get("/api/employees/20").body["version"]})
	}
	first, second := bankAccount("18134009127"), bankAccount("18134009205")
	if got := send(first); got.status != 200 || got.body["bankAccount"] != e.BankAccount || got.body["phone"] != "+47 400 11 222" {
		t.Fatalf("the old account stays, the phone is saved: %d %v", got.status, got.body)
	}
	if got := send(second); got.status != 200 {
		t.Fatalf("a newer account: %d %v", got.status, got.body)
	}
	items := r.employee.get("/api/employees/20/change-requests").body["items"].([]any)
	if len(items) != 1 {
		t.Fatalf("one waits: %v", items)
	}
	id := items[0].(map[string]any)["id"]
	path := fmt.Sprintf("/api/change-requests/%v", id)
	if got := auditor.get(path); got.status != 404 {
		t.Fatalf("auditor: %d", got.status)
	}
	if n := len(auditor.get("/api/employees/20/change-requests").body["items"].([]any)); n != 0 {
		t.Fatalf("auditor sees %d", n)
	}
	if got := r.employee.write("POST", path+"/decision", map[string]any{"approve": true}); got.status != 403 {
		t.Fatalf("one's own account: %d", got.status)
	}
	if got := r.hr.write("POST", path+"/decision", map[string]any{"approve": true}); got.status != 403 {
		t.Fatalf("HR is not asked: %d", got.status)
	}
	if !inboxHas(payroll, "bank", id) {
		t.Fatal("Payroll has it in the Inbox")
	}
	if got := payroll.write("POST", path+"/decision", map[string]any{"approve": true}); got.status != 200 || got.body["status"] != "approved" {
		t.Fatalf("payroll: %d %v", got.status, got.body)
	}
	if got := r.employee.get("/api/employees/20").body["bankAccount"]; got != second {
		t.Fatalf("the account in force: %v", got)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM `+allNotices+` WHERE employee_id=20 AND kind='bank.approved'`); n != 1 {
		t.Fatalf("told once: %d", n)
	}
	// HR changes somebody else's account directly; one's own can be withdrawn while it waits.
	send(first)
	items = r.employee.get("/api/employees/20/change-requests").body["items"].([]any)
	if got := r.employee.write("POST", fmt.Sprintf("/api/change-requests/%v/cancel", items[0].(map[string]any)["id"]), nil); got.status != 200 || got.body["status"] != "cancelled" {
		t.Fatalf("withdraw: %d %v", got.status, got.body)
	}
	if got := r.hr.write("PUT", "/api/employees/20", map[string]any{"bankAccount": first, "version": r.hr.get("/api/employees/20").body["version"]}); got.status != 200 || got.body["bankAccount"] != first {
		t.Fatalf("HR: %d %v", got.status, got.body)
	}
}
