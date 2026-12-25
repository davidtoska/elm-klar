package main

import (
	"fmt"
	"testing"
	"time"
)

func (h *harness) periodID(label string) int64 {
	h.t.Helper()
	return int64(h.count(`SELECT id FROM periods WHERE label=?`, label))
}

func (h *harness) failing(label string) []string {
	h.t.Helper()
	var out []string
	for _, it := range h.get("auditor", fmt.Sprintf("/api/periods/%d/checklist", h.periodID(label))).items2("items") {
		if it["failing"] == true && it["blocking"] == true {
			out = append(out, it["key"].(string))
		}
	}
	return out
}

// clearNovember removes what blocks the close of last month: its drafts and open bank lines.
func (h *harness) clearNovember() {
	h.t.Helper()
	for _, q := range []string{
		`DELETE FROM invoice_lines WHERE invoice_id IN (SELECT id FROM invoices WHERE status='draft' AND issue_date<='2026-11-30')`,
		`DELETE FROM invoices WHERE status='draft' AND issue_date<='2026-11-30'`,
		`UPDATE bank_transactions SET status='ignored' WHERE status='open' AND txn_date<='2026-11-30'`,
	} {
		if _, err := h.store.db.Exec(q); err != nil {
			h.t.Fatal(err)
		}
	}
}

func TestChecklistBlocksRequest(t *testing.T) {
	h := newHarness(t, 10)
	got := h.failing("2026-11")
	if len(got) != 1 {
		t.Fatalf("last month's checklist fails %v, want exactly one item", got)
	}
	id := h.periodID("2026-11")
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/periods/%d/request-close", id), map[string]any{}); r.status != 409 {
		t.Fatalf("request with a failing item: %d %v", r.status, r.body)
	}
	h.clearNovember()
	if got := h.failing("2026-11"); len(got) != 0 {
		t.Fatalf("after the fix %v still fail", got)
	}
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/periods/%d/request-close", id), map[string]any{}); r.status != 200 || r.str("status") != "closing" {
		t.Fatalf("request: %d %v", r.status, r.body)
	}
	var roles = h.get("auditor", fmt.Sprintf("/api/periods/%d", id)).items2("approvals")
	if len(roles) < 2 || roles[0]["step"] != "prepared" || roles[0]["decision"] != "approved" || roles[1]["step"] != "controller" || roles[1]["decision"] != "pending" {
		t.Fatalf("approvals: %v", roles)
	}
}

func (h *harness) requestNovember() int64 {
	h.t.Helper()
	h.clearNovember()
	id := h.periodID("2026-11")
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/periods/%d/request-close", id), map[string]any{"note": "ready"}); r.status != 200 {
		h.t.Fatalf("request: %d %v", r.status, r.body)
	}
	return id
}

func TestCloseNeedsOtherUser(t *testing.T) {
	h := newHarness(t, 10)
	id := h.requestNovember()
	// The controller requests nothing here; a requester who is a controller cannot approve.
	if _, err := h.store.db.Exec(`UPDATE periods SET requested_by=(SELECT id FROM users WHERE role='controller' ORDER BY id LIMIT 1) WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	if r := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/approve-close", id), map[string]any{}); r.status != 403 || r.str("code") != "fourEyes" {
		t.Fatalf("self approval: %d %v", r.status, r.body)
	}
	if _, err := h.store.db.Exec(`UPDATE periods SET requested_by=(SELECT id FROM users WHERE role='accountant' ORDER BY id LIMIT 1) WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	r := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/approve-close", id), map[string]any{})
	if r.status != 200 || r.str("status") != "closed" || r.body["unchanged"] != true {
		t.Fatalf("approve: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM period_approvals WHERE period_id=? AND decision='approved'`, id) != 2 {
		t.Fatal("two approved rows expected")
	}
}

func TestSubmitWithoutApproverIs409(t *testing.T) {
	h := newHarness(t, 10)
	h.clearNovember()
	if _, err := h.store.db.Exec(`UPDATE users SET active=0 WHERE role IN ('controller','admin')`); err != nil {
		t.Fatal(err)
	}
	id := h.periodID("2026-11")
	r := h.send("accountant", "POST", fmt.Sprintf("/api/periods/%d/request-close", id), map[string]any{})
	if r.status != 409 || r.str("code") != "noApprover" {
		t.Fatalf("no approver: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM periods WHERE label='2026-11' AND status='open'`) != 1 {
		t.Fatal("the period changed")
	}
}

func TestRejectReopensWithComment(t *testing.T) {
	h := newHarness(t, 10)
	id := h.requestNovember()
	path := fmt.Sprintf("/api/periods/%d/reject-close", id)
	if r := h.send("controller", "POST", path, map[string]any{}); r.status != 422 || r.field("reason") == "" {
		t.Fatalf("reject without reason: %d %v", r.status, r.body)
	}
	r := h.send("controller", "POST", path, map[string]any{"reason": "Bank not matched"})
	if r.status != 200 || r.str("status") != "open" || r.str("note") != "Rejected: Bank not matched" {
		t.Fatalf("reject: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM period_approvals WHERE period_id=? AND decision='rejected' AND comment='Bank not matched'`, id) != 1 {
		t.Fatal("the rejection is not recorded")
	}
	// ledger-2-6: the round is over, so the other controllers and admins are not waited for.
	if h.count(`SELECT COUNT(*) FROM period_approvals WHERE period_id=? AND decision='pending'`, id) != 0 {
		t.Fatal("a rejected close still waits for somebody")
	}
	h.requestAgain(id)
}

// requestAgain asks for the close once more: a new round, with every seat pending again.
func (h *harness) requestAgain(id int64) {
	h.t.Helper()
	r := h.send("accountant", "POST", fmt.Sprintf("/api/periods/%d/request-close", id), map[string]any{})
	if r.status != 200 || r.str("status") != "closing" {
		h.t.Fatalf("request again: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM period_approvals WHERE period_id=? AND decision='pending'`, id) == 0 {
		h.t.Fatal("the second request waits for nobody")
	}
}

func TestReopenNeedsAdminAndReason(t *testing.T) {
	h := newHarness(t, 10)
	id := h.periodID("2026-10")
	path := fmt.Sprintf("/api/periods/%d/reopen", id)
	if r := h.send("controller", "POST", path, map[string]any{"reason": "Fix"}); r.status != 403 {
		t.Fatalf("controller reopens: %d", r.status)
	}
	if r := h.send("admin", "POST", path, map[string]any{}); r.status != 422 || r.field("reason") == "" {
		t.Fatalf("no reason: %d %v", r.status, r.body)
	}
	// 2026-10 has a closed later period only if November is closed: it is not, so this works.
	if r := h.send("admin", "POST", path, map[string]any{"reason": "Wrong VAT code"}); r.status != 200 || r.str("status") != "open" || r.num("reopenedCount") != 1 {
		t.Fatalf("reopen: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM klar_audit WHERE action='period.reopen' AND summary LIKE '%Wrong VAT code%'`) != 1 {
		t.Fatal("no audit row")
	}
}

func TestReopenRefusedWhenLaterClosed(t *testing.T) {
	h := newHarness(t, 10)
	if r := h.send("admin", "POST", fmt.Sprintf("/api/periods/%d/reopen", h.periodID("2026-09")), map[string]any{"reason": "Fix"}); r.status != 409 || r.str("code") != "laterClosed" {
		t.Fatalf("reopen with a later closed period: %d %v", r.status, r.body)
	}
}

func TestCloseDueIsThe15th(t *testing.T) {
	// A close requested with the clock at the 20th of the next month is late: the flow is given the 15th as its due date.
	h := newHarness(t, 10)
	h.server.now = func() time.Time { return time.Date(2026, 12, 20, 9, 0, 0, 0, time.UTC) }
	id := h.requestNovember()
	r := h.get("auditor", fmt.Sprintf("/api/periods/%d", id))
	if r.str("closeDue") != "2026-12-15" || r.str("status") != "closing" || r.str("requestedAt") <= r.str("closeDue") {
		t.Fatalf("due %s, requested %s, status %s", r.str("closeDue"), r.str("requestedAt"), r.str("status"))
	}
	if got := closeDue("2026-12-31"); got != "2027-01-15" {
		t.Fatalf("due %s", got)
	}
	tile := h.get("controller", "/api/reports/dashboard/close")
	if tile.status != 200 {
		t.Fatal(tile.body)
	}
}

func TestDashboardCloseCard(t *testing.T) {
	h := newHarness(t, 10)
	r := h.get("controller", "/api/reports/dashboard/close")
	p, _ := r.body["period"].(map[string]any)
	if r.status != 200 || p == nil || p["label"] != "2026-11" || p["failing"].(float64) != 1 || p["status"] != "open" {
		t.Fatalf("close tile: %d %v", r.status, r.body)
	}
	if fy := h.get("controller", "/api/reports/dashboard/for-you"); fy.num("approvals") != 0 || fy.num("approvalPeriod") != 0 {
		t.Fatalf("for you before a request: %v", fy.body)
	}
	id := h.requestNovember()
	fy := h.get("controller", "/api/reports/dashboard/for-you")
	if fy.num("approvals") != 1 || int64(fy.num("approvalPeriod")) != id {
		t.Fatalf("for you after a request: %v, want period %d", fy.body, id)
	}
	if fy := h.get("accountant", "/api/reports/dashboard/for-you"); fy.num("approvals") != 0 {
		t.Fatalf("the requester has nothing to approve: %v", fy.body)
	}
}
