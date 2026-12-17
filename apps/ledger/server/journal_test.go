package main

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"testing"
)

func TestSplitGrossVectors(t *testing.T) {
	raw, err := os.ReadFile("testdata/vat_vectors.json")
	if err != nil {
		t.Fatal(err)
	}
	var vectors []struct {
		Name   string `json:"name"`
		Gross  int64  `json:"gross"`
		RateBp int64  `json:"rateBp"`
		Net    int64  `json:"net"`
		Tax    int64  `json:"tax"`
		// The last vector also converts the gross amount to NOK.
		RatePpm   int64 `json:"ratePpm"`
		BaseGross int64 `json:"baseGross"`
	}
	if err := json.Unmarshal(raw, &vectors); err != nil {
		t.Fatal(err)
	}
	if len(vectors) != 14 {
		t.Fatalf("%d vectors, want the fourteen of plan 3.4", len(vectors))
	}
	for _, v := range vectors {
		if v.RatePpm != 0 {
			if base := toBase(v.Gross, v.RatePpm); base != v.BaseGross {
				t.Errorf("%s: toBase(%d, %d) = %d; want %d", v.Name, v.Gross, v.RatePpm, base, v.BaseGross)
			}
			if base := toBase(-v.Gross, v.RatePpm); base != -v.BaseGross {
				t.Errorf("%s negative: toBase = %d", v.Name, base)
			}
		}
		net, tax := splitGross(v.Gross, v.RateBp)
		if net != v.Net || tax != v.Tax {
			t.Errorf("%s: splitGross(%d, %d) = %d, %d; want %d, %d", v.Name, v.Gross, v.RateBp, net, tax, v.Net, v.Tax)
		}
		// A negative amount is the mirror image.
		nn, nt := splitGross(-v.Gross, v.RateBp)
		if nn != -v.Net || nt != -v.Tax {
			t.Errorf("%s negative: %d, %d", v.Name, nn, nt)
		}
	}
}

func TestPostNeedsBalance(t *testing.T) {
	h := newHarness(t, 25)
	body := h.entryBody("2026-12-02", 1000)
	body["lines"].([]map[string]any)[1]["credit"] = 900
	r := h.send("accountant", "POST", "/api/journal", body)
	if r.status != 422 || !strings.Contains(r.field("lines"), "must be equal") {
		t.Fatalf("unbalanced: %d %v", r.status, r.body)
	}
	before := h.count(`SELECT COUNT(*) FROM journal_entries`)
	if r := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-12-02", 1000)); r.status != 201 {
		t.Fatalf("balanced: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM journal_entries`) != before+1 {
		t.Fatal("one entry should have been added")
	}
}

func TestPostFieldErrorsAreZeroBased(t *testing.T) {
	h := newHarness(t, 25)
	body := map[string]any{"date": "2026-12-02", "memo": "x", "currency": "NOK", "lines": []map[string]any{
		{"accountId": h.accountID("6800"), "debit": 100},
		{"accountId": h.accountID("1920"), "debit": 0, "credit": 0},
		{"accountId": h.accountID("1920"), "credit": 100, "vatCode": "99"},
	}}
	r := h.send("accountant", "POST", "/api/journal", body)
	if r.status != 422 {
		t.Fatalf("status %d", r.status)
	}
	if r.field("lines.1.debit") == "" || r.field("lines.2.vatCode") == "" || r.field("lines.0.debit") != "" || r.field("lines.3.debit") != "" {
		t.Fatalf("fields: %v", r.body["fields"])
	}
}

func TestPostExpandsGrossVatLine(t *testing.T) {
	h := newHarness(t, 25)
	body := map[string]any{"date": "2026-12-03", "memo": "Software", "currency": "NOK", "lines": []map[string]any{
		{"accountId": h.accountID("6540"), "debit": 12500, "vatCode": "1"},
		{"accountId": h.accountID("1920"), "credit": 12500},
	}}
	r := h.send("accountant", "POST", "/api/journal", body)
	if r.status != 201 {
		t.Fatalf("post: %d %v", r.status, r.body)
	}
	lines := r.body["lineItems"].([]any)
	if len(lines) != 3 || r.num("lines") != 3 {
		t.Fatalf("want three lines, got %d (%v)", len(lines), r.num("lines"))
	}
	cost, tax := lines[0].(map[string]any), lines[1].(map[string]any)
	if cost["debit"].(float64) != 10000 || cost["generated"].(bool) || tax["debit"].(float64) != 2500 || !tax["generated"].(bool) || tax["accountCode"] != "2710" || tax["vatCode"] != "1" {
		t.Fatalf("lines: %v", lines)
	}
	if r.num("total") != 12500 {
		t.Fatalf("total %v", r.num("total"))
	}
	if n := h.count(`SELECT COUNT(*) FROM journal_lines WHERE entry_id=? AND generated=1 AND vat_code='1' AND vat_base=10000`, int64(r.num("id"))); n != 1 {
		t.Fatalf("generated VAT lines with vat_base: %d", n)
	}
	// A code that does not fit the account kind is refused on that line.
	bad := map[string]any{"date": "2026-12-03", "memo": "x", "currency": "NOK", "lines": []map[string]any{
		{"accountId": h.accountID("6540"), "debit": 100, "vatCode": "3"},
		{"accountId": h.accountID("1920"), "credit": 100},
	}}
	if r := h.send("accountant", "POST", "/api/journal", bad); r.status != 422 || r.field("lines.0.vatCode") == "" {
		t.Fatalf("misfit: %d %v", r.status, r.body)
	}
	// Output VAT on a credit line goes on the credit side.
	sale := map[string]any{"date": "2026-12-03", "memo": "Sale", "currency": "NOK", "lines": []map[string]any{
		{"accountId": h.accountID("1920"), "debit": 12500},
		{"accountId": h.accountID("3100"), "credit": 12500, "vatCode": "3"},
	}}
	s := h.send("accountant", "POST", "/api/journal", sale)
	if s.status != 201 {
		t.Fatalf("sale: %d %v", s.status, s.body)
	}
	if sl := s.body["lineItems"].([]any)[2].(map[string]any); sl["credit"].(float64) != 2500 || sl["accountCode"] != "2700" {
		t.Fatalf("output tax line: %v", sl)
	}
}

func TestPostForeignCurrencyBaseBalances(t *testing.T) {
	h := newHarness(t, 25)
	body := map[string]any{"date": "2026-12-03", "memo": "EUR entry", "currency": "EUR", "ratePpm": 11_650_000, "lines": []map[string]any{
		{"accountId": h.accountID("6540"), "debit": 3333, "vatCode": "1"},
		{"accountId": h.accountID("1920"), "credit": 3333},
	}}
	r := h.send("accountant", "POST", "/api/journal", body)
	if r.status != 201 {
		t.Fatalf("post: %d %v", r.status, r.body)
	}
	id := int64(r.num("id"))
	if d := h.count(`SELECT COALESCE(SUM(base_debit)-SUM(base_credit),1) FROM journal_lines WHERE entry_id=?`, id); d != 0 {
		t.Fatalf("base difference %d", d)
	}
	if d := r.num("baseTotal") - float64(toBase(3333, 11_650_000)); r.num("total") != 3333 || d < -2 || d > 2 {
		t.Fatalf("totals %v %v", r.num("total"), r.num("baseTotal"))
	}
	bad := h.entryBody("2026-12-03", 100)
	bad["currency"] = "EUR"
	if r := h.send("accountant", "POST", "/api/journal", bad); r.status != 422 || r.field("ratePpm") == "" {
		t.Fatalf("no rate: %d %v", r.status, r.body)
	}
}

func TestPostRefusedInClosedPeriod(t *testing.T) {
	h := newHarness(t, 25)
	h.waitForApproval("2026-10")
	if r := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-08-15", 100)); r.status != 422 || !strings.Contains(r.field("date"), "closed") {
		t.Fatalf("closed: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-10-15", 100)); r.status != 422 || !strings.Contains(r.field("date"), "approval") {
		t.Fatalf("closing: %d %v", r.status, r.body)
	}
}

func TestManualPostToControlAccountIs422(t *testing.T) {
	h := newHarness(t, 25)
	for _, code := range []string{"1500", "2400"} {
		body := h.entryBody("2026-12-02", 100)
		body["lines"].([]map[string]any)[0]["accountId"] = h.accountID(code)
		if r := h.send("accountant", "POST", "/api/journal", body); r.status != 422 || r.field("lines.0.accountId") == "" {
			t.Fatalf("%s: %d %v", code, r.status, r.body)
		}
	}
}

func TestReverseMirrors(t *testing.T) {
	h := newHarness(t, 25)
	body := map[string]any{"date": "2026-12-03", "memo": "Software", "currency": "NOK", "lines": []map[string]any{
		{"accountId": h.accountID("6540"), "debit": 12500, "vatCode": "1"},
		{"accountId": h.accountID("1920"), "credit": 12500},
	}}
	created := h.send("accountant", "POST", "/api/journal", body)
	id := int64(created.num("id"))
	path := fmt.Sprintf("/api/journal/%d/reverse", id)
	if r := h.send("controller", "POST", path, map[string]any{"reason": "Wrong", "date": "2026-12-01"}); r.status != 422 || r.field("date") == "" {
		t.Fatalf("date before the entry: %d %v", r.status, r.body)
	}
	rev := h.send("controller", "POST", path, map[string]any{"reason": "Wrong supplier", "date": "2026-12-04"})
	if rev.status != 201 || rev.num("reversesId") != float64(id) || rev.num("lines") != 3 {
		t.Fatalf("reverse: %d %v", rev.status, rev.body)
	}
	orig := h.get("auditor", fmt.Sprintf("/api/journal/%d", id))
	if orig.str("status") != "reversed" || int64(orig.num("reversedById")) != int64(rev.num("id")) || orig.str("reversedByNumber") != rev.str("number") {
		t.Fatalf("original: %v", orig.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM journal_lines a JOIN journal_lines b ON b.entry_id=? AND a.entry_id=? AND a.line_no=b.line_no
WHERE a.account_id=b.account_id AND a.debit=b.credit AND a.credit=b.debit AND a.base_debit=b.base_credit AND a.vat_code=b.vat_code AND a.generated=b.generated`, int64(rev.num("id")), id); n != 3 {
		t.Fatalf("mirrored lines: %d", n)
	}
	if r := h.send("controller", "POST", path, map[string]any{"reason": "again"}); r.status != 409 {
		t.Fatalf("second reversal %d", r.status)
	}
	// A reversal cannot itself be reversed, and an invoice entry cannot be reversed by hand.
	if r := h.send("admin", "POST", fmt.Sprintf("/api/journal/%d/reverse", int64(rev.num("id"))), map[string]any{"reason": "x"}); r.status != 409 {
		t.Fatalf("reverse a reversal %d", r.status)
	}
	var invoiceEntry int64
	_ = h.store.db.QueryRow(`SELECT id FROM journal_entries WHERE source='invoice' LIMIT 1`).Scan(&invoiceEntry)
	if r := h.send("admin", "POST", fmt.Sprintf("/api/journal/%d/reverse", invoiceEntry), map[string]any{"reason": "x"}); r.status != 409 || r.str("code") != "sourceLocked" {
		t.Fatalf("invoice entry %d %v", r.status, r.body)
	}
}

func TestReverseFourEyes(t *testing.T) {
	h := newHarness(t, 25)
	mine := h.send("controller", "POST", "/api/journal", h.entryBody("2026-12-03", 700))
	if mine.status != 201 {
		t.Fatalf("post: %d %v", mine.status, mine.body)
	}
	path := fmt.Sprintf("/api/journal/%d/reverse", int64(mine.num("id")))
	r := h.send("controller", "POST", path, map[string]any{"reason": "mine", "date": "2026-12-04"})
	if r.status != 403 || r.str("code") != "sameUser" {
		t.Fatalf("own entry: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM journal_entries WHERE reverses_id=?`, int64(mine.num("id"))) != 0 {
		t.Fatal("a refused reversal posted something")
	}
	adminOwn := h.send("admin", "POST", "/api/journal", h.entryBody("2026-12-03", 800))
	if r := h.send("admin", "POST", fmt.Sprintf("/api/journal/%d/reverse", int64(adminOwn.num("id"))), map[string]any{"reason": "own", "date": "2026-12-04"}); r.status != 201 {
		t.Fatalf("admin may reverse own entry: %d %v", r.status, r.body)
	}
}

func TestEntriesCannotBeChanged(t *testing.T) {
	h := newHarness(t, 25)
	created := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-12-03", 900))
	path := fmt.Sprintf("/api/journal/%d", int64(created.num("id")))
	for _, method := range []string{"PUT", "PATCH", "DELETE"} {
		if r := h.send("admin", method, path, map[string]any{"memo": "changed"}); r.status != 404 && r.status != 405 {
			t.Fatalf("%s answers %d", method, r.status)
		}
	}
	if r := h.get("auditor", path); r.str("memo") != "Test entry" {
		t.Fatalf("memo %q", r.str("memo"))
	}
}

func TestRateOnOrBefore(t *testing.T) {
	h := newHarness(t, 25)
	on := h.get("accountant", "/api/rates/on?currency=EUR&date=2026-12-05")
	if on.status != 200 || on.str("rateDate") != "2026-12-05" || on.num("ratePpm") < 10_000_000 || on.num("ratePpm") > 13_000_000 {
		t.Fatalf("rate on a day: %d %v", on.status, on.body)
	}
	if _, err := h.store.db.Exec(`DELETE FROM exchange_rates WHERE currency='EUR' AND rate_date IN ('2026-12-06','2026-12-07')`); err != nil {
		t.Fatal(err)
	}
	gap := h.get("accountant", "/api/rates/on?currency=EUR&date=2026-12-07")
	if gap.str("rateDate") != "2026-12-05" || gap.num("ratePpm") != on.num("ratePpm") {
		t.Fatalf("gap: %v", gap.body)
	}
	if nok := h.get("accountant", "/api/rates/on?currency=NOK&date=2026-12-07"); nok.num("ratePpm") != 1_000_000 {
		t.Fatalf("NOK: %v", nok.body)
	}
	if r := h.get("accountant", "/api/rates/on?currency=EUR&date=2001-01-01"); r.status != 404 {
		t.Fatalf("before the first rate: %d", r.status)
	}
	if r := h.get("accountant", "/api/rates/on?currency=XXX"); r.status != 422 || r.field("currency") == "" {
		t.Fatalf("unknown currency: %d %v", r.status, r.body)
	}
	list := h.get("sales", "/api/rates?currency=USD&from=2026-12-01&to=2026-12-05")
	if list.status != 200 || list.num("total") != 5 {
		t.Fatalf("rate list: %d %v", list.status, list.body)
	}
}

func TestJournalNumbersHaveNoGap(t *testing.T) {
	h := newHarness(t, 25)
	bad := h.entryBody("2026-12-02", 100)
	bad["lines"].([]map[string]any)[1]["credit"] = 50
	for i := 0; i < 3; i++ {
		if r := h.send("accountant", "POST", "/api/journal", bad); r.status != 422 {
			t.Fatalf("bad post %d", r.status)
		}
		if r := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-12-02", 100+int64(i))); r.status != 201 {
			t.Fatalf("good post %d", r.status)
		}
	}
	var n, max int
	if err := h.store.db.QueryRow(`SELECT COUNT(*), COALESCE(MAX(CAST(substr(number,4) AS INTEGER)),0) FROM journal_entries`).Scan(&n, &max); err != nil {
		t.Fatal(err)
	}
	if n != max {
		t.Fatalf("%d entries but the highest number is %d", n, max)
	}
}

func TestJournalListFiltersAndExport(t *testing.T) {
	h := newHarness(t, 25)
	h.send("accountant", "POST", "/api/journal", map[string]any{"date": "2026-12-03", "memo": "Amount probe", "currency": "NOK", "lines": []map[string]any{
		{"accountId": h.accountID("6800"), "debit": 987654}, {"accountId": h.accountID("1920"), "credit": 987654}}})
	if r := h.get("auditor", "/api/journal?q=9876.54"); r.num("total") < 1 {
		t.Fatalf("amount in q: %v", r.body)
	}
	if r := h.get("auditor", "/api/journal?source=manual&status=posted&pageSize=200"); r.status != 200 {
		t.Fatalf("source filter %d", r.status)
	} else {
		for _, e := range r.items() {
			if e["source"] != "manual" {
				t.Fatalf("source leaked: %v", e)
			}
		}
	}
	if r := h.get("auditor", "/api/journal?numberFrom=3&numberTo=JE-000005&sort=number&dir=asc"); r.num("total") != 3 {
		t.Fatalf("number range total %v", r.num("total"))
	}
	if r := h.get("auditor", "/api/journal?numberFrom=abc"); r.status != 422 || r.field("numberFrom") == "" {
		t.Fatalf("bad number: %d", r.status)
	}
	exp := h.call(h.as("auditor"), "GET", "/api/journal/export.csv?source=manual", nil, "")
	if exp.status != 200 || !strings.Contains(exp.header.Get("Content-Type"), "text/csv") {
		t.Fatalf("export %d %v", exp.status, exp.header)
	}
}

func TestJournalAuthorsFilterTheList(t *testing.T) {
	h := newHarness(t, 25)
	r := h.get("auditor", "/api/journal/authors")
	authors := r.items()
	if r.status != 200 || len(authors) == 0 {
		t.Fatalf("authors %d %v", r.status, r.body)
	}
	id := int64(authors[0]["id"].(float64))
	list := h.get("auditor", fmt.Sprintf("/api/journal?author=%d&pageSize=200", id))
	if list.status != 200 || list.num("total") == 0 {
		t.Fatalf("author filter %d %v", list.status, list.body)
	}
	for _, e := range list.items() {
		if e["createdBy"] != authors[0]["name"] {
			t.Fatalf("author leaked: %v", e)
		}
	}
	if x := h.get("auditor", "/api/journal?author=nobody"); x.status != 422 || x.field("author") == "" {
		t.Fatalf("bad author: %d", x.status)
	}
}
