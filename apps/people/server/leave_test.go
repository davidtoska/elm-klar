package main

import (
	"fmt"
	"testing"
)

func TestLeaveApprovalFlow(t *testing.T) {
	s, r := setup(t)
	request := map[string]any{"kind": "annual", "startDate": "2027-03-01", "endDate": "2027-03-05", "reason": "Skiing"}
	made := r.employee.write("POST", "/api/leave-requests", request)
	if made.status != 201 || made.body["status"] != "pending" || int(made.body["days"].(float64)) != 5 {
		t.Fatalf("create leave: %d %v", made.status, made.body)
	}
	id := int64(made.body["id"].(float64))
	if overlap := r.employee.write("POST", "/api/leave-requests", map[string]any{"kind": "sick", "startDate": "2027-03-03", "endDate": "2027-03-03"}); overlap.status != 422 || fieldOf(overlap, "startDate") == "" {
		t.Fatalf("overlap: %d %v", overlap.status, overlap.body)
	}
	if bad := r.employee.write("POST", "/api/leave-requests", map[string]any{"kind": "annual", "startDate": "2027-05-05", "endDate": "2027-05-01"}); bad.status != 422 || fieldOf(bad, "endDate") == "" {
		t.Fatalf("end before start: %d", bad.status)
	}
	if weekend := r.employee.write("POST", "/api/leave-requests", map[string]any{"kind": "annual", "startDate": "2027-05-01", "endDate": "2027-05-02"}); weekend.status != 422 {
		t.Fatalf("weekend only: %d", weekend.status)
	}
	if long := r.employee.write("POST", "/api/leave-requests", map[string]any{"kind": "annual", "startDate": "2027-06-01", "endDate": "2027-08-31"}); long.status != 422 {
		t.Fatalf("more than the balance: %d %v", long.status, long.body)
	}
	if unpaid := r.employee.write("POST", "/api/leave-requests", map[string]any{"kind": "unpaid", "startDate": "2027-09-01", "endDate": "2027-09-02"}); fieldOf(unpaid, "reason") == "" {
		t.Fatal("unpaid leave needs a reason")
	}
	path := fmt.Sprintf("/api/leave-requests/%d/decision", id)
	if got := r.employee.write("POST", path, map[string]string{"decision": "approve"}); got.status != 403 {
		t.Fatalf("employee approved: %d", got.status)
	}
	if got := r.manager.write("POST", path, map[string]string{"decision": "reject"}); got.status != 422 || fieldOf(got, "comment") == "" {
		t.Fatalf("reject without a comment: %d %v", got.status, got.body)
	}
	approved := r.manager.write("POST", path, map[string]string{"decision": "approve", "comment": "Enjoy"})
	if approved.status != 200 || approved.body["status"] != "approved" || approved.body["decidedByName"] == "" {
		t.Fatalf("approve: %d %v", approved.status, approved.body)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_days WHERE request_id=?`, id); n != 5 {
		t.Fatalf("leave days written: %d", n)
	}
	if again := r.manager.write("POST", path, map[string]string{"decision": "approve"}); again.status != 409 {
		t.Fatalf("second decision: %d", again.status)
	}
	bal := r.employee.get("/api/leave-balance?year=2027")
	if int(bal.body["used"].(float64)) != 5 || int(bal.body["remaining"].(float64)) != 20 {
		t.Fatalf("balance: %v", bal.body)
	}
	cal := r.manager.get("/api/leave-calendar?month=2027-03")
	if len(items(cal)) < 1 {
		t.Fatalf("team calendar misses the approved leave: %v", cal.body)
	}
	if got := r.employee.get("/api/leave-calendar?month=2027-03"); got.status != 200 || len(items(got)) > 3 {
		t.Fatalf("an employee sees only own absences on the calendar: %d", got.status)
	}
	// Cancel releases the days.
	if got := r.employee.write("DELETE", fmt.Sprintf("/api/leave-requests/%d", id), nil); got.status != 204 {
		t.Fatalf("cancel: %d %v", got.status, got.body)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_days WHERE request_id=?`, id); n != 0 {
		t.Fatalf("days left after cancel: %d", n)
	}
	if got := r.employee.write("DELETE", fmt.Sprintf("/api/leave-requests/%d", id), nil); got.status != 409 {
		t.Fatalf("second cancel: %d", got.status)
	}
	// Scopes.
	mine := r.employee.get("/api/leave-requests?status=cancelled")
	if len(items(mine)) < 1 {
		t.Fatal("own list misses the cancelled request")
	}
	if got := r.employee.get("/api/leave-requests?scope=all"); got.status != 403 {
		t.Fatalf("employee scope all: %d", got.status)
	}
	if got := r.hr.get("/api/leave-requests?scope=all&pageSize=10&sort=days&dir=desc"); got.status != 200 || len(items(got)) != 10 {
		t.Fatalf("hr list: %d", got.status)
	}
	team := r.manager.get("/api/leave-requests?scope=team&pageSize=100")
	for _, l := range items(team) {
		if l["employeeId"].(float64) == float64(myEmployeeID(t, r.manager)) {
			t.Fatal("team scope includes the manager's own leave")
		}
	}
}

func TestApprovalQueueAndAuditOfDecision(t *testing.T) {
	_, r := setup(t)
	made := r.employee.write("POST", "/api/leave-requests", map[string]any{"kind": "study", "startDate": "2027-04-12", "endDate": "2027-04-13", "reason": "Course"})
	if made.status != 201 {
		t.Fatalf("create leave: %d %v", made.status, made.body)
	}
	id := made.body["id"].(float64)
	queue := r.manager.get("/api/leave-requests?scope=team&status=pending&kind=study&sort=startDate&dir=asc&pageSize=50")
	if queue.status != 200 {
		t.Fatalf("manager queue: %d %v", queue.status, queue.body)
	}
	found := false
	for _, l := range items(queue) {
		if l["status"] != "pending" || l["kind"] != "study" {
			t.Fatalf("queue filters ignored: %v", l)
		}
		if l["id"].(float64) == id {
			found = true
			if l["canDecide"] != true || l["employeeName"] == "" || l["departmentName"] == "" {
				t.Fatalf("queue row: %v", l)
			}
		}
	}
	if !found {
		t.Fatal("the new request is not in the manager's queue")
	}
	if got := r.employee.get("/api/leave-requests?scope=team&status=pending"); got.status != 403 {
		t.Fatalf("employee read the team queue: %d", got.status)
	}
	if got := r.manager.get("/api/leave-requests?scope=all&status=pending"); got.status != 403 {
		t.Fatalf("manager read the company queue: %d", got.status)
	}
	if got := r.hr.get("/api/leave-requests?scope=all&status=pending&pageSize=5"); got.status != 200 || len(items(got)) < 1 {
		t.Fatalf("hr queue: %d", got.status)
	}
	path := fmt.Sprintf("/api/leave-requests/%d/decision", int64(id))
	if got := r.manager.write("POST", path, map[string]string{"decision": "reject", "comment": "Not now"}); got.status != 200 || got.body["status"] != "rejected" {
		t.Fatalf("reject: %d %v", got.status, got.body)
	}
	log := r.hr.get("/api/audit?entity=leave&action=reject&sort=id&dir=desc")
	if log.status != 200 || len(items(log)) < 1 || items(log)[0]["entityId"].(float64) != id {
		t.Fatalf("audit of the rejection: %v", log.body)
	}
	gone := r.manager.get("/api/leave-requests?scope=team&status=pending&kind=study&pageSize=50")
	for _, l := range items(gone) {
		if l["id"].(float64) == id {
			t.Fatal("a decided request is still in the queue")
		}
	}
}
