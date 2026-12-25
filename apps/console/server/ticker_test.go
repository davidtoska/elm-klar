package main

import (
	"math/rand/v2"
	"testing"
	"time"
)

// invariants of the areas that exist (grows with each area).
// ownerBaseline is the number of live organisations the seed gives more than one Owner (the
// seed has a few on purpose); the ticker must never add one.
var ownerBaseline = -1

func (ts *testServer) checkInvariants(t *testing.T, now time.Time, label string) {
	t.Helper()
	n0 := int(ts.one(`SELECT COUNT(*) FROM (SELECT t.id FROM tenants t JOIN users u ON u.tenant_id=t.id
WHERE t.status IN ('trial','active','suspended') AND u.kind='member' AND u.active=1 AND u.role_id=? GROUP BY t.id HAVING COUNT(*) > 1)`, ownerRoleID))
	if label == "before" {
		ownerBaseline = n0
	} else if n0 > ownerBaseline {
		t.Errorf("%s: %d organisations with several Owners, was %d", label, n0, ownerBaseline)
	}
	if n := ts.one(`SELECT COUNT(*) FROM invitations WHERE status='pending' AND expires_at <= ?`, stamp(now)); n != 0 {
		t.Errorf("%s: %d pending invitations past their expiry", label, n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM impersonations WHERE ended_at IS NULL AND ends_at <= ?`, stamp(now)); n != 0 {
		t.Errorf("%s: %d running impersonations past their end", label, n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM users WHERE kind='member' AND tenant_id IS NULL`); n != 0 {
		t.Errorf("%s: %d members without an organisation", label, n)
	}
	ts.checkWebhookInvariants(t)
	for name, q := range map[string]string{
		"lines sum to net":       `SELECT COUNT(*) FROM invoices i WHERE i.net_minor <> (SELECT COALESCE(SUM(amount_minor),0) FROM invoice_lines WHERE invoice_id=i.id)`,
		"total is net plus vat":  `SELECT COUNT(*) FROM invoices WHERE total_minor <> net_minor + vat_minor`,
		"no negative amounts":    `SELECT COUNT(*) FROM invoices WHERE net_minor<0 OR total_minor<0 OR balance_applied_minor<0 OR paid_minor<0 OR credited_minor<0`,
		"paid equals payments":   `SELECT COUNT(*) FROM invoices i WHERE i.paid_minor <> (SELECT COALESCE(SUM(amount_minor),0) FROM payments WHERE invoice_id=i.id AND status='succeeded')`,
		"balance equals entries": `SELECT COUNT(*) FROM tenants t WHERE t.credit_balance_minor <> (SELECT COALESCE(SUM(amount_minor),0) FROM credit_entries WHERE tenant_id=t.id)`,
		"one invoice per period": `SELECT COUNT(*) FROM (SELECT 1 FROM invoices WHERE kind='invoice' AND reason='period' GROUP BY subscription_id, period_start HAVING COUNT(*)>1)`,
		"list copies match":      `SELECT COUNT(*) FROM tenants t JOIN subscriptions s ON s.tenant_id=t.id JOIN plans p ON p.id=s.plan_id WHERE t.plan_key<>p.key OR t.seats<>s.seats`,
	} {
		if n := ts.one(q); n != 0 {
			t.Errorf("%s: %s: %d rows", label, name, n)
		}
	}
}

func (ts *testServer) dunningSteps() string {
	rows, err := ts.store.db.Query(`SELECT id||':'||dunning_step FROM invoices WHERE kind='invoice' AND status IN ('open','uncollectible') ORDER BY id`)
	if err != nil {
		ts.t.Fatal(err)
	}
	defer rows.Close()
	out := ""
	for rows.Next() {
		var s string
		_ = rows.Scan(&s)
		out += s + ","
	}
	return out
}

func TestSimulate300StepsKeepsInvariants(t *testing.T) {
	ts := newTestServer(t)
	rng := rand.New(rand.NewPCG(42, 9))
	now := testNow
	ts.checkInvariants(t, now, "before")
	auditBefore := ts.count("klar_audit")
	stepsBefore := ts.dunningSteps()
	acceptedBefore := ts.one(`SELECT COUNT(*) FROM invitations WHERE status='accepted'`)
	// A session that ends inside the 150 hours.
	nordlys := ts.tenantID("nordlys")
	if r := ts.startAs(ts.as(astrid), ola, nil); r.code != 201 {
		t.Fatalf("start: %d %s", r.code, r.body)
	}
	_ = nordlys
	for i := 0; i < 300; i++ {
		now = now.Add(30 * time.Minute)
		tx, err := ts.store.db.Begin()
		if err != nil {
			t.Fatal(err)
		}
		if err := simulateStep(tx, now, rng); err != nil {
			_ = tx.Rollback()
			t.Fatalf("step %d: %v", i, err)
		}
		if err := tx.Commit(); err != nil {
			t.Fatal(err)
		}
		if i%50 == 49 {
			ts.checkInvariants(t, now, "step "+itoa(int64(i+1)))
		}
	}
	ts.checkInvariants(t, now, "after")
	if ts.dunningSteps() == stepsBefore {
		t.Errorf("no invoice changed dunning step in 150 hours")
	}
	if ts.count("klar_audit") <= auditBefore+100 {
		t.Errorf("300 steps wrote %d audit rows", ts.count("klar_audit")-auditBefore)
	}
	if n := ts.one(`SELECT COUNT(*) FROM audit_full WHERE action='auth.login' AND ip LIKE '84.202.%'`); n < 50 {
		t.Errorf("only %d simulated sign-ins", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM invitations WHERE status='accepted'`); n <= acceptedBefore {
		t.Errorf("no invitation was accepted (%d)", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM audit_full WHERE action='invitation.expire' AND actor_kind='system'`); n == 0 {
		t.Errorf("no expiry sweep wrote a row")
	}
	if n := ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='impersonation.expire' AND at > ?`, stamp(testNow)); n != 1 {
		t.Errorf("%d impersonation expiries", n)
	}
	// The dashboard tile follows: no expired row is counted as pending.
	ts.clockAt(now)
	var pending int64
	if err := ts.store.db.QueryRow(`SELECT COUNT(*) FROM invitations WHERE status='pending' AND expires_at > ?`, stamp(now)).Scan(&pending); err != nil {
		t.Fatal(err)
	}
	r := ts.as(ingrid).get("/api/dashboard/invitations")
	if r.code != 200 || int64(r.obj(t)["pending"].(float64)) != pending {
		t.Errorf("tile: %d %s, want %d pending", r.code, r.body, pending)
	}
}

// A round of the running ticker is one change of the system: its steps' own rows are the trail.
func TestTickLeavesOnlyItsOwnRows(t *testing.T) {
	ts := newTestServer(t)
	rng := rand.New(rand.NewPCG(3, 4))
	before := ts.count("klar_audit")
	for i := 1; i <= 60; i++ {
		ts.srv.now = func() time.Time { return testNow.Add(time.Duration(i) * 30 * time.Minute) }
		if err := ts.srv.tick(rng); err != nil {
			t.Fatalf("round %d: %v", i, err)
		}
	}
	if ts.count("klar_audit") <= before {
		t.Error("60 rounds wrote no audit row")
	}
	if n := ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='system.write'`); n != 0 {
		t.Errorf("%d rows say only that the system wrote", n)
	}
}
