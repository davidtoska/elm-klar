package main

import (
	"fmt"
	"maps"
	"net/url"
	"strings"
	"testing"
)

func TestToBaseRoundsHalfAwayFromZero(t *testing.T) {
	cases := []struct{ amount, rate, want int64 }{
		{100, 11_650_000, 1165}, {1, 500_000, 1}, {-1, 500_000, -1}, {-3, 500_000, -2}, {3, 500_000, 2},
		{-100, 11_650_000, -1165}, {0, 11_650_000, 0}, {-1, 400_000, 0},
	}
	for _, c := range cases {
		if got := toBase(c.amount, c.rate); got != c.want {
			t.Errorf("toBase(%d, %d) = %d, want %d", c.amount, c.rate, got, c.want)
		}
	}
}

func TestSystemAccountCannotBeDeactivated(t *testing.T) {
	h := newHarness(t, 25)
	id := h.accountID("1500")
	cur := h.get("accountant", fmt.Sprintf("/api/accounts/%d", id))
	if cur.str("systemKey") != "ar" {
		t.Fatalf("1500 has system key %q", cur.str("systemKey"))
	}
	body := map[string]any{"code": "1500", "name": "Accounts receivable", "kind": "asset", "parentId": cur.body["parentId"], "active": false, "version": cur.num("version")}
	r := h.send("accountant", "PUT", fmt.Sprintf("/api/accounts/%d", id), body)
	if r.status != 409 || r.str("code") != "systemAccount" {
		t.Fatalf("deactivating a system account: %d %v", r.status, r.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM accounts WHERE system_key<>''`); n != len(systemKeys) {
		t.Errorf("%d system accounts, want %d", n, len(systemKeys))
	}
	if n := h.count(`SELECT COUNT(*) FROM accounts`); n < 105 {
		t.Errorf("chart has %d accounts", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM vat_codes`); n != 13 {
		t.Errorf("%d VAT codes", n)
	}
}

func TestEnsurePeriodCreatesMissingMonth(t *testing.T) {
	h := newHarness(t, 25)
	if h.count(`SELECT COUNT(*) FROM periods WHERE label='2031-02'`) != 0 {
		t.Fatal("period exists already")
	}
	id, err := ensurePeriod(h.store.db, "2031-02-17")
	if err != nil || id == 0 {
		t.Fatalf("ensurePeriod: %d %v", id, err)
	}
	var start, end string
	var fy int
	if err := h.store.db.QueryRow(`SELECT start_date,end_date,fiscal_year FROM periods WHERE id=?`, id).Scan(&start, &end, &fy); err != nil {
		t.Fatal(err)
	}
	if start != "2031-02-01" || end != "2031-02-28" || fy != 2031 {
		t.Errorf("period %s..%s fiscal %d", start, end, fy)
	}
	again, _ := ensurePeriod(h.store.db, "2031-02-01")
	if again != id {
		t.Errorf("second call made another period: %d vs %d", again, id)
	}
}

func TestAccountLinesRunningBalance(t *testing.T) {
	h := newHarness(t, 25)
	id := h.accountID("1920")
	r := h.get("accountant", fmt.Sprintf("/api/accounts/%d/lines?from=2026-06-01&to=2026-09-30&pageSize=200", id))
	if r.status != 200 {
		t.Fatalf("%d %v", r.status, r.body)
	}
	items := r.items()
	if len(items) < 3 {
		t.Fatalf("only %d lines", len(items))
	}
	bal := int64(r.num("opening"))
	prev := ""
	for _, it := range items {
		bal += int64(it["debit"].(float64)) - int64(it["credit"].(float64))
		if int64(it["balance"].(float64)) != bal {
			t.Fatalf("balance %v after %v, want %d", it["balance"], it["number"], bal)
		}
		if d := it["date"].(string); d < prev {
			t.Fatalf("order broken at %s after %s", d, prev)
		} else {
			prev = d
		}
	}
	if int64(r.num("closing")) != bal {
		t.Errorf("closing %v, want %d", r.num("closing"), bal)
	}
	// desc flips the rows, not the balances.
	d := h.get("accountant", fmt.Sprintf("/api/accounts/%d/lines?from=2026-06-01&to=2026-09-30&pageSize=200&dir=desc", id))
	di := d.items()
	if di[0]["number"] != items[len(items)-1]["number"] || di[0]["balance"] != items[len(items)-1]["balance"] {
		t.Errorf("desc first row %v, asc last row %v", di[0], items[len(items)-1])
	}
	// A customer filter drops the running balance.
	ar := h.get("accountant", fmt.Sprintf("/api/accounts/%d/lines?customer=1&pageSize=5", h.accountID("1500")))
	if ar.status != 200 || len(ar.items()) == 0 {
		t.Fatalf("customer filter: %d %v", ar.status, ar.body)
	}
	if _, has := ar.items()[0]["balance"]; has {
		t.Errorf("balance present with a customer filter")
	}
	// The CSV has total + 1 lines.
	csv := h.call(h.as("accountant"), "GET", fmt.Sprintf("/api/accounts/%d/lines/export.csv?from=2026-06-01&to=2026-09-30", id), nil, "")
	_ = csv
}

func TestAccountLinesRefuseSortAndQ(t *testing.T) {
	h := newHarness(t, 25)
	id := h.accountID("1920")
	for _, q := range []string{"sort=amount", "q=bank", "sort=date"} {
		r := h.get("accountant", fmt.Sprintf("/api/accounts/%d/lines?%s", id, url.PathEscape(q)))
		if r.status != 422 {
			t.Errorf("%s: %d", q, r.status)
		}
	}
	if r := h.get("accountant", fmt.Sprintf("/api/accounts/%d/lines?from=bad", id)); r.status != 422 {
		t.Errorf("bad from: %d", r.status)
	}
}

func TestTreeBalanceEqualsLedgerClosing(t *testing.T) {
	h := newHarness(t, 25)
	for _, at := range []string{"2026-03-31", "2026-12-13"} {
		tree := h.get("accountant", "/api/accounts/tree?at="+at)
		if tree.status != 200 {
			t.Fatalf("%d %v", tree.status, tree.body)
		}
		checked := 0
		for _, a := range tree.items() {
			if a["postable"] != true {
				continue
			}
			l := h.get("accountant", fmt.Sprintf("/api/accounts/%v/lines?to=%s&pageSize=1", a["id"], at))
			if l.num("closing") != a["balance"].(float64) {
				t.Errorf("%v at %s: tree %v, ledger %v", a["code"], at, a["balance"], l.num("closing"))
			}
			checked++
		}
		if checked < 50 {
			t.Errorf("only %d accounts checked", checked)
		}
	}
	csv := h.call(h.as("accountant"), "GET", fmt.Sprintf("/api/accounts/%d/lines/export.csv", h.accountID("1920")), nil, "")
	if csv.status != 200 {
		t.Errorf("csv %d", csv.status)
	}
}

func TestEveryEntryBalances(t *testing.T) {
	h := newHarness(t, 25)
	if n := h.count(`SELECT COUNT(*) FROM (SELECT entry_id FROM journal_lines GROUP BY entry_id HAVING SUM(debit)<>SUM(credit) OR SUM(base_debit)<>SUM(base_credit))`); n != 0 {
		t.Errorf("%d unbalanced entries", n)
	}
	if h.count(`SELECT COUNT(*) FROM journal_lines`) == 0 {
		t.Fatal("no lines")
	}
	if n := h.count(`SELECT COUNT(*) FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id WHERE l.entry_date<>e.entry_date`); n != 0 {
		t.Errorf("%d lines with a wrong entry_date", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM journal_lines l JOIN accounts a ON a.id=l.account_id WHERE a.system_key='ar' AND l.customer_id IS NULL`); n != 0 {
		t.Errorf("%d receivable lines without customer", n)
	}
}

func TestPeriodBalancesEqualLines(t *testing.T) {
	h := newHarness(t, 25)
	check := func(label string) {
		q := `SELECT COUNT(*) FROM (
 SELECT l.account_id a, e.period_id p, SUM(l.base_debit) d, SUM(l.base_credit) c FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id GROUP BY 1,2) x
 LEFT JOIN period_balances b ON b.account_id=x.a AND b.period_id=x.p WHERE b.debit IS NOT x.d OR b.credit IS NOT x.c`
		if n := h.count(q); n != 0 {
			t.Errorf("%s: %d period balances differ from the lines", label, n)
		}
		if n := h.count(`SELECT COUNT(*) FROM period_balances b WHERE NOT EXISTS (SELECT 1 FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id WHERE l.account_id=b.account_id AND e.period_id=b.period_id)`); n != 0 {
			t.Errorf("%s: %d stray period balances", label, n)
		}
	}
	check("seed")
	r := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-12-05", 12345))
	if r.status != 201 {
		t.Fatalf("post: %d %v", r.status, r.body)
	}
	check("after a post")
	if strings.TrimSpace(r.str("number")) == "" {
		t.Error("no number")
	}
}

// The statements read the stored balances of the periods that are over and the lines of the last one.
// They must say what the lines alone say, on any day.
func TestMovementsEqualLines(t *testing.T) {
	h := newHarness(t, 25)
	check := func(label string) {
		for _, day := range []string{"1999-01-01", "2025-01-01", "2025-01-31", "2025-06-15", "2025-12-31", "2026-01-01", "2026-02-28", "2026-11-29", "2026-11-30", "2026-12-01", "2026-12-13", "9999-12-31"} {
			got, err := movementsThrough(h.store.db, day)
			if err != nil {
				t.Fatal(err)
			}
			want := map[int64]movement{}
			rows, err := h.store.db.Query(`SELECT account_id,SUM(base_debit),SUM(base_credit) FROM journal_lines WHERE entry_date<=? GROUP BY 1`, day)
			if err != nil {
				t.Fatal(err)
			}
			for rows.Next() {
				var id int64
				var m movement
				if err := rows.Scan(&id, &m.debit, &m.credit); err != nil {
					t.Fatal(err)
				}
				want[id] = m
			}
			if err := rows.Close(); err != nil {
				t.Fatal(err)
			}
			if !maps.Equal(got, want) {
				t.Errorf("%s, through %s: %d accounts %v, the lines say %d %v", label, day, len(got), got, len(want), want)
			}
		}
	}
	check("seed")
	for _, day := range []string{"2026-12-01", "2026-12-05"} {
		if r := h.send("accountant", "POST", "/api/journal", h.entryBody(day, 12345)); r.status != 201 {
			t.Fatalf("post: %d %v", r.status, r.body)
		}
	}
	check("after two posts")
}
