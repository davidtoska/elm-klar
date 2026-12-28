package main

import (
	"encoding/csv"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func newCustomerBody(name, orgNo string) map[string]any {
	return map[string]any{"name": name, "email": "a@b.no", "country": "NO", "currency": "NOK", "paymentDays": 30, "orgNo": orgNo}
}

func TestValidOrgNo(t *testing.T) {
	for org, want := range map[string]bool{"987654325": true, "123456785": true, "987654326": false, "12345678": false, "98765432x": false} {
		if got := validOrgNo(org); got != want {
			t.Errorf("validOrgNo(%q) = %v, want %v", org, got, want)
		}
	}
}

func TestCustomerOrgNoUnique(t *testing.T) {
	h := newHarness(t, 25)
	bad := h.send("accountant", "POST", "/api/customers", newCustomerBody("Bad Org AS", "987654326"))
	if bad.status != 422 || bad.field("orgNo") == "" {
		t.Fatalf("invalid org number: %d %v", bad.status, bad.body)
	}
	first := h.send("accountant", "POST", "/api/customers", newCustomerBody("First Org AS", "987 654 325"))
	if first.status != 201 || first.str("orgNo") != "987654325" || first.str("language") != "nb" {
		t.Fatalf("create: %d %v", first.status, first.body)
	}
	dup := h.send("accountant", "POST", "/api/customers", newCustomerBody("Second Org AS", "987654325"))
	if dup.status != 422 || dup.field("orgNo") == "" {
		t.Fatalf("duplicate: %d %v", dup.status, dup.body)
	}
	// The same number on a customer outside Norway is not checked.
	foreign := newCustomerBody("Foreign Ltd", "ABC123")
	foreign["country"], foreign["currency"] = "GB", "GBP"
	if r := h.send("accountant", "POST", "/api/customers", foreign); r.status != 201 || r.str("language") != "en" {
		t.Fatalf("foreign: %d %v", r.status, r.body)
	}
	// Norwegian message.
	req := httptest.NewRequest("POST", "/api/customers", strings.NewReader(`{"name":"X AS","email":"","country":"NO","currency":"NOK","paymentDays":30,"orgNo":"987654326"}`))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set(idempotencyHeader, "nb-org")
	req.Header.Set("Accept-Language", "nb")
	req.AddCookie(&http.Cookie{Name: sessionCookie, Value: h.as("accountant")})
	rec := httptest.NewRecorder()
	h.serve(rec, req)
	if !strings.Contains(rec.Body.String(), "organisasjonsnummer") {
		t.Fatalf("not Norwegian: %s", rec.Body.String())
	}
}

func TestCustomerConflictHasCurrent(t *testing.T) {
	h := newHarness(t, 25)
	made := h.send("accountant", "POST", "/api/customers", newCustomerBody("Conflict AS", ""))
	id := int64(made.num("id"))
	path := fmt.Sprintf("/api/customers/%d", id)
	first := newCustomerBody("Conflict AS (changed)", "")
	first["version"] = made.num("version")
	if r := h.send("accountant", "PUT", path, first); r.status != 200 || r.num("version") != made.num("version")+1 {
		t.Fatalf("first save: %d %v", r.status, r.body)
	}
	second := newCustomerBody("Conflict AS (mine)", "")
	second["version"] = made.num("version")
	r := h.send("controller", "PUT", path, second)
	cur, _ := r.body["current"].(map[string]any)
	if r.status != 409 || r.str("code") != "conflict" || cur["name"] != "Conflict AS (changed)" {
		t.Fatalf("second save: %d %v", r.status, r.body)
	}
}

func TestCustomerListFilters(t *testing.T) {
	h := newHarness(t, 25)
	all := h.get("auditor", "/api/customers?pageSize=200")
	if all.num("total") < 10 {
		t.Fatalf("seed has too few customers: %v", all.num("total"))
	}
	for _, q := range []string{"country=NO", "country=NO,SE", "currency=EUR,USD", "overdue=true", "overdue=false", "active=true", "sort=overdue&dir=desc", "sort=lastInvoice"} {
		if r := h.get("auditor", "/api/customers?"+q); r.status != 200 {
			t.Errorf("%s: %d %v", q, r.status, r.body)
		}
	}
	for _, q := range []string{"country=Norway", "currency=XXX", "overdue=maybe", "sort=email"} {
		if r := h.get("auditor", "/api/customers?"+q); r.status != 422 {
			t.Errorf("%s: want 422, got %d", q, r.status)
		}
	}
	over := h.get("auditor", "/api/customers?overdue=true&pageSize=200")
	for _, row := range over.items() {
		if row["overdue"].(float64) <= 0 {
			t.Errorf("customer without overdue in the overdue filter: %v", row)
		}
	}
	notOver := h.get("auditor", "/api/customers?overdue=false&pageSize=200")
	if int(over.num("total")+notOver.num("total")) != int(all.num("total")) {
		t.Errorf("overdue true + false = %v + %v, total %v", over.num("total"), notOver.num("total"), all.num("total"))
	}
}

func TestCustomerDetailAndStatement(t *testing.T) {
	h := newHarness(t, 25)
	list := h.get("auditor", "/api/customers?sort=outstanding&dir=desc&pageSize=1").items()[0]
	id := int64(list["id"].(float64))
	d := h.get("auditor", fmt.Sprintf("/api/customers/%d", id))
	byMonth, _ := d.body["byMonth"].([]any)
	if d.status != 200 || len(byMonth) != 12 || d.body["trail"] == nil || d.num("outstanding") != list["outstanding"].(float64) {
		t.Fatalf("detail: %d %v", d.status, d.body)
	}
	st := h.get("auditor", fmt.Sprintf("/api/customers/%d/statement", id))
	items, _ := st.body["items"].([]any)
	if st.status != 200 || len(items) == 0 || st.num("balance") != d.num("outstanding") {
		t.Fatalf("statement: %d balance %v outstanding %v", st.status, st.num("balance"), d.num("outstanding"))
	}
	if r := h.get("auditor", fmt.Sprintf("/api/customers/%d/statement?from=2026-13-01", id)); r.status != 422 || r.field("from") == "" {
		t.Fatalf("bad date: %d %v", r.status, r.body)
	}
	if r := h.get("sales", "/api/customers/999999/statement"); r.status != 404 {
		t.Fatalf("missing customer: %d", r.status)
	}
}

func TestExportCsvRowsAndGuard(t *testing.T) {
	h := newHarness(t, 25)
	fetch := func(role, path, lang string) (*httptest.ResponseRecorder, [][]string) {
		req := httptest.NewRequest("GET", path, nil)
		req.Header.Set("Accept-Language", lang)
		req.AddCookie(&http.Cookie{Name: sessionCookie, Value: h.as(role)})
		rec := httptest.NewRecorder()
		h.serve(rec, req)
		body := strings.TrimPrefix(rec.Body.String(), "\xef\xbb\xbf")
		rows, _ := csv.NewReader(strings.NewReader(body)).ReadAll()
		return rec, rows
	}
	for _, q := range []string{"", "?country=NO", "?overdue=true", "?q=Marine"} {
		total := int(h.get("auditor", "/api/customers"+q).num("total"))
		rec, rows := fetch("auditor", "/api/customers/export.csv"+q, "en")
		if rec.Code != 200 || !strings.HasPrefix(rec.Header().Get("Content-Type"), "text/csv") || len(rows) != total+1 {
			t.Fatalf("export %q: %d, %d lines, total %d", q, rec.Code, len(rows), total)
		}
	}
	rec, rows := fetch("auditor", "/api/customers/export.csv", "nb")
	if !strings.HasPrefix(rec.Body.String(), "\xef\xbb\xbf") || rows[0][0] != "Nummer" || !strings.Contains(rec.Header().Get("Content-Disposition"), "attachment") {
		t.Fatalf("header: %v %v", rows[0], rec.Header())
	}
	guarded := false
	for _, row := range rows[1:] {
		if strings.HasPrefix(row[1], "=") {
			t.Fatalf("an unguarded formula: %v", row)
		}
		if row[1] == "'=SUM(A1:A9) Shipping AS" {
			guarded = true
		}
	}
	if !guarded {
		t.Fatal("the seeded = customer is not in the export, guarded")
	}
	if rec, _ := fetch("sales", "/api/customers/export.csv?sort=email", "en"); rec.Code != 422 {
		t.Fatalf("unknown sort: %d", rec.Code)
	}
	if h.count(`SELECT COUNT(*) FROM klar_audit WHERE action='export.csv'`) == 0 {
		t.Fatal("no audit row for the export")
	}
}

func TestSavedViewsPerUser(t *testing.T) {
	h := newHarness(t, 25)
	if r := h.get("accountant", "/api/saved-views/customers"); r.status != 200 || r.body["views"] != nil {
		t.Fatalf("empty: %d %v", r.status, r.body)
	}
	body := map[string]any{"views": []map[string]any{{"id": "v1", "name": "Overdue NO", "query": "country=NO&overdue=true"}}}
	if r := h.send("accountant", "PUT", "/api/saved-views/customers", body); r.status != 200 {
		t.Fatalf("put: %d %v", r.status, r.body)
	}
	mine := h.get("accountant", "/api/saved-views/customers")
	if v, _ := mine.body["views"].([]any); len(v) != 1 {
		t.Fatalf("mine: %v", mine.body)
	}
	// A fixed view as the default is kept by its name.
	body["default"] = "awaiting-me"
	if r := h.send("accountant", "PUT", "/api/saved-views/bills", body); r.status != 200 || h.get("accountant", "/api/saved-views/bills").str("default") != "awaiting-me" {
		t.Fatalf("the default: %d %v", r.status, r.body)
	}
	if other := h.get("controller", "/api/saved-views/customers"); other.body["views"] != nil {
		t.Fatalf("another user sees them: %v", other.body)
	}
	if r := h.send("accountant", "PUT", "/api/saved-views/secrets", body); r.status != 404 {
		t.Fatalf("unknown list: %d", r.status)
	}
	if r := h.send("accountant", "PUT", "/api/saved-views/customers", map[string]any{"nope": 1}); r.status != 400 {
		t.Fatalf("an unknown key: %d", r.status)
	}
	if r := h.send("accountant", "PUT", "/api/saved-views/customers", map[string]any{"views": nil}); r.status != 422 || r.field("views") == "" {
		t.Fatalf("no views: %d %v", r.status, r.body)
	}
	if v, _ := h.get("accountant", "/api/saved-views/customers").body["views"].([]any); len(v) != 1 {
		t.Fatal("a refused save changed them")
	}
}
