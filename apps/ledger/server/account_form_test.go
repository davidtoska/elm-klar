package main

import (
	"fmt"
	"testing"
)

// The account form (S9): the Norwegian name and the default VAT code are saved and kept when a
// request leaves them out; a duplicate code and an unknown VAT code land on their field; the
// fields of a system account are locked.
func TestAccountFormFields(t *testing.T) {
	h := newHarness(t, 25)
	parent := h.accountID("1900")
	body := map[string]any{"code": "1925", "name": "Savings account", "nameNb": "Sparekonto", "vatCode": "0", "kind": "asset", "parentId": parent, "postable": true}
	r := h.send("accountant", "POST", "/api/accounts", body)
	if r.status != 201 {
		t.Fatalf("create: %d %v", r.status, r.body)
	}
	if r.str("nameNb") != "Sparekonto" || r.str("vatCode") != "0" {
		t.Errorf("saved %v / %v", r.str("nameNb"), r.str("vatCode"))
	}
	id := int64(r.num("id"))
	// A request without the two fields keeps them.
	put := map[string]any{"code": "1925", "name": "Savings", "kind": "asset", "parentId": parent, "version": r.num("version")}
	u := h.send("accountant", "PUT", fmt.Sprintf("/api/accounts/%d", id), put)
	if u.status != 200 || u.str("nameNb") != "Sparekonto" || u.str("vatCode") != "0" {
		t.Fatalf("update: %d %v", u.status, u.body)
	}
	// A duplicate code and an unknown VAT code are field errors.
	dup := map[string]any{"code": "1920", "name": "Again", "kind": "asset", "vatCode": "99"}
	d := h.send("accountant", "POST", "/api/accounts", dup)
	fields, _ := d.body["fields"].(map[string]any)
	if d.status != 422 || fields["code"] == nil || fields["vatCode"] == nil {
		t.Errorf("duplicate: %d %v", d.status, d.body)
	}
}

func TestSystemAccountFieldsAreLocked(t *testing.T) {
	h := newHarness(t, 25)
	id := h.accountID("1920")
	cur := h.get("accountant", fmt.Sprintf("/api/accounts/%d", id))
	body := map[string]any{"code": "1921", "name": "Bank", "kind": "liability", "parentId": cur.body["parentId"], "version": cur.num("version")}
	r := h.send("accountant", "PUT", fmt.Sprintf("/api/accounts/%d", id), body)
	fields, _ := r.body["fields"].(map[string]any)
	if r.status != 422 || fields["code"] == nil || fields["kind"] == nil {
		t.Fatalf("system account change: %d %v", r.status, r.body)
	}
	// The name stays editable.
	body = map[string]any{"code": "1920", "name": "Main bank", "kind": "asset", "parentId": cur.body["parentId"], "version": cur.num("version")}
	if r := h.send("accountant", "PUT", fmt.Sprintf("/api/accounts/%d", id), body); r.status != 200 {
		t.Errorf("rename: %d %v", r.status, r.body)
	}
}

func TestAccountTrendHasTwelveMonthsEndingAtTheBalance(t *testing.T) {
	h := newHarness(t, 25)
	id := h.accountID("1920")
	r := h.get("accountant", fmt.Sprintf("/api/accounts/%d/trend", id))
	items := r.items()
	if r.status != 200 || len(items) != 12 {
		t.Fatalf("trend: %d, %d points", r.status, len(items))
	}
	tree := h.get("accountant", "/api/accounts/tree?at="+testToday.Format("2006-01-02"))
	for _, a := range tree.items() {
		if a["code"] == "1920" && a["balance"] != items[11]["balance"] {
			t.Errorf("last point %v, balance %v", items[11]["balance"], a["balance"])
		}
	}
}
