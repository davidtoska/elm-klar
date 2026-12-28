package main

import (
	"fmt"
	"strings"
	"testing"
)

// approverIDs are the people on the first step of a request.
func approverIDs(t *testing.T, c *client, id int64) []int64 {
	t.Helper()
	var out []int64
	for _, a := range approversOf(stepsOf(detailOf(t, c, id))[0]) {
		out = append(out, int64(a["employeeId"].(float64)))
	}
	return out
}

// TestDeputyGetsWaitingRequests: a deputy also answers what already waited when the period
// begins, today or later, and only while it lasts.
func TestDeputyGetsWaitingRequests(t *testing.T) {
	s, r := majaSetup(t)
	id := requestAs(t, r.employee, "vacation", fiveDays, fiveDaysEnd, nil)
	inInbox := func() bool {
		for _, it := range items(r.hr.get("/api/inbox?pageSize=200")) {
			if it["kind"] == "leave" && int64(it["id"].(float64)) == id {
				return true
			}
		}
		return false
	}
	if inInbox() {
		t.Fatal("not a deputy yet")
	}
	made := r.manager.write("POST", "/api/delegations", map[string]any{"delegateId": kariID, "fromDate": "2026-12-01", "toDate": "2026-12-03"})
	if made.status != 201 || !inInbox() {
		t.Fatalf("the waiting request must reach the deputy: %d %v", made.status, approverIDs(t, r.employee, id))
	}
	if n := count(s.db, `SELECT COUNT(*) FROM `+allNotices+` WHERE employee_id=? AND kind='leave.waiting' AND entity_id=?`, kariID, id); n != 1 {
		t.Fatalf("the deputy is told once, got %d", n)
	}
	if got := r.manager.write("DELETE", fmt.Sprintf("/api/delegations/%d", idOf(made)), nil); got.status != 204 || inInbox() {
		t.Fatalf("an ended deputy keeps no open seat: %d", got.status)
	}
	// A period that begins later: the first request of that day brings the seat, the day after the last one takes it.
	if got := r.manager.write("POST", "/api/delegations", map[string]any{"delegateId": kariID, "fromDate": "2026-12-02", "toDate": "2026-12-03"}); got.status != 201 || inInbox() {
		t.Fatalf("before the period: %d", got.status)
	}
	for _, day := range []struct {
		today string
		want  int
	}{{"2026-12-02", 2}, {"2026-12-03", 2}, {"2026-12-04", 1}} {
		if err := rollForward(s.db, day.today, s.stamp()); err != nil {
			t.Fatal(err)
		}
		if got := approverIDs(t, r.employee, id); len(got) != day.want {
			t.Errorf("%s: approvers %v, want %d", day.today, got, day.want)
		}
	}
	// A decision of the deputy stays when the period is over.
	if got := r.manager.write("POST", "/api/delegations", map[string]any{"delegateId": kariID, "fromDate": "2026-12-01", "toDate": "2026-12-01"}); got.status != 201 {
		t.Fatalf("again: %d", got.status)
	}
	if got := decide(r.hr, id, true, "Covering for Henrik"); got.status != 200 {
		t.Fatalf("the deputy decides: %d %s", got.status, got.raw)
	}
	if err := rollForward(s.db, "2026-12-04", s.stamp()); err != nil {
		t.Fatal(err)
	}
	if statusOf(detailOf(t, r.employee, id)) != "approved" || len(approverIDs(t, r.employee, id)) != 2 {
		t.Fatal("the deputy's decision must stay")
	}
}

// TestEndedDeputyIsNotListed: a period that is over is not offered to be ended, and stays as
// it was; the last day still counts. The clock stands on 2026-12-01.
func TestEndedDeputyIsNotListed(t *testing.T) {
	s, r := majaSetup(t)
	exec(t, s, `DELETE FROM delegations`)
	for id, to := range map[int]string{901: "2026-11-30", 902: "2026-12-01", 903: "2026-12-24"} {
		exec(t, s, `INSERT INTO delegations(id,manager_id,delegate_id,from_date,to_date,created_at) VALUES(?,?,?,'2026-11-20',?,'2026-11-20T09:00:00Z')`, id, henrikID, kariID, to)
	}
	for who, c := range map[string]*client{"the manager": r.manager, "the deputy": r.hr} {
		got := string(c.get("/api/delegations").raw)
		if strings.Contains(got, `"id":901`) || !strings.Contains(got, `"id":902`) || !strings.Contains(got, `"id":903`) {
			t.Errorf("%s sees %s", who, got)
		}
	}
	if got := r.manager.write("DELETE", "/api/delegations/901", nil); got.status != 404 || count(s.db, `SELECT COUNT(*) FROM delegations`) != 3 {
		t.Errorf("a period that is over was ended: %d", got.status)
	}
	if got := r.manager.write("DELETE", "/api/delegations/902", nil); got.status != 204 {
		t.Errorf("the last day: %d %s", got.status, got.raw)
	}
}
