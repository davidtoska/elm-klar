package main

import (
	"fmt"
	"sync/atomic"
	"testing"
)

// addLineOn puts an open NOK line on a bank account and returns its id.
func (h *harness) addLineOn(account int64, date, text, kid string, amount int64) int64 {
	h.t.Helper()
	n := atomic.AddInt64(&lineSeq, 1)
	res, err := h.store.db.Exec(`INSERT INTO bank_transactions(txn_date,description,reference,amount,currency,bank_account_id,kid,counterparty,fingerprint,status)
 VALUES(?,?,?,?,'NOK',?,?,'',?,'open')`, date, text, "", amount, account, kid, fmt.Sprintf("parts-%d", n))
	if err != nil {
		h.t.Fatal(err)
	}
	id, _ := res.LastInsertId()
	return id
}

func (h *harness) matchParts(line int64, parts ...map[string]any) reply {
	return h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/match", line), map[string]any{"parts": parts})
}

func TestMatchSplitMustSum(t *testing.T) {
	h := newHarness(t, 20)
	line := h.addLine("2026-12-10", "Telenor", "", "", -10000)
	acct := h.accountID("6900")
	r := h.matchParts(line, map[string]any{"kind": "entry", "accountId": acct, "amount": -6000}, map[string]any{"kind": "entry", "accountId": acct, "amount": -3000})
	if r.status != 422 || r.field("parts") == "" || h.status(line) != "open" {
		t.Fatalf("short split: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM journal_entries WHERE source='bank' AND source_id=?`, line) != 0 {
		t.Fatal("a refused split left an entry")
	}
	r = h.matchParts(line, map[string]any{"kind": "entry", "accountId": acct, "amount": -6000}, map[string]any{"kind": "entry", "accountId": h.accountID("6800"), "amount": -4000})
	if r.status != 200 || r.str("status") != "matched" || h.count(`SELECT COUNT(*) FROM bank_matches WHERE bank_txn_id=?`, line) != 2 {
		t.Fatalf("split: %d %v", r.status, r.body)
	}
}

func TestMatchCreatesEntryWithVat(t *testing.T) {
	h := newHarness(t, 20)
	line := h.addLine("2026-12-10", "Telenor desember", "", "", -12500)
	r := h.matchParts(line, map[string]any{"kind": "entry", "accountId": h.accountID("6900"), "vatCode": "1", "amount": -12500})
	if r.status != 200 || r.str("status") != "matched" {
		t.Fatalf("match: %d %v", r.status, r.body)
	}
	var entry int64
	h.store.db.QueryRow(`SELECT entry_id FROM bank_matches WHERE bank_txn_id=?`, line).Scan(&entry)
	if h.count(`SELECT COUNT(*) FROM journal_lines WHERE entry_id=? AND generated=1 AND debit=2500`, entry) != 1 ||
		h.count(`SELECT COUNT(*) FROM journal_lines WHERE entry_id=? AND account_id=? AND debit=10000`, entry, h.accountID("6900")) != 1 ||
		h.count(`SELECT COUNT(*) FROM journal_lines WHERE entry_id=? AND account_id=? AND credit=12500`, entry, h.accountID("1920")) != 1 {
		t.Fatalf("entry %d has the wrong lines", entry)
	}
	if e := h.get("accountant", fmt.Sprintf("/api/journal/%d", entry)); e.num("bankAccountId") != 1 || e.str("bankLine") != "Telenor desember" {
		t.Fatalf("the entry does not name its bank line: %v", e.body)
	}
	// Unmatch reverses the entry and the line is open again.
	u := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/unmatch", line), map[string]any{})
	if u.status != 200 || u.str("status") != "open" || h.count(`SELECT COUNT(*) FROM journal_entries WHERE reverses_id=?`, entry) != 1 {
		t.Fatalf("unmatch: %d %v", u.status, u.body)
	}
	// A part with a wrong direction or a header account is refused.
	if r := h.matchParts(line, map[string]any{"kind": "entry", "accountId": h.accountID("6900"), "amount": 12500}); r.status != 422 {
		t.Fatalf("wrong direction: %d", r.status)
	}
}

func TestOverpaymentGoesToAdvance(t *testing.T) {
	h := newHarness(t, 20)
	advance0 := h.count(`SELECT COALESCE(SUM(credit-debit),0) FROM journal_lines WHERE account_id=?`, h.accountID("2900"))
	inv := h.issued(h.firstCustomer(), 3)
	line := h.addLine("2026-12-10", "Betaling", inv.kid, "", inv.gross+5000)
	r := h.matchParts(line, map[string]any{"kind": "payment", "invoiceId": inv.id, "amount": inv.gross}, map[string]any{"kind": "advance", "customerId": inv.custID, "amount": 5000})
	if r.status != 200 || r.str("status") != "matched" {
		t.Fatalf("match: %d %v", r.status, r.body)
	}
	if st, _ := h.invoiceState(inv.id); st != "paid" {
		t.Fatalf("invoice %s", st)
	}
	if h.count(`SELECT COALESCE(SUM(credit-debit),0) FROM journal_lines WHERE account_id=?`, h.accountID("2900")) != advance0+5000 {
		t.Fatal("the advance is not on 2900")
	}
	// Unmatch frees everything.
	u := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/unmatch", line), map[string]any{})
	if u.status != 200 || h.count(`SELECT COALESCE(SUM(credit-debit),0) FROM journal_lines WHERE account_id=?`, h.accountID("2900")) != advance0 {
		t.Fatalf("unmatch: %d %v", u.status, u.body)
	}
	if st, _ := h.invoiceState(inv.id); st != "issued" {
		t.Fatalf("invoice after undo %s", st)
	}
}

func TestSuggestTransfer(t *testing.T) {
	h := newHarness(t, 20)
	out := h.addLineOn(1, "2026-12-10", "Til sparekonto", "", -777700)
	in := h.addLineOn(2, "2026-12-11", "Fra driftskonto", "", 777700)
	s := h.suggestions(out)
	if len(s) == 0 || s[0]["score"].(float64) != 40 || s[0]["kind"] != "transfer" || int64(s[0]["otherLineId"].(float64)) != in {
		t.Fatalf("suggestions: %v", s)
	}
	r := h.matchParts(out, map[string]any{"kind": "transfer", "otherLineId": in, "amount": -777700})
	if r.status != 200 || h.status(out) != "matched" || h.status(in) != "matched" {
		t.Fatalf("transfer: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(DISTINCT entry_id) FROM bank_matches WHERE bank_txn_id IN (?,?)`, out, in) != 1 {
		t.Fatal("one entry should carry both lines")
	}
	u := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/unmatch", in), map[string]any{})
	if u.status != 200 || h.status(out) != "open" || h.status(in) != "open" {
		t.Fatalf("unmatch: %d %v", u.status, u.body)
	}
	// Not the same direction, or the same account: no suggestion.
	same := h.addLineOn(1, "2026-12-11", "Samme konto", "", 777700)
	if s := h.suggestions(out); len(s) == 0 || int64(s[0]["otherLineId"].(float64)) == same {
		t.Fatalf("same account suggested: %v", s)
	}
}

func TestMatchForeignInvoiceImpliedRate(t *testing.T) {
	h := newHarness(t, 20)
	id := h.invoiceDraft(h.firstCustomer(), "2026-12-05", "EUR", 11654300, line("A", 1, 100000, 0))
	is := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/issue", id), map[string]any{})
	if is.status != 200 {
		t.Fatalf("issue: %d %v", is.status, is.body)
	}
	kid := is.str("kid")
	// 1000.00 EUR is about 11 650 NOK; the bank got 11 600.00.
	line := h.addLine("2026-12-12", "Betaling EUR", kid, "", 1160000)
	s := h.suggestions(line)
	if len(s) == 0 || s[0]["impliedRatePpm"].(float64) == 0 || s[0]["acceptable"] != true {
		t.Fatalf("suggestions: %v", s)
	}
	too := h.addLine("2026-12-12", "For lite", kid, "", 900000)
	if r := h.matchParts(too, map[string]any{"kind": "payment", "invoiceId": id, "amount": 900000}); r.status != 422 {
		t.Fatalf("outside 10 percent: %d %v", r.status, r.body)
	}
	before := h.receivablesBalance()
	r := h.matchParts(line, map[string]any{"kind": "payment", "invoiceId": id, "amount": 1160000})
	if r.status != 200 || r.str("status") != "matched" {
		t.Fatalf("match: %d %v", r.status, r.body)
	}
	if st, paid := h.invoiceState(id); st != "paid" || paid != 100000 {
		t.Fatalf("invoice %s %d", st, paid)
	}
	if after := h.receivablesBalance(); after != before-1165430 {
		t.Fatalf("receivables %d, want %d", after, before-1165430)
	}
	if h.count(`SELECT COALESCE(SUM(base_credit-base_debit),0) FROM journal_lines WHERE account_id=?`, h.accountID("8160")) != 0 {
		// 11 600.00 received against 11 654.30 claimed: a loss of 54.30 on 8160 (debit), so credit-debit is -5430.
		if h.count(`SELECT COALESCE(SUM(base_debit-base_credit),0) FROM journal_lines WHERE account_id=?`, h.accountID("8160")) < 5430 {
			t.Fatal("the difference is not on fx_loss")
		}
	} else {
		t.Fatal("no exchange loss posted")
	}
	if u := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/unmatch", line), map[string]any{}); u.status != 200 || h.receivablesBalance() != before {
		t.Fatalf("unmatch: %d %v", u.status, u.body)
	}
}

func TestSearchByAmount(t *testing.T) {
	h := newHarness(t, 20)
	line := h.addLine("2026-12-10", "Noe helt annet", "", "", -123456)
	r := h.get("accountant", "/api/bank/transactions?q=1234,56")
	found := false
	for _, it := range r.items() {
		found = found || int64(it["id"].(float64)) == line
	}
	if !found {
		t.Fatalf("bank search by amount: %v", r.body)
	}
	inv := h.issued(h.firstCustomer(), 3)
	ir := h.get("accountant", fmt.Sprintf("/api/invoices?q=%s", decimal(inv.gross)))
	found = false
	for _, it := range ir.items() {
		found = found || int64(it["id"].(float64)) == inv.id
	}
	if !found {
		t.Fatalf("invoice search by amount: %v", ir.body)
	}
}

func TestSeededLinesAllReconcile(t *testing.T) {
	h := newHarness(t, 20)
	start := map[float64]float64{}
	for _, a := range h.get("accountant", "/api/bank/accounts").items() {
		start[a["id"].(float64)] = a["difference"].(float64)
	}
	rows, err := h.store.db.Query(`SELECT id,amount FROM bank_transactions WHERE status='open'`)
	if err != nil {
		t.Fatal(err)
	}
	type l struct{ id, amount int64 }
	var open []l
	for rows.Next() {
		var x l
		rows.Scan(&x.id, &x.amount)
		open = append(open, x)
	}
	rows.Close()
	acct := h.accountID("6900")
	for i, x := range open {
		if i%2 == 0 {
			if r := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/ignore", x.id), map[string]any{}); r.status != 200 {
				t.Fatalf("ignore %d: %d %v", x.id, r.status, r.body)
			}
			continue
		}
		part := map[string]any{"kind": "entry", "accountId": acct, "amount": x.amount}
		if x.amount > 0 {
			part["accountId"] = h.accountID("3000")
		}
		if r := h.matchParts(x.id, part); r.status == 422 { // a closed month: the line is ignored instead
			if ig := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/ignore", x.id), map[string]any{}); ig.status != 200 {
				t.Fatalf("ignore %d: %d", x.id, ig.status)
			}
		} else if r.status != 200 {
			t.Fatalf("entry %d: %d %v", x.id, r.status, r.body)
		}
	}
	for _, a := range h.get("accountant", "/api/bank/accounts").items() {
		if a["openCount"].(float64) != 0 || a["difference"].(float64) != start[a["id"].(float64)] {
			t.Fatalf("account %v: open %v difference %v", a["id"], a["openCount"], a["difference"])
		}
	}
}
