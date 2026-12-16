package main

import (
	"fmt"
	"testing"
)

func TestDashboardTiles(t *testing.T) {
	h := newHarness(t, 10)
	tile := func(role, name string) reply { return h.get(role, "/api/reports/dashboard/"+name) }

	if r := tile("controller", "bank"); r.status != 200 || r.num("open") != 14 {
		t.Fatalf("bank tile: %d %v, want 14 open lines", r.status, r.body)
	}
	cash := tile("controller", "cash")
	var direct int64
	if err := h.store.db.QueryRow(`SELECT COALESCE(SUM(l.base_debit-l.base_credit),0) FROM journal_lines l JOIN accounts a ON a.id=l.account_id WHERE a.code LIKE '19%'`).Scan(&direct); err != nil {
		t.Fatal(err)
	}
	if cash.status != 200 || int64(cash.num("balance")) != direct {
		t.Fatalf("cash %v, ledger %d", cash.body, direct)
	}
	rec := tile("controller", "receivables")
	aged := tile("controller", "aged")
	if rec.status != 200 || rec.num("total") <= 0 || rec.num("overdueCount") <= 0 {
		t.Fatalf("receivables: %v", rec.body)
	}
	// The five bars add up to the receivables, and each bar's due-date range finds exactly its invoices.
	buckets, _ := aged.body["buckets"].([]any)
	if len(buckets) != 5 {
		t.Fatalf("aged: %v", aged.body)
	}
	var sum float64
	for _, b := range buckets {
		m := b.(map[string]any)
		sum += m["amount"].(float64)
		var listed int64
		query := fmt.Sprintf(`SELECT COALESCE(SUM((gross-paid_amount)*rate_ppm/1000000),0) FROM invoices WHERE kind='invoice' AND status='issued' AND issue_date<='%s'`, "2026-12-13")
		if from, _ := m["dueFrom"].(string); from != "" {
			query += " AND due_date>='" + from + "'"
		}
		if to, _ := m["dueTo"].(string); to != "" {
			query += " AND due_date<='" + to + "'"
		}
		if err := h.store.db.QueryRow(query).Scan(&listed); err != nil {
			t.Fatal(err)
		}
		if float64(listed) != m["amount"].(float64) {
			t.Errorf("bar %v: list holds %d", m, listed)
		}
		path := "/api/invoices?pageSize=200&dueFrom=" + fmt.Sprint(m["dueFrom"]) + "&dueTo=" + fmt.Sprint(m["dueTo"])
		if m["dueFrom"] == "" {
			path = "/api/invoices?pageSize=200&dueTo=" + fmt.Sprint(m["dueTo"])
		}
		if m["dueTo"] == "" {
			path = "/api/invoices?pageSize=200&dueFrom=" + fmt.Sprint(m["dueFrom"])
		}
		if r := h.get("controller", path); r.status != 200 {
			t.Errorf("the list refuses %s: %d %v", path, r.status, r.body)
		}
	}
	if sum != rec.num("total") {
		t.Errorf("bars add up to %v, receivables %v", sum, rec.num("total"))
	}
	if r := tile("controller", "revenue-costs"); r.status != 200 || len(r.body["months"].([]any)) != 12 {
		t.Fatalf("revenue-costs: %v", r.body)
	}
	for _, name := range []string{"vat", "result", "invoiced", "cost-classes", "cash-forecast"} {
		if r := tile("controller", name); r.status != 200 {
			t.Errorf("%s: %d %v", name, r.status, r.body)
		}
	}
	if r := tile("controller", "vat"); r.str("dueDate") == "" || r.str("from") > r.str("to") {
		t.Errorf("vat term: %v", r.body)
	}
	// A sales user gets the receivables tile and "for you", and no ledger figure.
	if r := tile("sales", "receivables"); r.status != 200 {
		t.Errorf("sales receivables: %d", r.status)
	}
	if r := tile("sales", "for-you"); r.status != 200 || r.body["empty"] != false {
		t.Errorf("sales for-you: %d %v", r.status, r.body)
	}
	for _, name := range []string{"cash", "vat", "result", "bank", "invoiced", "revenue-costs", "aged", "cash-forecast", "cost-classes"} {
		if r := tile("sales", name); r.status != 403 {
			t.Errorf("sales reads %s: %d", name, r.status)
		}
	}
}

func TestCashForecast(t *testing.T) {
	h := newHarness(t, 10)
	r := h.get("controller", "/api/reports/dashboard/cash-forecast")
	weeks, _ := r.body["weeks"].([]any)
	if r.status != 200 || len(weeks) != 8 {
		t.Fatalf("forecast: %d %v", r.status, r.body)
	}
	balance := r.num("now")
	var receipts float64
	for i, w := range weeks {
		m := w.(map[string]any)
		balance += m["receipts"].(float64) - m["payments"].(float64)
		receipts += m["receipts"].(float64)
		if m["balance"].(float64) != balance {
			t.Errorf("week %d: balance %v, running %v", i, m["balance"], balance)
		}
		if m["payments"].(float64) < 0 {
			t.Errorf("week %d has negative payments", i)
		}
	}
	// Everything overdue lands in week one, so the first week holds at least the overdue part.
	rec := h.get("controller", "/api/reports/dashboard/receivables")
	first := weeks[0].(map[string]any)["receipts"].(float64)
	if first < rec.num("overdue") {
		t.Errorf("week one receipts %v below the overdue %v", first, rec.num("overdue"))
	}
	if receipts > rec.num("total") {
		t.Errorf("forecast receipts %v exceed the receivables %v", receipts, rec.num("total"))
	}
}

func TestDashboardOnEmptyCompany(t *testing.T) {
	h := newHarnessSized(t, emptySeed)
	for _, name := range []string{"cash", "receivables", "vat", "result", "bank", "invoiced", "revenue-costs", "aged", "cash-forecast", "cost-classes", "for-you"} {
		if r := h.get("controller", "/api/reports/dashboard/"+name); r.status != 200 {
			t.Errorf("%s on an empty company: %d %v", name, r.status, r.body)
		}
	}
	if r := h.get("controller", "/api/reports/dashboard/for-you"); r.body["empty"] != true {
		t.Errorf("for-you does not say empty: %v", r.body)
	}
}
