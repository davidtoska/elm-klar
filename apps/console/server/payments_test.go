package main

import (
	"fmt"
	"testing"
	"time"
)

const (
	jonasMail  = "jonas@fjordbase.example"
	sindreMail = "sindre@fjordbase.example"
	astridMail = "astrid@fjordbase.example"
)

func (ts *testServer) exec(q string, args ...any) {
	ts.t.Helper()
	if _, err := ts.store.db.Exec(q, args...); err != nil {
		ts.t.Fatalf("%s: %v", q, err)
	}
}

func (ts *testServer) invPath(id int64, tail string) string {
	return fmt.Sprintf("/api/invoices/%d/%s", id, tail)
}

func (ts *testServer) paidInvoice(slug string) (id, total int64) {
	if err := ts.store.db.QueryRow(`SELECT i.id,i.total_minor FROM invoices i JOIN tenants t ON t.id=i.tenant_id WHERE t.slug=? AND i.kind='invoice' AND i.status='paid' AND i.credited_minor=0 AND i.total_minor>10000 ORDER BY i.id DESC LIMIT 1`, slug).Scan(&id, &total); err != nil {
		ts.t.Fatal(err)
	}
	return
}

func (ts *testServer) openInvoice(slug string) int64 {
	return ts.one(`SELECT i.id FROM invoices i JOIN tenants t ON t.id=i.tenant_id WHERE t.slug=? AND i.kind='invoice' AND i.status='open' ORDER BY i.id DESC LIMIT 1`, slug)
}

func TestCreditNoteLimit(t *testing.T) {
	ts := newTestServer(t)
	jonas := ts.as(jonasMail)
	id, total := ts.paidInvoice("nordlys")
	body := func(amount int64) map[string]any {
		return map[string]any{"amountMinor": amount, "reason": "goodwill credit"}
	}
	if r := jonas.send("POST", ts.invPath(id, "credit-notes"), body(total+1)); r.code != 422 || !contains(r.body, "amountMinor") {
		t.Fatalf("too much: %d %s", r.code, r.body)
	}
	if r := jonas.send("POST", ts.invPath(id, "credit-notes"), map[string]any{"amountMinor": 100, "reason": "no"}); r.code != 422 || !contains(r.body, "reason") {
		t.Fatalf("short reason: %d %s", r.code, r.body)
	}
	half := total / 2
	if r := jonas.send("POST", ts.invPath(id, "credit-notes"), body(half)); r.code != 200 && r.code != 201 {
		t.Fatalf("half: %d %s", r.code, r.body)
	}
	if r := jonas.send("POST", ts.invPath(id, "credit-notes"), body(total-half+1)); r.code != 422 {
		t.Fatalf("over the rest: %d %s", r.code, r.body)
	}
	if r := ts.as(sindreMail).send("POST", ts.invPath(id, "credit-notes"), body(100)); r.code != 403 {
		t.Fatalf("viewer: %d", r.code)
	}
	if ts.one(`SELECT credited_minor FROM invoices WHERE id=?`, id) != half {
		t.Fatal("credited_minor does not follow the note")
	}
}

func TestCreditOnPaidInvoiceGoesToBalance(t *testing.T) {
	ts := newTestServer(t)
	jonas := ts.as(jonasMail)
	id, _ := ts.paidInvoice("nordlys")
	before := ts.one(`SELECT credit_balance_minor FROM tenants WHERE slug='nordlys'`)
	r := jonas.send("POST", ts.invPath(id, "credit-notes"), map[string]any{"amountMinor": 5000, "reason": "goodwill credit"})
	if r.code != 200 && r.code != 201 {
		t.Fatalf("%d %s", r.code, r.body)
	}
	out := r.obj(t)
	if out["toBalanceMinor"].(float64) != 5000 || out["toRemainderMinor"].(float64) != 0 {
		t.Fatalf("split: %v", out)
	}
	if ts.one(`SELECT credit_balance_minor FROM tenants WHERE slug='nordlys'`) != before+5000 {
		t.Fatal("balance did not grow")
	}
	if ts.one(`SELECT COUNT(*) FROM tenants t WHERE t.credit_balance_minor <> (SELECT COALESCE(SUM(amount_minor),0) FROM credit_entries WHERE tenant_id=t.id)`) != 0 {
		t.Fatal("balance differs from its entries")
	}
	// A credit on an open invoice lowers the remainder first.
	open := ts.openInvoice("nordlys")
	rem := ts.one(`SELECT total_minor-balance_applied_minor-paid_minor-credited_minor FROM invoices WHERE id=?`, open)
	r = jonas.send("POST", ts.invPath(open, "credit-notes"), map[string]any{"amountMinor": 100, "reason": "goodwill credit"})
	if r.code != 200 && r.code != 201 || r.obj(t)["toRemainderMinor"].(float64) != 100 {
		t.Fatalf("open: %d %s", r.code, r.body)
	}
	if got := jonas.get(fmt.Sprintf("/api/invoices/%d", open)).obj(t)["remainingMinor"].(float64); int64(got) != rem-100 {
		t.Fatalf("remaining %v, want %d", got, rem-100)
	}
}

func TestDunningSchedule(t *testing.T) {
	ts := newTestServer(t)
	jonas := ts.as(jonasMail)
	id := ts.openInvoice("nordlys")
	ts.exec(`UPDATE invoices SET dunning_step=0,next_retry_on=NULL WHERE id=?`, id)
	ts.exec(`UPDATE subscriptions SET payment_sim='declined' WHERE tenant_id=?`, ts.tenantID("nordlys"))
	due := ts.oneText(`SELECT due_on FROM invoices WHERE id=?`, id)
	days := []int{3, 7, 14}
	for step := 1; step <= 3; step++ {
		if r := jonas.send("POST", ts.invPath(id, "retry"), map[string]any{}); r.code != 200 {
			t.Fatalf("retry %d: %d %s", step, r.code, r.body)
		}
		if got := ts.one(`SELECT dunning_step FROM invoices WHERE id=?`, id); got != int64(step) {
			t.Fatalf("step %d, want %d", got, step)
		}
		if step < 3 {
			want := dayOf(mustDay(due).AddDate(0, 0, days[step]))
			if got := ts.oneText(`SELECT next_retry_on FROM invoices WHERE id=?`, id); got != want {
				t.Fatalf("next retry %s, want %s", got, want)
			}
		}
	}
	if ts.oneText(`SELECT status FROM invoices WHERE id=?`, id) != "uncollectible" || ts.oneText(`SELECT status||suspended_cause FROM tenants WHERE slug='nordlys'`) != "suspendeddunning" ||
		ts.oneText(`SELECT status FROM subscriptions WHERE tenant_id=?`, ts.tenantID("nordlys")) != "suspended" {
		t.Fatal("the third failure did not suspend")
	}
	if ts.one(`SELECT COUNT(*) FROM payments WHERE invoice_id=? AND status='failed' AND failure_code='card_declined'`, id) < 3 {
		t.Fatal("failed payments are not recorded with their code")
	}
	if ts.one(`SELECT COUNT(*) FROM klar_notifications WHERE kind='paymentFailed' AND json_extract(params,'$.tenantId')=?`, ts.tenantID("nordlys")) == 0 {
		t.Fatal("no payment failed notification")
	}
}

func TestDunningRecovery(t *testing.T) {
	ts := newTestServer(t)
	jonas := ts.as(jonasMail)
	tid := ts.tenantID("dunning-demo")
	id := ts.one(`SELECT id FROM invoices WHERE tenant_id=? AND status='uncollectible'`, tid)
	if r := jonas.send("PUT", fmt.Sprintf("/api/tenants/%d/subscription/payment-sim", tid), map[string]any{"sim": "ok"}); r.code != 200 {
		t.Fatalf("sim: %d %s", r.code, r.body)
	}
	if r := jonas.send("POST", ts.invPath(id, "retry"), map[string]any{}); r.code != 200 {
		t.Fatalf("retry: %d %s", r.code, r.body)
	}
	if ts.oneText(`SELECT status FROM invoices WHERE id=?`, id) != "paid" || ts.oneText(`SELECT status FROM tenants WHERE id=?`, tid) != "active" ||
		ts.oneText(`SELECT status FROM subscriptions WHERE tenant_id=?`, tid) != "active" {
		t.Fatal("not recovered")
	}
	if ts.one(`SELECT COUNT(*) FROM audit_full WHERE action='tenant.reactivate' AND actor_kind='system' AND tenant_id=?`, tid) != 1 {
		t.Fatal("no System reactivation in the audit")
	}
	// A manual suspension is not lifted by a payment.
	nid := ts.tenantID("nordlys")
	open := ts.openInvoice("nordlys")
	ts.exec(`UPDATE tenants SET status='suspended',suspended_cause='manual',suspended_reason='by hand for a test',suspended_by_name='Ingrid' WHERE id=?`, nid)
	if r := jonas.send("POST", ts.invPath(open, "pay"), map[string]any{"amountMinor": ts.one(`SELECT total_minor-balance_applied_minor-paid_minor-credited_minor FROM invoices WHERE id=?`, open)}); r.code != 200 {
		t.Fatalf("pay: %d %s", r.code, r.body)
	}
	if ts.oneText(`SELECT status FROM invoices WHERE id=?`, open) != "paid" || ts.oneText(`SELECT status FROM tenants WHERE id=?`, nid) != "suspended" {
		t.Fatal("a payment lifted a manual suspension")
	}
}

func TestPaymentSim(t *testing.T) {
	ts := newTestServer(t)
	jonas := ts.as(jonasMail)
	tid := ts.tenantID("nordlys")
	path := fmt.Sprintf("/api/tenants/%d/subscription/payment-sim", tid)
	if r := jonas.send("PUT", path, map[string]any{"sim": "maybe"}); r.code != 422 {
		t.Fatalf("unknown sim: %d", r.code)
	}
	if r := ts.as(sindreMail).send("PUT", path, map[string]any{"sim": "ok"}); r.code != 403 {
		t.Fatalf("viewer: %d", r.code)
	}
	for sim, code := range map[string]string{"declined": "card_declined", "insufficientFunds": "insufficient_funds", "expiredCard": "expired_card"} {
		if r := jonas.send("PUT", path, map[string]any{"sim": sim}); r.code != 200 {
			t.Fatalf("%s: %d", sim, r.code)
		}
		id := ts.openInvoice("nordlys")
		ts.exec(`UPDATE invoices SET dunning_step=0 WHERE id=?`, id)
		if r := jonas.send("POST", ts.invPath(id, "retry"), map[string]any{}); r.code != 200 {
			t.Fatalf("retry %s: %d %s", sim, r.code, r.body)
		}
		if ts.one(`SELECT COUNT(*) FROM payments WHERE invoice_id=? AND failure_code=?`, id, code) != 1 {
			t.Fatalf("%s: no %s payment", sim, code)
		}
	}
	// Pay refuses too much; void refuses an invoice with payments.
	id := ts.openInvoice("nordlys")
	if r := jonas.send("POST", ts.invPath(id, "pay"), map[string]any{"amountMinor": 999999999}); r.code != 422 {
		t.Fatalf("overpay: %d", r.code)
	}
	ts.exec(`UPDATE invoices SET paid_minor=1 WHERE id=?`, id)
	if r := jonas.send("POST", ts.invPath(id, "void"), map[string]any{}); r.code != 409 {
		t.Fatalf("void with payments: %d", r.code)
	}
	ts.exec(`UPDATE invoices SET paid_minor=0 WHERE id=?`, id)
	if r := jonas.send("POST", ts.invPath(id, "void"), map[string]any{}); r.code != 200 || ts.oneText(`SELECT status FROM invoices WHERE id=?`, id) != "void" {
		t.Fatalf("void: %d", r.code)
	}
}

func TestBillRunIdempotent(t *testing.T) {
	ts := newTestServer(t)
	_, _, _, end := ts.subRow("nordlys")
	nid := ts.tenantID("nordlys")
	// A scheduled downgrade to Starter at the period end.
	starter := ts.one(`SELECT id FROM plans WHERE key='starter'`)
	ts.exec(`UPDATE subscriptions SET pending_plan_id=?,pending_seats=?,pending_interval='month',pending_from=? WHERE tenant_id=?`, starter, 20, end, nid)
	day := mustDay(end).Add(12 * time.Hour)
	ts.clockAt(day)
	astrid := ts.as(astridMail)
	if r := astrid.send("POST", "/api/billing/run", map[string]any{"through": dayOf(day.AddDate(0, 0, 1))}); r.code != 422 {
		t.Fatalf("future: %d", r.code)
	}
	invoices := ts.count("invoices")
	r := astrid.send("POST", "/api/billing/run", map[string]any{})
	if r.code != 200 {
		t.Fatalf("run: %d %s", r.code, r.body)
	}
	out := r.obj(t)
	if out["created"].(float64) < 1 || out["applied"].(float64) < 1 || ts.count("invoices") != invoices+int(out["created"].(float64)) {
		t.Fatalf("first run: %v", out)
	}
	if plan, seats, _, _ := ts.subRow("nordlys"); plan != "starter" || seats != 20 {
		t.Fatalf("downgrade not applied: %s %d", plan, seats)
	}
	if ts.one(`SELECT COUNT(*) FROM subscriptions WHERE tenant_id=? AND pending_plan_id IS NOT NULL`, nid) != 0 || ts.oneText(`SELECT plan_key FROM tenants WHERE id=?`, nid) != "starter" {
		t.Fatal("pending not cleared or list copy stale")
	}
	if ts.one(`SELECT COUNT(*) FROM invoice_lines l JOIN invoices i ON i.id=l.invoice_id WHERE i.tenant_id=? AND i.period_start=? AND l.description LIKE 'Plan starter%'`, nid, end) != 1 {
		t.Fatal("the new invoice has no Starter plan line")
	}
	if ts.one(`SELECT COUNT(*) FROM subscription_changes c JOIN subscriptions s ON s.id=c.subscription_id WHERE s.tenant_id=? AND c.kind='applied'`, nid) != 1 {
		t.Fatal("no subscription_changes row")
	}
	after := ts.count("invoices")
	r = astrid.send("POST", "/api/billing/run", map[string]any{})
	if r.code != 200 || r.obj(t)["created"].(float64) != 0 || ts.count("invoices") != after {
		t.Fatalf("second run created: %s", r.body)
	}
	if ts.one(`SELECT COUNT(*) FROM invoices i WHERE i.net_minor <> (SELECT COALESCE(SUM(amount_minor),0) FROM invoice_lines WHERE invoice_id=i.id)`) != 0 {
		t.Fatal("lines do not sum to net")
	}
	if r := ts.as(sindreMail).send("POST", "/api/billing/run", map[string]any{}); r.code != 403 {
		t.Fatalf("viewer: %d", r.code)
	}
}

func TestTrialSweep(t *testing.T) {
	ts := newTestServer(t)
	tid := ts.tenantID("trial-ending")
	ends, _ := time.Parse(time.RFC3339, ts.oneText(`SELECT trial_ends_at FROM tenants WHERE id=?`, tid))
	run := func(at time.Time) {
		tx, err := ts.store.db.Begin()
		if err != nil {
			t.Fatal(err)
		}
		if err := stepTrials(tx, at, nil); err != nil {
			t.Fatal(err)
		}
		if err := stepPeriodEnd(tx, at, nil); err != nil {
			t.Fatal(err)
		}
		if err := tx.Commit(); err != nil {
			t.Fatal(err)
		}
	}
	run(ends.Add(-48 * time.Hour))
	if ts.one(`SELECT COUNT(*) FROM klar_notifications WHERE kind='trialEnding' AND json_extract(params,'$.tenantId')=?`, tid) != 1 {
		t.Fatal("no trial ending notification")
	}
	run(ends.Add(-47 * time.Hour))
	if ts.one(`SELECT COUNT(*) FROM klar_notifications WHERE kind='trialEnding' AND json_extract(params,'$.tenantId')=?`, tid) != 1 {
		t.Fatal("the warning repeats")
	}
	run(ends.Add(time.Hour))
	if ts.oneText(`SELECT status||plan_key FROM tenants WHERE id=?`, tid) != "activefree" || ts.one(`SELECT COUNT(*) FROM klar_notifications WHERE kind='trialMovedToFree' AND json_extract(params,'$.tenantId')=?`, tid) != 1 {
		t.Fatalf("not moved to Free: %s", ts.oneText(`SELECT status||plan_key FROM tenants WHERE id=?`, tid))
	}
	// The paid branch: a trial with a card becomes active and gets its first invoice.
	other := ts.one(`SELECT t.id FROM tenants t JOIN subscriptions s ON s.tenant_id=t.id WHERE t.status='trial' AND t.id<>? ORDER BY t.id LIMIT 1`, tid)
	ts.exec(`UPDATE subscriptions SET payment_method='card',card_last4='4242' WHERE tenant_id=?`, other)
	oends, _ := time.Parse(time.RFC3339, ts.oneText(`SELECT trial_ends_at FROM tenants WHERE id=?`, other))
	before := ts.one(`SELECT COUNT(*) FROM invoices WHERE tenant_id=?`, other)
	run(oends.Add(time.Hour))
	if ts.oneText(`SELECT status FROM tenants WHERE id=?`, other) != "active" || ts.one(`SELECT COUNT(*) FROM invoices WHERE tenant_id=?`, other) != before+1 {
		t.Fatal("the paid branch did not activate and bill")
	}
}

func contains(b []byte, s string) bool {
	return len(s) > 0 && string(b) != "" && indexOf(string(b), s) >= 0
}

func indexOf(h, n string) int {
	for i := 0; i+len(n) <= len(h); i++ {
		if h[i:i+len(n)] == n {
			return i
		}
	}
	return -1
}
