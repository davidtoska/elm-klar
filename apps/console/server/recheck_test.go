package main

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

// Faults the recheck found, one test per rule.

func (ts *testServer) closeTenant(staff *client, slug string) {
	ts.t.Helper()
	if r := staff.send("POST", fmt.Sprintf("/api/tenants/%d/transition", ts.tenantID(slug)), map[string]any{"event": "cancel", "reason": "Customer asked to close", "confirm": slug}); r.code != 200 {
		ts.t.Fatalf("close %s: %d %s", slug, r.code, r.body)
	}
}

// billedAt moves the clock to the morning of a day and runs the billing.
func (ts *testServer) billedAt(day time.Time) {
	ts.t.Helper()
	ts.clockAt(day.Add(9 * time.Hour))
	ts.inTx(func(db DB) error {
		_, err := billRun(db, day.Add(9*time.Hour), dayOf(day))
		return err
	})
}

func (ts *testServer) period(slug string) string {
	return ts.oneText(`SELECT period_start||' '||period_end||' '||status FROM subscriptions WHERE tenant_id=?`, ts.tenantID(slug))
}

// Every day of an organisation that is closed and restored is on an invoice, once: a period that is
// invoiced goes on to its own end, whoever restores it, and the next invoice starts there.
func TestRestoreKeepsTheInvoicedPeriod(t *testing.T) {
	for _, by := range []string{"staff", "owner"} {
		t.Run(by, func(t *testing.T) {
			ts := newTestServer(t)
			id := ts.tenantID("nordlys")
			before, invoices := ts.period("nordlys"), ts.count("invoices")
			_, _, _, end := ts.subRow("nordlys")
			ts.clockAt(mustDay(end).AddDate(0, 0, -2).Add(9 * time.Hour))
			astrid := ts.as(astridMail)
			ts.closeTenant(astrid, "nordlys")
			restore := func() *result {
				return ts.as("kari@nordlys.example").send("POST", ts.tenantPath("nordlys", "restore"), nil)
			}
			if by == "staff" {
				restore = func() *result {
					return astrid.send("POST", fmt.Sprintf("/api/tenants/%d/transition", id), map[string]any{"event": "restore"})
				}
			}
			r := restore()
			if r.code != 200 {
				t.Fatalf("restore: %d %s", r.code, r.body)
			}
			if got := ts.period("nordlys"); strings.Fields(got)[1] != end || strings.Fields(got)[0] != strings.Fields(before)[0] || strings.Fields(got)[2] != "active" {
				t.Fatalf("the period was %s and is %s", before, got)
			}
			if ts.count("invoices") != invoices {
				t.Fatal("the restore billed a period that is invoiced")
			}
			ts.billedAt(mustDay(end))
			if ts.one(`SELECT COUNT(*) FROM invoices WHERE tenant_id=? AND reason='period' AND period_start=?`, id, end) != 1 {
				t.Fatalf("no invoice from %s, where the paid period ends", end)
			}
		})
	}
}

// When nothing covers today (the period is over, or its invoice is credited in full) a period starts at
// the restore and is billed at once.
func TestRestoreBillsWhatNoInvoiceCovers(t *testing.T) {
	ts := newTestServer(t)
	id := ts.tenantID("nordlys")
	_, _, _, end := ts.subRow("nordlys")
	ts.closeTenant(ts.as(astridMail), "nordlys")
	day := mustDay(end).AddDate(0, 0, 5)
	restore := func() {
		kari := ts.as("kari@nordlys.example")
		kari.n = day.YearDay() // another key than the one of the day before
		if r := kari.send("POST", ts.tenantPath("nordlys", "restore"), nil); r.code != 200 {
			t.Fatalf("restore: %d %s", r.code, r.body)
		}
		if n := ts.one(`SELECT COUNT(*) FROM invoices WHERE tenant_id=? AND reason='period' AND period_start=?`, id, dayOf(day)); n != 1 {
			t.Fatalf("%d invoices from %s, want 1", n, dayOf(day))
		}
		if got := strings.Fields(ts.period("nordlys"))[0]; got != dayOf(day) {
			t.Fatalf("the period starts %s, want %s", got, dayOf(day))
		}
	}
	ts.clockAt(day.Add(9 * time.Hour))
	restore()
	ts.exec(`UPDATE invoices SET credited_minor=total_minor WHERE tenant_id=? AND period_start=?`, id, dayOf(day))
	ts.exec(`UPDATE tenants SET status='cancelled' WHERE id=?`, id)
	day = day.AddDate(0, 0, 3)
	ts.clockAt(day.Add(9 * time.Hour))
	restore()
}

// A closed organisation can be restored until its data is gone.
func TestRestoreFromPendingDeletion(t *testing.T) {
	ts := newTestServer(t)
	id := ts.one(`SELECT id FROM tenants WHERE status='pendingDeletion' ORDER BY id LIMIT 1`)
	if r := ts.as(astridMail).send("POST", fmt.Sprintf("/api/tenants/%d/transition", id), map[string]any{"event": "restore"}); r.code != 200 || r.obj(t)["status"] != "active" {
		t.Fatalf("restore: %d %s", r.code, r.body)
	}
}

func (ts *testServer) schedule(slug, plan string) map[string]any {
	ts.t.Helper()
	_, seats, interval, _ := ts.subRow(slug)
	jonas := ts.as(jonasMail)
	body := map[string]any{"planKey": plan, "interval": interval, "seats": seats}
	p := jonas.send("POST", ts.tenantPath(slug, "subscription/preview-change"), body).obj(ts.t)
	body["effect"], body["previewTotalMinor"] = p["effect"], p["totalMinor"]
	if r := jonas.send("POST", ts.tenantPath(slug, "subscription/change"), body); r.code != 200 || p["effect"] != "scheduled" {
		ts.t.Fatalf("schedule: %d %s", r.code, r.body)
	}
	return p
}

// Usage is priced with the plan that applied in the month it was used: after a scheduled downgrade the
// next invoice and the one for the month of the change keep the old plan's included amounts, and the
// month after has the new ones. The dialog says what that will cost.
func TestUsageIsPricedWithThePlanOfItsMonth(t *testing.T) {
	ts := newTestServer(t)
	id := ts.tenantID("nordlys")
	start := mustDay(ts.oneText(`SELECT period_end FROM subscriptions WHERE tenant_id=?`, id))
	growth := ts.one(`SELECT included FROM plan_limits l JOIN plans p ON p.id=l.plan_id WHERE p.key='growth' AND metric='storage_gb'`)
	starter := ts.one(`SELECT included FROM plan_limits l JOIN plans p ON p.id=l.plan_id WHERE p.key='starter' AND metric='storage_gb'`)
	ts.exec(`DELETE FROM usage_monthly WHERE tenant_id=?`, id)
	for k := -2; k <= 2; k++ {
		ts.exec(`INSERT INTO usage_monthly(tenant_id,metric,month,quantity) VALUES(?,'storage_gb',?,?)`, id, addMonths(monthStart(start), k).Format("2006-01"), growth)
	}
	p := ts.schedule("nordlys", "starter")
	if p["usageMinor"].(float64) <= 0 {
		t.Fatalf("the preview does not say what the usage will cost: %v", p["usageMinor"])
	}
	up := ts.as("kari@nordlys.example").get(ts.tenantPath("nordlys", "billing/upcoming"))
	if !strings.Contains(string(up.body), "Plan Starter") || strings.Contains(string(up.body), `"kind":"usage"`) {
		t.Fatalf("the upcoming invoice charges what Growth included: %s", up.body)
	}
	usage := func(k int) int64 {
		day := addMonths(start, k)
		ts.billedAt(day)
		if ts.one(`SELECT COUNT(*) FROM invoices WHERE tenant_id=? AND reason='period' AND period_start=?`, id, dayOf(day)) != 1 {
			t.Fatalf("no invoice from %s", dayOf(day))
		}
		return ts.one(`SELECT COALESCE(SUM(l.quantity),0) FROM invoice_lines l JOIN invoices i ON i.id=l.invoice_id WHERE i.tenant_id=? AND i.reason='period' AND i.period_start=? AND l.kind='usage'`, id, dayOf(day))
	}
	for k, want := range []int64{0, 0, growth - starter} {
		if got := usage(k); got != want {
			t.Errorf("invoice %d after the change bills %d GB over, want %d", k, got, want)
		}
	}
}

// The end of the subscription takes the scheduled change away and is in the history with who did it; no
// change can be scheduled for a period that will not come.
func TestCancellationDropsTheScheduledChange(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	ts.schedule("nordlys", "starter")
	r := kari.send("POST", ts.tenantPath("nordlys", "subscription/cancel"), nil)
	o := r.obj(t)
	if r.code != 200 || o["pending"] != nil || o["cancelAtPeriodEnd"] != true {
		t.Fatalf("cancel: %d %s", r.code, r.body)
	}
	kinds, ids := []string{}, map[any]bool{}
	for _, c := range o["changes"].([]any)[:3] {
		line := c.(map[string]any)
		kinds, ids[line["id"]] = append(kinds, line["kind"].(string)), true
		if line["kind"] == "cancel" && line["userName"] != "Kari Nordmann" {
			t.Errorf("cancelled by %v", line["userName"])
		}
	}
	if strings.Join(kinds, " ") != "cancel cancelChange scheduled" || len(ids) != 3 {
		t.Errorf("the history: %v", kinds)
	}
	_, seats, interval, _ := ts.subRow("nordlys")
	body := map[string]any{"planKey": "starter", "interval": interval, "seats": seats}
	if r := kari.send("POST", ts.tenantPath("nordlys", "subscription/preview-change"), body); r.code != 422 || !strings.Contains(string(r.body), "Resume the subscription first") {
		t.Errorf("a change after the end: %d %s", r.code, r.body)
	}
	if o := kari.send("POST", ts.tenantPath("nordlys", "subscription/resume"), nil).obj(t); o["pending"] != nil || o["changes"].([]any)[0].(map[string]any)["kind"] != "resume" {
		t.Errorf("resume: %v", o["changes"])
	}
}
