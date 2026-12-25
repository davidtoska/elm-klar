package main

import (
	"fmt"
	"strings"
	"testing"
)

// Faults that people driving the application found, one test per rule.

// A new organisation without a trial is billed for its first period at once, with the amount
// the Review step showed; a trial and the Free plan are not.
func TestFirstPeriodIsInvoicedAtOnce(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	for _, x := range []struct {
		slug, plan, interval string
		trial, invoices      int
	}{{"now-month", "growth", "month", 0, 1}, {"now-year", "growth", "year", 0, 1}, {"with-trial", "growth", "month", 14, 0}} {
		body := newTenantBody(t, x.slug, x.slug+"@ny.example")
		body["planKey"], body["interval"], body["trialDays"], body["seats"] = x.plan, x.interval, x.trial, 5
		shown := astrid.send("POST", "/api/tenants/estimate", map[string]any{"planKey": x.plan, "interval": x.interval, "seats": 5, "currency": "NOK", "country": "NO"}).obj(t)["firstInvoice"].(map[string]any)
		r := astrid.send("POST", "/api/tenants", body)
		if r.code != 201 {
			t.Fatalf("%s: %d %s", x.slug, r.code, r.body)
		}
		id := ts.tenantID(x.slug)
		if n := ts.one(`SELECT COUNT(*) FROM invoices WHERE tenant_id=? AND reason='period'`, id); n != int64(x.invoices) {
			t.Fatalf("%s: %d invoices, want %d", x.slug, n, x.invoices)
		}
		if x.invoices == 1 {
			if total := ts.one(`SELECT total_minor FROM invoices WHERE tenant_id=?`, id); float64(total) != shown["totalMinor"].(float64) {
				t.Errorf("%s: invoiced %d, the review said %v", x.slug, total, shown["totalMinor"])
			}
		}
	}
	// the bill run of the same day makes no second invoice for the period
	if r := ts.as("jonas@fjordbase.example").send("POST", "/api/billing/run", map[string]any{"through": dayOf(testNow)}); r.code != 200 {
		t.Fatalf("billing run: %d %s", r.code, r.body)
	}
	if n := ts.one(`SELECT COUNT(*) FROM invoices WHERE tenant_id=?`, ts.tenantID("now-month")); n != 1 {
		t.Errorf("after the bill run: %d invoices", n)
	}
}

// The upcoming invoice is the one the bill run will make: with the scheduled plan, and none when
// the subscription ends. Home answers the same.
func TestUpcomingFollowsWhatIsScheduled(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	_, seats, interval, end := ts.subRow("nordlys")
	body := map[string]any{"planKey": "starter", "interval": interval, "seats": seats}
	p := kari.send("POST", ts.tenantPath("nordlys", "subscription/preview-change"), body).obj(t)
	body["effect"], body["previewTotalMinor"] = p["effect"], p["totalMinor"]
	if r := kari.send("POST", ts.tenantPath("nordlys", "subscription/change"), body); r.code != 200 || p["effect"] != "scheduled" {
		t.Fatalf("schedule: %d %s", r.code, r.body)
	}
	up := kari.get(ts.tenantPath("nordlys", "billing/upcoming"))
	if !strings.Contains(string(up.body), "Plan Starter") || strings.Contains(string(up.body), "Plan Growth") {
		t.Errorf("upcoming after a scheduled downgrade: %s", up.body)
	}
	if r := kari.send("POST", ts.tenantPath("nordlys", "subscription/cancel"), map[string]any{}); r.code != 200 {
		t.Fatalf("cancel: %d %s", r.code, r.body)
	}
	if got := kari.get(ts.tenantPath("nordlys", "billing/upcoming")).obj(t); got["none"] != "ends" || got["on"] != end {
		t.Errorf("upcoming after cancelling: %v", got)
	}
	if home := kari.get(ts.tenantPath("nordlys", "home")).obj(t)["upcoming"].(map[string]any); home["none"] != "ends" {
		t.Errorf("home: %v", home)
	}
}

// The overdue tile, its dunning chart and the list they open count the same invoices.
func TestOverdueTileIsTheList(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	tile := astrid.get("/api/dashboard/overdue").obj(t)
	list := astrid.get("/api/invoices?overdue=true&pageSize=100")
	if tile["count"] != list.obj(t)["total"] {
		t.Errorf("tile %v, list %v", tile["count"], list.obj(t)["total"])
	}
	for _, it := range list.items(t) {
		if it["overdue"] != true {
			t.Errorf("not marked overdue: %v", it)
		}
	}
	for step, n := range tile["byStep"].([]any) {
		if got := astrid.get(fmt.Sprintf("/api/invoices?overdue=true&dunning=%d", step)).obj(t)["total"]; got != n {
			t.Errorf("step %d: bar %v, list %v", step, n, got)
		}
	}
}

// A time zone, a Norwegian postal code and a VAT id that cannot exist are refused on their fields.
func TestTenantFieldsThatCannotExist(t *testing.T) {
	ts := newTestServer(t)
	path := fmt.Sprintf("/api/tenants/%d", ts.tenantID("nordlys"))
	kari := ts.as("kari@nordlys.example")
	body := editBody(t, kari.get(path).obj(t))
	body["timezone"], body["postalCode"], body["vatId"] = "Europe/Olso", "12", "xx"
	r := kari.send("PUT", path, body)
	if r.code != 422 {
		t.Fatalf("saved: %d %s", r.code, r.body)
	}
	for _, f := range []string{"timezone", "postalCode", "vatId"} {
		if r.obj(t)["fields"].(map[string]any)[f] == nil {
			t.Errorf("no error on %s: %s", f, r.body)
		}
	}
	body["timezone"], body["postalCode"], body["vatId"] = "Europe/Oslo", "0155", ""
	if r := kari.send("PUT", path, body); r.code != 200 {
		t.Errorf("a right one: %d %s", r.code, r.body)
	}
	bad := newTenantBody(t, "postnummer", "post@ny.example")
	bad["postalCode"] = "12"
	if r := ts.as("astrid@fjordbase.example").send("POST", "/api/tenants", bad); r.code != 422 || r.obj(t)["fields"].(map[string]any)["postalCode"] == nil {
		t.Errorf("new tenant: %d %s", r.code, r.body)
	}
}

// What staff do while they view as a member is told as theirs, on the member's behalf.
func TestAuditNamesTheStaffMember(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	if r := ts.startAs(astrid, "kari@nordlys.example", map[string]any{"mode": "write"}); r.code != 201 {
		t.Fatalf("start: %d %s", r.code, r.body)
	}
	path := fmt.Sprintf("/api/tenants/%d", ts.tenantID("nordlys"))
	body := editBody(t, astrid.get(path).obj(t))
	body["city"] = "Bergen"
	if r := astrid.send("PUT", path, body); r.code != 200 {
		t.Fatalf("edit: %d %s", r.code, r.body)
	}
	row := ts.as("kari@nordlys.example").get(path).obj(t)["trail"].([]any)[0].(map[string]any)
	if row["summary"] != "Astrid Lund as Kari Nordmann edited Nordlys Energi AS" {
		t.Errorf("trail: %v", row)
	}
}

// How many customers a plan has is not told to customers.
func TestPlanCountsAreForStaff(t *testing.T) {
	ts := newTestServer(t)
	if body := string(ts.as("emma@nordlys.example").get("/api/plans").body); strings.Contains(body, `"tenants"`) || strings.Contains(body, `"subscriptions"`) {
		t.Errorf("a member gets the counts: %s", body)
	}
	if body := string(ts.as("jonas@fjordbase.example").get("/api/plans").body); !strings.Contains(body, `"tenants"`) || !strings.Contains(body, `"subscriptions"`) {
		t.Errorf("staff lack the counts: %s", body)
	}
}

// Single sign-on is set up only where Features says it is included, and an organisation that has a
// connection is told that it is.
func TestSsoFollowsFeatures(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	other := ts.one(`SELECT id FROM tenants WHERE status='active' AND plan_key='growth' AND id NOT IN (SELECT tenant_id FROM sso_connections) ORDER BY id LIMIT 1`)
	for _, x := range []struct {
		id   int64
		want bool
	}{{ts.tenantID("nordlys"), true}, {other, false}} {
		path := fmt.Sprintf("/api/tenants/%d", x.id)
		if got := astrid.get(path + "/sso").obj(t)["included"]; got != x.want {
			t.Errorf("sso page of %d: %v", x.id, got)
		}
		for _, it := range astrid.get(path + "/features").items(t) {
			if it["key"] == ssoFeature && it["included"] != x.want {
				t.Errorf("features of %d: %v", x.id, it)
			}
		}
	}
	wantCode(t, astrid.send("PUT", fmt.Sprintf("/api/tenants/%d/sso", other), ssoBody(testCertificate(t, -1, 90), 0)), 409, "notInPlan", "a plan without it")
}

// No mail from later today, and the days left are counted between dates.
func TestSeedAndCountdownDates(t *testing.T) {
	ts := newTestServer(t)
	if n := ts.one(`SELECT COUNT(*) FROM outbox WHERE at>?`, stamp(testNow)); n != 0 {
		t.Errorf("%d messages from the future", n)
	}
	ts.exec(`UPDATE tenants SET trial_ends_at=? WHERE id=(SELECT id FROM tenants WHERE status='trial' ORDER BY id LIMIT 1)`, stamp(testNow.AddDate(0, 0, 1).Add(-1e9*3600)))
	name := ts.oneText(`SELECT name FROM tenants WHERE status='trial' ORDER BY id LIMIT 1`)
	for _, it := range ts.as("astrid@fjordbase.example").get("/api/attention").obj(t)["items"].([]any) {
		if it := it.(map[string]any); it["kind"] == "trialEnding" && it["tenantName"] == name && it["n"].(float64) != 1 {
			t.Errorf("a trial that ends tomorrow: %v", it)
		}
	}
}

// console-2-19 and 2-4: the caller's own session is marked and cannot be ended from the list, and the
// impact of the two-step rule says whether it falls on the caller.
func TestOwnSessionAndOwnSecondFactor(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	ts.as("emma@nordlys.example")
	base := fmt.Sprintf("/api/tenants/%d", ts.tenantID("nordlys"))
	own, others := 0, 0
	for _, it := range kari.get(base + "/sessions").obj(t)["items"].([]any) {
		s := it.(map[string]any)
		path := base + "/sessions/" + s["id"].(string)
		if s["current"] != true {
			others++
			continue
		}
		own++
		if r := kari.send("DELETE", path, nil); r.code != 409 || !strings.Contains(string(r.body), "currentSession") {
			t.Errorf("own session: %d %s", r.code, r.body)
		}
	}
	if own != 1 || others == 0 {
		t.Errorf("own %d, others %d", own, others)
	}
	if got := kari.get(base + "/security/impact").obj(t)["selfWithout"]; got != true {
		t.Errorf("Kari has no second factor: %v", got)
	}
	if got := ts.as("astrid@fjordbase.example").get(base + "/security/impact").obj(t)["selfWithout"]; got != false {
		t.Errorf("the rule is not for staff: %v", got)
	}
}
