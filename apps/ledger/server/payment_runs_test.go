package main

import (
	"fmt"
	"strings"
	"testing"
)

// approvedBill is a bill entered by the accountant and approved by the controller.
func (h *harness) approvedBill(ref string, net int64) (int64, string) {
	h.t.Helper()
	id, path := h.newBill("accountant", ref, net)
	if r := h.send("controller", "POST", path+"/approve", nil); r.status != 200 {
		h.t.Fatalf("approve %s: %d %v", ref, r.status, r.body)
	}
	return id, path
}

func (h *harness) isPayable(id int64) bool {
	for _, raw := range h.get("accountant", "/api/payment-runs/payable").body["bills"].([]any) {
		if raw.(map[string]any)["id"].(float64) == float64(id) {
			return true
		}
	}
	return false
}

func payRunBody(date string, ids ...int64) map[string]any {
	return map[string]any{"payDate": date, "bankAccountId": 1, "billIds": ids}
}

func TestPaymentRunSchedulesAndTheBankPays(t *testing.T) {
	h := newHarness(t, 10)
	first, firstPath := h.approvedBill("R-1", 100000)
	second, _ := h.approvedBill("R-2", 40000)
	entries := h.count(`SELECT COUNT(*) FROM journal_entries`)
	run := h.send("accountant", "POST", "/api/payment-runs", payRunBody("2026-12-15", first, second, first))
	if run.status != 201 || run.num("total") != 175000 || run.str("state") != "waiting" || len(run.items()) != 2 {
		t.Fatalf("run: %d %v", run.status, run.body)
	}
	if h.count(`SELECT COUNT(*) FROM journal_entries`) != entries {
		t.Error("a run posts nothing")
	}
	if h.isPayable(first) {
		t.Error("a bill in a run is offered again")
	}
	if again := h.send("controller", "POST", "/api/payment-runs", payRunBody("2026-12-15", first)); again.status != 409 || again.str("code") != "alreadyScheduled" {
		t.Errorf("a bill in two runs: %d %v", again.status, again.body)
	}
	if b := h.get("auditor", firstPath); b.body["run"].(map[string]any)["number"] != run.str("number") {
		t.Errorf("the bill does not name its run: %v", b.body["run"])
	}

	path := fmt.Sprintf("/api/payment-runs/%d", int64(run.num("id")))
	file := h.get("auditor", path+"/remittance.csv")
	if file.status != 200 || !strings.Contains(file.raw, "1250.00") || !strings.Contains(file.raw, "Invoice R-1") {
		t.Errorf("remittance: %d %s", file.status, file.raw)
	}

	var supplier string
	if err := h.store.db.QueryRow(`SELECT name FROM suppliers WHERE id=?`, h.firstSupplier()).Scan(&supplier); err != nil {
		t.Fatal(err)
	}
	line := h.addLine("2026-12-13", "Payment", "", supplier, -125000)
	best := h.suggestions(line)[0]
	if best["score"].(float64) != 95 || best["billId"].(float64) != float64(first) {
		t.Fatalf("the best suggestion for the line: %v", best)
	}
	if m := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/match", line),
		map[string]any{"parts": []map[string]any{{"kind": "bill_payment", "billId": first, "amount": -125000}}}); m.status != 200 {
		t.Fatalf("match: %d %v", m.status, m.body)
	}
	now := h.get("accountant", path)
	if now.num("paidCount") != 1 || now.str("state") != "waiting" {
		t.Errorf("one of two is paid: %v", now.body)
	}
	if c := h.send("accountant", "POST", path+"/cancel", nil); c.status != 409 {
		t.Errorf("a run with a paid bill is cancelled: %d", c.status)
	}
	if p := h.send("accountant", "POST", fmt.Sprintf("/api/bills/%d/payments", second), map[string]any{"date": "2026-12-13", "amount": 50000}); p.status != 201 {
		t.Fatalf("pay by hand: %d %v", p.status, p.body)
	}
	if done := h.get("accountant", path); done.str("state") != "paid" {
		t.Errorf("a run with every bill paid: %v", done.body)
	}
	h.checkInvariants()
}

func TestPaymentRunCancelAndRefusals(t *testing.T) {
	h := newHarness(t, 10)
	bill, _ := h.approvedBill("R-3", 80000)
	open, _ := h.newBill("accountant", "R-4", 80000)
	for _, c := range []struct {
		body  map[string]any
		field string
	}{
		{payRunBody("2026-12-12", bill), "payDate"},
		{payRunBody("2028-01-01", bill), "payDate"},
		{payRunBody("nonsense", bill), "payDate"},
		{payRunBody("2026-12-15"), "billIds"},
		{map[string]any{"payDate": "2026-12-15", "bankAccountId": 99, "billIds": []int64{bill}}, "bankAccountId"},
	} {
		if r := h.send("accountant", "POST", "/api/payment-runs", c.body); r.status != 422 || r.field(c.field) == "" {
			t.Errorf("%v: %d %v", c.body, r.status, r.body)
		}
	}
	if r := h.send("accountant", "POST", "/api/payment-runs", payRunBody("2026-12-15", bill, open)); r.status != 409 || r.str("code") != "notPayable" {
		t.Errorf("a bill that is not approved: %d %v", r.status, r.body)
	}
	if _, err := h.store.db.Exec(`UPDATE suppliers SET bank_account_no='',iban='' WHERE id=?`, h.firstSupplier()); err != nil {
		t.Fatal(err)
	}
	if r := h.send("accountant", "POST", "/api/payment-runs", payRunBody("2026-12-15", bill)); r.status != 409 || r.str("code") != "noAccount" {
		t.Errorf("a supplier with no account: %d %v", r.status, r.body)
	}
	if _, err := h.store.db.Exec(`UPDATE suppliers SET iban='NL91ABNA0417164300' WHERE id=?`, h.firstSupplier()); err != nil {
		t.Fatal(err)
	}
	run := h.send("accountant", "POST", "/api/payment-runs", payRunBody("2026-12-15", bill))
	if run.status != 201 {
		t.Fatalf("run: %d %v", run.status, run.body)
	}
	path := fmt.Sprintf("/api/payment-runs/%d", int64(run.num("id")))
	if r := h.send("accountant", "POST", path+"/cancel", nil); r.status != 200 || r.str("state") != "cancelled" {
		t.Fatalf("cancel: %d %v", r.status, r.body)
	}
	if !h.isPayable(bill) {
		t.Error("the bill of a cancelled run cannot be paid")
	}
	if r := h.get("accountant", path+"/remittance.csv"); r.status != 409 {
		t.Errorf("the file of a cancelled run: %d", r.status)
	}
	if r := h.get("accountant", "/api/payment-runs/999"); r.status != 404 {
		t.Errorf("an unknown run: %d", r.status)
	}
}

func TestPaymentRunRoles(t *testing.T) {
	h := newHarness(t, 10)
	bill, _ := h.approvedBill("R-5", 80000)
	for role, want := range map[string][2]int{"admin": {200, 201}, "controller": {200, 201}, "accountant": {200, 201}, "auditor": {200, 403}, "sales": {403, 403}} {
		for _, path := range []string{"/api/payment-runs", "/api/payment-runs/payable", "/api/payment-runs/1", "/api/payment-runs/1/remittance.csv"} {
			if r := h.get(role, path); r.status != want[0] {
				t.Errorf("%s GET %s: %d, want %d", role, path, r.status, want[0])
			}
		}
		run := h.send(role, "POST", "/api/payment-runs", payRunBody("2026-12-15", bill))
		if run.status != want[1] {
			t.Errorf("%s creates a run: %d, want %d", role, run.status, want[1])
		}
		path, cancelled := "/api/payment-runs/1/cancel", 403
		if want[1] == 201 {
			path, cancelled = fmt.Sprintf("/api/payment-runs/%d/cancel", int64(run.num("id"))), 200
		}
		if r := h.send(role, "POST", path, nil); r.status != cancelled {
			t.Errorf("%s cancels a run: %d, want %d", role, r.status, cancelled)
		}
	}
}
