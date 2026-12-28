package main

import (
	"fmt"
	"strings"
	"testing"
)

func (ts *testServer) subRow(slug string) (plan string, seats int, interval, end string) {
	err := ts.store.db.QueryRow(`SELECT p.key,s.seats,s.interval,s.period_end FROM subscriptions s JOIN plans p ON p.id=s.plan_id JOIN tenants t ON t.id=s.tenant_id WHERE t.slug=?`, slug).Scan(&plan, &seats, &interval, &end)
	if err != nil {
		ts.t.Fatal(err)
	}
	return
}

func (ts *testServer) tenantPath(slug, tail string) string {
	return fmt.Sprintf("/api/tenants/%d/%s", ts.tenantID(slug), tail)
}

func TestChangePlanPreviewMatchesWrite(t *testing.T) {
	ts := newTestServer(t)
	jonas := ts.as("jonas@fjordbase.example")
	_, seats, interval, end := ts.subRow("nordlys")
	body := map[string]any{"planKey": "scale", "interval": interval, "seats": seats}
	r := jonas.send("POST", ts.tenantPath("nordlys", "subscription/preview-change"), body)
	if r.code != 200 {
		t.Fatalf("preview: %d %s", r.code, r.body)
	}
	p := r.obj(t)
	if p["effect"] != "now" || len(p["lines"].([]any)) != 2 || p["totalMinor"].(float64) <= 0 {
		t.Fatalf("upgrade preview: %v", p)
	}
	var sum float64
	for _, l := range p["lines"].([]any) {
		sum += l.(map[string]any)["amountMinor"].(float64)
	}
	if sum != p["netMinor"].(float64) || p["totalMinor"].(float64) != p["netMinor"].(float64)+p["vatMinor"].(float64) {
		t.Fatalf("lines %v do not add up: %v", sum, p)
	}
	// Seats below the active members are 422 on seats, in the preview and in the write.
	low := map[string]any{"planKey": "scale", "interval": interval, "seats": 1}
	for _, path := range []string{"subscription/preview-change", "subscription/change"} {
		if r := jonas.send("POST", ts.tenantPath("nordlys", path), low); r.code != 422 || !strings.Contains(string(r.body), `"seats"`) {
			t.Fatalf("%s with one seat: %d %s", path, r.code, r.body)
		}
	}
	before := ts.count("invoices")
	body["effect"], body["previewTotalMinor"] = p["effect"], p["totalMinor"]
	r = jonas.send("POST", ts.tenantPath("nordlys", "subscription/change"), body)
	if r.code != 200 {
		t.Fatalf("change: %d %s", r.code, r.body)
	}
	out := r.obj(t)
	if ts.count("invoices") != before+1 || out["invoiceNumber"] == "" {
		t.Fatalf("no proration invoice: %v", out)
	}
	var total, net int64
	var reason, status string
	if err := ts.store.db.QueryRow(`SELECT total_minor,net_minor,reason,status FROM invoices WHERE id=?`, int64(out["invoiceId"].(float64))).Scan(&total, &net, &reason, &status); err != nil {
		t.Fatal(err)
	}
	if float64(total) != p["totalMinor"].(float64) || reason != "change" || status != "open" {
		t.Fatalf("booked %d %s %s, previewed %v", total, reason, status, p["totalMinor"])
	}
	if ts.one(`SELECT COALESCE(SUM(amount_minor),0) FROM invoice_lines WHERE invoice_id=?`, int64(out["invoiceId"].(float64))) != net {
		t.Fatal("the invoice's lines do not sum to its net")
	}
	if plan, _, _, e := ts.subRow("nordlys"); plan != "scale" || e != end {
		t.Fatalf("subscription: %s ends %s (was %s)", plan, e, end)
	}
	if ts.oneText(`SELECT plan_key FROM tenants WHERE slug='nordlys'`) != "scale" {
		t.Fatal("the tenants list copy still shows the old plan")
	}
	if ts.one(`SELECT COUNT(*) FROM tenants t JOIN subscriptions s ON s.tenant_id=t.id JOIN plans p ON p.id=s.plan_id WHERE t.plan_key<>p.key OR t.seats<>s.seats`) != 0 {
		t.Fatal("list copies differ from the subscriptions")
	}
	if ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='subscription.change'`) != 1 {
		t.Fatal("the change is not audited")
	}
	if r := jonas.get(ts.tenantPath("nordlys", "subscription")); r.code != 200 || r.obj(t)["planKey"] != "scale" {
		t.Fatalf("subscription after: %d %s", r.code, r.body)
	}
	if r := ts.as("sindre@fjordbase.example").send("POST", ts.tenantPath("nordlys", "subscription/change"), body); r.code != 403 {
		t.Fatalf("a viewer changing plan: %d", r.code)
	}
}

func TestPreviewChanged409(t *testing.T) {
	ts := newTestServer(t)
	jonas := ts.as("jonas@fjordbase.example")
	_, seats, interval, _ := ts.subRow("nordlys")
	body := map[string]any{"planKey": "scale", "interval": interval, "seats": seats}
	p := jonas.send("POST", ts.tenantPath("nordlys", "subscription/preview-change"), body).obj(t)
	before, plan := ts.count("invoices"), ts.oneText(`SELECT plan_key FROM tenants WHERE slug='nordlys'`)
	body["effect"], body["previewTotalMinor"] = "now", p["totalMinor"].(float64)+1
	r := jonas.send("POST", ts.tenantPath("nordlys", "subscription/change"), body)
	if r.code != 409 {
		t.Fatalf("a stale total: %d %s", r.code, r.body)
	}
	o := r.obj(t)
	if o["code"] != "previewChanged" || o["current"].(map[string]any)["totalMinor"] != p["totalMinor"] {
		t.Fatalf("answer: %s", r.body)
	}
	body["effect"], body["previewTotalMinor"] = "scheduled", p["totalMinor"]
	if r := jonas.send("POST", ts.tenantPath("nordlys", "subscription/change"), body); r.code != 409 {
		t.Fatalf("a wrong effect: %d", r.code)
	}
	delete(body, "previewTotalMinor")
	if r := jonas.send("POST", ts.tenantPath("nordlys", "subscription/change"), body); r.code != 409 {
		t.Fatalf("no confirmed total: %d", r.code)
	}
	if ts.count("invoices") != before || ts.oneText(`SELECT plan_key FROM tenants WHERE slug='nordlys'`) != plan {
		t.Fatal("a refused change wrote something")
	}
}

func TestDowngradeIsScheduled(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	plan, seats, interval, end := ts.subRow("nordlys")
	body := map[string]any{"planKey": "starter", "interval": interval, "seats": seats}
	p := kari.send("POST", ts.tenantPath("nordlys", "subscription/preview-change"), body).obj(t)
	if p["effect"] != "scheduled" || p["effectiveOn"] != end || p["totalMinor"].(float64) != 0 || len(p["lines"].([]any)) != 0 {
		t.Fatalf("downgrade preview: %v", p)
	}
	before := ts.count("invoices")
	body["effect"], body["previewTotalMinor"] = "scheduled", 0
	if r := kari.send("POST", ts.tenantPath("nordlys", "subscription/change"), body); r.code != 200 {
		t.Fatalf("schedule: %d %s", r.code, r.body)
	}
	if ts.count("invoices") != before {
		t.Fatal("a scheduled downgrade made an invoice")
	}
	if got, _, _, _ := ts.subRow("nordlys"); got != plan {
		t.Fatalf("plan is %s before the period ends, was %s", got, plan)
	}
	s := kari.get(ts.tenantPath("nordlys", "subscription")).obj(t)
	pend, _ := s["pending"].(map[string]any)
	if pend == nil || pend["planKey"] != "starter" || pend["from"] != end {
		t.Fatalf("pending: %v", s["pending"])
	}
	// An interval change is scheduled as well, whatever it costs.
	other := map[string]string{"month": "year", "year": "month"}[interval]
	if q := kari.send("POST", ts.tenantPath("nordlys", "subscription/preview-change"), map[string]any{"planKey": plan, "interval": other, "seats": seats}).obj(t); q["effect"] != "scheduled" {
		t.Fatalf("interval change: %v", q)
	}
	if r := kari.send("POST", ts.tenantPath("nordlys", "subscription/cancel-change"), nil); r.code != 200 || r.obj(t)["pending"] != nil {
		t.Fatalf("cancel change: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", ts.tenantPath("nordlys", "subscription/cancel-change"), nil); r.code != 200 || r.obj(t)["pending"] != nil {
		t.Fatalf("cancel change twice: %d %s", r.code, r.body)
	}
	// Cancel at period end and resume.
	if r := kari.send("POST", ts.tenantPath("nordlys", "subscription/cancel"), nil); r.code != 200 || r.obj(t)["cancelAtPeriodEnd"] != true {
		t.Fatalf("cancel: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", ts.tenantPath("nordlys", "subscription/cancel"), nil); r.code != 200 || r.obj(t)["cancelAtPeriodEnd"] != true {
		t.Fatalf("cancel twice: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", ts.tenantPath("nordlys", "subscription/resume"), nil); r.code != 200 || r.obj(t)["cancelAtPeriodEnd"] != false {
		t.Fatalf("resume: %d %s", r.code, r.body)
	}
	if r := ts.as("ola@nordlys.example").send("POST", ts.tenantPath("nordlys", "subscription/cancel"), nil); r.code != 403 {
		t.Fatalf("cancel without billing.cancel: %d", r.code)
	}
}

func TestExtendTrialRules(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	id := ts.tenantID("trial-ending")
	path := fmt.Sprintf("/api/tenants/%d/subscription/extend-trial", id)
	ts.store.db.Exec(`UPDATE tenants SET trial_extensions=0 WHERE id=?`, id)
	for _, bad := range []map[string]any{{"days": 0, "reason": "A good enough reason"}, {"days": 31, "reason": "A good enough reason"}, {"days": 7, "reason": "short"}} {
		if r := astrid.send("POST", path, bad); r.code != 422 {
			t.Fatalf("%v: %d", bad, r.code)
		}
	}
	ends := ts.oneText(`SELECT trial_ends_at FROM tenants WHERE id=?`, id)
	for i := 1; i <= 2; i++ {
		if r := astrid.send("POST", path, map[string]any{"days": 7, "reason": "Waiting for their security review"}); r.code != 200 || r.obj(t)["trialExtensions"] != float64(i) {
			t.Fatalf("extension %d: %d %s", i, r.code, r.body)
		}
	}
	if ts.oneText(`SELECT trial_ends_at FROM tenants WHERE id=?`, id) <= ends {
		t.Fatal("the trial did not get longer")
	}
	if r := astrid.send("POST", path, map[string]any{"days": 7, "reason": "Waiting for their security review"}); r.code != 409 || r.obj(t)["code"] != "trialLimit" {
		t.Fatalf("third extension: %d %s", r.code, r.body)
	}
	if r := astrid.send("POST", fmt.Sprintf("/api/tenants/%d/subscription/extend-trial", ts.tenantID("nordlys")), map[string]any{"days": 7, "reason": "Waiting for their security review"}); r.code != 409 {
		t.Fatalf("an active tenant: %d", r.code)
	}
	if r := ts.as("ingrid@fjordbase.example").send("POST", path, map[string]any{"days": 7, "reason": "Waiting for their security review"}); r.code != 403 {
		t.Fatalf("support extending: %d", r.code)
	}
	// The bulk form skips what is not in trial or at the limit and says so.
	ts.store.db.Exec(`UPDATE tenants SET trial_extensions=1 WHERE id=?`, id)
	r := astrid.send("POST", "/api/tenants/extend-trials", map[string]any{"ids": []int64{id, ts.tenantID("nordlys")}, "days": 3, "reason": "Bulk extension for the autumn campaign"})
	if r.code != 200 {
		t.Fatalf("bulk: %d %s", r.code, r.body)
	}
	if o := r.obj(t); o["extended"] != float64(1) || o["skipped"] != float64(1) {
		t.Fatalf("bulk answer: %s", r.body)
	}
	if r := astrid.send("POST", "/api/tenants/extend-trials", map[string]any{"ids": []int64{id}, "days": 3, "reason": "Bulk extension for the autumn campaign"}); r.obj(t)["skipped"] != float64(1) {
		t.Fatalf("bulk at the limit: %s", r.body)
	}
}

func TestSuspendedTenantRules(t *testing.T) {
	ts := newTestServer(t)
	astrid, kari := ts.as("astrid@fjordbase.example"), ts.as("kari@nordlys.example")
	id := ts.tenantID("nordlys")
	r := astrid.send("POST", fmt.Sprintf("/api/tenants/%d/transition", id), map[string]any{"event": "suspend", "reason": "Chargeback on the last invoice"})
	if r.code != 200 {
		t.Fatalf("suspend: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", ts.tenantPath("nordlys", "webhooks"), map[string]any{"url": "https://example.com/hook"}); r.code != 409 || r.obj(t)["code"] != "tenantSuspended" {
		t.Fatalf("a webhook write while suspended: %d %s", r.code, r.body)
	}
	for _, path := range []string{"subscription", "billing/upcoming", "invoices", "members"} {
		if r := kari.get(ts.tenantPath("nordlys", path)); r.code != 200 {
			t.Fatalf("read %s while suspended: %d", path, r.code)
		}
	}
	if r := kari.send("POST", ts.tenantPath("nordlys", "subscription/cancel"), nil); r.code != 200 {
		t.Fatalf("a Billing write while suspended: %d %s", r.code, r.body)
	}
	o := kari.get(fmt.Sprintf("/api/tenants/%d", id)).obj(t)
	if o["status"] != "suspended" || !strings.Contains(fmt.Sprint(o["suspendedReason"]), "Chargeback") || o["suspendedByName"] != "Astrid Lund" {
		t.Fatalf("the overview: %v", o)
	}
}

func TestTenantClosedRules(t *testing.T) {
	ts := newTestServer(t)
	astrid, kari, ola, emma := ts.as("astrid@fjordbase.example"), ts.as("kari@nordlys.example"), ts.as("ola@nordlys.example"), ts.as("emma@nordlys.example")
	id := ts.tenantID("nordlys")
	if r := astrid.get(ts.tenantPath("vestkyst", "closure/members.csv")); r.code != 409 || r.obj(t)["code"] != "notClosed" {
		t.Fatalf("closure of an open tenant: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", ts.tenantPath("nordlys", "restore"), nil); r.code != 409 || r.obj(t)["code"] != "cannotRestore" {
		t.Fatalf("restore of an active tenant: %d %s", r.code, r.body)
	}
	period := ts.period("nordlys")
	if r := astrid.send("POST", fmt.Sprintf("/api/tenants/%d/transition", id), map[string]any{"event": "cancel", "reason": "Customer asked to close", "confirm": "nordlys"}); r.code != 200 {
		t.Fatalf("close: %d %s", r.code, r.body)
	}
	for _, path := range []string{"members", "subscription", "webhooks"} {
		if r := kari.get(ts.tenantPath("nordlys", path)); r.code != 409 || r.obj(t)["code"] != "tenantClosed" {
			t.Fatalf("%s of a closed tenant: %d %s", path, r.code, r.body)
		}
	}
	if r := kari.get(fmt.Sprintf("/api/tenants/%d", id)); r.code != 200 || r.obj(t)["status"] != "cancelled" {
		t.Fatalf("the closed tenant's own record: %d", r.code)
	}
	for _, f := range []string{"members", "invoices", "audit"} {
		r := kari.get(ts.tenantPath("nordlys", "closure/"+f+".csv"))
		if r.code != 200 || !strings.Contains(r.hdr.Get("Content-Type"), "csv") || len(r.body) < 20 {
			t.Fatalf("closure %s: %d %q", f, r.code, r.body)
		}
		if r := emma.get(ts.tenantPath("nordlys", "closure/"+f+".csv")); r.code != 403 {
			t.Fatalf("closure %s without org.update: %d", f, r.code)
		}
	}
	if r := ola.send("POST", ts.tenantPath("nordlys", "restore"), nil); r.code != 403 {
		t.Fatalf("restore without billing.cancel: %d", r.code)
	}
	if r := kari.send("POST", ts.tenantPath("nordlys", "restore"), nil); r.code != 200 {
		t.Fatalf("restore: %d %s", r.code, r.body)
	}
	if ts.oneText(`SELECT status FROM tenants WHERE id=?`, id) != "active" ||
		strings.Join(strings.Fields(ts.period("nordlys"))[:2], " ") != strings.Join(strings.Fields(period)[:2], " ") ||
		ts.oneText(`SELECT status FROM subscriptions WHERE tenant_id=?`, id) != "active" {
		t.Fatal("after restore the tenant is not active in the period that is invoiced")
	}
	if r := kari.get(ts.tenantPath("nordlys", "members")); r.code != 200 {
		t.Fatalf("members after restore: %d", r.code)
	}
	if ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='tenant.restore' AND tenant_id=?`, id) != 1 {
		t.Fatal("restore is not audited")
	}
}
