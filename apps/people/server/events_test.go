package main

import (
	"fmt"
	"testing"
)

// What a step sends back with it (events.go): a number that every step of the record raises, so
// that a press whose answer was lost and the same press after a change are two writes.

// eventIn is the number of a line in somebody's Inbox.
func eventIn(t *testing.T, c *client, kind string, id any) float64 {
	t.Helper()
	for _, it := range items(c.get("/api/inbox?pageSize=100")) {
		if it["kind"] == kind && fmt.Sprint(it["id"]) == fmt.Sprint(id) {
			return it["event"].(float64)
		}
	}
	t.Fatalf("no line %s %v", kind, id)
	return 0
}

func TestEveryStepOfALeaveRaisesItsEvent(t *testing.T) {
	_, r := majaSetup(t)
	id := requestAs(t, r.employee, "vacation", fiveDays, fiveDaysEnd, nil)
	path := fmt.Sprintf("/api/leave/requests/%d", id)
	seen := detailOf(t, r.manager, id)["event"].(float64)
	if in := eventIn(t, r.manager, "leave", id); in != seen || seen == 0 {
		t.Fatalf("the Inbox says %v, the page %v", in, seen)
	}
	body := map[string]any{"approve": true, "comment": "", "event": seen}
	if got := r.manager.send("POST", path+"/decision", body, "first"); got.status != 200 {
		t.Fatalf("approve: %d %s", got.status, got.raw)
	}
	if got := r.manager.send("POST", path+"/decision/revoke", map[string]any{"event": seen}, "back"); got.status != 200 {
		t.Fatalf("take back: %d %s", got.status, got.raw)
	}
	again := eventIn(t, r.manager, "leave", id)
	if again <= seen {
		t.Fatalf("back in the Inbox with %v, it had %v", again, seen)
	}
	// The same press now is another body, so the key of the first cannot answer it.
	body["event"] = again
	if got := r.manager.send("POST", path+"/decision", body, "first"); got.status != 422 || got.body["code"] != "idempotencyKeyReused" {
		t.Fatalf("the old key: %d %s", got.status, got.raw)
	}
	if got := r.manager.send("POST", path+"/decision", body, "second"); got.status != 200 || statusOf(got.body) != "approved" {
		t.Fatalf("approve again: %d %s", got.status, got.raw)
	}
	before := detailOf(t, r.employee, id)["event"].(float64)
	if got := r.employee.write("POST", path+"/cancel", map[string]any{"event": before}); got.status != 200 {
		t.Fatalf("cancel: %d %s", got.status, got.raw)
	}
	if after := detailOf(t, r.employee, id)["event"].(float64); after <= before {
		t.Fatalf("cancelled at %v, it had %v", after, before)
	}
}

func TestEveryStepOfAFollowUpRaisesItsEvent(t *testing.T) {
	s, r := setup(t)
	exec(t, s, `DELETE FROM sick_followups`)
	exec(t, s, `DELETE FROM leave_days WHERE employee_id=20`)
	exec(t, s, `UPDATE leave_requests SET status='cancelled',is_open=0 WHERE employee_id=20`)
	id, _ := openSick(t, r.employee, map[string]any{"startDate": "2026-12-01", "endDate": ""})
	exec(t, s, `INSERT INTO sick_followups(id,request_id,kind,assignee_id,due_day,created_at) VALUES(900,?,'plan',21,'2026-12-29','2026-12-01T08:00:00Z')`, id)
	seen := eventIn(t, r.manager, "followup", 900)
	for i := 0; i < 2; i++ {
		if got := r.manager.write("POST", "/api/leave/follow-ups/900/done", map[string]any{"note": "", "event": seen}); got.status != 200 {
			t.Fatalf("done: %d %s", got.status, got.raw)
		}
		if got := r.manager.write("POST", "/api/leave/follow-ups/900/reopen", map[string]any{"event": seen}); got.status != 200 {
			t.Fatalf("reopen: %d %s", got.status, got.raw)
		}
		now := eventIn(t, r.manager, "followup", 900)
		if now <= seen {
			t.Fatalf("open again with %v, it had %v", now, seen)
		}
		seen = now
	}
}

// The same person can have two steps of one proposal or pay round, with the same answer to both.
func TestEveryDecisionOfAChainRaisesItsEvent(t *testing.T) {
	s, r := setup(t)
	freeForProposal(t, s, 8)
	p := propose(t, r, 8, map[string]any{"effectiveFrom": "2027-03-01", "reason": "promotion", "title": "Principal"})
	director := r.as("director")
	seen := eventIn(t, director, "change", p["id"])
	if got := director.write("POST", fmt.Sprintf("/api/change-requests/%v/decision", p["id"]), map[string]any{"approve": true, "event": seen}); got.status != 200 {
		t.Fatalf("decide: %d %s", got.status, got.raw)
	}
	if now := eventIn(t, r.hr, "change", p["id"]); now <= seen {
		t.Fatalf("the next step has %v, the first had %v", now, seen)
	}

	id, path := openRound(t, s)
	payroll := r.as("payroll")
	if got := setLine(payroll, path, s, id, 20, 1000_00); got.status != 200 {
		t.Fatalf("line: %d %s", got.status, got.raw)
	}
	if got := payroll.write("POST", path+"/submit", map[string]any{"version": 1}); got.status != 200 {
		t.Fatalf("submit: %d %s", got.status, got.raw)
	}
	seen = eventIn(t, r.hr, "merit", id)
	if got := r.hr.write("POST", path+"/decision", map[string]any{"approve": true, "event": seen}); got.status != 200 {
		t.Fatalf("decide the round: %d %s", got.status, got.raw)
	}
	if now := eventIn(t, director, "merit", id); now <= seen {
		t.Fatalf("the next step of the round has %v, the first had %v", now, seen)
	}
}

// "All that match" is another write as soon as anything has happened since the list was read.
func TestTheLeaveListSaysItsEvent(t *testing.T) {
	_, r := majaSetup(t)
	list := func() float64 {
		got := r.manager.get("/api/leave/requests?status=pending&pageSize=1")
		if got.body["total"] == nil || got.body["pageSize"] == nil {
			t.Fatalf("the list keeps its fields: %s", got.raw)
		}
		return got.body["event"].(float64)
	}
	before := list()
	a := requestAs(t, r.employee, "vacation", fiveDays, fiveDaysEnd, nil)
	seen := list()
	if seen <= before {
		t.Fatalf("a new request: %v, it was %v", seen, before)
	}
	if got := r.manager.write("POST", "/api/leave/requests/bulk/decision", map[string]any{"ids": []int64{a}, "approve": true, "comment": "", "event": seen}); got.status != 200 || got.body["decided"] != float64(1) {
		t.Fatalf("decide: %d %s", got.status, got.raw)
	}
	if list() <= seen {
		t.Fatal("the decision raises it")
	}
}
