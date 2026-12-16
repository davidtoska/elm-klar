package main

import (
	"fmt"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

var lineSeq int64

type issuedInvoice struct {
	id            int64
	number, kid   string
	gross, custID int64
}

// issued makes an issued NOK invoice of 37 500 (3 x 100.00 and 25 % VAT) for a customer.
func (h *harness) issued(cust int64, qty int64) issuedInvoice {
	h.t.Helper()
	id := h.invoiceDraft(cust, "2026-12-05", "NOK", 0, line("Rope", qty, 10000, 2500))
	r := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/issue", id), map[string]any{})
	if r.status != 200 {
		h.t.Fatalf("issue: %d %v", r.status, r.body)
	}
	return issuedInvoice{id: id, number: r.str("number"), kid: r.str("kid"), gross: int64(r.num("gross")), custID: cust}
}

// addLine puts an open line on the operating account and returns its id.
func (h *harness) addLine(date, text, kid, counterparty string, amount int64) int64 {
	h.t.Helper()
	n := atomic.AddInt64(&lineSeq, 1)
	res, err := h.store.db.Exec(`INSERT INTO bank_transactions(txn_date,description,reference,amount,currency,bank_account_id,kid,counterparty,fingerprint,status)
 VALUES(?,?,?,?,'NOK',1,?,?,?,'open')`, date, text, "", amount, kid, counterparty, fmt.Sprintf("test-%d", n))
	if err != nil {
		h.t.Fatal(err)
	}
	id, _ := res.LastInsertId()
	return id
}

func (h *harness) suggestions(id int64) []map[string]any {
	h.t.Helper()
	r := h.get("accountant", fmt.Sprintf("/api/bank/transactions/%d/suggestions", id))
	if r.status != 200 {
		h.t.Fatalf("suggestions: %d %v", r.status, r.body)
	}
	return r.items()
}

func (h *harness) matchInvoice(line int64, inv issuedInvoice, amount int64) reply {
	return h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/match", line),
		map[string]any{"parts": []map[string]any{{"kind": "payment", "invoiceId": inv.id, "amount": amount}}})
}

func (h *harness) status(line int64) string {
	var s string
	if err := h.store.db.QueryRow(`SELECT status FROM bank_transactions WHERE id=?`, line).Scan(&s); err != nil {
		h.t.Fatal(err)
	}
	return s
}

func (h *harness) invoiceState(id int64) (string, int) {
	var s string
	var paid int
	if err := h.store.db.QueryRow(`SELECT status,paid_amount FROM invoices WHERE id=?`, id).Scan(&s, &paid); err != nil {
		h.t.Fatal(err)
	}
	return s, paid
}

func TestSuggestKidExact(t *testing.T) {
	h := newHarness(t, 20)
	inv := h.issued(h.firstCustomer(), 3)
	line := h.addLine("2026-12-10", "Betaling", inv.kid, "", inv.gross)
	s := h.suggestions(line)
	if len(s) == 0 || s[0]["score"].(float64) != 100 || s[0]["badge"] != "kid" || s[0]["acceptable"] != true {
		t.Fatalf("suggestions: %v", s)
	}
	if first := s[0]["invoices"].([]any)[0].(map[string]any); int64(first["id"].(float64)) != inv.id {
		t.Fatalf("wrong invoice: %v", first)
	}
}

func TestSuggestKidPartial(t *testing.T) {
	h := newHarness(t, 20)
	inv := h.issued(h.firstCustomer(), 3)
	part := h.addLine("2026-12-10", "Delbetaling", inv.kid, "", 10000)
	s := h.suggestions(part)
	if len(s) == 0 || s[0]["score"].(float64) != 95 || s[0]["difference"].(float64) != float64(10000-inv.gross) || s[0]["acceptable"] != true {
		t.Fatalf("part payment: %v", s)
	}
	over := h.addLine("2026-12-10", "For mye", inv.kid, "", inv.gross+2500)
	s = h.suggestions(over)
	if len(s) == 0 || s[0]["score"].(float64) != 95 || s[0]["difference"].(float64) != 2500 || s[0]["acceptable"] != false {
		t.Fatalf("overpayment: %v", s)
	}
	if r := h.matchInvoice(part, inv, 10000); r.status != 200 {
		t.Fatalf("match part: %d %v", r.status, r.body)
	}
	if st, paid := h.invoiceState(inv.id); st != "issued" || paid != 10000 {
		t.Fatalf("after part payment: %s %d", st, paid)
	}
}

func TestSuggestInvoiceNumberInText(t *testing.T) {
	h := newHarness(t, 20)
	inv := h.issued(h.firstCustomer(), 3)
	line := h.addLine("2026-12-10", "Betaling faktura "+strings.ToLower(inv.number)+" takk", "", "", inv.gross)
	s := h.suggestions(line)
	if len(s) == 0 || s[0]["score"].(float64) != 90 || s[0]["badge"] != "number" {
		t.Fatalf("suggestions: %v", s)
	}
	wrong := h.addLine("2026-12-10", "Betaling "+inv.number, "", "", inv.gross+1)
	for _, x := range h.suggestions(wrong) {
		if x["score"].(float64) == 90 {
			t.Fatalf("the number with another amount scored 90: %v", x)
		}
	}
}

func TestSuggestCombination(t *testing.T) {
	h := newHarness(t, 20)
	cust := h.firstCustomer()
	if _, err := h.store.db.Exec(`UPDATE invoices SET status='paid',paid_amount=gross WHERE customer_id=? AND kind='invoice' AND status='issued'`, cust); err != nil {
		t.Fatal(err)
	}
	a, b := h.issued(cust, 3), h.issued(cust, 2)
	var name string
	_ = h.store.db.QueryRow(`SELECT name FROM customers WHERE id=?`, cust).Scan(&name)
	line := h.addLine("2026-12-10", "Samlet betaling", "", name, a.gross+b.gross)
	s := h.suggestions(line)
	if len(s) == 0 || s[0]["score"].(float64) != 80 || s[0]["badge"] != "invoices" || len(s[0]["invoices"].([]any)) != 2 {
		t.Fatalf("combination: %v", s)
	}
	r := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/match", line), map[string]any{"parts": []map[string]any{
		{"kind": "payment", "invoiceId": a.id, "amount": a.gross}, {"kind": "payment", "invoiceId": b.id, "amount": b.gross}}})
	if r.status != 200 || h.status(line) != "matched" || h.count(`SELECT COUNT(*) FROM bank_matches WHERE bank_txn_id=?`, line) != 2 {
		t.Fatalf("match two: %d %v", r.status, r.body)
	}
	if st, _ := h.invoiceState(b.id); st != "paid" {
		t.Fatalf("second invoice is %s", st)
	}
}

func TestSuggestExistingPayment(t *testing.T) {
	h := newHarness(t, 20)
	inv := h.issued(h.firstCustomer(), 3)
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/payments", inv.id), map[string]any{"date": "2026-12-10", "amount": inv.gross}); r.status != 201 {
		t.Fatalf("hand payment: %d %v", r.status, r.body)
	}
	line := h.addLine("2026-12-11", "Innbetaling uten kid", "", "", inv.gross)
	s := h.suggestions(line)
	var entry any
	for _, x := range s {
		if x["kind"] == "existing" && x["score"].(float64) == 85 {
			entry = x["entryId"]
		}
	}
	if entry == nil {
		t.Fatalf("no already-in-the-ledger suggestion: %v", s)
	}
	entries := h.count(`SELECT COUNT(*) FROM journal_entries`)
	r := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/match", line),
		map[string]any{"parts": []map[string]any{{"kind": "existing", "entryId": entry, "amount": inv.gross}}})
	if r.status != 200 || h.status(line) != "matched" {
		t.Fatalf("link: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM journal_entries`) != entries {
		t.Fatal("linking an existing entry posted something")
	}
	if st, paid := h.invoiceState(inv.id); st != "paid" || int64(paid) != inv.gross {
		t.Fatalf("invoice changed: %s %d", st, paid)
	}
	again := h.addLine("2026-12-11", "Samme igjen", "", "", inv.gross)
	for _, x := range h.suggestions(again) {
		if x["kind"] == "existing" {
			t.Fatalf("a linked entry is suggested twice: %v", x)
		}
	}
}

func TestMatchTwiceIsConflict(t *testing.T) {
	h := newHarness(t, 20)
	inv := h.issued(h.firstCustomer(), 3)
	line := h.addLine("2026-12-10", "Betaling", inv.kid, "", inv.gross)
	if r := h.matchInvoice(line, inv, inv.gross); r.status != 200 || r.str("status") != "matched" {
		t.Fatalf("first: %d %v", r.status, r.body)
	}
	r := h.send("controller", "POST", fmt.Sprintf("/api/bank/transactions/%d/match", line),
		map[string]any{"parts": []map[string]any{{"kind": "payment", "invoiceId": inv.id, "amount": inv.gross}}})
	if r.status != 409 || r.str("code") != "alreadyMatched" || !strings.Contains(r.str("message"), "Anna") {
		t.Fatalf("second: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM payments WHERE invoice_id=?`, inv.id) != 1 {
		t.Fatal("two payments for one line")
	}
	if r := h.send("sales", "POST", fmt.Sprintf("/api/bank/transactions/%d/ignore", line), map[string]any{}); r.status != 403 {
		t.Fatalf("sales reconciles: %d", r.status)
	}
}

func TestUnmatchReversesPayment(t *testing.T) {
	h := newHarness(t, 20)
	inv := h.issued(h.firstCustomer(), 3)
	before := h.receivablesBalance()
	line := h.addLine("2026-12-10", "Betaling", inv.kid, "", inv.gross)
	h.matchInvoice(line, inv, inv.gross)
	if st, _ := h.invoiceState(inv.id); st != "paid" || h.receivablesBalance() != before-int(inv.gross) {
		t.Fatalf("after match: %s %d", st, h.receivablesBalance())
	}
	r := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/unmatch", line), map[string]any{})
	if r.status != 200 || r.str("status") != "open" {
		t.Fatalf("unmatch: %d %v", r.status, r.body)
	}
	if st, paid := h.invoiceState(inv.id); st != "issued" || paid != 0 || h.receivablesBalance() != before {
		t.Fatalf("after unmatch: %s %d receivables %d, want %d", st, paid, h.receivablesBalance(), before)
	}
	if h.count(`SELECT COUNT(*) FROM payments WHERE invoice_id=? AND reversed_entry_id IS NOT NULL`, inv.id) != 1 ||
		h.count(`SELECT COUNT(*) FROM bank_matches WHERE bank_txn_id=?`, line) != 0 {
		t.Fatal("payment not marked reversed or link left")
	}
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/unmatch", line), map[string]any{}); r.status != 409 {
		t.Fatalf("unmatch of an open line: %d", r.status)
	}
	// Matched again, then its month closes: the undo is refused and nothing moves.
	h.matchInvoice(line, inv, inv.gross)
	if _, err := h.store.db.Exec(`UPDATE periods SET status='closed' WHERE label='2026-12'`); err != nil {
		t.Fatal(err)
	}
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/unmatch", line), map[string]any{}); r.status != 409 || r.str("code") != "periodClosed" {
		t.Fatalf("closed period: %d %v", r.status, r.body)
	}
	if h.status(line) != "matched" {
		t.Fatal("a refused undo changed the line")
	}
}

func TestAcceptExactOnlyScore100(t *testing.T) {
	h := newHarness(t, 20)
	cust := h.firstCustomer()
	a, b := h.issued(cust, 3), h.issued(cust, 2)
	exact := h.addLine("2026-12-10", "Betaling", a.kid, "", a.gross)
	partial := h.addLine("2026-12-10", "Delbetaling", b.kid, "", 5000)
	byNumber := h.addLine("2026-12-10", "Betaling "+b.number, "", "", b.gross)
	r := h.send("accountant", "POST", "/api/bank/transactions/accept-exact", map[string]any{"bankAccountId": 1})
	if r.status != 201 || r.num("count") < 1 {
		t.Fatalf("accept: %d %v", r.status, r.body)
	}
	if h.status(exact) != "matched" || h.status(partial) != "open" || h.status(byNumber) != "open" {
		t.Fatalf("statuses: %s %s %s", h.status(exact), h.status(partial), h.status(byNumber))
	}
	// The seed's own open lines with a score of 100 went in the same batch; nothing else did.
	if h.count(`SELECT COUNT(*) FROM bank_matches WHERE batch_id=? AND kind='payment'`, int64(r.num("batchId"))) != int(r.num("count")) {
		t.Fatalf("batch rows differ from the count: %v", r.body)
	}
	if again := h.send("accountant", "POST", "/api/bank/transactions/accept-exact", map[string]any{"bankAccountId": 1}); again.num("count") != 0 {
		t.Fatalf("second accept: %v", again.body)
	}
}

func TestBatchUndo(t *testing.T) {
	h := newHarness(t, 20)
	cust := h.firstCustomer()
	a, b := h.issued(cust, 3), h.issued(cust, 2)
	la := h.addLine("2026-12-10", "Betaling", a.kid, "", a.gross)
	lb := h.addLine("2026-12-10", "Betaling", b.kid, "", b.gross)
	before := h.receivablesBalance()
	r := h.send("accountant", "POST", "/api/bank/transactions/accept-exact", map[string]any{"bankAccountId": 1})
	batch := int64(r.num("batchId"))
	if r.status != 201 || h.status(la) != "matched" || h.status(lb) != "matched" {
		t.Fatalf("accept: %d %v", r.status, r.body)
	}
	u := h.send("accountant", "POST", fmt.Sprintf("/api/bank/batches/%d/undo", batch), map[string]any{})
	if u.status != 200 || u.num("count") != r.num("count") {
		t.Fatalf("undo: %d %v", u.status, u.body)
	}
	if h.status(la) != "open" || h.status(lb) != "open" || h.receivablesBalance() != before {
		t.Fatalf("after undo: %s %s %d want %d", h.status(la), h.status(lb), h.receivablesBalance(), before)
	}
	if st, _ := h.invoiceState(a.id); st != "issued" {
		t.Fatalf("invoice is %s", st)
	}
	if again := h.send("accountant", "POST", fmt.Sprintf("/api/bank/batches/%d/undo", batch), map[string]any{}); again.status != 404 {
		t.Fatalf("second undo: %d", again.status)
	}
	// Accepting again works (the lines are open again) and a new batch has a new id.
	if r2 := h.send("accountant", "POST", "/api/bank/transactions/accept-exact", map[string]any{"bankAccountId": 1}); r2.num("batchId") == r.num("batchId") || h.status(la) != "matched" {
		t.Fatalf("accept again: %v", r2.body)
	}
}

func TestBankMatchedMeansFullyAllocated(t *testing.T) {
	h := newHarness(t, 20)
	check := func(when string) {
		t.Helper()
		if n := h.count(`SELECT COUNT(*) FROM bank_transactions b WHERE b.status='matched' AND b.amount<>(SELECT COALESCE(SUM(m.amount),0) FROM bank_matches m WHERE m.bank_txn_id=b.id)`); n != 0 {
			t.Fatalf("%s: %d matched lines whose links do not add up", when, n)
		}
		if n := h.count(`SELECT COUNT(*) FROM bank_transactions b WHERE b.status<>'matched' AND EXISTS (SELECT 1 FROM bank_matches m WHERE m.bank_txn_id=b.id)`); n != 0 {
			t.Fatalf("%s: %d lines with links that are not matched", when, n)
		}
	}
	check("seed")
	diff := func() float64 {
		for _, a := range h.get("accountant", "/api/bank/accounts").items() {
			if a["id"].(float64) == 1 {
				return a["difference"].(float64)
			}
		}
		t.Fatal("no account 1")
		return 0
	}
	start := diff()
	inv := h.issued(h.firstCustomer(), 3)
	line := h.addLine("2026-12-10", "Betaling", inv.kid, "", inv.gross)
	if diff() != start {
		t.Fatalf("a new open line changed the difference: %v", diff())
	}
	h.matchInvoice(line, inv, inv.gross)
	check("matched")
	if diff() != start {
		t.Fatalf("difference after match %v, before %v", diff(), start)
	}
	h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/unmatch", line), map[string]any{})
	check("unmatched")
	if diff() != start {
		t.Fatalf("difference after undo %v, before %v", diff(), start)
	}
	// Parts that do not add up are refused and leave nothing behind.
	r := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/match", line),
		map[string]any{"parts": []map[string]any{{"kind": "payment", "invoiceId": inv.id, "amount": inv.gross - 1}}})
	if r.status != 422 || r.field("parts") == "" || h.status(line) != "open" {
		t.Fatalf("short parts: %d %v", r.status, r.body)
	}
	if ig := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/ignore", line), map[string]any{}); ig.status != 200 || ig.str("status") != "ignored" {
		t.Fatalf("ignore: %d %v", ig.status, ig.body)
	}
	if rs := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/restore", line), map[string]any{}); rs.status != 200 || rs.str("status") != "open" {
		t.Fatalf("restore: %d %v", rs.status, rs.body)
	}
	check("ignored and restored")
}

func TestSuggestionsAreFast(t *testing.T) {
	h := newHarness(t, 20)
	r := h.get("accountant", "/api/bank/transactions?status=open&pageSize=20")
	start := time.Now()
	n := 0
	for _, b := range r.items() {
		h.suggestions(int64(b["id"].(float64)))
		n++
	}
	if n == 0 {
		t.Skip("no open lines")
	}
	if per := time.Since(start) / time.Duration(n); per > 100*time.Millisecond {
		t.Fatalf("%v per line", per)
	}
}

func TestImportReviewCountsExactAndCommitAccepts(t *testing.T) {
	h := newHarness(t, 20)
	inv := h.issued(h.firstCustomer(), 3)
	csv := fmt.Sprintf("date,text,amount,reference,kid\n2026-12-10,Betaling,%s,,%s\n2026-12-10,Kaffe,-45.00,,\n", decimal(inv.gross), inv.kid)
	staged := h.stage([]byte(csv), "exact.csv")
	if staged.num("exactCount") != 1 {
		t.Fatalf("exactCount: %v", staged.body)
	}
	id := staged.num("id")
	r := h.send("accountant", "POST", fmt.Sprintf("/api/bank/imports/%d/commit", int64(id)), map[string]any{"acceptExact": true})
	if r.status != 200 || r.num("accepted", "count") != 1 || r.num("accepted", "sum") != float64(inv.gross) {
		t.Fatalf("commit: %d %v", r.status, r.body)
	}
	if st, _ := h.invoiceState(inv.id); st != "paid" {
		t.Fatalf("invoice is %s", st)
	}
	if h.count(`SELECT COUNT(*) FROM bank_transactions WHERE import_id=? AND status='open'`, int64(id)) != 1 {
		t.Fatal("the unmatched line should stay open")
	}
}
