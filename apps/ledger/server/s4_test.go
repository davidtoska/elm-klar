package main

import (
	"fmt"
	"testing"
)

// The dashboard, periods, audit and invoice-filter screens read these fields and filters.
func TestS4ScreenContracts(t *testing.T) {
	h := newHarness(t, 20)

	// Dashboard: every field the client decoder reads, and the aged buckets add up.
	d := h.get("auditor", "/api/reports/dashboard")
	if d.status != 200 {
		t.Fatalf("dashboard: %d", d.status)
	}
	for _, k := range []string{"asOf", "months", "cash", "receivables", "overdueCount", "overdueTotal"} {
		if _, ok := d.body[k]; !ok {
			t.Fatalf("dashboard lacks %s", k)
		}
	}
	counts, _ := d.body["counts"].(map[string]any)
	for _, k := range []string{"openPeriods", "closingPeriods", "draftInvoices", "unmatchedBank"} {
		if _, ok := counts[k]; !ok {
			t.Fatalf("dashboard counts lack %s", k)
		}
	}
	totals := d.body["aged"].(map[string]any)["totals"].(map[string]any)
	var sum float64
	for _, k := range []string{"current", "days1to30", "days31to60", "days61to90", "over90"} {
		v, ok := totals[k].(float64)
		if !ok {
			t.Fatalf("aged totals lack %s", k)
		}
		sum += v
	}
	if sum != totals["total"].(float64) || totals["total"].(float64) != d.num("receivables") {
		t.Fatalf("aged buckets %v do not add up to %v", sum, totals["total"])
	}

	// Periods: the status filter the dashboard and the periods screen send.
	open := h.get("auditor", "/api/periods?status=open&sort=label&dir=asc&pageSize=4")
	if open.status != 200 || len(open.items()) == 0 || len(open.items()) > 4 {
		t.Fatalf("open periods: %d %v", open.status, open.body)
	}
	for _, p := range open.items() {
		if p["status"] != "open" {
			t.Fatalf("a %v period in the open list", p["status"])
		}
		for _, k := range []string{"requestedBy", "closedBy", "note", "entries", "drafts", "start", "end"} {
			if _, ok := p[k]; !ok {
				t.Fatalf("period lacks %s", k)
			}
		}
	}

	// Rejecting without a reason is a field error; the same user cannot approve their own request.
	h.waitForApproval("2026-10")
	closing := h.get("auditor", "/api/periods?status=closing").items()
	if len(closing) == 0 {
		t.Fatal("the seed has no period waiting for approval")
	}
	id := int64(closing[0]["id"].(float64))
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/periods/%d/reject-close", id), map[string]any{"reason": "x"}); r.status != 403 {
		t.Fatalf("accountant reject = %d", r.status)
	}
	if r := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/reject-close", id), map[string]any{"reason": "  "}); r.status != 422 || r.field("reason") == "" {
		t.Fatalf("reject without reason: %d %v", r.status, r.body)
	}

	// Audit: entity and date filters, row shape, and controllers only.
	if r := h.get("accountant", "/api/audit?entity=period"); r.status != 403 {
		t.Fatalf("accountant audit = %d", r.status)
	}
	all := h.get("controller", "/api/audit?pageSize=200")
	periodRows := h.get("controller", "/api/audit?entity=period&pageSize=200")
	if all.status != 200 || periodRows.status != 200 || periodRows.num("total") > all.num("total") {
		t.Fatalf("audit lists: %d %d", all.status, periodRows.status)
	}
	for _, a := range periodRows.items() {
		if a["entity"] != "period" {
			t.Fatalf("audit entity filter leaked %v", a["entity"])
		}
		for _, k := range []string{"at", "userName", "action", "entityId", "detail"} {
			if _, ok := a[k]; !ok {
				t.Fatalf("audit row lacks %s", k)
			}
		}
	}
	if r := h.get("controller", "/api/audit?from=2999-01-01"); r.status != 200 || r.num("total") != 0 {
		t.Fatalf("audit from the future: %d %v", r.status, r.body)
	}
	byAction := h.get("controller", "/api/audit?sort=action&dir=asc&pageSize=5")
	if byAction.status != 200 || len(byAction.items()) > 5 {
		t.Fatalf("audit sorted and paged: %d", byAction.status)
	}

	// Invoice filters kept in the address: each one narrows and nothing leaks.
	for _, c := range []struct{ query, field, want string }{
		{"status=issued", "status", "issued"},
		{"status=paid", "status", "paid"},
		{"kind=credit_note", "kind", "credit_note"},
	} {
		r := h.get("auditor", "/api/invoices?pageSize=100&"+c.query)
		if r.status != 200 || (r.num("total") == 0 && c.field != "kind") {
			t.Fatalf("%s: %d total %v", c.query, r.status, r.num("total"))
		}
		for _, row := range r.items() {
			if row[c.field] != c.want {
				t.Fatalf("%s leaked %v", c.query, row[c.field])
			}
		}
	}
	overdue := h.get("auditor", "/api/invoices?pageSize=200&overdue=true")
	if overdue.status != 200 || int64(overdue.num("total")) != int64(d.num("overdueCount")) {
		t.Fatalf("overdue list %v != dashboard %v", overdue.num("total"), d.num("overdueCount"))
	}
	for _, row := range overdue.items() {
		if row["overdue"] != true || row["status"] != "issued" {
			t.Fatalf("a row that is not overdue: %v", row)
		}
	}
	ranged := h.get("auditor", "/api/invoices?pageSize=200&from=2026-03-01&to=2026-03-31")
	for _, row := range ranged.items() {
		if day := row["issueDate"].(string); day < "2026-03-01" || day > "2026-03-31" {
			t.Fatalf("issue date %s outside the range", day)
		}
	}
	cust := int64(h.get("auditor", "/api/invoices?pageSize=1&status=issued").items()[0]["customerId"].(float64))
	one := h.get("auditor", fmt.Sprintf("/api/invoices?pageSize=200&customerId=%d&status=issued", cust))
	if one.status != 200 || one.num("total") == 0 {
		t.Fatalf("customer filter: %v", one.body)
	}
	for _, row := range one.items() {
		if int64(row["customerId"].(float64)) != cust {
			t.Fatalf("an invoice of another customer: %v", row)
		}
	}
}
