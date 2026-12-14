package main

import (
	"fmt"
	"testing"
)

// The detail screens of the client read these queries and fields; this keeps them from drifting.
func TestDetailScreenContracts(t *testing.T) {
	h := newHarness(t, 20)

	// Parent picker of the account form: header accounts only, ordered by code.
	headers := h.get("accountant", "/api/accounts?postable=false&pageSize=200&sort=code")
	if headers.status != 200 || len(headers.items()) == 0 {
		t.Fatalf("headers: %d %v", headers.status, headers.body)
	}
	for _, a := range headers.items() {
		if a["postable"] != false {
			t.Fatalf("a postable account in the parent picker: %v", a)
		}
	}
	postable := h.get("accountant", "/api/accounts?postable=true&active=true&pageSize=200&sort=code")
	for _, a := range postable.items() {
		if a["postable"] != true || a["active"] != true {
			t.Fatalf("account picker for lines leaked: %v", a)
		}
	}

	// A new entry, then its detail: lines in order, the trail, no reversal yet.
	cash := h.accountID("1920")
	body := h.entryBody("2026-12-03", 12500)
	created := h.send("accountant", "POST", "/api/journal", body)
	if created.status != 201 {
		t.Fatalf("post: %d %v", created.status, created.body)
	}
	id := int64(created.num("id"))
	detail := h.get("auditor", fmt.Sprintf("/api/journal/%d", id))
	lines, _ := detail.body["lineItems"].([]any)
	trail, _ := detail.body["trail"].([]any)
	if detail.status != 200 || len(lines) != 2 || len(trail) == 0 || detail.body["reversesId"] != nil || detail.body["reversedById"] != nil {
		t.Fatalf("entry detail: %d %v", detail.status, detail.body)
	}
	first, _ := lines[0].(map[string]any)
	if first["id"] == nil || first["accountCode"] == "" {
		t.Fatalf("a line lacks id or account: %v", first)
	}

	// The account's own postings, for the account detail.
	if r := h.get("auditor", fmt.Sprintf("/api/journal?accountId=%d&pageSize=8", cash)); r.status != 200 || r.num("total") < 1 || len(r.items()) > 8 {
		t.Fatalf("postings of an account: %d %v", r.status, r.body)
	}

	// Reversal: a viewer is refused, a controller without a reason gets a field message,
	// and afterwards the original names its reversal.
	if r := h.send("auditor", "POST", fmt.Sprintf("/api/journal/%d/reverse", id), map[string]any{"reason": "x"}); r.status != 403 {
		t.Fatalf("viewer reverse: %d", r.status)
	}
	if r := h.send("controller", "POST", fmt.Sprintf("/api/journal/%d/reverse", id), map[string]any{"date": "2026-12-04"}); r.status != 422 || r.field("reason") == "" {
		t.Fatalf("reverse without reason: %d %v", r.status, r.body)
	}
	rev := h.send("controller", "POST", fmt.Sprintf("/api/journal/%d/reverse", id), map[string]any{"date": "2026-12-04", "reason": "wrong account"})
	if rev.status != 201 || int64(rev.num("reversesId")) != id {
		t.Fatalf("reverse: %d %v", rev.status, rev.body)
	}
	if after := h.get("auditor", fmt.Sprintf("/api/journal/%d", id)); after.status != 200 || after.str("status") != "reversed" || int64(after.num("reversedById")) != int64(rev.num("id")) {
		t.Fatalf("original after reversal: %v", after.body)
	}

	// A customer's invoices for the customer detail, and the invoice detail they link to.
	cust := h.get("auditor", "/api/customers?pageSize=1&sort=number").items()[0]
	custID := int64(cust["id"].(float64))
	inv := h.get("auditor", fmt.Sprintf("/api/invoices?customerId=%d&pageSize=50", custID))
	if inv.status != 200 {
		t.Fatalf("customer invoices: %d", inv.status)
	}
	for _, row := range inv.items() {
		if int64(row["customerId"].(float64)) != custID {
			t.Fatalf("invoice of another customer: %v", row)
		}
	}
	if len(inv.items()) > 0 {
		one := int64(inv.items()[0]["id"].(float64))
		d := h.get("auditor", fmt.Sprintf("/api/invoices/%d", one))
		for _, k := range []string{"lines", "payments", "trail", "version", "ratePpm", "outstanding"} {
			if _, ok := d.body[k]; !ok {
				t.Fatalf("invoice detail lacks %s: %v", k, d.body)
			}
		}
	}
}
