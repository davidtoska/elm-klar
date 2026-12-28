package main

import (
	"fmt"
	"strings"
	"testing"
)

func (h *harness) asEmail(email string) string {
	h.t.Helper()
	if _, ok := h.tokens[email]; !ok {
		for _, u := range demoUsers {
			if u.Email == email {
				if r := h.login(u.Email, u.Password); r.status != 200 {
					h.t.Fatalf("login %s: %d", email, r.status)
				}
			}
		}
	}
	return h.tokens[email]
}

func (h *harness) newBill(role, ref string, net int64) (int64, string) {
	h.t.Helper()
	r := h.send(role, "POST", "/api/bills", h.billBody(h.firstSupplier(), ref, net))
	if r.status != 201 {
		h.t.Fatalf("bill %s: %d %v", ref, r.status, r.body)
	}
	id := int64(r.num("id"))
	path := fmt.Sprintf("/api/bills/%d", id)
	if s := h.send(role, "POST", path+"/submit", nil); s.status != 200 || s.str("status") != "submitted" {
		h.t.Fatalf("submit %s: %d %v", ref, s.status, s.body)
	}
	return id, path
}

func TestBillApprovalTwoStepsAbove(t *testing.T) {
	h := newHarness(t, 25)
	_, path := h.newBill("accountant", "TWO-1", 8_000_000) // 100 000.00 gross, exactly the threshold
	first := h.send("controller", "POST", path+"/approve", nil)
	if first.status != 200 || first.str("status") != "submitted" || first.num("pendingStep") != 2 || first.body["entryId"] != nil {
		t.Fatalf("after step 1: %d %v", first.status, first.body)
	}
	if first.str("block") != "notYourStep" {
		t.Errorf("a controller has no seat at step 2: %q", first.str("block"))
	}
	if r := h.call(h.asEmail("jonas.controller@ledger.example"), "POST", path+"/approve", nil, ""); r.status != 403 || r.str("code") != "notYourStep" {
		t.Errorf("another controller at step 2: %d %v", r.status, r.body)
	}
	done := h.send("admin", "POST", path+"/approve", nil)
	if done.status != 200 || done.str("status") != "approved" || done.body["entryId"] == nil {
		t.Fatalf("after step 2: %d %v", done.status, done.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM klar_notifications WHERE kind='bill.awaiting' AND entity_id=?`, int64(done.num("id"))); n < 5 {
		t.Errorf("%d notifications for the two pools", n)
	}
	// An administrator who decided step 1 has no seat at step 2.
	_, path = h.newBill("accountant", "TWO-2", 9_000_000)
	if r := h.send("admin", "POST", path+"/approve", nil); r.status != 200 || r.str("block") != "alreadyDecided" {
		t.Fatalf("admin at step 1: %d %v", r.status, r.body)
	}
	if r := h.send("admin", "POST", path+"/approve", nil); r.status != 403 || r.str("code") != "alreadyDecided" {
		t.Errorf("the same admin twice: %d %v", r.status, r.body)
	}
	if r := h.call(h.asEmail("henrik.admin@ledger.example"), "POST", path+"/approve", nil, ""); r.status != 200 || r.str("status") != "approved" {
		t.Errorf("the other admin: %d %v", r.status, r.body)
	}
	// Below the threshold one step is enough.
	_, path = h.newBill("accountant", "ONE-1", 7_999_996)
	if r := h.send("controller", "POST", path+"/approve", nil); r.str("status") != "approved" {
		t.Errorf("below the threshold: %d %v", r.status, r.body)
	}
	h.checkInvariants()
}

func TestBillNoSecondApprover(t *testing.T) {
	h := newHarness(t, 25)
	if _, err := h.store.db.Exec(`UPDATE users SET active=0 WHERE email='henrik.admin@ledger.example'`); err != nil {
		t.Fatal(err)
	}
	_, path := h.newBill("accountant", "SOLO-1", 9_000_000)
	before := h.count(`SELECT version FROM bills WHERE supplier_ref='SOLO-1'`)
	if r := h.send("admin", "POST", path+"/approve", nil); r.status != 409 || r.str("code") != "noApprover" {
		t.Errorf("the only administrator may not take step 1: %d %v", r.status, r.body)
	}
	if n := h.count(`SELECT version FROM bills WHERE supplier_ref='SOLO-1'`); n != before {
		t.Errorf("a refusal changed the bill")
	}
	if r := h.send("controller", "POST", path+"/approve", nil); r.status != 200 {
		t.Errorf("a controller may: %d", r.status)
	}
}

func TestBillRejectNeedsCommentAndStartsANewRound(t *testing.T) {
	h := newHarness(t, 25)
	id, path := h.newBill("accountant", "REJ-1", 9_000_000)
	if r := h.send("controller", "POST", path+"/reject", map[string]any{"comment": " "}); r.status != 422 || r.field("comment") == "" {
		t.Fatalf("reject without a reason: %d %v", r.status, r.body)
	}
	r := h.send("controller", "POST", path+"/reject", map[string]any{"comment": "Wrong supplier"})
	if r.status != 200 || r.str("status") != "rejected" {
		t.Fatalf("reject: %d %v", r.status, r.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM klar_notifications WHERE kind='bill.rejected' AND entity_id=?`, id); n != 1 {
		t.Errorf("the author got %d notifications", n)
	}
	body := h.billBody(h.firstSupplier(), "REJ-1", 9_000_000)
	body["version"] = r.num("version")
	if r = h.send("accountant", "PUT", path, body); r.status != 200 || r.str("status") != "draft" {
		t.Fatalf("correct: %d %v", r.status, r.body)
	}
	if r = h.send("accountant", "POST", path+"/submit", nil); r.status != 200 || r.num("pendingStep") != 1 || len(r.body["steps"].([]any)) != 2 {
		t.Fatalf("the second round: %d %v", r.status, r.body)
	}
	if r = h.send("controller", "POST", path+"/approve", nil); r.num("pendingStep") != 2 {
		t.Fatalf("approve in round 2: %d %v", r.status, r.body)
	}
	// Voiding frees the supplier's number.
	void := h.send("accountant", "POST", "/api/bills", h.billBody(h.firstSupplier(), "VOID-1", 1000))
	if v := h.send("accountant", "POST", fmt.Sprintf("/api/bills/%d/void", int64(void.num("id"))), nil); v.str("status") != "void" {
		t.Fatalf("void: %d %v", v.status, v.body)
	}
	if again := h.send("accountant", "POST", "/api/bills", h.billBody(h.firstSupplier(), "VOID-1", 1000)); again.status != 201 {
		t.Errorf("the number of a void bill is free: %d %v", again.status, again.body)
	}
}

func TestBillsApproverMe(t *testing.T) {
	h := newHarness(t, 25)
	mine := h.get("controller", "/api/bills?approver=me&pageSize=50")
	forYou := h.get("controller", "/api/reports/dashboard/for-you")
	summary := h.get("controller", "/api/bills/summary")
	if mine.num("total") != 4 || forYou.num("bills") != 4 || summary.num("mine") != 4 {
		t.Fatalf("Kari: list %v, card %v, summary %v, want 4", mine.num("total"), forYou.num("bills"), summary.num("mine"))
	}
	for _, b := range mine.items() {
		if d := h.get("controller", fmt.Sprintf("/api/bills/%d", int64(b["id"].(float64)))); d.str("block") != "" {
			t.Errorf("%v is in the list but blocked: %s", b["number"], d.str("block"))
		}
	}
	// An administrator sees both steps, and nobody without a seat sees any.
	if n := h.get("admin", "/api/bills?approver=me").num("total"); n != 6 {
		t.Errorf("Ingrid has %v, want 6", n)
	}
	if n := h.get("accountant", "/api/bills?approver=me").num("total"); n != 0 {
		t.Errorf("Anna has %v, want 0", n)
	}
	if r := h.get("controller", "/api/bills?approver=anna"); r.status != 422 {
		t.Errorf("an unknown approver: %d", r.status)
	}
	if r := h.get("controller", "/api/bills?due=week&pageSize=50"); r.num("total") != 3 {
		t.Errorf("due this week: %v", r.num("total"))
	}
	if r := h.get("controller", "/api/bills?due=overdue"); r.num("total") != 1 || r.items()[0]["overdue"] != true {
		t.Errorf("overdue: %v", r.body)
	}
	p := h.get("auditor", "/api/reports/dashboard/payables")
	if p.num("count") != 5 || p.num("overdueCount") != 1 || p.num("weekCount") != 3 || p.num("total") != summary.num("payables", "total") {
		t.Errorf("payables tile: %v", p.body)
	}
	if h.get("sales", "/api/reports/dashboard/payables").status != 403 {
		t.Errorf("sales may not read payables")
	}
}

func TestBillBulkApprovePerRow(t *testing.T) {
	h := newHarness(t, 25)
	if r := h.send("accountant", "POST", "/api/bills/bulk/approve", map[string]any{"ids": []int64{1}}); r.status != 403 {
		t.Fatalf("an accountant: %d", r.status)
	}
	if r := h.send("controller", "POST", "/api/bills/bulk/approve", map[string]any{}); r.status != 422 {
		t.Fatalf("neither ids nor query: %d", r.status)
	}
	// Everything submitted but one: three below the threshold, Kari's own, one at each step.
	except := h.count(`SELECT id FROM bills WHERE status='submitted' ORDER BY id LIMIT 1`)
	entries := h.count(`SELECT COUNT(*) FROM journal_entries`)
	r := h.send("controller", "POST", "/api/bills/bulk/approve", map[string]any{"query": "", "except": []int{except}})
	if r.status != 200 || r.num("approved") != 3 || r.num("refused") != 2 {
		t.Fatalf("bulk: %d %v", r.status, r.body)
	}
	codes := map[string]int{}
	for _, x := range r.body["results"].([]any) {
		m := x.(map[string]any)
		codes[m["code"].(string)]++
		if m["ok"] == false && (m["message"] == "" || !strings.HasPrefix(m["number"].(string), "BL-")) {
			t.Errorf("a refused row without its number or reason: %v", m)
		}
	}
	if codes["sameUser"] != 1 || codes["notYourStep"] != 1 {
		t.Errorf("codes %v", codes)
	}
	if n := h.count(`SELECT COUNT(*) FROM journal_entries`); n != entries+2 {
		t.Errorf("%d entries posted, want 2 (one bill waits for its second step)", n-entries)
	}
	// A bill in a closed month is refused alone and keeps its waiting step.
	closed := h.count(`SELECT id FROM bills WHERE status='submitted' AND entered_by=(SELECT id FROM users WHERE email='anna.accountant@ledger.example') ORDER BY id LIMIT 1`)
	if _, err := h.store.db.Exec(`UPDATE bills SET bill_date='2026-05-05' WHERE id=?`, closed); err != nil {
		t.Fatal(err)
	}
	r = h.send("controller", "POST", "/api/bills/bulk/approve", map[string]any{"ids": []int{closed, 999999}})
	if r.num("approved") != 0 || r.num("refused") != 2 {
		t.Fatalf("closed month: %v", r.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM bill_approvals WHERE bill_id=? AND status='pending'`, closed); n != 1 {
		t.Errorf("the refused bill has %d waiting steps", n)
	}
	h.checkInvariants()
}

func TestBillPayment(t *testing.T) {
	h := newHarness(t, 25)
	id, path := h.newBill("accountant", "PAY-1", 80_000)
	pay := func(role string, amount int64, date string) reply {
		return h.send(role, "POST", path+"/payments", map[string]any{"date": date, "amount": amount})
	}
	if r := pay("accountant", 1000, "2026-12-12"); r.status != 409 {
		t.Errorf("a bill that is not approved: %d", r.status)
	}
	h.send("controller", "POST", path+"/approve", nil)
	if r := pay("sales", 1000, "2026-12-12"); r.status != 403 {
		t.Errorf("sales: %d", r.status)
	}
	if r := pay("accountant", 100_001, "2026-12-12"); r.status != 422 || r.field("amount") == "" {
		t.Errorf("too much: %d %v", r.status, r.body)
	}
	if r := pay("accountant", 1000, "2026-12-01"); r.status != 422 || r.field("date") == "" {
		t.Errorf("before the bill: %d %v", r.status, r.body)
	}
	if r := pay("accountant", 40_000, "2026-12-12"); r.status != 201 || r.str("status") != "approved" || r.num("outstanding") != 60_000 {
		t.Fatalf("half: %d %v", r.status, r.body)
	}
	if r := h.send("controller", "POST", path+"/reverse", map[string]any{"reason": "Wrong"}); r.status != 409 || r.str("code") != "hasPayments" {
		t.Errorf("a part-paid bill is not reversed: %d %v", r.status, r.body)
	}
	if r := pay("accountant", 60_000, "2026-12-13"); r.status != 201 || r.str("status") != "paid" || r.num("outstanding") != 0 {
		t.Fatalf("the rest: %d %v", r.status, r.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM journal_lines WHERE supplier_id=? AND entry_id IN (SELECT entry_id FROM bill_payments WHERE bill_id=?)`, h.firstSupplier(), id); n != 2 {
		t.Errorf("%d payable lines name the supplier, want 2", n)
	}
	if r := h.get("controller", "/api/bills?status=paid&q=PAY-1"); r.num("total") != 1 {
		t.Errorf("the paid filter: %v", r.body)
	}
	h.checkInvariants()
}

func TestBillReversal(t *testing.T) {
	h := newHarness(t, 25)
	_, path := h.newBill("accountant", "REV-1", 80_000)
	if r := h.send("controller", "POST", path+"/reverse", map[string]any{"reason": "x"}); r.status != 409 {
		t.Errorf("not approved yet: %d", r.status)
	}
	h.send("controller", "POST", path+"/approve", nil)
	if r := h.send("accountant", "POST", path+"/reverse", map[string]any{"reason": "x"}); r.status != 403 {
		t.Errorf("an accountant: %d", r.status)
	}
	if r := h.send("controller", "POST", path+"/reverse", map[string]any{"reason": ""}); r.status != 422 || r.field("reason") == "" {
		t.Errorf("no reason: %d %v", r.status, r.body)
	}
	if r := h.send("controller", "POST", path+"/reverse", map[string]any{"reason": "Entered twice"}); r.status != 200 || r.str("status") != "void" {
		t.Fatalf("reverse: %d %v", r.status, r.body)
	}
	h.checkInvariants()
	for _, term := range []string{"2026-T6"} {
		if r := h.get("controller", "/api/vat/terms/"+term); r.num("difference") != 0 {
			t.Errorf("the VAT return does not tie out after the reversal: %v", r.num("difference"))
		}
	}
}

func TestSuggestBill(t *testing.T) {
	h := newHarness(t, 25)
	line := func(amount int64, text, who, kid string) int64 {
		res, err := h.store.db.Exec(`INSERT INTO bank_transactions(txn_date,description,reference,amount,currency,bank_account_id,kid,counterparty,fingerprint) VALUES('2026-12-13',?,'',?,'NOK',1,?,?,?)`,
			text, amount, kid, who, text+kid)
		if err != nil {
			t.Fatal(err)
		}
		id, _ := res.LastInsertId()
		return id
	}
	open := h.get("accountant", "/api/bills?status=approved&sort=dueDate").items()
	bill := open[0]
	gross, id := int64(bill["outstanding"].(float64)), int64(bill["id"].(float64))
	top := func(txn int64) map[string]any {
		items := h.get("accountant", fmt.Sprintf("/api/bank/transactions/%d/suggestions", txn)).items()
		if len(items) == 0 {
			return map[string]any{}
		}
		return items[0]
	}
	kid := line(-gross, "Payment out", "", bill["kid"].(string))
	if s := top(kid); s["score"] != 90.0 || s["kind"] != "bill" || int64(s["billId"].(float64)) != id {
		t.Fatalf("KID: %v", s)
	}
	name := line(-gross, "Supplier payment", bill["supplierName"].(string), "")
	if s := top(name); s["score"] != 60.0 || int64(s["billId"].(float64)) != id {
		t.Fatalf("name: %v", s)
	}
	if s := top(line(-gross, "Card purchase", "Kiwi", "")); s["kind"] == "bill" {
		t.Errorf("an amount alone is no suggestion: %v", s)
	}
	path := fmt.Sprintf("/api/bank/transactions/%d", kid)
	parts := map[string]any{"parts": []map[string]any{{"kind": "bill_payment", "billId": id, "amount": -gross}}}
	if r := h.send("auditor", "POST", path+"/match", parts); r.status != 403 {
		t.Errorf("an auditor matches: %d", r.status)
	}
	r := h.send("accountant", "POST", path+"/match", parts)
	if r.status != 200 || r.body["matches"].([]any)[0].(map[string]any)["billNumber"] != bill["number"] {
		t.Fatalf("match: %d %v", r.status, r.body)
	}
	if b := h.get("accountant", fmt.Sprintf("/api/bills/%d", id)); b.str("status") != "paid" {
		t.Errorf("the bill is %s", b.str("status"))
	}
	h.checkInvariants()
	if s := top(name); s["kind"] == "bill" {
		t.Errorf("a paid bill is suggested again: %v", s)
	}
	if u := h.send("accountant", "POST", path+"/unmatch", map[string]any{}); u.status != 200 {
		t.Fatalf("unmatch: %d %v", u.status, u.body)
	}
	if b := h.get("accountant", fmt.Sprintf("/api/bills/%d", id)); b.str("status") != "approved" || int64(b.num("outstanding")) != gross {
		t.Errorf("after unmatch: %v", b.body)
	}
	h.checkInvariants()
}

func TestBillReverseChargeAndKid(t *testing.T) {
	h := newHarness(t, 25)
	body := h.billBody(h.firstSupplier(), "RC-1", 100_000)
	body["lines"].([]map[string]any)[0]["vatCode"] = "81"
	body["kid"] = "12345"
	if r := h.send("accountant", "POST", "/api/bills", body); r.status != 422 || r.field("kid") == "" {
		t.Fatalf("a wrong check digit: %d %v", r.status, r.body)
	}
	body["kid"] = "1234" + mod10("1234")
	r := h.send("accountant", "POST", "/api/bills", body)
	if r.status != 201 || r.num("gross") != 100_000 {
		t.Fatalf("reverse charge adds nothing to what is owed: %d %v", r.status, r.body)
	}
	path := fmt.Sprintf("/api/bills/%d", int64(r.num("id")))
	h.send("accountant", "POST", path+"/submit", nil)
	if r = h.send("controller", "POST", path+"/approve", nil); r.str("status") != "approved" {
		t.Fatalf("approve: %d %v", r.status, r.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM journal_lines WHERE entry_id=? AND generated=1`, int64(r.num("entryId"))); n != 2 {
		t.Errorf("%d generated VAT lines, want the pair", n)
	}
	if v := h.get("controller", "/api/vat/terms/2026-T6"); v.num("difference") != 0 {
		t.Errorf("the VAT return does not tie out: %v", v.num("difference"))
	}
	h.checkInvariants()
}
