package main

import (
	"fmt"
	"testing"
)

func stmtRows(r reply, key string) []map[string]any {
	out := []map[string]any{}
	list, _ := r.body[key].([]any)
	for _, x := range list {
		out = append(out, x.(map[string]any))
	}
	return out
}

func TestTrialBalanceBalances(t *testing.T) {
	h := newHarness(t, 10)
	for _, q := range []string{"", "?from=2026-01-01&to=2026-12-31", "?from=2026-05-01&to=2026-05-31", "?from=2025-03-01&to=2025-03-31"} {
		r := h.get("auditor", "/api/reports/trial-balance"+q)
		if r.status != 200 || r.body["balanced"] != true || r.num("debit") != r.num("credit") || r.num("opening") != 0 || r.num("closing") != 0 {
			t.Fatalf("trial balance %q: %d %v", q, r.status, r.body)
		}
		var closing float64
		for _, row := range stmtRows(r, "rows") {
			if row["opening"].(float64)+row["debit"].(float64)-row["credit"].(float64) != row["closing"].(float64) {
				t.Fatalf("row does not add up: %v", row)
			}
			closing += row["closing"].(float64)
		}
		if closing != 0 {
			t.Fatalf("closing balances add to %v", closing)
		}
	}
	if r := h.get("auditor", "/api/reports/trial-balance?from=2026-05-01&to=2026-04-01"); r.status != 422 {
		t.Errorf("from after to: %d", r.status)
	}
	if r := h.get("sales", "/api/reports/trial-balance"); r.status != 403 {
		t.Errorf("sales may not read the trial balance: %d", r.status)
	}
	if r := h.get("auditor", "/api/reports/trial-balance/export.csv?from=2026-01-01"); r.status != 200 {
		t.Errorf("export: %d", r.status)
	}
}

func TestProfitLossCompare(t *testing.T) {
	h := newHarness(t, 10)
	base := "/api/reports/profit-loss?from=2026-04-01&to=2026-06-30"
	last := h.get("controller", base+"&compare=lastYear")
	prev := h.get("controller", base+"&compare=previous")
	if last.status != 200 || prev.status != 200 {
		t.Fatalf("%d %d", last.status, prev.status)
	}
	if last.str("compareFrom") != "2025-04-01" || last.str("compareTo") != "2025-06-30" {
		t.Errorf("same period last year: %v", last.body)
	}
	if prev.str("compareFrom") != "2026-01-01" || prev.str("compareTo") != "2026-03-31" {
		t.Errorf("previous period: %v", prev.body)
	}
	// "Last year" shows last year's figures, not zeros: the same as a plain request for that range.
	plain := h.get("controller", "/api/reports/profit-loss?from=2025-04-01&to=2025-06-30")
	lt, pt := last.body["compareTotals"].(map[string]any), plain.body["totals"].(map[string]any)
	if lt["revenue"].(float64) == 0 || lt["result"] != pt["result"] || lt["revenue"] != pt["revenue"] {
		t.Errorf("comparison %v, last year itself %v", lt, pt)
	}
	// The subtotals follow from the sections.
	tt := last.body["totals"].(map[string]any)
	n := func(k string) float64 { return tt[k].(float64) }
	if n("grossProfit") != n("revenue")-n("goods") || n("operatingResult") != n("grossProfit")-n("payroll")-n("other") || n("result") != n("operatingResult")-n("financial") {
		t.Errorf("subtotals: %v", tt)
	}
	if r := h.get("controller", base+"&compare=nonsense"); r.status != 422 {
		t.Errorf("unknown comparison: %d", r.status)
	}
	if r := h.get("controller", "/api/reports/profit-loss/export.csv?from=2026-01-01&compare=previous"); r.status != 200 {
		t.Errorf("export: %d", r.status)
	}
}

func TestBalanceSheetEquation(t *testing.T) {
	h := newHarness(t, 10)
	for _, at := range []string{"2025-06-30", "2025-12-31", "2026-05-31", "2026-12-13"} {
		r := h.get("auditor", "/api/reports/balance-sheet?at="+at+"&compare=lastYear")
		if r.status != 200 || r.body["balanced"] != true || r.num("assets") != r.num("liabilities")+r.num("equity") || r.num("assets") == 0 {
			t.Fatalf("balance sheet at %s: %d %v", at, r.status, r.body)
		}
		if r.num("compareAssets") != r.num("compareLiabilities")+r.num("compareEquity") {
			t.Errorf("the comparison date does not balance at %s: %v", at, r.body)
		}
	}
	// Retained earnings and this year's result, read two ways.
	r := h.get("auditor", "/api/reports/balance-sheet?at=2026-12-13")
	pl := h.get("auditor", "/api/reports/profit-loss?from=2026-01-01&to=2026-12-13")
	if r.num("resultYear") != pl.body["totals"].(map[string]any)["result"].(float64) {
		t.Errorf("result this year %v, profit and loss %v", r.num("resultYear"), pl.body["totals"])
	}
	if r.num("retainedPrior") == 0 {
		t.Errorf("no prior years in the retained earnings")
	}
}

// TestDrillDownSumsAgree: every amount of the three statements equals the total of the account
// ledger the link opens, for the same range.
func TestDrillDownSumsAgree(t *testing.T) {
	h := newHarness(t, 10)
	ledger := func(id any, from, to string) (debit, credit, opening, closing float64) {
		q := fmt.Sprintf("/api/accounts/%v/lines?pageSize=1&to=%s", id, to)
		if from != "" {
			q += "&from=" + from
		}
		r := h.get("controller", q)
		if r.status != 200 {
			t.Fatalf("ledger %s: %d %v", q, r.status, r.body)
		}
		return r.num("debit"), r.num("credit"), r.num("opening"), r.num("closing")
	}
	pl := h.get("controller", "/api/reports/profit-loss?from=2026-01-01&to=2026-12-13&compare=lastYear")
	checked := 0
	for _, row := range stmtRows(pl, "rows") {
		d, c, _, _ := ledger(row["accountId"], "2026-01-01", "2026-12-13")
		want := d - c
		if row["section"] == "revenue" {
			want = c - d
		}
		if row["amount"].(float64) != want {
			t.Errorf("profit and loss %v: %v, ledger %v", row["code"], row["amount"], want)
		}
		d, c, _, _ = ledger(row["accountId"], "2025-01-01", "2025-12-13")
		want = d - c
		if row["section"] == "revenue" {
			want = c - d
		}
		if row["compare"].(float64) != want {
			t.Errorf("profit and loss comparison %v: %v, ledger %v", row["code"], row["compare"], want)
		}
		checked++
	}
	if checked < 5 {
		t.Fatalf("only %d rows", checked)
	}
	tb := h.get("controller", "/api/reports/trial-balance?from=2026-03-01&to=2026-08-31")
	for _, row := range stmtRows(tb, "rows") {
		d, c, open, closing := ledger(row["accountId"], "2026-03-01", "2026-08-31")
		if row["debit"] != d || row["credit"] != c || row["opening"] != open || row["closing"] != closing {
			t.Errorf("trial balance %v: %v, ledger %v %v %v %v", row["code"], row, d, c, open, closing)
		}
	}
	bs := h.get("controller", "/api/reports/balance-sheet?at=2026-09-30")
	for _, row := range stmtRows(bs, "rows") {
		_, _, _, closing := ledger(row["accountId"], "", "2026-09-30")
		want := closing
		if row["section"] != "asset" {
			want = -closing
		}
		if row["amount"].(float64) != want {
			t.Errorf("balance sheet %v: %v, ledger %v", row["code"], row["amount"], want)
		}
	}
}
