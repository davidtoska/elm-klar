package main

import (
	"fmt"
	"math/rand"
	"testing"
	"time"
)

// steps runs n simulated steps, one minute apart from start, each in its own transaction.
func steps(t *testing.T, h *harness, start time.Time, n int, seed int64) {
	t.Helper()
	rng := rand.New(rand.NewSource(seed))
	for i := 0; i < n; i++ {
		tx, err := h.store.db.Begin()
		if err != nil {
			t.Fatal(err)
		}
		if err := simulateStep(newStmtTx(tx), start.Add(time.Duration(i)*time.Minute), rng); err != nil {
			_ = tx.Rollback()
			t.Fatalf("step %d: %v", i, err)
		}
		if err := tx.Commit(); err != nil {
			t.Fatal(err)
		}
	}
}

func userID(t *testing.T, h *harness, email string) int64 {
	t.Helper()
	var id int64
	if err := h.store.db.QueryRow(`SELECT id FROM users WHERE email=?`, email).Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func TestSimulate300StepsKeepsInvariants(t *testing.T) {
	h := newHarness(t, 25)
	invoices, entries := h.count(`SELECT COUNT(*) FROM invoices`), h.count(`SELECT COUNT(*) FROM journal_entries`)
	started := time.Now()
	steps(t, h, testToday.Add(12*time.Hour), 300, 7)
	if took := time.Since(started); took > 5*time.Second {
		t.Errorf("300 steps took %s", took)
	}
	if h.count(`SELECT COUNT(*) FROM invoices`) == invoices || h.count(`SELECT COUNT(*) FROM journal_entries`) == entries {
		t.Error("the ticker did not move the company")
	}
	if n := h.count(`SELECT COUNT(*) FROM (SELECT entry_id FROM journal_lines GROUP BY entry_id HAVING SUM(debit)<>SUM(credit) OR SUM(base_debit)<>SUM(base_credit))`); n != 0 {
		t.Errorf("%d unbalanced entries", n)
	}
	q := `SELECT COUNT(*) FROM (
 SELECT l.account_id a, e.period_id p, SUM(l.base_debit) d, SUM(l.base_credit) c FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id GROUP BY 1,2) x
 LEFT JOIN period_balances b ON b.account_id=x.a AND b.period_id=x.p WHERE b.debit IS NOT x.d OR b.credit IS NOT x.c`
	if n := h.count(q); n != 0 {
		t.Errorf("%d period balances differ from the lines", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM invoices WHERE kind='invoice' AND status='paid' AND base_claim<>base_settled`); n != 0 {
		t.Errorf("%d paid invoices not fully settled", n)
	}
	if h.count(`SELECT COUNT(*) FROM klar_audit WHERE user_name='System'`) == 0 {
		t.Error("the ticker wrote no audit row")
	}
	if h.count(`SELECT COUNT(*) FROM journal_entries e JOIN periods p ON p.id=e.period_id WHERE p.status IN ('closed','closing') AND e.created_by=(SELECT id FROM users WHERE email=?)`, systemEmail) != 0 {
		t.Error("the ticker posted into a closed period")
	}
}

func TestTickerLeavesFreshInvoicesAlone(t *testing.T) {
	h := newHarness(t, 25)
	now := testToday.Add(12 * time.Hour)
	if _, err := h.store.db.Exec(`UPDATE invoices SET updated_at=?`, now.Format(time.RFC3339)); err != nil {
		t.Fatal(err)
	}
	payments := h.count(`SELECT COUNT(*) FROM payments`)
	steps(t, h, now, 5, 3) // five minutes: every invoice is still fresh
	if got := h.count(`SELECT COUNT(*) FROM payments`); got != payments {
		t.Errorf("%d payments appeared on fresh invoices", got-payments)
	}
	steps(t, h, now.Add(time.Hour), 60, 3)
	if got := h.count(`SELECT COUNT(*) FROM payments`); got == payments {
		t.Error("an hour later nothing was paid")
	}
}

func TestTickerStopsAt20OpenLines(t *testing.T) {
	h := newHarness(t, 25)
	for i := h.count(`SELECT COUNT(*) FROM bank_transactions WHERE status='open'`); i < 25; i++ {
		if _, err := h.store.db.Exec(`INSERT INTO bank_transactions(txn_date,description,amount,currency,bank_account_id,fingerprint) VALUES('2026-12-12','Filler',-100,'NOK',1,?)`, fmt.Sprintf("filler-%d", i)); err != nil {
			t.Fatal(err)
		}
	}
	open := h.count(`SELECT COUNT(*) FROM bank_transactions WHERE status='open'`)
	steps(t, h, testToday.Add(12*time.Hour), 80, 11)
	if got := h.count(`SELECT COUNT(*) FROM bank_transactions WHERE status='open'`); got > open {
		t.Errorf("open lines grew from %d to %d", open, got)
	}
}

func TestChangesSince(t *testing.T) {
	h := newHarness(t, 25)
	first := h.get("accountant", "/api/changes?since=0")
	latest := first.num("latest")
	if first.status != 200 || latest == 0 {
		t.Fatalf("changes: %d %v", first.status, first.body)
	}
	if r := h.get("accountant", fmt.Sprintf("/api/changes?since=%d", int64(latest))); len(r.body["entities"].([]any)) != 0 || r.num("latest") != latest {
		t.Fatalf("nothing happened yet: %v", r.body)
	}
	if r := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-12-05", 12345)); r.status != 201 {
		t.Fatalf("post: %d %v", r.status, r.body)
	}
	own := h.get("accountant", fmt.Sprintf("/api/changes?since=%d", int64(latest)))
	if own.num("latest") <= latest || len(own.body["entities"].([]any)) != 0 {
		t.Errorf("the caller's own write should move latest but name no entity: %v", own.body)
	}
	other := h.get("controller", fmt.Sprintf("/api/changes?since=%d", int64(latest)))
	names, _ := other.body["entities"].([]any)
	if len(names) == 0 || names[0] != "journal" {
		t.Errorf("a colleague sees the journal change: %v", other.body)
	}
	if r := h.get("controller", "/api/changes?since=abc"); r.status != 422 {
		t.Errorf("a bad since is %d", r.status)
	}
}

func TestNotificationsAreOwn(t *testing.T) {
	h := newHarness(t, 25)
	anna, kari := userID(t, h, demoUsers[0].Email), userID(t, h, demoUsers[2].Email)
	if err := notifyUsers(h.store.db, "2026-12-13T08:00:00Z", []int64{anna}, "invoice.paid", map[string]any{"number": "INV-1"}, "invoice", 1); err != nil {
		t.Fatal(err)
	}
	if err := notifyUsers(h.store.db, "2026-12-13T08:00:00Z", []int64{kari, kari}, "vat.filed", map[string]any{"term": "T5"}, "vat_return", 1); err != nil {
		t.Fatal(err)
	}
	mine := h.get("accountant", "/api/notifications")
	if len(mine.items()) != 1 || mine.num("unread") != 1 {
		t.Fatalf("anna sees one: %v", mine.body)
	}
	var kariFirst int64
	_ = h.store.db.QueryRow(`SELECT MIN(id) FROM notifications WHERE user_id=?`, kari).Scan(&kariFirst)
	for _, p := range []string{"read", "dismiss"} {
		if r := h.send("accountant", "POST", fmt.Sprintf("/api/notifications/%d/%s", kariFirst, p), map[string]any{}); r.status != 404 {
			t.Errorf("%s of another person's row: %d", p, r.status)
		}
	}
	if h.count(`SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL AND dismissed_at IS NULL`, kari) != 2 {
		t.Error("Kari's rows changed")
	}
	if r := h.send("accountant", "POST", "/api/notifications/read-all", map[string]any{}); r.status != 200 {
		t.Fatalf("read-all: %d", r.status)
	}
	if h.count(`SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL`, kari) != 2 {
		t.Error("read-all touched another person")
	}
	if got := h.get("accountant", "/api/notifications"); got.num("unread") != 0 || len(got.items()) != 1 {
		t.Errorf("after read-all: %v", got.body)
	}
	var mineID int64
	_ = h.store.db.QueryRow(`SELECT id FROM notifications WHERE user_id=?`, anna).Scan(&mineID)
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/notifications/%d/dismiss", mineID), map[string]any{}); r.status != 200 {
		t.Fatalf("dismiss: %d", r.status)
	}
	if got := h.get("accountant", "/api/notifications"); len(got.items()) != 0 {
		t.Errorf("dismissed row still listed: %v", got.body)
	}
}

func TestOverdueStepNotifiesOnce(t *testing.T) {
	h := newHarness(t, 25)
	var due string
	var id int64
	if err := h.store.db.QueryRow(`SELECT id,due_date FROM invoices WHERE kind='invoice' AND status='issued' ORDER BY id LIMIT 1`).Scan(&id, &due); err != nil {
		t.Fatal(err)
	}
	today := parseDay(due).AddDate(0, 0, 1).Format("2006-01-02")
	n, err := overdueStep(h.store.db, today, "2026-12-13T08:00:00Z")
	if err != nil || n == 0 {
		t.Fatalf("overdue step: %d %v", n, err)
	}
	if again, _ := overdueStep(h.store.db, today, "2026-12-13T08:01:00Z"); again != 0 {
		t.Errorf("the second run notified %d more", again)
	}
}

func TestSearchKindsAndAmounts(t *testing.T) {
	h := newHarness(t, 25)
	var number string
	var gross int64
	if err := h.store.db.QueryRow(`SELECT number,gross FROM invoices WHERE kind='invoice' AND number IS NOT NULL ORDER BY id LIMIT 1`).Scan(&number, &gross); err != nil {
		t.Fatal(err)
	}
	kinds := func(r reply) map[string]int {
		out := map[string]int{}
		for _, it := range r.items() {
			out[it["kind"].(string)]++
		}
		return out
	}
	byAmount := h.get("accountant", "/api/search?q="+minor(gross))
	found := false
	for _, it := range byAmount.items() {
		found = found || (it["kind"] == "invoice" && it["title"] == number)
	}
	if !found {
		t.Errorf("amount %s did not find %s: %v", minor(gross), number, byAmount.body)
	}
	for k, n := range kinds(h.get("accountant", "/api/search?q=an")) {
		if n > 10 {
			t.Errorf("%d hits of kind %s", n, k)
		}
	}
	for k := range kinds(h.get("sales", "/api/search?q=an")) {
		if k != "customer" && k != "invoice" {
			t.Errorf("sales sees kind %s", k)
		}
	}
}
