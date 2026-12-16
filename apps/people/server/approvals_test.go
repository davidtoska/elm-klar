package main

import (
	"fmt"
	"testing"
)

// Tests of S9b: the approval chain, decisions, revoking, bulk decisions, comments,
// delegations, escalation and the absence calendar. Today is 2026-12-01 (a Tuesday);
// the demo people are Maja 20 (employee), Henrik 21 (manager), Astrid 22 (director)
// and Kari 23 (hr).

const (
	majaID, henrikID, astridID, kariID = 20, 21, 22, 23
	fiveDays                           = "2027-01-11"
	fiveDaysEnd                        = "2027-01-15"
)

func adminClient(t *testing.T, r roles) *client {
	return signIn(t, r.employee.base, "admin@people.example", "people-admin-1")
}

func idOf(r reply) int64 {
	if r.body == nil || r.body["id"] == nil {
		return 0
	}
	return int64(r.body["id"].(float64))
}

// requestAs makes a request and fails the test when it is refused.
func requestAs(t *testing.T, c *client, typ, from, to string, extra map[string]any) int64 {
	t.Helper()
	body := requestBody(typ, from, to)
	for k, v := range extra {
		body[k] = v
	}
	got := c.write("POST", "/api/leave/requests", body)
	if got.status != 201 {
		t.Fatalf("request %s %s to %s: %d %s", typ, from, to, got.status, got.raw)
	}
	return idOf(got)
}

func detailOf(t *testing.T, c *client, id int64) map[string]any {
	t.Helper()
	got := c.get(fmt.Sprintf("/api/leave/requests/%d", id))
	if got.status != 200 {
		t.Fatalf("detail %d: %d %s", id, got.status, got.raw)
	}
	return got.body
}

func stepsOf(d map[string]any) []map[string]any {
	var out []map[string]any
	for _, s := range d["steps"].([]any) {
		out = append(out, s.(map[string]any))
	}
	return out
}

func approversOf(step map[string]any) []map[string]any {
	var out []map[string]any
	for _, a := range step["approvers"].([]any) {
		out = append(out, a.(map[string]any))
	}
	return out
}

func statusOf(d map[string]any) string { return d["request"].(map[string]any)["status"].(string) }

func hasApprover(step map[string]any, id int64) bool {
	for _, a := range approversOf(step) {
		if int64(a["employeeId"].(float64)) == id {
			return true
		}
	}
	return false
}

func decide(c *client, id int64, approve bool, comment string) reply {
	return c.write("POST", fmt.Sprintf("/api/leave/requests/%d/decision", id), map[string]any{"approve": approve, "comment": comment})
}

func majaSetup(t *testing.T) (*Server, roles) {
	s, r := setup(t)
	resetEmployee(t, s, majaID, "NO", "12345", "1985-05-05")
	return s, r
}

func TestChainManagerThenHr(t *testing.T) {
	_, r := majaSetup(t)
	id := requestAs(t, r.employee, "vacation", "2027-02-01", "2027-02-16", nil) // 12 working days
	steps := stepsOf(detailOf(t, r.employee, id))
	if len(steps) != 2 || steps[0]["label"] != "Manager" || steps[1]["label"] != "HR" {
		t.Fatalf("steps: %v", steps)
	}
	if !hasApprover(steps[0], henrikID) || !hasApprover(steps[1], kariID) {
		t.Fatalf("approvers: %v", steps)
	}
	if steps[0]["status"] != "inProgress" || steps[1]["status"] != "waiting" {
		t.Fatalf("status: %v / %v", steps[0]["status"], steps[1]["status"])
	}
	if got := decide(r.manager, id, true, ""); got.status != 200 {
		t.Fatalf("manager: %d %s", got.status, got.raw)
	}
	d := detailOf(t, r.employee, id)
	if statusOf(d) != "pending" || stepsOf(d)[1]["status"] != "inProgress" {
		t.Fatalf("after the first step: %v", d)
	}
	if got := decide(r.hr, id, true, ""); got.status != 200 {
		t.Fatalf("hr: %d %s", got.status, got.raw)
	}
	if statusOf(detailOf(t, r.employee, id)) != "approved" {
		t.Fatal("both steps approved should approve the request")
	}
	// A short request has the manager step only.
	short := requestAs(t, r.employee, "vacation", "2027-03-01", "2027-03-02", nil)
	if n := len(stepsOf(detailOf(t, r.employee, short))); n != 1 {
		t.Fatalf("a short request has %d steps", n)
	}
}

func TestRequesterIsNeverApprover(t *testing.T) {
	s, r := setup(t)
	resetEmployee(t, s, kariID, "NO", "12345", "1985-05-05")
	id := requestAs(t, r.hr, "vacation", "2027-02-01", "2027-02-16", nil) // 12 days: an HR step
	steps := stepsOf(detailOf(t, r.hr, id))
	if len(steps) != 2 || steps[1]["label"] != "HR" {
		t.Fatalf("steps: %v", steps)
	}
	for _, st := range steps {
		if hasApprover(st, kariID) {
			t.Fatalf("the requester is named as an approver: %v", st)
		}
	}
	if n := len(approversOf(steps[1])); n != 0 {
		t.Fatalf("the HR step names %d people, the fallback is the requester", n)
	}
	admin := adminClient(t, r)
	if got := decide(r.hr, id, true, ""); got.status != 403 || got.body["code"] != "ownRequest" {
		t.Fatalf("own request: %d %s", got.status, got.raw)
	}
	for _, step := range []int{0, 1} {
		if got := decide(admin, id, true, ""); got.status != 200 {
			t.Fatalf("admin decides step %d: %d %s", step+1, got.status, got.raw)
		}
	}
	d := detailOf(t, admin, id)
	if statusOf(d) != "approved" {
		t.Fatalf("status %s", statusOf(d))
	}
	if !hasApprover(stepsOf(d)[1], myEmployeeID(t, admin)) {
		t.Fatal("the override decision is a row of the step")
	}
}

func TestOwnRequestCannotBeApproved(t *testing.T) {
	s, r := setup(t)
	resetEmployee(t, s, henrikID, "NO", "12345", "1980-01-01")
	id := requestAs(t, r.manager, "vacation", fiveDays, fiveDaysEnd, nil)
	if got := decide(r.manager, id, true, ""); got.status != 403 || got.body["code"] != "ownRequest" {
		t.Fatalf("%d %s", got.status, got.raw)
	}
	for _, st := range stepsOf(detailOf(t, r.manager, id)) {
		if hasApprover(st, henrikID) {
			t.Fatalf("the manager approves their own request: %v", st)
		}
	}
}

func TestEmptyManagerStepClimbs(t *testing.T) {
	s, r := majaSetup(t)
	if _, err := s.db.Exec(`UPDATE employees SET status='terminated' WHERE id=?`, henrikID); err != nil {
		t.Fatal(err)
	}
	id := requestAs(t, r.employee, "vacation", fiveDays, fiveDaysEnd, nil)
	steps := stepsOf(detailOf(t, r.employee, id))
	if len(steps) != 1 || !hasApprover(steps[0], astridID) || hasApprover(steps[0], henrikID) {
		t.Fatalf("the director should take the manager step: %v", steps)
	}
}

func TestCeoRequestHasHrStepOnly(t *testing.T) {
	s, r := setup(t)
	resetEmployee(t, s, 1, "NO", "12345", "1970-01-01")
	long := r.hr.write("POST", "/api/leave/requests", map[string]any{"employeeId": 1, "type": "vacation", "startDate": "2027-02-01", "endDate": "2027-02-16", "reason": "Planned"})
	if long.status != 201 {
		t.Fatalf("%d %s", long.status, long.raw)
	}
	steps := stepsOf(detailOf(t, r.hr, idOf(long)))
	if len(steps) != 1 || steps[0]["label"] != "HR" {
		t.Fatalf("the CEO's long request: %v", steps)
	}
	short := r.hr.write("POST", "/api/leave/requests", map[string]any{"employeeId": 1, "type": "vacation", "startDate": "2027-03-01", "endDate": "2027-03-02", "reason": "Planned"})
	if short.status != 201 || short.body["status"] != "approved" {
		t.Fatalf("with nobody to ask a short request is approved when made: %d %s", short.status, short.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_ledger WHERE request_id=? AND kind='taken'`, idOf(short)); n != 1 {
		t.Fatalf("taken rows: %d", n)
	}
}

func TestDeputyMayDecide(t *testing.T) {
	_, r := majaSetup(t)
	made := r.manager.write("POST", "/api/delegations", map[string]any{"delegateId": kariID, "fromDate": "2026-11-30", "toDate": "2026-12-10"})
	if made.status != 201 || made.body["active"] != true {
		t.Fatalf("delegation: %d %s", made.status, made.raw)
	}
	id := requestAs(t, r.employee, "vacation", fiveDays, fiveDaysEnd, nil)
	step := stepsOf(detailOf(t, r.employee, id))[0]
	var deputy map[string]any
	for _, a := range approversOf(step) {
		if int64(a["employeeId"].(float64)) == kariID {
			deputy = a
		}
	}
	if deputy == nil || deputy["actingFor"] != float64(henrikID) {
		t.Fatalf("the deputy should sit beside the manager: %v", step)
	}
	if got := decide(r.hr, id, true, "Covering for Henrik"); got.status != 200 {
		t.Fatalf("deputy: %d %s", got.status, got.raw)
	}
	if statusOf(detailOf(t, r.employee, id)) != "approved" {
		t.Fatal("the deputy's approval should approve the request")
	}
	// The deputy must lead a team or hold leave.override; nobody is their own deputy.
	if got := r.manager.write("POST", "/api/delegations", map[string]any{"delegateId": henrikID, "fromDate": "2026-12-01", "toDate": "2026-12-02"}); got.status != 422 || fieldOf(got, "delegateId") == "" {
		t.Fatalf("own deputy: %d %s", got.status, got.raw)
	}
	if got := r.manager.write("POST", "/api/delegations", map[string]any{"delegateId": majaID, "fromDate": "2026-12-01", "toDate": "2026-12-02"}); got.status != 422 {
		t.Fatalf("a deputy with no team: %d %s", got.status, got.raw)
	}
	if got := r.manager.write("POST", "/api/delegations", map[string]any{"delegateId": kariID, "fromDate": "2026-12-05", "toDate": "2026-12-02"}); got.status != 422 || fieldOf(got, "toDate") == "" {
		t.Fatalf("dates in order: %d %s", got.status, got.raw)
	}
	if got := r.manager.write("DELETE", fmt.Sprintf("/api/delegations/%d", idOf(made)), nil); got.status != 204 {
		t.Fatalf("delete: %d %s", got.status, got.raw)
	}
	if got := r.employee.write("DELETE", fmt.Sprintf("/api/delegations/%d", idOf(made)), nil); got.status != 404 {
		t.Fatalf("a deleted deputy: %d", got.status)
	}
}

// TestQuorumMatchesApprovalFlowDoc follows ai/modules/Klar.ApprovalFlow.md:
//
//	"with `all` every approver approved, with `any` at least one did"
//	"It fails when it can no longer be met: with `all` as soon as one approver rejected,
//	 with `any` when all of them did"
//	"A rejection in an `all` step wins over approvals; an approval in an `any` step wins
//	 over rejections."
//	"The first step that failed is rejected and the steps after it are skipped"
//	"a flow without steps requires nothing and counts as approved"
func TestQuorumMatchesApprovalFlowDoc(t *testing.T) {
	row := func(decision string) approverRow { return approverRow{Decision: decision} }
	cases := []struct {
		name, quorum string
		rows         []approverRow
		want         string
	}{
		{"any: one approval is enough", "any", []approverRow{row("approved"), row("pending")}, "approved"},
		{"any: an approval wins over a rejection", "any", []approverRow{row("rejected"), row("approved")}, "approved"},
		{"any: one rejection leaves it open", "any", []approverRow{row("rejected"), row("pending")}, "open"},
		{"any: all rejected fails", "any", []approverRow{row("rejected"), row("rejected")}, "rejected"},
		{"all: needs everyone", "all", []approverRow{row("approved"), row("pending")}, "open"},
		{"all: everyone approved", "all", []approverRow{row("approved"), row("approved")}, "approved"},
		{"all: one rejection wins", "all", []approverRow{row("approved"), row("rejected")}, "rejected"},
		{"nobody asked yet", "any", nil, "open"},
		{"an override approves a step nobody was named on", "any", []approverRow{{Decision: "approved", Override: true}}, "approved"},
		{"an override rejects whatever the others did", "all", []approverRow{row("approved"), {Decision: "rejected", Override: true}}, "rejected"},
	}
	for _, c := range cases {
		st := approvalStep{Quorum: c.quorum, Approvers: c.rows}
		if got := st.outcome(); got != c.want {
			t.Errorf("%s: %s, want %s", c.name, got, c.want)
		}
	}
	step := func(rows ...approverRow) approvalStep { return approvalStep{Quorum: "any", Approvers: rows} }
	steps := []approvalStep{step(row("approved")), step(row("rejected")), step(row("pending"))}
	if overall, cur := flowStatus(steps); overall != "rejected" || cur != -1 || steps[0].Status != "approved" || steps[1].Status != "rejected" || steps[2].Status != "skipped" {
		t.Errorf("rejected flow: %s %d %v", overall, cur, steps)
	}
	steps = []approvalStep{step(row("approved")), step(row("pending")), step(row("pending"))}
	if overall, cur := flowStatus(steps); overall != "pending" || cur != 1 || steps[1].Status != "inProgress" || steps[2].Status != "waiting" {
		t.Errorf("in progress: %s %d %v", overall, cur, steps)
	}
	if overall, cur := flowStatus(nil); overall != "approved" || cur != -1 {
		t.Errorf("no steps: %s %d", overall, cur)
	}
}

func TestOverdueStepEscalates(t *testing.T) {
	s, r := majaSetup(t)
	id := requestAs(t, r.employee, "vacation", fiveDays, fiveDaysEnd, nil)
	if n := count(s.db, `SELECT COUNT(*) FROM approval_approvers WHERE escalated=1 AND step_id IN (SELECT id FROM approval_steps WHERE subject_id=?)`, id); n != 0 {
		t.Fatal("a new request is not escalated")
	}
	atDate(s, "2026-12-10") // five working days after 1 December have passed
	t.Cleanup(func() { atDate(s, "2026-12-01") })
	director := signIn(t, r.employee.base, "director@people.example", "people-director-1")
	step := stepsOf(detailOf(t, director, id))[0]
	var escalated map[string]any
	for _, a := range approversOf(step) {
		if a["escalated"] == true {
			escalated = a
		}
	}
	if escalated == nil || escalated["employeeId"] != float64(astridID) {
		t.Fatalf("the manager's manager should be added: %v", step)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM notifications WHERE employee_id=? AND kind='leave.escalated' AND entity_id=?`, astridID, id); n != 1 {
		t.Fatalf("notifications: %d", n)
	}
	if got := decide(director, id, true, ""); got.status != 200 || statusOf(detailOf(t, director, id)) != "approved" {
		t.Fatalf("the escalated approver decides: %d %s", got.status, got.raw)
	}
	atDate(s, "2026-12-11")
	director = signIn(t, r.employee.base, "director@people.example", "people-director-1")
	if n := count(s.db, `SELECT COUNT(*) FROM approval_approvers WHERE escalated=1 AND step_id IN (SELECT id FROM approval_steps WHERE subject_id=?)`, id); n != 1 {
		t.Fatalf("escalating twice added %d rows", n)
	}
}

func TestOverrideActsFor(t *testing.T) {
	_, r := majaSetup(t)
	id := requestAs(t, r.employee, "vacation", fiveDays, fiveDaysEnd, nil)
	if got := r.hr.write("POST", fmt.Sprintf("/api/leave/requests/%d/decision", id), map[string]any{"approve": false, "comment": ""}); got.status != 422 || fieldOf(got, "comment") == "" {
		t.Fatalf("a rejection needs a reason: %d %s", got.status, got.raw)
	}
	if got := decide(r.hr, id, false, "Not now"); got.status != 200 {
		t.Fatalf("override: %d %s", got.status, got.raw)
	}
	d := detailOf(t, r.employee, id)
	row := approversOf(stepsOf(d)[0])
	last := row[len(row)-1]
	if statusOf(d) != "rejected" || last["override"] != true || last["actingFor"] != float64(henrikID) {
		t.Fatalf("an override acts for the pending approver: %v", d)
	}
}

func TestEditResetsApprovals(t *testing.T) {
	_, r := majaSetup(t)
	made := r.employee.write("POST", "/api/leave/requests", requestBody("vacation", "2027-02-01", "2027-02-16"))
	id := idOf(made)
	if got := decide(r.manager, id, true, ""); got.status != 200 {
		t.Fatalf("%d %s", got.status, got.raw)
	}
	body := requestBody("vacation", "2027-02-01", "2027-02-03")
	body["version"] = made.body["version"]
	cur := detailOf(t, r.employee, id)["request"].(map[string]any)
	body["version"] = cur["version"]
	if got := r.employee.write("PUT", fmt.Sprintf("/api/leave/requests/%d", id), body); got.status != 200 {
		t.Fatalf("edit: %d %s", got.status, got.raw)
	}
	steps := stepsOf(detailOf(t, r.employee, id))
	if len(steps) != 1 {
		t.Fatalf("a shorter request has one step: %v", steps)
	}
	for _, a := range approversOf(steps[0]) {
		if a["decision"] != "pending" {
			t.Fatalf("the earlier approval should be gone: %v", a)
		}
	}
}

func TestDecisionOnNonPendingIs409(t *testing.T) {
	_, r := majaSetup(t)
	id := requestAs(t, r.employee, "vacation", fiveDays, fiveDaysEnd, nil)
	if got := decide(r.manager, id, true, ""); got.status != 200 {
		t.Fatalf("%d %s", got.status, got.raw)
	}
	if got := decide(r.manager, id, true, ""); got.status != 409 || got.body["code"] != "notPending" {
		t.Fatalf("a second decision: %d %s", got.status, got.raw)
	}
	// A stranger may not know the request exists.
	nh := signIn(t, r.employee.base, "newhire@people.example", "people-newhire-1")
	if got := nh.write("POST", fmt.Sprintf("/api/leave/requests/%d/decision", id), map[string]any{"approve": true}); got.status != 403 {
		t.Fatalf("an employee has no leave.approve: %d", got.status)
	}
}

func takenSum(s *Server, id int64) int {
	return count(s.db, `SELECT COALESCE(SUM(amount_c),0) FROM leave_ledger WHERE request_id=? AND kind IN ('taken','reversal')`, id)
}

func TestApproveWritesTaken(t *testing.T) {
	s, r := majaSetup(t)
	id := requestAs(t, r.employee, "vacation", fiveDays, fiveDaysEnd, nil)
	if takenSum(s, id) != 0 {
		t.Fatal("a pending request has no ledger rows")
	}
	if got := decide(r.manager, id, true, "Enjoy"); got.status != 200 {
		t.Fatalf("%d %s", got.status, got.raw)
	}
	if takenSum(s, id) != -500 || count(s.db, `SELECT COUNT(*) FROM leave_days WHERE request_id=?`, id) != 5 {
		t.Fatalf("approval posts 5 days: ledger %d", takenSum(s, id))
	}
	if n := count(s.db, `SELECT COUNT(*) FROM notifications WHERE employee_id=? AND kind='leave.approved' AND entity_id=?`, majaID, id); n != 1 {
		t.Fatalf("the requester is told: %d", n)
	}
}

func TestRevokeOwnDecision(t *testing.T) {
	s, r := majaSetup(t)
	id := requestAs(t, r.employee, "vacation", fiveDays, fiveDaysEnd, nil)
	if got := r.manager.write("POST", fmt.Sprintf("/api/leave/requests/%d/decision/revoke", id), nil); got.status != 409 || got.body["code"] != "nothingToRevoke" {
		t.Fatalf("nothing to take back: %d %s", got.status, got.raw)
	}
	decide(r.manager, id, true, "")
	if got := r.hr.write("POST", fmt.Sprintf("/api/leave/requests/%d/decision/revoke", id), nil); got.status != 409 {
		t.Fatalf("another person's decision: %d", got.status)
	}
	got := r.manager.write("POST", fmt.Sprintf("/api/leave/requests/%d/decision/revoke", id), nil)
	if got.status != 200 || statusOf(got.body) != "pending" {
		t.Fatalf("revoke: %d %s", got.status, got.raw)
	}
	if takenSum(s, id) != 0 || count(s.db, `SELECT COUNT(*) FROM leave_days WHERE request_id=?`, id) != 0 {
		t.Fatalf("the days came back: ledger %d", takenSum(s, id))
	}
	if got := decide(r.manager, id, true, ""); got.status != 200 || takenSum(s, id) != -500 {
		t.Fatalf("approving again: %d, ledger %d", got.status, takenSum(s, id))
	}
}

func TestRevokeAfterNextStepIs409(t *testing.T) {
	_, r := majaSetup(t)
	id := requestAs(t, r.employee, "vacation", "2027-02-01", "2027-02-16", nil)
	decide(r.manager, id, true, "")
	decide(r.hr, id, true, "")
	got := r.manager.write("POST", fmt.Sprintf("/api/leave/requests/%d/decision/revoke", id), nil)
	if got.status != 409 || got.body["code"] != "tooLateToRevoke" {
		t.Fatalf("%d %s", got.status, got.raw)
	}
	if got := r.hr.write("POST", fmt.Sprintf("/api/leave/requests/%d/decision/revoke", id), nil); got.status != 200 {
		t.Fatalf("the last decider may revoke: %d %s", got.status, got.raw)
	}
}

func TestBulkDecisionPerRow(t *testing.T) {
	_, r := majaSetup(t)
	a := requestAs(t, r.employee, "vacation", "2027-01-11", "2027-01-12", nil)
	b := requestAs(t, r.employee, "vacation", "2027-01-18", "2027-01-19", nil)
	got := r.manager.write("POST", "/api/leave/requests/bulk/decision", map[string]any{"ids": []int64{a, 999999, b}, "approve": true})
	if got.status != 200 || got.body["decided"] != float64(2) || got.body["failed"] != float64(1) {
		t.Fatalf("%d %s", got.status, got.raw)
	}
	rows := got.body["results"].([]any)
	second := rows[1].(map[string]any)
	if second["ok"] != false || second["code"] != "notFound" {
		t.Fatalf("the unknown row: %v", second)
	}
	again := r.manager.write("POST", "/api/leave/requests/bulk/decision", map[string]any{"ids": []int64{a}, "approve": true})
	if first := again.body["results"].([]any)[0].(map[string]any); first["code"] != "notPending" {
		t.Fatalf("a decided row: %v", first)
	}
	if got := r.manager.write("POST", "/api/leave/requests/bulk/decision", map[string]any{"ids": []int64{}, "approve": true}); got.status != 422 {
		t.Fatalf("no ids: %d", got.status)
	}
}

// "Select all N matching": the server applies the query itself, minus the exceptions.
func TestBulkDecisionMatching(t *testing.T) {
	_, r := majaSetup(t)
	a := requestAs(t, r.employee, "vacation", "2027-01-11", "2027-01-12", nil)
	b := requestAs(t, r.employee, "vacation", "2027-01-18", "2027-01-19", nil)
	c := requestAs(t, r.employee, "vacation", "2027-01-25", "2027-01-26", nil)
	path := "/api/leave/requests/bulk/decision"
	query := "status=pending&waitingFor=me&sort=created&dir=asc"
	both := r.manager.write("POST", path, map[string]any{"ids": []int64{a}, "matching": map[string]any{"query": query, "except": []int64{}}, "approve": true})
	if both.status != 422 {
		t.Fatalf("ids and matching together: %d %s", both.status, both.raw)
	}
	got := r.manager.write("POST", path, map[string]any{"matching": map[string]any{"query": query, "except": []int64{b}}, "approve": true})
	if got.status != 200 || got.body["decided"] != float64(2) || got.body["failed"] != float64(0) {
		t.Fatalf("%d %s", got.status, got.raw)
	}
	detail := r.employee.get(fmt.Sprintf("/api/leave/requests/%d", b))
	if st := detail.body["request"].(map[string]any)["status"]; st != "pending" {
		t.Fatalf("the exception was decided: %v", st)
	}
	for _, id := range []int64{a, c} {
		if st := r.employee.get(fmt.Sprintf("/api/leave/requests/%d", id)).body["request"].(map[string]any)["status"]; st == "pending" && id == a {
			t.Fatalf("a matching row was left: %v", st)
		}
	}
	if bad := r.manager.write("POST", path, map[string]any{"matching": map[string]any{"query": "status=nope", "except": []int64{}}, "approve": true}); bad.status != 422 {
		t.Fatalf("a bad filter: %d %s", bad.status, bad.raw)
	}
}

func TestCommentNotifies(t *testing.T) {
	s, r := majaSetup(t)
	id := requestAs(t, r.employee, "vacation", fiveDays, fiveDaysEnd, nil)
	path := fmt.Sprintf("/api/leave/requests/%d/comments", id)
	got := r.manager.write("POST", path, map[string]any{"body": "Can you move it a week?"})
	if got.status != 201 || got.body["authorName"] == "" {
		t.Fatalf("comment: %d %s", got.status, got.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM notifications WHERE employee_id=? AND kind='leave.comment' AND entity_id=?`, majaID, id); n != 1 {
		t.Fatalf("the requester is told: %d", n)
	}
	d := detailOf(t, r.employee, id)
	if statusOf(d) != "pending" || d["questionAsked"] != true || len(d["comments"].([]any)) != 1 {
		t.Fatalf("a question keeps the request pending: %v", d)
	}
	if got := r.employee.write("POST", path, map[string]any{"body": "Yes, I will."}); got.status != 201 {
		t.Fatalf("reply: %d %s", got.status, got.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM notifications WHERE employee_id=? AND kind='leave.comment' AND entity_id=?`, henrikID, id); n != 1 {
		t.Fatalf("the approver is told: %d", n)
	}
	if detailOf(t, r.employee, id)["questionAsked"] != false {
		t.Fatal("the question is answered")
	}
	if got := r.manager.write("POST", path, map[string]any{"body": "  "}); got.status != 422 || fieldOf(got, "body") == "" {
		t.Fatalf("empty: %d", got.status)
	}
	nh := signIn(t, r.employee.base, "newhire@people.example", "people-newhire-1")
	if got := nh.write("POST", path, map[string]any{"body": "Hello"}); got.status != 404 {
		t.Fatalf("a stranger: %d", got.status)
	}
}

func TestPrivateTypeHiddenInCalendar(t *testing.T) {
	s, r := majaSetup(t)
	var peer int64
	if err := s.db.QueryRow(`SELECT id FROM employees WHERE manager_id=? AND id<>? AND status='active' ORDER BY id LIMIT 1`, henrikID, majaID).Scan(&peer); err != nil {
		t.Fatal(err)
	}
	if _, err := s.db.Exec(`INSERT INTO leave_requests(employee_id,kind,start_date,end_date,days,status,created_at,amount_c,updated_at) VALUES(?,'sick','2026-12-02','2026-12-03',2,'approved','2026-12-01T08:00:00Z',200,'2026-12-01T08:00:00Z')`, peer); err != nil {
		t.Fatal(err)
	}
	mine := requestAs(t, r.employee, "sick", "2026-12-02", "2026-12-02", nil)
	find := func(c *client, who int64) map[string]any {
		got := c.get("/api/leave/calendar?from=2026-12-01&to=2026-12-31&scope=team")
		if got.status != 200 {
			t.Fatalf("calendar: %d %s", got.status, got.raw)
		}
		for _, a := range got.body["absences"].([]any) {
			if int64(a.(map[string]any)["employeeId"].(float64)) == who {
				return a.(map[string]any)
			}
		}
		t.Fatalf("no absence of %d: %s", who, got.raw)
		return nil
	}
	if a := find(r.employee, peer); a["type"] != "" || a["private"] != true || a["requestId"] != float64(0) {
		t.Fatalf("a peer sees only that the person is away: %v", a)
	}
	if a := find(r.employee, majaID); a["type"] != "sick" || a["requestId"] != float64(mine) {
		t.Fatalf("one's own sick leave shows its type: %v", a)
	}
	if a := find(r.manager, peer); a["type"] != "sick" || a["requestId"] == float64(0) {
		t.Fatalf("the manager sees the type: %v", a)
	}
}

func TestCalendarCaps(t *testing.T) {
	s, r := majaSetup(t)
	if got := r.employee.get("/api/leave/calendar?from=2026-12-01&to=2026-12-31&scope=department"); got.status != 200 || got.body["holidays"] == nil {
		t.Fatalf("department: %d %s", got.status, got.raw)
	}
	if got := r.employee.get("/api/leave/calendar?from=2026-12-01&to=2027-02-20&scope=team"); got.status != 422 || fieldOf(got, "to") == "" {
		t.Fatalf("over 62 days: %d %s", got.status, got.raw)
	}
	if got := r.employee.get("/api/leave/calendar?scope=all"); got.status != 403 {
		t.Fatalf("all needs leave.viewAll: %d", got.status)
	}
	if got := r.employee.get("/api/leave/calendar?scope=planet"); got.status != 422 {
		t.Fatalf("unknown scope: %d", got.status)
	}
	if _, err := s.db.Exec(`INSERT INTO employees(number,first_name,last_name,email,title,department_id,manager_id,status,location,employment_type,hire_date,updated_at,country)
		SELECT 'C'||id,first_name,last_name,'c'||id||'@example.test',title,department_id,manager_id,status,location,employment_type,hire_date,updated_at,country FROM employees WHERE status<>'terminated'`); err != nil {
		t.Fatal(err)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM employees WHERE status<>'terminated'`); n <= 60 {
		t.Fatalf("only %d people", n)
	}
	got := r.hr.get("/api/leave/calendar?from=2026-12-01&to=2026-12-31&scope=all")
	if got.status != 422 || fieldOf(got, "scope") == "" {
		t.Fatalf("more than 60 people: %d %s", got.status, got.raw)
	}
}

func TestSeedHasApprovalSteps(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	if n := count(s.db, `SELECT COUNT(*) FROM leave_requests r WHERE r.status='pending' AND NOT EXISTS (SELECT 1 FROM approval_steps s WHERE s.subject='leave' AND s.subject_id=r.id)`); n != 0 {
		t.Errorf("%d pending requests have no step", n)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM approval_steps s JOIN leave_requests r ON r.id=s.subject_id WHERE s.subject='leave' AND r.employee_id=? AND r.status='pending'`, majaID); n != 2 {
		t.Errorf("Maja's pending request has %d steps, want 2", n)
	}
	today := s.today()
	if n := count(s.db, `SELECT COUNT(*) FROM delegations WHERE from_date<=? AND to_date>=?`, today, today); n < 3 {
		t.Errorf("%d delegations hold today", n)
	}
	if count(s.db, `SELECT COUNT(*) FROM approval_approvers WHERE escalated=1`) == 0 {
		t.Error("no escalated step")
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_comments`); n != 6 {
		t.Errorf("%d comments", n)
	}
	if count(s.db, `SELECT COUNT(*) FROM approval_approvers WHERE acting_for IS NOT NULL AND decision='pending'`) == 0 {
		t.Error("no deputy on a pending step")
	}
}
