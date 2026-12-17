package main

import (
	"fmt"
	"testing"
)

func budgetBody(version int, lines ...map[string]any) map[string]any {
	return map[string]any{"version": version, "lines": lines}
}

func budgetLine(code string, q1, q2, q3, q4 int) map[string]any {
	return map[string]any{"account": code, "q1": q1, "q2": q2, "q3": q3, "q4": q4}
}

func TestBudgetPutReplacesAndBumpsVersion(t *testing.T) {
	h := newHarness(t, 10)
	cur := h.get("controller", "/api/budgets/2026")
	if cur.status != 200 || cur.num("version") != 1 || cur.body["exists"] != true {
		t.Fatalf("seeded budget: %d %v", cur.status, cur.body)
	}
	if r := h.get("controller", "/api/budgets/2027"); r.status != 200 || r.body["exists"] != false || r.num("version") != 0 {
		t.Fatalf("next year has no budget: %d %v", r.status, r.body)
	}
	put := h.send("controller", "PUT", "/api/budgets/2026", budgetBody(1, budgetLine("3100", 100000, 200000, 300000, 400000), budgetLine("6800", 1, 2, 3, 4)))
	if put.status != 200 || put.num("version") != 2 {
		t.Fatalf("put: %d %v", put.status, put.body)
	}
	if n := len(put.body["lines"].([]any)); n != 2 {
		t.Errorf("the lines are replaced, got %d", n)
	}
	inc := put.body["totals"].(map[string]any)["income"].(map[string]any)
	if inc["year"].(float64) != 1000000 {
		t.Errorf("income year total: %v", inc)
	}
	if h.send("sales", "PUT", "/api/budgets/2026", budgetBody(2)).status != 403 {
		t.Errorf("only account.manage saves")
	}
	if h.get("auditor", "/api/budgets/2026").status != 200 {
		t.Errorf("ledger.read reads")
	}
	if r := h.get("controller", "/api/budgets/2027/proposal?basis=actuals"); r.status != 200 || len(r.body["lines"].([]any)) == 0 {
		t.Errorf("proposal from actuals: %d", r.status)
	}
	if r := h.get("controller", "/api/budgets/2027/proposal?basis=nope"); r.status != 422 {
		t.Errorf("unknown basis: %d", r.status)
	}
}

func TestBudgetStaleVersionIs409(t *testing.T) {
	h := newHarness(t, 10)
	r := h.send("controller", "PUT", "/api/budgets/2026", budgetBody(7, budgetLine("3100", 1, 1, 1, 1)))
	if r.status != 409 || r.str("code") != "conflict" || r.body["current"] == nil {
		t.Fatalf("stale: %d %v", r.status, r.body)
	}
}

func TestBudgetRefusesBalanceSheetAccount(t *testing.T) {
	h := newHarness(t, 10)
	r := h.send("controller", "PUT", "/api/budgets/2026", budgetBody(1, budgetLine("3100", 1, 1, 1, 1), budgetLine("1920", 1, 1, 1, 1), budgetLine("3100", 1, 1, 1, 1), budgetLine("9999", 1, 1, 1, 1)))
	if r.status != 422 || r.field("lines.1.account") == "" || r.field("lines.2.account") == "" || r.field("lines.3.account") == "" {
		t.Fatalf("refused: %d %v", r.status, r.body)
	}
	if r.field("lines.0.account") != "" {
		t.Errorf("line 0 is fine")
	}
	if h.get("controller", "/api/budgets/2026").num("version") != 1 {
		t.Errorf("nothing was saved")
	}
}

func TestBudgetMonthsSumToQuarter(t *testing.T) {
	for _, q := range []int64{0, 1, 2, 3, 100, 100001, 100002, -100001, -5} {
		var sum int64
		for m := 0; m < 3; m++ {
			sum += monthBudget(q, m)
		}
		if sum != q {
			t.Errorf("quarter %d: months sum to %d", q, sum)
		}
	}
	h := newHarness(t, 10)
	r := h.get("controller", "/api/budgets/2026")
	var sum int64
	for _, x := range r.body["lines"].([]any) {
		l := x.(map[string]any)
		var year int64
		for _, k := range []string{"q1", "q2", "q3", "q4"} {
			year += int64(l[k].(float64))
		}
		sum += year
	}
	var months int64
	amounts, err := budgetAmounts(h.store.db, "2026-01-01", "2026-12-31")
	if err != nil {
		t.Fatal(err)
	}
	for _, v := range amounts {
		months += v
	}
	if months != sum {
		t.Errorf("twelve months %d, four quarters %d", months, sum)
	}
	var postable int
	_ = h.store.db.QueryRow(`SELECT COUNT(*) FROM accounts WHERE postable=1 AND kind IN ('revenue','expense')`).Scan(&postable)
	if got := len(r.body["lines"].([]any)); got != postable {
		t.Errorf("a line per postable income and cost account: %d of %d", got, postable)
	}
}

func TestProfitLossAgainstBudget(t *testing.T) {
	h := newHarness(t, 10)
	saved := h.send("controller", "PUT", "/api/budgets/2026", budgetBody(1, budgetLine("3100", 123457, 0, 0, 0)))
	if saved.status != 200 {
		t.Fatalf("%d %v", saved.status, saved.body)
	}
	q1 := h.get("controller", "/api/reports/profit-loss?from=2026-01-01&to=2026-03-31&compare=budget")
	if q1.status != 200 || q1.body["compared"] != true || q1.str("compare") != "budget" {
		t.Fatalf("%d %v", q1.status, q1.body)
	}
	found := false
	for _, r := range stmtRows(q1, "rows") {
		if r["code"] == "3100" {
			found = true
			if r["compare"].(float64) != 123457 {
				t.Errorf("Q1 budget of 3100: %v", r)
			}
		}
	}
	if !found {
		t.Errorf("3100 is in the rows")
	}
	jan := h.get("controller", "/api/reports/profit-loss?from=2026-01-01&to=2026-01-31&compare=budget")
	for _, r := range stmtRows(jan, "rows") {
		if r["code"] == "3100" && r["compare"].(float64) != float64(monthBudget(123457, 0)) {
			t.Errorf("January is the first month of the quarter: %v", r)
		}
	}
	for _, q := range []string{"from=2026-01-05&to=2026-03-31", "from=2026-01-01&to=2026-03-30"} {
		if r := h.get("controller", "/api/reports/profit-loss?"+q+"&compare=budget"); r.status != 422 || r.field("compare") == "" {
			t.Errorf("%s: %d %v", q, r.status, r.body)
		}
	}
	if r := h.get("controller", "/api/reports/profit-loss/export.csv?from=2026-01-01&to=2026-03-31&compare=budget"); r.status != 200 {
		t.Errorf("export: %d", r.status)
	}
	_ = fmt.Sprint()
}
