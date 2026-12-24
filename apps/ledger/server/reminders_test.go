package main

import (
	"fmt"
	"testing"
)

// lateInvoice issues an invoice and moves its due date back, so it is late by the given days.
func (h *harness) lateInvoice(days int) issuedInvoice {
	h.t.Helper()
	inv := h.issued(h.firstCustomer(), 3)
	if _, err := h.store.db.Exec(`UPDATE invoices SET due_date=? WHERE id=?`, daysBefore("2026-12-13", days), inv.id); err != nil {
		h.t.Fatal(err)
	}
	return inv
}

func (h *harness) isCandidate(id int64) bool {
	h.t.Helper()
	r := h.get("sales", fmt.Sprintf("/api/reminders/candidates?ids=%d", id))
	if r.status != 200 {
		h.t.Fatalf("candidates: %d %v", r.status, r.body)
	}
	return len(r.items()) == 1
}

func (h *harness) remind(role string, fee int64, ids ...int64) reply {
	return h.send(role, "POST", "/api/reminders/runs", map[string]any{"ids": ids, "fee": fee})
}

func TestAgedEqualsControlAccount(t *testing.T) {
	h := newHarness(t, 40)
	inv := h.lateInvoice(45)
	if r := h.remind("accountant", 3500, inv.id); r.status != 201 {
		t.Fatalf("remind: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/payments", inv.id), map[string]any{"date": "2026-12-12", "amount": 1000}); r.status != 201 {
		t.Fatalf("pay: %d %v", r.status, r.body)
	}
	for _, side := range []string{"receivables", "payables"} {
		for _, at := range []string{"2026-12-13", "2026-12-12", "2026-10-31", "2026-03-15", "2025-06-30"} {
			r := h.get("auditor", "/api/reports/aged?side="+side+"&at="+at)
			if r.status != 200 || r.num("total") != r.num("balance") {
				t.Errorf("%s at %s: %d total %v, account %v", side, at, r.status, r.num("total"), r.num("balance"))
			}
			var sum float64
			for _, b := range r.body["buckets"].([]any) {
				sum += b.(float64)
			}
			if sum != r.num("total") {
				t.Errorf("%s at %s: buckets %v, total %v", side, at, sum, r.num("total"))
			}
		}
	}
	for _, d := range h.get("auditor", "/api/reports/aged").items() {
		if int64(d["id"].(float64)) == inv.id && (d["bucket"].(float64) != 2 || int64(d["amount"].(float64)) != inv.gross+3500-1000) {
			t.Errorf("the late invoice: %v", d)
		}
	}
	if r := h.get("sales", "/api/reports/aged"); r.status != 403 {
		t.Errorf("sales: %d", r.status)
	}
	if r := h.get("auditor", "/api/reports/aged?side=both"); r.status != 422 {
		t.Errorf("an unknown side: %d", r.status)
	}
	if r := h.get("auditor", "/api/reports/aged/export.csv?side=payables"); r.status != 200 {
		t.Errorf("export: %d", r.status)
	}
	h.checkInvariants()
}

func TestReminderTimingAndFee(t *testing.T) {
	h := newHarness(t, 10)
	early, late := h.lateInvoice(13), h.lateInvoice(14)
	if h.isCandidate(early.id) || !h.isCandidate(late.id) {
		t.Fatal("the first reminder goes out 14 days after the due date")
	}
	for level, want := range map[string]int{"1": 1, "2": 0} {
		if r := h.get("sales", fmt.Sprintf("/api/reminders/candidates?ids=%d&level=%s", late.id, level)); len(r.items()) != want {
			t.Fatalf("level %s: %d rows, want %d", level, len(r.items()), want)
		}
	}
	if r := h.remind("auditor", 3500, late.id); r.status != 403 {
		t.Fatalf("the auditor: %d", r.status)
	}
	if r := h.remind("sales", 7001, late.id); r.status != 422 || r.field("fee") == "" {
		t.Fatalf("a fee above the maximum: %d %v", r.status, r.body)
	}
	if r := h.remind("sales", 3500, early.id); r.status != 409 {
		t.Fatalf("too early: %d %v", r.status, r.body)
	}
	r := h.remind("sales", 3500, late.id, early.id)
	if r.status != 201 || r.num("count") != 1 || r.num("skipped") != 1 || r.num("totalFee") != 3500 || r.items()[0]["newDueDate"] != "2026-12-27" {
		t.Fatalf("run: %d %v", r.status, r.body)
	}
	if again := h.get("auditor", fmt.Sprintf("/api/reminders/runs/%d", int64(r.num("id")))); again.status != 200 || len(again.items()) != 1 {
		t.Fatalf("the run read again: %d %v", again.status, again.body)
	}
	inv := h.get("sales", fmt.Sprintf("/api/invoices/%d", late.id))
	if inv.num("reminderLevel") != 1 || inv.num("fees") != 3500 || int64(inv.num("outstanding")) != late.gross+3500 || inv.str("dueDate") != "2026-11-29" {
		t.Fatalf("invoice: %v", inv.body)
	}
	if h.isCandidate(late.id) {
		t.Fatal("reminded twice in one day")
	}
	if _, err := h.store.db.Exec(`UPDATE invoices SET last_reminder_at='2026-11-29' WHERE id=?`, late.id); err != nil {
		t.Fatal(err)
	}
	if !h.isCandidate(late.id) {
		t.Fatal("14 days later the second reminder is due")
	}
	for level := 2; level <= 3; level++ {
		if r := h.remind("admin", 0, late.id); r.status != 201 || r.items()[0]["level"].(float64) != float64(level) {
			t.Fatalf("level %d: %d %v", level, r.status, r.body)
		}
		if _, err := h.store.db.Exec(`UPDATE invoices SET last_reminder_at='2026-11-29' WHERE id=?`, late.id); err != nil {
			t.Fatal(err)
		}
	}
	if h.isCandidate(late.id) {
		t.Fatal("there is no fourth reminder")
	}
	// The whole amount with the fee settles the invoice; the letter can still be read.
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/payments", late.id), map[string]any{"date": "2026-12-13", "amount": late.gross + 3500}); r.status != 201 || r.str("status") != "paid" {
		t.Fatalf("pay: %d %v", r.status, r.body)
	}
	if r := h.get("auditor", fmt.Sprintf("/api/reminders/%d", int64(inv.body["reminders"].([]any)[0].(map[string]any)["id"].(float64)))); r.status != 200 || r.body["company"] == nil {
		t.Fatalf("letter: %d %v", r.status, r.body)
	}
	h.checkInvariants()
}

func TestReminderCancel(t *testing.T) {
	h := newHarness(t, 10)
	inv := h.lateInvoice(30)
	run := h.remind("accountant", 3500, inv.id)
	path := fmt.Sprintf("/api/reminders/%d/cancel", int64(run.items()[0]["id"].(float64)))
	if r := h.send("auditor", "POST", path, map[string]any{}); r.status != 403 {
		t.Fatalf("the auditor: %d", r.status)
	}
	// The customer pays the invoice without the fee; cancelling the reminder then settles it.
	h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/payments", inv.id), map[string]any{"date": "2026-12-13", "amount": inv.gross})
	if r := h.send("sales", "POST", path, map[string]any{}); r.status != 200 || r.body["cancelled"] != true {
		t.Fatalf("cancel: %d %v", r.status, r.body)
	}
	got := h.get("sales", fmt.Sprintf("/api/invoices/%d", inv.id))
	if got.str("status") != "paid" || got.num("fees") != 0 || got.num("reminderLevel") != 0 || got.num("outstanding") != 0 {
		t.Fatalf("invoice: %v", got.body)
	}
	if r := h.send("sales", "POST", path, map[string]any{}); r.status != 409 {
		t.Fatalf("twice: %d", r.status)
	}
	h.checkInvariants()

	paid := h.lateInvoice(30)
	run = h.remind("accountant", 3500, paid.id)
	h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/payments", paid.id), map[string]any{"date": "2026-12-13", "amount": paid.gross + 3500})
	if r := h.send("sales", "POST", fmt.Sprintf("/api/reminders/%d/cancel", int64(run.items()[0]["id"].(float64))), map[string]any{}); r.status != 409 || r.str("code") != "feePaid" {
		t.Fatalf("a paid fee: %d %v", r.status, r.body)
	}
}

func TestHoldExcludesFromRun(t *testing.T) {
	h := newHarness(t, 10)
	inv := h.lateInvoice(30)
	hold := fmt.Sprintf("/api/invoices/%d/hold", inv.id)
	body := map[string]any{"until": "2026-12-31", "reason": "Disputed"}
	for _, role := range []string{"sales", "auditor"} {
		if r := h.send(role, "POST", hold, body); r.status != 403 {
			t.Errorf("%s holds: %d", role, r.status)
		}
	}
	if r := h.send("accountant", "POST", hold, map[string]any{"until": "2026-12-13", "reason": ""}); r.status != 422 || r.field("until") == "" || r.field("reason") == "" {
		t.Fatalf("bad hold: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "POST", hold, body); r.status != 200 || r.str("holdUntil") != "2026-12-31" {
		t.Fatalf("hold: %d %v", r.status, r.body)
	}
	if h.isCandidate(inv.id) {
		t.Fatal("a held invoice is a candidate")
	}
	all := h.send("accountant", "POST", "/api/reminders/runs", map[string]any{"query": "", "fee": 3500})
	if all.status != 201 && all.status != 409 {
		t.Fatalf("run: %d %v", all.status, all.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM reminders WHERE invoice_id=?`, inv.id); n != 0 {
		t.Fatal("a held invoice was reminded")
	}
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/release", inv.id), map[string]any{}); r.status != 200 || r.str("holdUntil") != "" {
		t.Fatalf("release: %d %v", r.status, r.body)
	}
	if !h.isCandidate(inv.id) {
		t.Fatal("a released invoice is a candidate again")
	}
	h.checkInvariants()
}
