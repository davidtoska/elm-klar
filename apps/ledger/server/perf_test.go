package main

import (
	"database/sql"
	"net/url"
	"strconv"
	"strings"
	"testing"
	"time"
)

// The two tests of this file run on the full seed (COMMON 2.6) and are skipped with -short.

// bigList is a list of the app and a text to search it for.
type bigList struct{ role, path, q string }

var bigLists = []bigList{
	{"accountant", "/api/journal?", "nord"},
	{"accountant", "/api/customers?", "nord"},
	{"accountant", "/api/invoices?", "nord"},
	{"accountant", "/api/bank/transactions?", "nord"},
	{"accountant", "/api/bank/transactions?status=open&", "nord"},
	{"accountant", "/api/suppliers?", "as"},
	{"accountant", "/api/bills?", "nord"},
	{"accountant", "/api/products?", "rope"},
	{"accountant", "/api/reminders/candidates?", "nord"},
	{"accountant", "/api/accounts?", "bank"},
	{"admin", "/api/audit?", "invoice"},
	{"admin", "/api/users?", "anna"},
}

// fullReports are the endpoints that are no lists.
func fullReports(h *harness) []string {
	bank := strconv.FormatInt(h.accountID("1920"), 10)
	line := strconv.Itoa(h.count("SELECT id FROM bank_transactions WHERE status='open' AND amount>0 ORDER BY id DESC LIMIT 1"))
	account := strconv.Itoa(h.count("SELECT id FROM bank_accounts ORDER BY id LIMIT 1"))
	return []string{"/api/reports/dashboard", "/api/reports/dashboard/receivables", "/api/reports/dashboard/close", "/api/reports/dashboard/payables",
		"/api/reports/dashboard/for-you", "/api/reports/trial-balance", "/api/reports/profit-loss", "/api/reports/balance-sheet", "/api/reports/aged-receivables", "/api/reports/aged",
		"/api/vat/terms", "/api/vat/terms/2026-T5", "/api/vat/terms/2026-T5/lines", "/api/accounts/tree", "/api/accounts/" + bank + "/lines", "/api/accounts/" + bank + "/trend",
		"/api/invoices/summary", "/api/bills/summary", "/api/periods", "/api/budgets/2026", "/api/bank/exact?account=" + account, "/api/bank/transactions/" + line + "/suggestions",
		"/api/search?q=nord", "/api/notifications", "/api/changes?since=0"}
}

// TestListBudgets: every list answers page 1, its last page and a search within 500 ms, and so
// does every report. The width is for a busy machine; scripts/perf.mjs holds the real budgets.
func TestListBudgets(t *testing.T) {
	if testing.Short() {
		t.Skip("full seed")
	}
	h := newHarness(t, 1)
	type one struct{ role, path string }
	var cases []one
	for _, l := range bigLists {
		first := h.get(l.role, l.path+"pageSize=25")
		if first.status != 200 {
			t.Errorf("%s: %d %v", l.path, first.status, first.body)
			continue
		}
		last := max(1, (int(first.num("total"))+24)/25)
		cases = append(cases, one{l.role, l.path + "pageSize=25"}, one{l.role, l.path + "pageSize=25&page=" + strconv.Itoa(last)},
			one{l.role, l.path + "pageSize=25&q=" + url.QueryEscape(l.q)})
	}
	for _, path := range fullReports(h) {
		cases = append(cases, one{"accountant", path})
	}
	for _, c := range cases {
		best := time.Hour
		for i := 0; i < 4; i++ {
			began := time.Now()
			if r := h.get(c.role, c.path); r.status != 200 {
				t.Errorf("%s: %d %v", c.path, r.status, r.body)
				break
			}
			best = min(best, time.Since(began))
		}
		t.Logf("%4d ms  %s", best.Milliseconds(), c.path)
		if best > 500*time.Millisecond {
			t.Errorf("%s took %s, the budget is 500 ms", c.path, best.Round(time.Millisecond))
		}
	}
}

// TestDefaultListsUseIndexes asks SQLite how it runs every statement the lists send for page 1
// in the default order: none reads a table of more than 5 000 rows from end to end.
func TestDefaultListsUseIndexes(t *testing.T) {
	if testing.Short() {
		t.Skip("full seed")
	}
	h := newHarness(t, 1)
	big := map[string]bool{}
	names, err := h.store.db.Query("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")
	if err != nil {
		t.Fatal(err)
	}
	var tables []string
	for names.Next() {
		var name string
		_ = names.Scan(&name)
		tables = append(tables, name)
	}
	names.Close()
	for _, name := range tables {
		big[name] = h.count("SELECT COUNT(*) FROM "+name) > 5000
	}
	checked := 0
	for _, l := range bigLists {
		var log traced
		h.server.watch = func(db DB) DB { log.DB = db; return &log }
		r := h.get(l.role, l.path+"pageSize=25")
		h.server.watch = nil
		if r.status != 200 || len(log.sent) == 0 {
			t.Errorf("%s: %d, %d statements", l.path, r.status, len(log.sent))
		}
		for _, s := range log.sent {
			checked++
			for _, step := range h.plan(s) {
				word := strings.Fields(step)
				if len(word) > 1 && word[0] == "SCAN" && !strings.Contains(step, " USING ") && big[tableNamed(s.query, word[1])] {
					t.Errorf("%s: %s in\n%s", l.path, step, s.query)
				}
			}
		}
	}
	t.Logf("%d statements", checked)
}

type sentSQL struct {
	query string
	args  []any
}

// traced is a request's database that keeps what it was asked.
type traced struct {
	DB
	sent []sentSQL
}

func (d *traced) Query(q string, args ...any) (*sql.Rows, error) {
	d.sent = append(d.sent, sentSQL{q, args})
	return d.DB.Query(q, args...)
}

func (d *traced) QueryRow(q string, args ...any) *sql.Row {
	d.sent = append(d.sent, sentSQL{q, args})
	return d.DB.QueryRow(q, args...)
}

func (h *harness) plan(s sentSQL) []string {
	rows, err := h.store.db.Query("EXPLAIN QUERY PLAN "+s.query, s.args...)
	if err != nil {
		h.t.Fatalf("%v in %s", err, s.query)
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var id, parent, unused int
		var detail string
		if err := rows.Scan(&id, &parent, &unused, &detail); err != nil {
			h.t.Fatal(err)
		}
		out = append(out, detail)
	}
	return out
}

// tableNamed is the table behind the alias a plan line shows.
func tableNamed(query, alias string) string {
	words := strings.Fields(strings.NewReplacer("(", " ", ")", " ", ",", " ").Replace(query))
	for i := 1; i+1 < len(words); i++ {
		if k := strings.ToUpper(words[i-1]); (k == "FROM" || k == "JOIN") && (words[i+1] == alias || (strings.EqualFold(words[i+1], "AS") && i+2 < len(words) && words[i+2] == alias)) {
			return words[i]
		}
	}
	return alias
}
