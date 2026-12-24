package main

import (
	"fmt"
	"testing"
)

// twoLines issues a NOK invoice of 5 units at 100 and 3 at 33.33, both with 25 % VAT.
func (h *harness) twoLines() (int64, []int64) {
	h.t.Helper()
	draft := h.send("accountant", "POST", "/api/invoices", map[string]any{"customerId": h.firstCustomer(), "issueDate": "2026-12-01", "currency": "NOK", "lines": []map[string]any{
		{"description": "Chairs", "quantity": 5, "unitPrice": 10000, "vatBp": 2500},
		{"description": "Lamps", "quantity": 3, "unitPrice": 3333, "vatBp": 2500}}})
	if draft.status != 201 {
		h.t.Fatalf("draft: %d %v", draft.status, draft.body)
	}
	id := int64(draft.num("id"))
	r := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/issue", id), map[string]any{})
	if r.status != 200 {
		h.t.Fatalf("issue: %d %v", r.status, r.body)
	}
	var lines []int64
	for _, l := range r.body["lines"].([]any) {
		lines = append(lines, int64(l.(map[string]any)["id"].(float64)))
	}
	return id, lines
}

// draft makes a draft and answers its id.
func (h *harness) draft() int64 {
	h.t.Helper()
	r := h.send("accountant", "POST", "/api/invoices", map[string]any{"customerId": h.firstCustomer(), "issueDate": "2026-12-01", "currency": "NOK",
		"lines": []map[string]any{{"description": "Chairs", "quantity": 1, "unitPrice": 10000, "vatBp": 2500}}})
	if r.status != 201 {
		h.t.Fatalf("draft: %d %v", r.status, r.body)
	}
	return int64(r.num("id"))
}

func (h *harness) credit(role string, id int64, lines ...[2]int64) reply {
	body := map[string]any{"date": "2026-12-10", "reason": "Returned"}
	if lines != nil {
		picks := []map[string]any{}
		for _, l := range lines {
			picks = append(picks, map[string]any{"lineId": l[0], "quantity": l[1]})
		}
		body["lines"] = picks
	}
	return h.send(role, "POST", fmt.Sprintf("/api/invoices/%d/credit-note", id), body)
}

// vatTies says that the VAT return finds every movement on the VAT accounts.
func (h *harness) vatTies() {
	h.t.Helper()
	if n := h.count(`SELECT COUNT(*) FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id WHERE l.vat_code='' AND e.source IN ('invoice','credit_note','writeoff')
 AND l.account_id IN (SELECT account_id FROM vat_codes WHERE account_id IS NOT NULL)`); n != 0 {
		h.t.Fatalf("%d VAT lines of sales documents without a code", n)
	}
}

func TestPartialCreditNote(t *testing.T) {
	h := newHarness(t, 10)
	h.vatTies()
	id, lines := h.twoLines()
	path := fmt.Sprintf("/api/invoices/%d", id)
	for _, role := range []string{"sales", "auditor"} {
		if r := h.credit(role, id); r.status != 403 {
			t.Errorf("%s credits: %d", role, r.status)
		}
	}
	cn := h.credit("accountant", id, [2]int64{lines[0], 2}, [2]int64{lines[1], 1})
	if cn.status != 201 || cn.num("gross") != -(20000+5000+3333+833) {
		t.Fatalf("credit note: %d %v", cn.status, cn.body)
	}
	inv := h.get("auditor", path)
	if inv.str("status") != "issued" || inv.num("credited") != -cn.num("gross") || inv.num("outstanding") != inv.num("gross")+cn.num("gross") {
		t.Fatalf("invoice: %v", inv.body)
	}
	if l := inv.body["lines"].([]any)[0].(map[string]any); l["creditedQuantity"].(float64) != 2 {
		t.Fatalf("line: %v", l)
	}
	// The rest without `lines`: exactly what remains, and the invoice is credited.
	rest := h.credit("controller", id)
	inv = h.get("auditor", path)
	if rest.status != 201 || inv.str("status") != "credited" || inv.num("outstanding") != 0 || len(inv.body["creditNotes"].([]any)) != 2 {
		t.Fatalf("the rest: %d %v", rest.status, inv.body)
	}
	if r := h.credit("accountant", id); r.status != 409 {
		t.Fatalf("nothing left: %d", r.status)
	}
	h.vatTies()
	h.checkInvariants()
}

func TestCreditBeyondRemainingIs422(t *testing.T) {
	h := newHarness(t, 10)
	id, lines := h.twoLines()
	other, otherLines := h.twoLines()
	if r := h.credit("accountant", id, [2]int64{lines[1], 2}); r.status != 201 {
		t.Fatalf("first: %d %v", r.status, r.body)
	}
	r := h.credit("accountant", id, [2]int64{lines[0], 5}, [2]int64{lines[1], 2})
	if r.status != 422 || r.field("lines.1.quantity") != "At most 1 remains on this line." || r.field("lines.0.quantity") != "" {
		t.Fatalf("too many: %d %v", r.status, r.body)
	}
	// The same line twice counts together, and a line of another invoice is refused.
	if r := h.credit("accountant", other, [2]int64{otherLines[0], 3}, [2]int64{lines[0], 1}); r.status != 422 || r.field("lines.1.quantity") == "" {
		t.Fatalf("another invoice's line: %d %v", r.status, r.body)
	}
	if r := h.credit("accountant", other, [2]int64{otherLines[0], 3}, [2]int64{otherLines[0], 3}); r.status != 422 {
		t.Fatalf("the same line twice: %d %v", r.status, r.body)
	}
	if r := h.credit("accountant", other, [2]int64{otherLines[0], 0}); r.status != 422 {
		t.Fatalf("none: %d", r.status)
	}
	h.checkInvariants()
}

func TestRefundAfterCreditOfPaidInvoice(t *testing.T) {
	h := newHarness(t, 10)
	id, lines := h.twoLines()
	path := fmt.Sprintf("/api/invoices/%d", id)
	gross := int64(h.get("auditor", path).num("gross"))
	h.send("accountant", "POST", path+"/payments", map[string]any{"date": "2026-12-05", "amount": gross})
	if r := h.send("accountant", "POST", path+"/refund", map[string]any{"amount": 100}); r.status != 409 {
		t.Fatalf("a refund of nothing: %d", r.status)
	}
	if r := h.credit("accountant", id, [2]int64{lines[0], 1}); r.status != 201 {
		t.Fatalf("credit: %d %v", r.status, r.body)
	}
	inv := h.get("auditor", path)
	if inv.str("status") != "paid" || inv.num("outstanding") != -12500 {
		t.Fatalf("invoice: %v", inv.body)
	}
	if r := h.send("sales", "POST", path+"/refund", map[string]any{"amount": 12500}); r.status != 403 {
		t.Fatalf("sales: %d", r.status)
	}
	if r := h.send("accountant", "POST", path+"/refund", map[string]any{"amount": 12501}); r.status != 422 || r.field("amount") == "" {
		t.Fatalf("too much: %d %v", r.status, r.body)
	}
	r := h.send("accountant", "POST", path+"/refund", map[string]any{"date": "2026-12-12", "amount": 12500})
	if r.status != 201 || r.num("outstanding") != 0 || r.str("status") != "paid" || r.body["payments"].([]any)[1].(map[string]any)["kind"] != "refund" {
		t.Fatalf("refund: %d %v", r.status, r.body)
	}
	if a := h.get("auditor", "/api/reports/aged"); a.num("total") != a.num("balance") {
		t.Fatalf("aged %v, account %v", a.num("total"), a.num("balance"))
	}
	h.checkInvariants()
}

func TestApplyAdvance(t *testing.T) {
	h := newHarness(t, 10)
	var customer, before int64
	if err := h.store.db.QueryRow(`SELECT customer_id,SUM(base_credit-base_debit) FROM journal_lines WHERE account_id=? AND customer_id IS NOT NULL GROUP BY 1 HAVING SUM(base_credit-base_debit)>0`,
		h.accountID("2900")).Scan(&customer, &before); err != nil {
		t.Fatalf("the seeded advance: %v", err)
	}
	inv := h.issued(customer, 3)
	path := fmt.Sprintf("/api/invoices/%d", inv.id)
	if got := h.get("auditor", path); int64(got.num("customerAdvance")) != before {
		t.Fatalf("advance %v, want %d", got.num("customerAdvance"), before)
	}
	amount := min(before, inv.gross)
	for _, role := range []string{"sales", "auditor"} {
		if r := h.send(role, "POST", path+"/apply-advance", map[string]any{"amount": amount}); r.status != 403 {
			t.Errorf("%s: %d", role, r.status)
		}
	}
	if r := h.send("accountant", "POST", path+"/apply-advance", map[string]any{"amount": max(before, inv.gross) + 1}); r.status != 422 || r.field("amount") == "" {
		t.Fatalf("too much: %d %v", r.status, r.body)
	}
	r := h.send("accountant", "POST", path+"/apply-advance", map[string]any{"amount": amount})
	if r.status != 201 || int64(r.num("outstanding")) != inv.gross-amount || int64(r.num("customerAdvance")) != before-amount {
		t.Fatalf("apply: %d %v", r.status, r.body)
	}
	none := h.issued(h.firstCustomer(), 1)
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/apply-advance", none.id), map[string]any{"amount": 100}); r.status != 409 || r.str("code") != "noAdvance" {
		t.Fatalf("no advance: %d %v", r.status, r.body)
	}
	h.checkInvariants()
}

// TestWrittenOffKeepsItsBankMatch: a payment of a written-off invoice cannot be undone, or the invoice
// would be open with its claim already lost.
func TestWrittenOffKeepsItsBankMatch(t *testing.T) {
	h := newHarness(t, 20)
	inv := h.issued(h.firstCustomer(), 3)
	line := h.addLine("2026-12-10", "Delbetaling", inv.kid, "", 5000)
	h.matchInvoice(line, inv, 5000)
	if r := h.send("controller", "POST", fmt.Sprintf("/api/invoices/%d/write-off", inv.id), map[string]any{"reason": "Bankrupt"}); r.status != 200 {
		t.Fatalf("write off: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/unmatch", line), map[string]any{}); r.status != 409 || r.str("code") != "notReversible" {
		t.Fatalf("undo: %d %v", r.status, r.body)
	}
	h.checkInvariants()
}

func TestWriteOffPostsLossAndVat(t *testing.T) {
	h := newHarness(t, 10)
	id, _ := h.twoLines()
	path := fmt.Sprintf("/api/invoices/%d", id)
	gross := int64(h.get("auditor", path).num("gross"))
	vat := int64(h.get("auditor", path).num("vat"))
	h.send("accountant", "POST", path+"/payments", map[string]any{"date": "2026-12-05", "amount": gross / 2})
	loss, output := h.accountID("7830"), int64(h.count(`SELECT account_id FROM vat_codes WHERE code='3'`))
	balance := func(account int64) int64 {
		return int64(h.count(`SELECT COALESCE(SUM(base_debit-base_credit),0) FROM journal_lines WHERE account_id=?`, account))
	}
	lossBefore, vatBefore := balance(loss), balance(output)
	if r := h.send("sales", "POST", path+"/write-off", map[string]any{"reason": "Bankrupt"}); r.status != 403 {
		t.Fatalf("sales: %d", r.status)
	}
	if r := h.send("accountant", "POST", path+"/write-off", map[string]any{}); r.status != 422 || r.field("reason") == "" {
		t.Fatalf("no reason: %d", r.status)
	}
	r := h.send("accountant", "POST", path+"/write-off", map[string]any{"reason": "Bankrupt"})
	if r.status != 200 || r.str("status") != "written_off" || r.num("outstanding") != 0 {
		t.Fatalf("write off: %d %v", r.status, r.body)
	}
	rest := gross - gross/2
	vatBack := share(vat, rest, gross)
	if got := balance(output) - vatBefore; got != vatBack {
		t.Errorf("VAT back %d, want %d", got, vatBack)
	}
	if got := balance(loss) - lossBefore; got != rest-vatBack {
		t.Errorf("loss %d, want %d", got, rest-vatBack)
	}
	reason := map[string]any{"date": "2026-12-12", "reason": "x"}
	for action, body := range map[string]map[string]any{"credit-note": reason, "write-off": reason,
		"payments": {"date": "2026-12-12", "amount": 100}, "hold": {"until": "2026-12-20", "reason": "x"}} {
		if again := h.send("accountant", "POST", path+"/"+action, body); again.status != 409 {
			t.Errorf("%s on a written-off invoice: %d %v", action, again.status, again.body)
		}
	}
	if a := h.get("auditor", "/api/reports/aged"); a.num("total") != a.num("balance") {
		t.Fatalf("aged %v, account %v", a.num("total"), a.num("balance"))
	}
	if n := h.get("auditor", "/api/invoices?status=written_off").num("total"); n != 1 {
		t.Fatalf("the filter finds %v", n)
	}
	h.vatTies()
	h.checkInvariants()
}
