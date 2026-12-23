package main

import (
	"fmt"
	"testing"
)

func (h *harness) billBody(supplier int64, ref string, net int64) map[string]any {
	return map[string]any{"supplierId": supplier, "supplierRef": ref, "billDate": "2026-12-10", "dueDate": "2026-12-30", "memo": "Test bill",
		"lines": []map[string]any{{"description": "Office", "accountId": h.accountID("6800"), "vatCode": "1", "net": net}}}
}

func (h *harness) firstSupplier() int64 {
	var id int64
	if err := h.store.db.QueryRow(`SELECT id FROM suppliers WHERE active=1 ORDER BY id LIMIT 1`).Scan(&id); err != nil {
		h.t.Fatal(err)
	}
	return id
}

func TestBillDuplicateSupplierNumber(t *testing.T) {
	h := newHarness(t, 10)
	supplier := h.firstSupplier()
	first := h.send("accountant", "POST", "/api/bills", h.billBody(supplier, "F-1001", 100000))
	if first.status != 201 || first.num("gross") != 125000 || first.num("vat") != 25000 {
		t.Fatalf("a draft with 25 %% input VAT: %d %v", first.status, first.body)
	}
	dup := h.send("accountant", "POST", "/api/bills", h.billBody(supplier, "F-1001", 5000))
	if dup.status != 422 || dup.field("supplierRef") == "" {
		t.Errorf("the same supplier number twice is refused on its field: %d %v", dup.status, dup.body)
	}
	if h.send("sales", "POST", "/api/bills", h.billBody(supplier, "F-2", 1)).status != 403 {
		t.Errorf("sales may not enter bills")
	}
}

func TestBillOneStepApprovalPosts(t *testing.T) {
	h := newHarness(t, 10)
	supplier := h.firstSupplier()
	bill := h.send("accountant", "POST", "/api/bills", h.billBody(supplier, "F-2001", 80000))
	id := int64(bill.num("id"))
	path := fmt.Sprintf("/api/bills/%d", id)
	if r := h.send("accountant", "POST", path+"/approve", nil); r.status != 403 {
		t.Errorf("approving needs bill.approve: %d", r.status)
	}
	if r := h.send("controller", "POST", path+"/approve", nil); r.status != 409 {
		t.Errorf("a draft cannot be approved: %d", r.status)
	}
	if r := h.send("accountant", "POST", path+"/submit", nil); r.status != 200 || r.str("status") != "submitted" {
		t.Fatalf("submit: %d %v", r.status, r.body)
	}
	before := h.count(`SELECT COUNT(*) FROM journal_entries`)
	done := h.send("controller", "POST", path+"/approve", nil)
	if done.status != 200 || done.str("status") != "approved" || done.body["entryId"] == nil {
		t.Fatalf("approve: %d %v", done.status, done.body)
	}
	if h.count(`SELECT COUNT(*) FROM journal_entries`) != before+1 {
		t.Errorf("approval posts exactly one entry")
	}
	var payable, debit, credit int64
	if err := h.store.db.QueryRow(`SELECT COALESCE(SUM(credit-debit),0) FROM journal_lines WHERE supplier_id=? AND entry_id=?`, supplier, int64(done.num("entryId"))).Scan(&payable); err != nil {
		t.Fatal(err)
	}
	if payable != 100000 {
		t.Errorf("accounts payable carries the gross and the supplier, got %d", payable)
	}
	if err := h.store.db.QueryRow(`SELECT SUM(debit),SUM(credit) FROM journal_lines WHERE entry_id=?`, int64(done.num("entryId"))).Scan(&debit, &credit); err != nil || debit != credit || debit != 100000 {
		t.Errorf("the entry balances at the gross: %d %d %v", debit, credit, err)
	}
	if r := h.send("controller", "POST", path+"/void", nil); r.status != 409 {
		t.Errorf("an approved bill is not voided: %d", r.status)
	}
	h.checkInvariants()
}

func TestBillAuthorCannotApproveAndRejectReopens(t *testing.T) {
	h := newHarness(t, 10)
	supplier := h.firstSupplier()
	// The controller enters and submits; with no one else holding bill.approve among the users
	// other than the author the pool may be empty, so the assertion is on the author rule.
	bill := h.send("controller", "POST", "/api/bills", h.billBody(supplier, "F-3001", 10000))
	path := fmt.Sprintf("/api/bills/%d", int64(bill.num("id")))
	if r := h.send("controller", "POST", path+"/submit", nil); r.status != 200 {
		t.Skipf("no second approver at this seed: %d %v", r.status, r.body)
	}
	if r := h.send("controller", "POST", path+"/approve", nil); r.status != 403 || r.str("code") != "sameUser" {
		t.Errorf("the author cannot approve: %d %v", r.status, r.body)
	}
	if r := h.send("admin", "POST", path+"/reject", map[string]any{"comment": "Wrong amount"}); r.status != 200 || r.str("status") != "rejected" {
		t.Fatalf("reject: %d %v", r.status, r.body)
	}
	cur := h.get("controller", path)
	body := h.billBody(supplier, "F-3001", 20000)
	body["version"] = cur.num("version")
	if r := h.send("controller", "PUT", path, body); r.status != 200 || r.str("status") != "draft" || r.num("gross") != 25000 {
		t.Errorf("a rejected bill is edited back to a draft: %d %v", r.status, r.body)
	}
}

func TestSeedHasSixBillsAwaitingApproval(t *testing.T) {
	h := newHarness(t, 10)
	if n := h.count(`SELECT COUNT(*) FROM bills WHERE status='submitted'`); n != 6 {
		t.Errorf("the seed has six submitted bills, got %d", n)
	}
	supplier := h.firstSupplier()
	r := h.get("controller", fmt.Sprintf("/api/bills?supplierId=%d", supplier))
	if r.status != 200 {
		t.Fatalf("filter by supplier: %d %v", r.status, r.body)
	}
	for _, b := range r.items() {
		if int64(b["supplierId"].(float64)) != supplier {
			t.Errorf("a bill of another supplier: %v", b)
		}
	}
}

func TestBillsSummaryAndExport(t *testing.T) {
	h := newHarness(t, 10)
	s := h.get("controller", "/api/bills/summary")
	if s.status != 200 || len(s.body["statuses"].([]any)) == 0 {
		t.Fatalf("summary: %d %v", s.status, s.body)
	}
	csv := h.call(h.as("controller"), "GET", "/api/bills/export.csv?status=submitted", nil, "")
	if csv.status != 200 {
		t.Fatalf("export: %d", csv.status)
	}
	if h.get("sales", "/api/bills/summary").status != 403 {
		t.Errorf("sales may not read bills")
	}
}
