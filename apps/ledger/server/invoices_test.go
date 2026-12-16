package main

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestInvoiceLifecycle(t *testing.T) {
	h := newHarness(t, 20)
	var cust int64
	if err := h.store.db.QueryRow(`SELECT id FROM customers WHERE country='NO' AND currency='NOK' ORDER BY id LIMIT 1`).Scan(&cust); err != nil {
		t.Fatal(err)
	}
	draft := map[string]any{"customerId": cust, "issueDate": "2026-12-05", "currency": "NOK",
		"lines": []map[string]any{{"description": "Consulting", "quantity": 10, "unitPrice": 150000, "vatBp": 2500}, {"description": "Travel", "quantity": 1, "unitPrice": 20000, "vatBp": 0}}}
	r := h.send("accountant", "POST", "/api/invoices", draft)
	if r.status != 201 || r.str("status") != "draft" || r.num("net") != 1520000 || r.num("vat") != 375000 || r.num("gross") != 1895000 {
		t.Fatalf("draft: %d %v", r.status, r.body)
	}
	id := int64(r.num("id"))
	path := fmt.Sprintf("/api/invoices/%d", id)
	// A draft with a bad line returns the field.
	badDraft := map[string]any{"customerId": cust, "issueDate": "05-12-2026", "currency": "NOK",
		"lines": []map[string]any{{"description": "", "quantity": 0, "unitPrice": -1, "vatBp": 7}}}
	if r := h.send("accountant", "POST", "/api/invoices", badDraft); r.status != 422 || r.field("issueDate") == "" || r.field("lines.0.description") == "" || r.field("lines.0.quantity") == "" || r.field("lines.0.vatBp") == "" {
		t.Fatalf("bad draft: %d %v", r.status, r.body)
	}
	// Edit the draft with the right revision, then with a stale one.
	draft["version"] = 1
	draft["note"] = "Edited"
	if r := h.send("accountant", "PUT", path, draft); r.status != 200 || r.num("version") != 2 {
		t.Fatalf("edit: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "PUT", path, draft); r.status != 409 {
		t.Fatalf("stale edit = %d", r.status)
	}
	issued := h.send("accountant", "POST", path+"/issue", map[string]any{})
	if issued.status != 200 || issued.str("status") != "issued" || !strings.HasPrefix(issued.str("number"), "INV-") || issued.num("outstanding") != 1895000 {
		t.Fatalf("issue: %d %v", issued.status, issued.body)
	}
	if r := h.send("accountant", "POST", path+"/issue", map[string]any{}); r.status != 409 {
		t.Fatalf("issue twice = %d", r.status)
	}
	if r := h.send("accountant", "PUT", path, draft); r.status != 409 {
		t.Fatalf("edit issued = %d", r.status)
	}
	// The entry balances and uses receivables, revenue and VAT.
	entry := h.get("auditor", fmt.Sprintf("/api/journal/%d", int64(issued.num("entryId"))))
	if entry.num("total") != 1895000 || entry.num("lines") != 4 { // receivables, revenue per VAT code (25 % and none), output VAT
		t.Fatalf("entry: %v", entry.body)
	}
	// Payments: too much, part, rest.
	pay := path + "/payments"
	if r := h.send("accountant", "POST", pay, map[string]any{"date": "2026-12-06", "amount": 2000000}); r.status != 422 || r.field("amount") == "" {
		t.Fatalf("overpay: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "POST", pay, map[string]any{"date": "2026-12-01", "amount": 100}); r.status != 422 || r.field("date") == "" {
		t.Fatalf("early payment: %d %v", r.status, r.body)
	}
	part := h.send("accountant", "POST", pay, map[string]any{"date": "2026-12-06", "amount": 1000000})
	if part.status != 201 || part.str("status") != "issued" || part.num("outstanding") != 895000 {
		t.Fatalf("part: %d %v", part.status, part.body)
	}
	if r := h.send("accountant", "POST", path+"/credit-note", map[string]any{"reason": "x"}); r.status != 409 {
		t.Fatalf("credit a paid invoice = %d", r.status)
	}
	rest := h.send("accountant", "POST", pay, map[string]any{"date": "2026-12-07", "amount": 895000})
	if rest.str("status") != "paid" || rest.num("outstanding") != 0 {
		t.Fatalf("rest: %v", rest.body)
	}
	// A second invoice gets a credit note.
	draft2 := map[string]any{"customerId": cust, "issueDate": "2026-12-08", "currency": "NOK",
		"lines": []map[string]any{{"description": "Hosting", "quantity": 1, "unitPrice": 80000, "vatBp": 2500}}}
	two := h.send("accountant", "POST", "/api/invoices", draft2)
	id2 := int64(two.num("id"))
	h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/issue", id2), map[string]any{})
	cn := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/credit-note", id2), map[string]any{})
	if cn.status != 422 || cn.field("reason") == "" {
		t.Fatalf("credit note without reason: %d %v", cn.status, cn.body)
	}
	cn = h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/credit-note", id2), map[string]any{"reason": "Cancelled order"})
	if cn.status != 201 || cn.str("kind") != "credit_note" || cn.num("gross") != -100000 || !strings.HasPrefix(cn.str("number"), "CN-") {
		t.Fatalf("credit note: %d %v", cn.status, cn.body)
	}
	if got := h.get("auditor", fmt.Sprintf("/api/invoices/%d", id2)); got.str("status") != "credited" || got.num("creditedBy") != cn.num("id") {
		t.Fatalf("original: %v", got.body)
	}
	// Drafts can be deleted; issued ones cannot.
	three := h.send("accountant", "POST", "/api/invoices", draft2)
	if r := h.send("accountant", "DELETE", fmt.Sprintf("/api/invoices/%d", int64(three.num("id"))), nil); r.status != 200 {
		t.Fatalf("delete draft = %d", r.status)
	}
	if r := h.send("accountant", "DELETE", path, nil); r.status != 409 {
		t.Fatalf("delete issued = %d", r.status)
	}
	// Lists filter by status, kind and text.
	if r := h.get("auditor", "/api/invoices?kind=credit_note"); r.num("total") < 1 {
		t.Fatalf("credit note filter: %v", r.body)
	}
	if r := h.get("auditor", "/api/invoices?overdue=true&sort=dueDate&dir=asc&pageSize=50"); r.status != 200 {
		t.Fatalf("overdue: %d", r.status)
	} else {
		for _, x := range r.items() {
			if x["overdue"] != true {
				t.Fatal("a non-overdue invoice in the overdue list")
			}
		}
	}
	if r := h.get("auditor", "/api/invoices?q="+issued.str("number")); r.num("total") != 1 {
		t.Fatalf("number search: %v", r.body)
	}
}

func TestBankReconciliation(t *testing.T) {
	h := newHarness(t, 10)
	r := h.get("accountant", "/api/bank/transactions?status=open&pageSize=200")
	var target map[string]any
	for _, b := range r.items() {
		if b["suggestedInvoiceId"] != nil && b["amount"].(float64) > 0 {
			target = b
			break
		}
	}
	if target == nil {
		t.Skip("this seed has no suggested match")
	}
	path := fmt.Sprintf("/api/bank/transactions/%d/reconcile", int64(target["id"].(float64)))
	if r := h.send("accountant", "POST", path, map[string]any{}); r.status != 422 || r.field("invoiceId") == "" {
		t.Fatalf("no invoice: %d %v", r.status, r.body)
	}
	ok := h.send("accountant", "POST", path, map[string]any{"invoiceId": target["suggestedInvoiceId"]})
	if ok.status != 201 && ok.status != 422 {
		t.Fatalf("reconcile: %d %v", ok.status, ok.body)
	}
	if ok.status == 201 {
		if again := h.send("accountant", "POST", path, map[string]any{"invoiceId": target["suggestedInvoiceId"]}); again.status != 409 {
			t.Fatalf("second match = %d", again.status)
		}
		if h.count(`SELECT COUNT(*) FROM bank_transactions WHERE id=? AND payment_id IS NOT NULL`, int64(target["id"].(float64))) != 1 {
			t.Fatal("the bank transaction was not linked")
		}
	}
}

func TestPeriodCloseWithApproval(t *testing.T) {
	h := newHarness(t, 20)
	periods := h.get("auditor", "/api/periods?pageSize=100")
	byLabel := map[string]map[string]any{}
	for _, p := range periods.items() {
		byLabel[p["label"].(string)] = p
	}
	if byLabel["2026-10"]["status"] != "closing" || byLabel["2026-09"]["status"] != "closed" || byLabel["2026-11"]["status"] != "open" {
		t.Fatalf("seeded states: %v %v %v", byLabel["2026-10"]["status"], byLabel["2026-09"]["status"], byLabel["2026-11"]["status"])
	}
	oct := int64(byLabel["2026-10"]["id"].(float64))
	nov := int64(byLabel["2026-11"]["id"].(float64))
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/periods/%d/approve-close", oct), map[string]any{}); r.status != 403 {
		t.Fatalf("accountant approve = %d", r.status)
	}
	// November cannot be requested while October is still waiting.
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/periods/%d/request-close", nov), map[string]any{}); r.status != 409 || r.str("code") != "earlierOpen" {
		t.Fatalf("out of order: %d %v", r.status, r.body)
	}
	ok := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/approve-close", oct), map[string]any{})
	if ok.status != 200 || ok.str("status") != "closed" || ok.str("closedBy") != "Kari Hansen" {
		t.Fatalf("approve: %d %v", ok.status, ok.body)
	}
	// Four eyes: the controller requests November (drafts first removed) and cannot approve it herself.
	if _, err := h.store.db.Exec(`DELETE FROM invoice_lines WHERE invoice_id IN (SELECT id FROM invoices WHERE status='draft')`); err != nil {
		t.Fatal(err)
	}
	if _, err := h.store.db.Exec(`DELETE FROM invoices WHERE status='draft'`); err != nil {
		t.Fatal(err)
	}
	req := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/request-close", nov), map[string]any{"note": "ready"})
	if req.status != 200 || req.str("status") != "closing" {
		t.Fatalf("request: %d %v", req.status, req.body)
	}
	if r := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/approve-close", nov), map[string]any{}); r.status != 403 || r.str("code") != "fourEyes" {
		t.Fatalf("self approval: %d %v", r.status, r.body)
	}
	if r := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/reject-close", nov), map[string]any{}); r.status != 422 || r.field("reason") == "" {
		t.Fatalf("reject without reason: %d %v", r.status, r.body)
	}
	if r := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/reject-close", nov), map[string]any{"reason": "Bank not matched"}); r.status != 200 || r.str("status") != "open" {
		t.Fatalf("reject: %d %v", r.status, r.body)
	}
	// Posting into a closed period is refused.
	if r := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-10-20", 1000)); r.status != 422 || r.field("date") == "" {
		t.Fatalf("post into closed: %d %v", r.status, r.body)
	}
}

func TestReportsAndSearch(t *testing.T) {
	h := newHarness(t, 10)
	d := h.get("auditor", "/api/reports/dashboard")
	months, _ := d.body["months"].([]any)
	if d.status != 200 || len(months) != 12 || d.num("receivables") <= 0 {
		t.Fatalf("dashboard: %d %v", d.status, d.body)
	}
	if first := months[0].(map[string]any)["month"]; first != "2026-01" {
		t.Fatalf("first month %v", first)
	}
	aged := h.get("auditor", "/api/reports/aged-receivables")
	rows, _ := aged.body["rows"].([]any)
	if aged.status != 200 || len(rows) == 0 {
		t.Fatalf("aged: %v", aged.body)
	}
	var sum float64
	for _, x := range rows {
		sum += x.(map[string]any)["total"].(float64)
	}
	if t0 := aged.body["totals"].(map[string]any)["total"].(float64); t0 != sum {
		t.Fatalf("aged totals %v != %v", t0, sum)
	}
	vat := h.get("auditor", "/api/reports/vat?from=2026-01-01&to=2026-12-31")
	if vat.status != 200 || vat.num("outputVat") <= 0 || vat.num("payable") != vat.num("outputVat")-vat.num("inputVat") {
		t.Fatalf("vat: %v", vat.body)
	}
	tb := h.get("auditor", "/api/reports/trial-balance")
	if tb.num("debit") != tb.num("credit") {
		t.Fatalf("trial balance does not balance: %v / %v", tb.num("debit"), tb.num("credit"))
	}
	s := h.get("auditor", "/api/search?q=bank")
	if s.status != 200 || len(s.items()) == 0 {
		t.Fatalf("search: %v", s.body)
	}
	if short := h.get("auditor", "/api/search?q=b"); len(short.items()) != 0 {
		t.Fatal("a one-letter search should return nothing")
	}
}

func TestCustomersAndNotFound(t *testing.T) {
	h := newHarness(t, 20)
	bad := h.send("accountant", "POST", "/api/customers", map[string]any{"name": "", "email": "nope", "country": "norway", "currency": "XXX", "paymentDays": 999})
	for _, f := range []string{"name", "email", "country", "currency", "paymentDays"} {
		if bad.field(f) == "" {
			t.Errorf("no message for %s", f)
		}
	}
	ok := h.send("accountant", "POST", "/api/customers", map[string]any{"name": "Test Customer AS", "email": "a@b.no", "country": "NO", "currency": "NOK", "paymentDays": 30, "vatNo": "123456789MVA"})
	if ok.status != 201 || !strings.HasPrefix(ok.str("number"), "C-") {
		t.Fatalf("create: %d %v", ok.status, ok.body)
	}
	if r := h.get("auditor", "/api/customers?q=Test+Customer"); r.num("total") != 1 {
		t.Fatalf("search: %v", r.body)
	}
	if r := h.get("auditor", "/api/customers?sort=outstanding&dir=desc&pageSize=5"); r.status != 200 || len(r.items()) != 5 {
		t.Fatalf("sort by outstanding: %d", r.status)
	}
	if r := h.get("auditor", "/api/customers/999999"); r.status != 404 || r.str("code") != "notFound" {
		t.Fatalf("missing: %d", r.status)
	}
	if r := h.get("auditor", "/api/nothing"); r.status != 404 {
		t.Fatalf("unknown route: %d", r.status)
	}
	// Non-JSON writes are refused before they touch anything.
	req := httptest.NewRequest("POST", "/api/customers", strings.NewReader("name=x"))
	req.AddCookie(&http.Cookie{Name: sessionCookie, Value: h.as("accountant")})
	req.Header.Set(idempotencyHeader, "form-1")
	rec := httptest.NewRecorder()
	h.server.ServeHTTP(rec, req)
	if rec.Code != 415 {
		t.Fatalf("form post = %d", rec.Code)
	}
}
