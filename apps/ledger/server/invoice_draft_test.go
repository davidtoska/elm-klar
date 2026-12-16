package main

import (
	"encoding/json"
	"fmt"
	"os"
	"testing"
)

func customerIn(t *testing.T, h *harness, where string) int64 {
	t.Helper()
	var id int64
	if err := h.store.db.QueryRow(`SELECT id FROM customers WHERE active=1 AND ` + where + ` ORDER BY id LIMIT 1`).Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func firstProduct(t *testing.T, h *harness, where string) (id, account int64, code string) {
	t.Helper()
	if err := h.store.db.QueryRow(`SELECT id,account_id,vat_code FROM products WHERE active=1 AND `+where+` ORDER BY id LIMIT 1`).Scan(&id, &account, &code); err != nil {
		t.Fatal(err)
	}
	return
}

func draftBody(cust int64, lines ...map[string]any) map[string]any {
	return map[string]any{"customerId": cust, "issueDate": "2026-12-05", "currency": "NOK", "lines": lines}
}

func TestProductsList(t *testing.T) {
	h := newHarness(t, 25)
	r := h.get("sales", "/api/products?q=Consulting")
	if r.status != 200 || len(r.items()) == 0 {
		t.Fatalf("products: %d %v", r.status, r.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM products`); n != 30 {
		t.Fatalf("small seed has %d products, want 30", n)
	}
}

func TestProductFillsAccountAndVat(t *testing.T) {
	h := newHarness(t, 25)
	cust := customerIn(t, h, `country='NO' AND currency='NOK'`)
	pid, acc, code := firstProduct(t, h, `kind='goods'`)
	r := h.send("sales", "POST", "/api/invoices", draftBody(cust, map[string]any{"productId": pid, "quantity": 2, "unitPrice": 10000, "discountBp": 1000}))
	if r.status != 201 {
		t.Fatalf("draft: %d %v", r.status, r.body)
	}
	var gotAcc int64
	var gotCode string
	var net int64
	if err := h.store.db.QueryRow(`SELECT account_id,vat_code,net FROM invoice_lines WHERE invoice_id=?`, int64(r.num("id"))).Scan(&gotAcc, &gotCode, &net); err != nil {
		t.Fatal(err)
	}
	if gotAcc != acc || gotCode != code || net != 18000 {
		t.Fatalf("line account %d code %s net %d, want %d %s 18000", gotAcc, gotCode, net, acc, code)
	}
}

func TestForeignCustomerDefaultsTo52AndWarns(t *testing.T) {
	h := newHarness(t, 25)
	cust := customerIn(t, h, `country<>'NO'`)
	pid, _, _ := firstProduct(t, h, `vat_code='3'`)
	r := h.send("sales", "POST", "/api/invoices", draftBody(cust, map[string]any{"productId": pid, "quantity": 1, "unitPrice": 10000}))
	if r.status != 201 {
		t.Fatalf("draft: %d %v", r.status, r.body)
	}
	var code string
	_ = h.store.db.QueryRow(`SELECT vat_code FROM invoice_lines WHERE invoice_id=?`, int64(r.num("id"))).Scan(&code)
	if code != "52" || r.num("vat") != 0 {
		t.Fatalf("code %s vat %v", code, r.num("vat"))
	}
	// An accountant who picks a code with a rate is answered with a warning, not refused.
	w := h.send("accountant", "POST", "/api/invoices", draftBody(cust, map[string]any{"description": "x", "quantity": 1, "unitPrice": 10000, "vatCode": "3"}))
	ws, _ := w.body["warnings"].([]any)
	if w.status != 201 || len(ws) != 1 {
		t.Fatalf("warnings: %d %v", w.status, w.body)
	}
}

func TestSalesUserOnlyOwnDrafts(t *testing.T) {
	h := newHarness(t, 25)
	cust := customerIn(t, h, `country='NO' AND currency='NOK'`)
	r := h.send("accountant", "POST", "/api/invoices", draftBody(cust, map[string]any{"description": "x", "quantity": 1, "unitPrice": 100}))
	if r.status != 201 {
		t.Fatalf("draft: %d %v", r.status, r.body)
	}
	path := fmt.Sprintf("/api/invoices/%d", int64(r.num("id")))
	body := draftBody(cust, map[string]any{"description": "y", "quantity": 1, "unitPrice": 100})
	body["version"] = 1
	if p := h.send("sales", "PUT", path, body); p.status != 403 || p.str("code") != "notYours" {
		t.Fatalf("sales put: %d %v", p.status, p.body)
	}
	if p := h.send("sales", "DELETE", path, nil); p.status != 403 {
		t.Fatalf("sales delete: %d %v", p.status, p.body)
	}
	if p := h.send("accountant", "DELETE", path, nil); p.status != 200 {
		t.Fatalf("accountant delete: %d %v", p.status, p.body)
	}
}

func TestSalesUserCannotSetAccount(t *testing.T) {
	h := newHarness(t, 25)
	cust := customerIn(t, h, `country='NO' AND currency='NOK'`)
	pid, acc, _ := firstProduct(t, h, `kind='goods'`)
	other := h.accountID("3900")
	r := h.send("sales", "POST", "/api/invoices", draftBody(cust, map[string]any{"productId": pid, "quantity": 1, "unitPrice": 100, "accountId": other, "vatCode": "5"}))
	if r.status != 201 {
		t.Fatalf("draft: %d %v", r.status, r.body)
	}
	var gotAcc int64
	var code, want string
	_ = h.store.db.QueryRow(`SELECT account_id,vat_code FROM invoice_lines WHERE invoice_id=?`, int64(r.num("id"))).Scan(&gotAcc, &code)
	_ = h.store.db.QueryRow(`SELECT vat_code FROM products WHERE id=?`, pid).Scan(&want)
	if gotAcc != acc || code != want {
		t.Fatalf("sales set account %d code %s, product has %d %s", gotAcc, code, acc, want)
	}
	// With ledger.read the account is the user's.
	a := h.send("accountant", "POST", "/api/invoices", draftBody(cust, map[string]any{"productId": pid, "quantity": 1, "unitPrice": 100, "accountId": other}))
	_ = h.store.db.QueryRow(`SELECT account_id FROM invoice_lines WHERE invoice_id=?`, int64(a.num("id"))).Scan(&gotAcc)
	if a.status != 201 || gotAcc != other {
		t.Fatalf("accountant account %d, want %d", gotAcc, other)
	}
}

// TestInvoiceVatPerRateGroupVectors holds the server to the vectors that tests/InvoiceTotalsTest.elm
// copies by hand: the editor's totals card and the saved invoice must agree to the ore.
func TestInvoiceVatPerRateGroupVectors(t *testing.T) {
	raw, err := os.ReadFile("testdata/invoice_totals_vectors.json")
	if err != nil {
		t.Fatal(err)
	}
	var vectors []struct {
		Name  string `json:"name"`
		Lines []struct {
			Q     int64 `json:"q"`
			Price int64 `json:"price"`
			Disc  int   `json:"disc"`
			Bp    int   `json:"bp"`
		} `json:"lines"`
		Net int64 `json:"net"`
		Vat int64 `json:"vat"`
	}
	if err := json.Unmarshal(raw, &vectors); err != nil {
		t.Fatal(err)
	}
	if len(vectors) != 6 {
		t.Fatalf("%d vectors, want 6", len(vectors))
	}
	for _, v := range vectors {
		rs := make([]resolvedLine, len(v.Lines))
		for i, l := range v.Lines {
			rs[i] = resolvedLine{Description: "x", Quantity: l.Q, UnitPrice: l.Price, DiscountBp: l.Disc, VatBp: l.Bp}
		}
		_, net, vat := priceLines(rs)
		if net != v.Net || vat != v.Vat {
			t.Errorf("%s: net %d vat %d, want %d %d", v.Name, net, vat, v.Net, v.Vat)
		}
	}
}
