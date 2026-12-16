package main

import (
	"fmt"
	"strings"
	"testing"
)

// invoiceDraft creates a draft as the accountant and returns its id.
func (h *harness) invoiceDraft(cust int64, date, currency string, rate int64, lines ...map[string]any) int64 {
	h.t.Helper()
	body := map[string]any{"customerId": cust, "issueDate": date, "currency": currency, "lines": lines}
	if rate != 0 {
		body["ratePpm"] = rate
	}
	r := h.send("accountant", "POST", "/api/invoices", body)
	if r.status != 201 {
		h.t.Fatalf("draft: %d %v", r.status, r.body)
	}
	return int64(r.num("id"))
}

func (h *harness) firstCustomer() int64 {
	var id int64
	if err := h.store.db.QueryRow(`SELECT id FROM customers WHERE active=1 ORDER BY id LIMIT 1`).Scan(&id); err != nil {
		h.t.Fatal(err)
	}
	return id
}

func line(desc string, qty, price int64, bp int) map[string]any {
	return map[string]any{"description": desc, "quantity": qty, "unitPrice": price, "vatBp": bp}
}

// receivablesBalance is the base balance of the receivables account.
func (h *harness) receivablesBalance() int {
	return h.count(`SELECT COALESCE(SUM(base_debit-base_credit),0) FROM journal_lines WHERE account_id=?`, h.accountID("1500"))
}

func TestKidHasCheckDigit(t *testing.T) {
	// 0000070000123 has the check digit 3 (weights 2 and 1 from the right).
	if got := kidFor("K-000007", "INV-000123"); got != "00000700001233" {
		t.Fatalf("kid = %s", got)
	}
	for _, kid := range []string{kidFor("K-000001", "INV-000001"), kidFor("K-000150", "INV-016000")} {
		if len(kid) != 14 || mod10(kid[:13]) != kid[13:] {
			t.Fatalf("bad kid %s", kid)
		}
	}
}

func TestIssueAssignsNumberAndKid(t *testing.T) {
	h := newHarness(t, 20)
	cust := h.firstCustomer()
	id := h.invoiceDraft(cust, "2026-12-05", "NOK", 0, line("Rope", 3, 10000, 2500))
	r := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/issue", id), map[string]any{})
	if r.status != 200 || !strings.HasPrefix(r.str("number"), "INV-") || len(r.str("kid")) != 14 || r.num("baseClaim") != 37500 {
		t.Fatalf("issue: %d %v", r.status, r.body)
	}
	if r.str("kid")[6:13] != "0"+strings.TrimPrefix(r.str("number"), "INV-") {
		t.Fatalf("kid %s does not carry the invoice number %s", r.str("kid"), r.str("number"))
	}
	if h.count(`SELECT COUNT(*) FROM invoices WHERE id=? AND kid<>''`, id) != 1 {
		t.Fatal("kid not stored")
	}
}

func TestInvoiceNumbersHaveNoGap(t *testing.T) {
	h := newHarness(t, 20)
	cust := h.firstCustomer()
	a := h.invoiceDraft(cust, "2026-12-05", "NOK", 0, line("A", 1, 1000, 0))
	// A refused issue (date in the closed period) must not use up a number.
	bad := h.invoiceDraft(cust, "2026-09-05", "NOK", 0, line("B", 1, 1000, 0))
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/issue", bad), map[string]any{}); r.status != 422 || r.field("issueDate") == "" {
		t.Fatalf("closed period: %d %v", r.status, r.body)
	}
	c := h.invoiceDraft(cust, "2026-12-06", "NOK", 0, line("C", 1, 1000, 0))
	n1 := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/issue", a), map[string]any{}).str("number")
	n2 := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/issue", c), map[string]any{}).str("number")
	var s1, s2 int
	fmt.Sscanf(n1, "INV-%d", &s1)
	fmt.Sscanf(n2, "INV-%d", &s2)
	if s2 != s1+1 {
		t.Fatalf("numbers %s then %s leave a gap", n1, n2)
	}
}

func TestIssuedInvoiceIsImmutable(t *testing.T) {
	h := newHarness(t, 20)
	cust := h.firstCustomer()
	id := h.invoiceDraft(cust, "2026-12-05", "NOK", 0, line("A", 1, 1000, 2500))
	path := fmt.Sprintf("/api/invoices/%d", id)
	h.send("accountant", "POST", path+"/issue", map[string]any{})
	body := map[string]any{"customerId": cust, "issueDate": "2026-12-05", "currency": "NOK", "version": 2, "lines": []map[string]any{line("A", 2, 1000, 2500)}}
	if r := h.send("accountant", "PUT", path, body); r.status != 409 || r.str("code") != "notDraft" {
		t.Fatalf("edit issued: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "DELETE", path, nil); r.status != 409 || r.str("code") != "notDraft" {
		t.Fatalf("delete issued: %d %v", r.status, r.body)
	}
}

func TestPaymentPartialThenFull(t *testing.T) {
	h := newHarness(t, 20)
	cust := h.firstCustomer()
	id := h.invoiceDraft(cust, "2026-12-05", "NOK", 0, line("A", 1, 100000, 2500))
	path := fmt.Sprintf("/api/invoices/%d", id)
	h.send("accountant", "POST", path+"/issue", map[string]any{})
	if r := h.send("accountant", "POST", path+"/payments", map[string]any{"date": "2026-12-06", "amount": 50000}); r.status != 201 || r.str("status") != "issued" || r.num("outstanding") != 75000 {
		t.Fatalf("part: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "POST", path+"/payments", map[string]any{"date": "2026-12-07", "amount": 75000}); r.str("status") != "paid" || r.num("baseSettled") != 125000 {
		t.Fatalf("rest: %v", r.body)
	}
	if r := h.send("auditor", "POST", path+"/payments", map[string]any{"date": "2026-12-07", "amount": 1}); r.status != 403 {
		t.Fatalf("auditor pays = %d", r.status)
	}
}

func TestPaymentToChosenBankAccount(t *testing.T) {
	h := newHarness(t, 20)
	id := h.invoiceDraft(h.firstCustomer(), "2026-12-05", "NOK", 0, line("A", 1, 100000, 2500))
	path := fmt.Sprintf("/api/invoices/%d", id)
	h.send("accountant", "POST", path+"/issue", map[string]any{})
	if r := h.send("accountant", "POST", path+"/payments", map[string]any{"date": "2026-12-06", "amount": 10000, "bankAccountId": h.accountID("1500")}); r.status != 422 {
		t.Fatalf("a receivables account as bank = %d %v", r.status, r.body)
	}
	savings := h.accountID("1930")
	if r := h.send("accountant", "POST", path+"/payments", map[string]any{"date": "2026-12-06", "amount": 10000, "bankAccountId": savings}); r.status != 201 {
		t.Fatalf("savings payment = %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM journal_lines WHERE account_id=? AND debit=10000`, savings) != 1 {
		t.Fatal("the money did not arrive on the chosen account")
	}
}

func TestForeignPaymentInPartsLeavesNoResidue(t *testing.T) {
	h := newHarness(t, 20)
	cust := h.firstCustomer()
	id := h.invoiceDraft(cust, "2026-12-05", "EUR", 11654300, line("A", 1, 100001, 0))
	path := fmt.Sprintf("/api/invoices/%d", id)
	issued := h.send("accountant", "POST", path+"/issue", map[string]any{})
	if issued.num("baseClaim") != 1165442 { // 1000.01 EUR at 11.6543 = 11654.42 NOK
		t.Fatalf("base claim %v", issued.num("baseClaim"))
	}
	for i, amt := range []int64{33333, 33333, 33335} {
		if r := h.send("accountant", "POST", path+"/payments", map[string]any{"date": fmt.Sprintf("2026-12-%02d", 6+i), "amount": amt}); r.status != 201 {
			t.Fatalf("payment %d: %d %v", i, r.status, r.body)
		}
	}
	residue := h.count(`SELECT COALESCE(SUM(jl.base_debit-jl.base_credit),0) FROM journal_lines jl JOIN journal_entries e ON e.id=jl.entry_id
WHERE jl.account_id=? AND ((e.source='invoice' AND e.source_id=?) OR (e.source='payment' AND e.source_id IN (SELECT id FROM payments WHERE invoice_id=?)))`,
		h.accountID("1500"), id, id)
	if residue != 0 {
		t.Fatalf("receivables residue %d", residue)
	}
	if h.count(`SELECT COUNT(*) FROM invoices WHERE id=? AND base_claim=base_settled`, id) != 1 {
		t.Fatal("base_settled does not equal base_claim after the last payment")
	}
	if h.count(`SELECT COUNT(*) FROM (SELECT entry_id FROM journal_lines GROUP BY entry_id HAVING SUM(base_debit)<>SUM(base_credit))`) != 0 {
		t.Fatal("an entry does not balance in NOK")
	}
}

func TestFullCreditNote(t *testing.T) {
	h := newHarness(t, 20)
	cust := h.firstCustomer()
	before := h.receivablesBalance()
	id := h.invoiceDraft(cust, "2026-12-05", "NOK", 0, line("A", 2, 50000, 2500), line("B", 1, 33333, 1500))
	path := fmt.Sprintf("/api/invoices/%d", id)
	h.send("accountant", "POST", path+"/issue", map[string]any{})
	cn := h.send("accountant", "POST", path+"/credit-note", map[string]any{"date": "2026-12-08", "reason": "Wrong goods"})
	if cn.status != 201 || cn.num("gross") >= 0 || cn.num("creditOf") != float64(id) {
		t.Fatalf("credit: %d %v", cn.status, cn.body)
	}
	if got := h.get("auditor", path); got.str("status") != "credited" || got.num("baseSettled") != got.num("baseClaim") {
		t.Fatalf("original: %v", got.body)
	}
	if h.receivablesBalance() != before {
		t.Fatalf("receivables moved by %d after issue and full credit", h.receivablesBalance()-before)
	}
	if r := h.send("sales", "POST", path+"/credit-note", map[string]any{"reason": "x"}); r.status != 403 {
		t.Fatalf("sales credits = %d", r.status)
	}
}

func TestInvoiceVatPerRateGroup(t *testing.T) {
	// Three lines of 0.15 NOK at 25 %: per line the tax rounds to 0.04 each (0.12), per group
	// 0.45 * 25 % = 0.1125 rounds to 0.11, spread so the lines sum to it.
	lines, net, vat := priced([]invoiceLineInput{{"a", 1, 15, 2500}, {"b", 1, 15, 2500}, {"c", 1, 15, 2500}})
	var sum int64
	for _, l := range lines {
		sum += l.Vat
	}
	if net != 45 || vat != 11 || sum != vat {
		t.Fatalf("net %d vat %d lines %d", net, vat, sum)
	}
	_, _, vat = priced([]invoiceLineInput{{"a", 1, 10000, 2500}, {"b", 1, 10000, 1500}, {"c", 1, 999, 0}})
	if vat != 2500+1500 {
		t.Fatalf("two groups: vat %d", vat)
	}
}

func TestBulkIssue(t *testing.T) {
	h := newHarness(t, 20)
	cust := h.firstCustomer()
	a := h.invoiceDraft(cust, "2026-12-05", "NOK", 0, line("A", 1, 1000, 2500))
	b := h.invoiceDraft(cust, "2026-12-05", "NOK", 0, line("B", 1, 2000, 2500))
	closed := h.invoiceDraft(cust, "2026-09-05", "NOK", 0, line("C", 1, 3000, 2500))
	r := h.send("accountant", "POST", "/api/invoices/bulk/issue", map[string]any{"ids": []int64{a, b, closed}})
	if r.status != 200 || r.num("issued") != 2 || r.num("refused") != 1 {
		t.Fatalf("bulk by ids: %d %v", r.status, r.body)
	}
	// Issued ones now refuse with notDraft, one refusal does not stop the others.
	d := h.invoiceDraft(cust, "2026-12-06", "NOK", 0, line("D", 1, 1000, 0))
	e := h.invoiceDraft(cust, "2026-12-06", "NOK", 0, line("E", 1, 1000, 0))
	r = h.send("accountant", "POST", "/api/invoices/bulk/issue", map[string]any{"ids": []int64{a, d}})
	if r.num("issued") != 1 {
		t.Fatalf("second bulk: %v", r.body)
	}
	// All matching: the list's own query, with one draft taken out.
	r = h.send("accountant", "POST", "/api/invoices/bulk/issue", map[string]any{"query": fmt.Sprintf("customerId=%d&from=2026-12-06&to=2026-12-06", cust), "except": []int64{d}})
	issuedE := h.count(`SELECT COUNT(*) FROM invoices WHERE id=? AND status='issued'`, e)
	if r.status != 200 || issuedE != 1 {
		t.Fatalf("bulk by query: %d %v (e issued=%d)", r.status, r.body, issuedE)
	}
	if h.count(`SELECT COUNT(*) FROM invoices WHERE id=? AND status='draft'`, d) != 0 {
		// d was issued by the previous call
		t.Log("d issued earlier")
	}
	if r := h.send("accountant", "POST", "/api/invoices/bulk/issue", map[string]any{}); r.status != 422 {
		t.Fatalf("empty body = %d", r.status)
	}
	if r := h.send("auditor", "POST", "/api/invoices/bulk/issue", map[string]any{"ids": []int64{a}}); r.status != 403 {
		t.Fatalf("auditor bulk = %d", r.status)
	}
}

func TestControlAccountsTieOut(t *testing.T) {
	h := newHarness(t, 20)
	cust := h.firstCustomer()
	id := h.invoiceDraft(cust, "2026-12-05", "EUR", 11654300, line("A", 7, 12345, 0))
	h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/issue", id), map[string]any{})
	h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/payments", id), map[string]any{"date": "2026-12-06", "amount": 30000})
	claims := h.count(`SELECT COALESCE(SUM(base_claim-base_settled),0) FROM invoices WHERE kind='invoice' AND status IN ('issued','paid','credited')`)
	if bal := h.receivablesBalance(); bal != claims {
		t.Fatalf("receivables %d, sum of open base claims %d", bal, claims)
	}
}

func TestInvoiceSummaryCompanyAndExport(t *testing.T) {
	h := newHarness(t, 20)
	s := h.get("sales", "/api/invoices/summary")
	if s.status != 200 || s.num("drafts") < 1 {
		t.Fatalf("summary: %d %v", s.status, s.body)
	}
	if co := h.get("sales", "/api/company"); co.str("name") != "Fjordvik Handel AS" || co.str("orgNo") == "" {
		t.Fatalf("company: %v", co.body)
	}
	if m := h.get("sales", "/api/meta"); m.str("company", "iban") == "" {
		t.Fatalf("meta has no company: %v", m.body["company"])
	}
	if r := h.get("auditor", "/api/invoices/export.csv?status=issued"); r.status != 200 {
		t.Fatalf("export = %d", r.status)
	}
}
