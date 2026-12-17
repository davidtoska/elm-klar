package main

import (
	"fmt"
	"testing"
)

func planIDOf(ts *testServer, key string) int64 {
	return ts.one(`SELECT id FROM plans WHERE key=?`, key)
}

// newVersionBody is the plan as it is, with every monthly price raised by one krone-sized step.
func newVersionBody(t *testing.T, plan map[string]any, effective string) map[string]any {
	t.Helper()
	prices := []map[string]any{}
	for _, p := range plan["prices"].([]any) {
		m := p.(map[string]any)
		prices = append(prices, map[string]any{"currency": m["currency"], "monthlyMinor": m["monthlyMinor"].(float64) + 1000, "annualMinor": m["annualMinor"], "seatMinor": m["seatMinor"]})
	}
	return map[string]any{"effectiveFrom": effective, "prices": prices, "tiers": plan["tiers"]}
}

func TestPriceChangeDoesNotRepriceExisting(t *testing.T) {
	ts := newTestServer(t)
	jonas := ts.as("jonas@fjordbase.example")
	nordlys := ts.tenantPath("nordlys", "billing/upcoming")
	before := jonas.get(nordlys)
	if before.code != 200 {
		t.Fatalf("upcoming: %d %s", before.code, before.body)
	}
	planKey, _, _, _ := ts.subRow("nordlys")
	id := planIDOf(ts, planKey)
	path := fmt.Sprintf("/api/plans/%d", id)
	plan := jonas.get(path).obj(t)
	estimate := func() float64 {
		r := ts.as("astrid@fjordbase.example").send("POST", "/api/tenants/estimate", map[string]any{"planKey": planKey, "seats": 5, "currency": "NOK", "country": "NO"})
		if r.code != 200 {
			t.Fatalf("estimate: %d %s", r.code, r.body)
		}
		return r.obj(t)["firstInvoice"].(map[string]any)["netMinor"].(float64)
	}
	newBefore := estimate()
	versions := ts.count("plan_prices")
	// the date must be today or later
	if r := jonas.send("POST", path+"/prices", newVersionBody(t, plan, "2020-01-01")); r.code != 422 {
		t.Fatalf("a date in the past: %d %s", r.code, r.body)
	}
	if r := ts.as("sindre@fjordbase.example").send("POST", path+"/prices", newVersionBody(t, plan, dayOf(today(testNow)))); r.code != 403 {
		t.Fatalf("a viewer adds a version: %d", r.code)
	}
	r := jonas.send("POST", path+"/prices", newVersionBody(t, plan, dayOf(today(testNow))))
	if r.code != 201 {
		t.Fatalf("add version: %d %s", r.code, r.body)
	}
	if ts.count("plan_prices") != versions+6 {
		t.Errorf("a version is six rows: %d to %d", versions, ts.count("plan_prices"))
	}
	after := jonas.get(nordlys)
	if string(after.body) != string(before.body) {
		t.Errorf("the upcoming invoice changed:\n%s\n%s", before.body, after.body)
	}
	if estimate() <= newBefore {
		t.Errorf("a new tenant does not get the new price")
	}
	// the same date again is not later than the version before
	if r := jonas.send("POST", path+"/prices", newVersionBody(t, plan, dayOf(today(testNow)))); r.code != 422 {
		t.Errorf("the same date twice: %d %s", r.code, r.body)
	}
	// moving needs the typed key, then reprices the next invoice
	if r := jonas.send("POST", path+"/move-subscriptions", map[string]any{"confirm": "nope"}); r.code != 422 {
		t.Errorf("move without the key: %d %s", r.code, r.body)
	}
	r = jonas.send("POST", path+"/move-subscriptions", map[string]any{"confirm": planKey})
	if r.code != 200 || r.obj(t)["moved"].(float64) < 1 {
		t.Fatalf("move: %d %s", r.code, r.body)
	}
	if string(jonas.get(nordlys).body) == string(before.body) {
		t.Errorf("a moved subscription keeps the old price")
	}
}

func TestTierRowsValidated(t *testing.T) {
	ts := newTestServer(t)
	jonas := ts.as("jonas@fjordbase.example")
	id := planIDOf(ts, "growth")
	path := fmt.Sprintf("/api/plans/%d", id)
	plan := jonas.get(path).obj(t)
	if len(plan["tiers"].([]any)) == 0 {
		t.Fatal("the seed has no tiers on growth")
	}
	day := dayOf(today(testNow).AddDate(0, 1, 0))
	versions := ts.count("plan_prices")
	try := func(what string, tiers []any, prices []any) {
		t.Helper()
		b := newVersionBody(t, plan, day)
		b["tiers"] = tiers
		if prices != nil {
			b["prices"] = prices
		}
		if r := jonas.send("POST", path+"/prices", b); r.code != 422 {
			t.Errorf("%s: %d %s", what, r.code, r.body)
		}
	}
	all := plan["tiers"].([]any)
	first := all[0].(map[string]any)
	mk := func(upTo any, unit float64) map[string]any {
		return map[string]any{"metric": first["metric"], "currency": first["currency"], "upTo": upTo, "unitPriceMicro": unit}
	}
	rest := func() []any {
		out := []any{}
		for _, x := range all {
			m := x.(map[string]any)
			if m["metric"] != first["metric"] || m["currency"] != first["currency"] {
				out = append(out, m)
			}
		}
		return out
	}
	try("no tiers at all", []any{}, nil)
	try("the last tier has a limit", append(rest(), mk(100, 5), mk(200, 4)), nil)
	try("falling limits", append(rest(), mk(200, 5), mk(100, 4), mk(nil, 3)), nil)
	try("an open tier in the middle", append(rest(), mk(nil, 5), mk(200, 4)), nil)
	try("a negative unit price", append(rest(), mk(nil, -1)), nil)
	five := []any{}
	for _, p := range newVersionBody(t, plan, day)["prices"].([]map[string]any)[:5] {
		five = append(five, p)
	}
	try("a missing currency", all, five)
	if ts.count("plan_prices") != versions {
		t.Errorf("a refused version wrote rows")
	}
	good := append(rest(), mk(100, 5), mk(nil, 4))
	b := newVersionBody(t, plan, day)
	b["tiers"] = good
	if r := jonas.send("POST", path+"/prices", b); r.code != 201 {
		t.Fatalf("a good version: %d %s", r.code, r.body)
	}
}

func TestPlanInUse(t *testing.T) {
	ts := newTestServer(t)
	jonas := ts.as("jonas@fjordbase.example")
	growth := planIDOf(ts, "growth")
	r := jonas.send("POST", fmt.Sprintf("/api/plans/%d/archive", growth), map[string]any{})
	if r.code != 409 || r.problem(t).Code != "planInUse" {
		t.Fatalf("archive a plan in use: %d %s", r.code, r.body)
	}
	c := jonas.send("POST", "/api/plans", map[string]any{"key": "pilot", "name": "Pilot", "description": "A test plan"})
	if c.code != 201 {
		t.Fatalf("create: %d %s", c.code, c.body)
	}
	if r := jonas.send("POST", "/api/plans", map[string]any{"key": "Pilot!", "name": "Pilot"}); r.code != 422 {
		t.Errorf("a bad key: %d %s", r.code, r.body)
	}
	id := int64(c.obj(t)["id"].(float64))
	if r := jonas.send("POST", fmt.Sprintf("/api/plans/%d/archive", id), map[string]any{}); r.code != 200 || r.obj(t)["archivedAt"] == nil {
		t.Errorf("archive an unused plan: %d %s", r.code, r.body)
	}
	// an edit with a stale version is the conflict
	plan := jonas.get(fmt.Sprintf("/api/plans/%d", growth)).obj(t)
	body := map[string]any{"version": plan["version"], "name": "Growth+", "description": "", "limits": plan["limits"], "features": []string{}}
	if r := jonas.send("PUT", fmt.Sprintf("/api/plans/%d", growth), body); r.code != 200 {
		t.Fatalf("update: %d %s", r.code, r.body)
	}
	if r := jonas.send("PUT", fmt.Sprintf("/api/plans/%d", growth), body); r.code != 409 {
		t.Errorf("a stale update: %d %s", r.code, r.body)
	}
}
