package main

import (
	"fmt"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// checkInvariants runs the invariants that exist so far on a seeded or ticked database.
func (h *harness) checkInvariants() {
	h.t.Helper()
	if n := h.count(`SELECT COUNT(*) FROM (SELECT entry_id FROM journal_lines GROUP BY entry_id HAVING SUM(debit)<>SUM(credit) OR SUM(base_debit)<>SUM(base_credit))`); n != 0 {
		h.t.Fatalf("%d unbalanced entries", n)
	}
	ar := h.count(`SELECT COALESCE(SUM(base_debit-base_credit),0) FROM journal_lines WHERE account_id=?`, h.accountID("1500"))
	if claims := h.count(`SELECT COALESCE(SUM(base_claim-base_settled),0) FROM invoices WHERE kind='invoice' AND status<>'draft'`); ar != claims {
		h.t.Fatalf("receivables %d, invoices say %d", ar, claims)
	}
	ap := h.count(`SELECT COALESCE(SUM(base_credit-base_debit),0) FROM journal_lines WHERE account_id=?`, h.accountID("2400"))
	if owed := h.count(`SELECT COALESCE(SUM(gross-paid_amount),0) FROM bills WHERE status='approved'`); ap != owed {
		h.t.Fatalf("accounts payable %d, bills say %d", ap, owed)
	}
	if n := h.count(`SELECT COUNT(*) FROM bills b WHERE b.paid_amount<>(SELECT COALESCE(SUM(amount),0) FROM bill_payments p WHERE p.bill_id=b.id AND p.reversed_entry_id IS NULL)`); n != 0 {
		h.t.Fatalf("%d bills whose payments do not add up", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM bank_transactions b WHERE b.status='matched' AND b.amount<>(SELECT COALESCE(SUM(amount),0) FROM bank_matches m WHERE m.bank_txn_id=b.id)`); n != 0 {
		h.t.Fatalf("%d matched lines not fully allocated", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM bank_transactions b WHERE b.status<>'matched' AND EXISTS(SELECT 1 FROM bank_matches m WHERE m.bank_txn_id=b.id)`); n != 0 {
		h.t.Fatalf("%d unmatched lines with matches", n)
	}
	for _, a := range h.get("accountant", "/api/bank/accounts").items() {
		if a["difference"].(float64) != 0 {
			h.t.Fatalf("bank account %v: difference %v, want 0", a["name"], a["difference"])
		}
	}
}

func TestSeedIsDeterministic(t *testing.T) {
	var counts [2]map[string]int
	var sums [2]string
	for i := range counts {
		store, err := openStore(filepath.Join(t.TempDir(), "ledger.sqlite"))
		if err != nil {
			t.Fatal(err)
		}
		if err := seedDemo(store, testToday, smallSeed); err != nil {
			t.Fatal(err)
		}
		counts[i] = map[string]int{}
		rows, _ := store.db.Query(`SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'`)
		var names []string
		for rows.Next() {
			var n string
			rows.Scan(&n)
			names = append(names, n)
		}
		rows.Close()
		for _, n := range names {
			var c int
			if err := store.db.QueryRow(`SELECT COUNT(*) FROM ` + n).Scan(&c); err != nil {
				t.Fatal(err)
			}
			counts[i][n] = c
		}
		var a, b int64
		store.db.QueryRow(`SELECT COALESCE(SUM(base_debit*7+account_id*31+entry_id),0) FROM journal_lines`).Scan(&a)
		store.db.QueryRow(`SELECT COALESCE(SUM(gross*3+customer_id*17+paid_amount),0) FROM invoices`).Scan(&b)
		sums[i] = fmt.Sprint(a, b)
		_ = store.db.Close()
	}
	if sums[0] != sums[1] {
		t.Fatalf("checksums differ: %s %s", sums[0], sums[1])
	}
	for n, c := range counts[0] {
		if counts[1][n] != c {
			t.Fatalf("table %s: %d then %d rows", n, c, counts[1][n])
		}
	}
}

func TestSeedSmallHasEveryStatusAndEdgeCase(t *testing.T) {
	h := newHarness(t, 25)
	for _, q := range []string{
		`SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND status='draft'`,
		`SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND status='issued'`,
		`SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND status='paid'`,
		`SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND status='credited'`,
		`SELECT COUNT(*) FROM invoices WHERE kind='credit_note'`,
		`SELECT COUNT(*) FROM bank_transactions WHERE status='open'`,
		`SELECT COUNT(*) FROM bank_transactions WHERE status='matched'`,
		`SELECT COUNT(*) FROM bank_transactions WHERE status='ignored'`,
		`SELECT COUNT(*) FROM periods WHERE status='open'`,
		`SELECT COUNT(*) FROM periods WHERE status='closed'`,
		`SELECT COUNT(*) FROM invoices WHERE currency<>'NOK'`,
		`SELECT COUNT(*) FROM bank_matches WHERE kind='transfer'`,
		`SELECT COUNT(*) FROM bank_matches WHERE kind='entry'`,
	} {
		if h.count(q) < 2 {
			t.Errorf("fewer than two rows: %s", q)
		}
	}
	for _, q := range []string{
		`SELECT COUNT(*) FROM users WHERE active=0`,
		`SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND status<>'draft' AND gross=0`,
		`SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND status='issued' AND due_date='2026-12-12'`,
		`SELECT COUNT(*) FROM journal_entries WHERE number='JE-000240' AND line_count=240 AND (SELECT COUNT(*) FROM journal_lines WHERE entry_id=journal_entries.id)=240`,
		`SELECT COUNT(*) FROM customers WHERE number='C-00001' AND LENGTH(name)=120`,
		`SELECT COUNT(*) FROM customers WHERE number='C-00002' AND name LIKE '%ø%'`,
		`SELECT COUNT(*) FROM customers WHERE number='C-00003' AND name LIKE '%''%'`,
		`SELECT COUNT(*) FROM customers WHERE number='C-00004' AND email='' AND vat_no=''`,
		`SELECT COUNT(*) FROM customers WHERE number='C-00007' AND currency='EUR' AND language='en'`,
		`SELECT COUNT(*) FROM journal_entries WHERE memo LIKE '=SUM(A1:A9)%'`,
		`SELECT COUNT(*) FROM invoices i JOIN customers c ON c.id=i.customer_id WHERE c.number='C-00005' AND i.status='issued' AND i.paid_amount=0`,
	} {
		if h.count(q) < 1 {
			t.Errorf("edge case missing: %s", q)
		}
	}
	if n := h.count(`SELECT COUNT(*) FROM invoices i JOIN customers c ON c.id=i.customer_id WHERE c.number='C-00005' AND i.status='issued' AND i.paid_amount=0`); n != 2 {
		t.Errorf("C-00005 has %d open invoices, want 2", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM users WHERE active=0`); n != 2 {
		t.Errorf("%d deactivated users, want 2", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM bank_transactions`); n > 600 {
		t.Errorf("%d bank lines in the small seed, want at most 600", n)
	}
	h.checkInvariants()
}

func TestSeededCheckDigitsAreValid(t *testing.T) {
	h := newHarness(t, 25)
	rows, err := h.store.db.Query(`SELECT kid FROM invoices WHERE kid<>'' UNION ALL SELECT kid FROM bank_transactions WHERE kid<>''`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	n := 0
	for rows.Next() {
		var kid string
		rows.Scan(&kid)
		n++
		if len(kid) < 2 || mod10(kid[:len(kid)-1]) != kid[len(kid)-1:] {
			t.Fatalf("KID %s has a wrong check digit", kid)
		}
	}
	if n < 10 {
		t.Fatalf("only %d KIDs", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND status<>'draft' AND kid=''`); n != 0 {
		t.Fatalf("%d issued invoices without a KID", n)
	}
}

func TestSeedFinancialsArePlausible(t *testing.T) {
	h := newHarness(t, 25)
	from, to := "2025-12-01", "2026-11-30"
	sum := func(kind, prefix string) int {
		return h.count(`SELECT COALESCE(SUM(l.base_credit-l.base_debit),0) FROM journal_lines l JOIN accounts a ON a.id=l.account_id
 WHERE a.kind=? AND a.code LIKE ? AND l.entry_date BETWEEN ? AND ?`, kind, prefix+"%", from, to)
	}
	rev := sum("revenue", "3")
	cogs, payroll := -sum("expense", "4"), -sum("expense", "5")
	other := -sum("expense", "6") - sum("expense", "7")
	all := -h.count(`SELECT COALESCE(SUM(l.base_credit-l.base_debit),0) FROM journal_lines l JOIN accounts a ON a.id=l.account_id WHERE a.kind IN ('revenue','expense') AND l.entry_date BETWEEN ? AND ?`, from, to)
	if rev <= 0 {
		t.Fatal("no revenue")
	}
	pct := func(v int) float64 { return float64(v) * 100 / float64(rev) }
	for _, c := range []struct {
		name     string
		v        float64
		min, max float64
	}{{"cost of goods", pct(cogs), 62, 68}, {"payroll", pct(payroll), 15, 19}, {"other operating cost", pct(other), 9, 12}, {"result", -pct(all), 3, 10}} {
		t.Logf("%s %.1f %% of revenue", c.name, c.v)
		if c.v < c.min || c.v > c.max {
			t.Errorf("%s is %.1f %% of revenue, want %.0f-%.0f", c.name, c.v, c.min, c.max)
		}
	}
	// Equity is positive at every month end, and the bank never goes below zero on any day.
	rows, err := h.store.db.Query(`SELECT l.entry_date,SUM(l.base_credit-l.base_debit) FROM journal_lines l JOIN accounts a ON a.id=l.account_id
 WHERE a.kind IN ('equity','revenue','expense') GROUP BY l.entry_date ORDER BY l.entry_date`)
	if err != nil {
		t.Fatal(err)
	}
	var eq int64
	var worst int64 = 1 << 60
	for rows.Next() {
		var d string
		var v int64
		rows.Scan(&d, &v)
		eq += v
		if eq < worst {
			worst = eq
		}
	}
	rows.Close()
	if worst <= 0 {
		t.Errorf("equity goes to %d", worst)
	}
	brows, err := h.store.db.Query(`SELECT entry_date,SUM(base_debit-base_credit) FROM journal_lines WHERE account_id=? GROUP BY entry_date ORDER BY entry_date`, h.accountID("1920"))
	if err != nil {
		t.Fatal(err)
	}
	var bal int64
	for brows.Next() {
		var d string
		var v int64
		brows.Scan(&d, &v)
		bal += v
		if bal < 0 {
			t.Errorf("the bank is %d on %s", bal, d)
		}
	}
	brows.Close()
	// VAT payable (output less input) is positive in at least four of the last six terms.
	positive := 0
	for k := 0; k < 6; k++ {
		start := time.Date(testToday.Year(), time.Month(((int(testToday.Month())-1)/2*2)+1), 1, 0, 0, 0, 0, time.UTC).AddDate(0, -2*k, 0)
		end := start.AddDate(0, 2, -1)
		v := h.count(`SELECT COALESCE(SUM(l.credit-l.debit),0) FROM journal_lines l JOIN accounts a ON a.id=l.account_id JOIN journal_entries je ON je.id=l.entry_id
 WHERE je.source<>'vat' AND a.code IN ('2700','2702','2703','2710','2712','2713','2720') AND l.entry_date BETWEEN ? AND ?`, start.Format("2006-01-02"), end.Format("2006-01-02"))
		if v > 0 {
			positive++
		}
	}
	if positive < 4 {
		t.Errorf("VAT payable is positive in %d of the last six terms, want 4", positive)
	}
	h.checkInvariants()
}

func TestSeedDemoStateAroundToday(t *testing.T) {
	h := newHarness(t, 25)
	type line struct {
		date, desc, ref, kid string
		amount               int64
	}
	rows, err := h.store.db.Query(`SELECT txn_date,description,reference,kid,amount FROM bank_transactions WHERE status='open' ORDER BY txn_date,id`)
	if err != nil {
		t.Fatal(err)
	}
	var open []line
	for rows.Next() {
		var l line
		rows.Scan(&l.date, &l.desc, &l.ref, &l.kid, &l.amount)
		open = append(open, l)
	}
	rows.Close()
	if len(open) != 14 {
		t.Fatalf("%d open bank lines, want 14", len(open))
	}
	thisMonth := testToday.Format("2006-01")
	lastMonth := testToday.AddDate(0, -1, 0).Format("2006-01")
	if open[0].amount != -35000 || open[0].desc != "Bank charges" || open[0].date[:7] != lastMonth {
		t.Fatalf("first line %+v, want last month's bank charges of -350.00", open[0])
	}
	for i, l := range open[1:] {
		if l.date[:7] != thisMonth || l.date > testToday.Format("2006-01-02") {
			t.Fatalf("line %d dated %s, want this month up to today", i+2, l.date)
		}
	}
	for i := 1; i <= 9; i++ {
		if open[i].kid == "" || open[i].amount <= 0 {
			t.Fatalf("line %d is not an incoming KID line: %+v", i+1, open[i])
		}
		if n := h.count(`SELECT COUNT(*) FROM invoices WHERE kid=? AND gross-paid_amount=?`, open[i].kid, open[i].amount); n != 1 {
			t.Fatalf("line %d: %d invoices with that KID and the exact amount", i+1, n)
		}
	}
	if !strings.Contains(open[10].ref, "INV-") || !strings.Contains(open[10].ref, " ") {
		t.Fatalf("line 11 should name two invoices: %+v", open[10])
	}
	if open[11].amount >= 0 || !strings.Contains(open[11].desc, "Telenor") {
		t.Fatalf("line 12 is not the Telenor line: %+v", open[11])
	}
	if n := h.count(`SELECT COUNT(*) FROM payments p WHERE p.bank_txn_id IS NULL AND p.amount=? AND p.pay_date=?`, open[12].amount, testToday.AddDate(0, 0, -1).Format("2006-01-02")); n != 1 {
		t.Fatalf("line 13: %d hand payments of %d dated yesterday", n, open[12].amount)
	}
	if n := h.count(`SELECT COUNT(*) FROM invoices WHERE kid=? AND gross-paid_amount=?`, open[13].kid, open[13].amount-50000); n != 1 {
		t.Fatalf("line 14 is not an overpayment of 500.00: %+v", open[13])
	}
	if n := h.count(`SELECT COUNT(*) FROM payments WHERE bank_txn_id IS NULL`); n != 3 {
		t.Fatalf("%d payments registered by hand, want 3", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM periods WHERE status='closing'`); n != 0 {
		t.Fatalf("%d closing periods, want none", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM periods WHERE status='closed' AND label>=?`, lastMonth); n != 0 {
		t.Fatalf("%d closed periods from last month on", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM periods WHERE status<>'closed' AND label<?`, lastMonth); n != 0 {
		t.Fatalf("%d months before last month are not closed", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM bank_transactions b JOIN periods p ON substr(b.txn_date,1,7)=p.label WHERE p.status='closed' AND b.status='open'`); n != 0 {
		t.Fatalf("%d open bank lines in closed months", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND status='draft'`); n != 3 {
		t.Fatalf("%d drafts, want 3", n)
	}
	h.checkInvariants()
}

// The seed writes with the foreign key lookups off (seedDemo), so a finished seed is checked here,
// and the connection has them on again afterwards.
func TestSeedForeignKeys(t *testing.T) {
	store, err := openStore(filepath.Join(t.TempDir(), "ledger.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer store.db.Close()
	store.db.SetMaxOpenConns(1)
	if err := seedDemo(store, testToday, smallSeed); err != nil {
		t.Fatal(err)
	}
	rows, err := store.db.Query(`PRAGMA foreign_key_check`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		t.Error("a seeded row refers to a row that does not exist")
	}
	rows.Close()
	var on int
	if err := store.db.QueryRow(`PRAGMA foreign_keys`).Scan(&on); err != nil || on != 1 {
		t.Fatalf("foreign keys are %d after the seed (%v)", on, err)
	}
}

func TestSeedFullVolumes(t *testing.T) {
	if testing.Short() {
		t.Skip("full seed")
	}
	path := filepath.Join(t.TempDir(), "ledger.sqlite")
	store, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	start := time.Now()
	if err := seedDemo(store, testToday, fullSeed); err != nil {
		t.Fatal(err)
	}
	secs := time.Since(start).Seconds()
	_, _ = store.db.Exec(`PRAGMA wal_checkpoint(TRUNCATE)`)
	for _, n := range []string{"journal_lines", "journal_entries", "invoice_lines", "bank_transactions", "bank_matches", "invoices", "payments", "customers"} {
		var c int
		store.db.QueryRow(`SELECT COUNT(*) FROM ` + n).Scan(&c)
		t.Logf("%s: %d", n, c)
	}
	_ = store.db.Close()
	st, err := osStat(path)
	if err != nil {
		t.Fatal(err)
	}
	mb := float64(st) / (1 << 20)
	t.Logf("full seed: %.1f s, %.1f MB", secs, mb)
	if secs > 15 || mb > 80 {
		t.Fatalf("full seed took %.1f s and %.1f MB, the budget is 15 s and 80 MB", secs, mb)
	}
}
