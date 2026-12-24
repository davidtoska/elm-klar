package main

import (
	"strconv"
	"testing"
)

func productBody(h *harness, sku string) map[string]any {
	return map[string]any{"sku": sku, "name": "Mooring line", "nameNb": "Fortøyningsline", "unit": "pcs", "unitPrice": 125000,
		"accountId": h.accountID("3200"), "vatCode": "3", "kind": "goods", "active": true}
}

func TestProductCreateAndUpdate(t *testing.T) {
	h := newHarness(t, 25)
	for _, role := range []string{"sales", "auditor"} {
		if r := h.send(role, "POST", "/api/products", productBody(h, "X-1")); r.status != 403 {
			t.Errorf("%s creates a product: %d", role, r.status)
		}
	}
	made := h.send("accountant", "POST", "/api/products", productBody(h, "X-1"))
	if made.status != 201 || made.num("version") != 1 {
		t.Fatalf("create: %d %v", made.status, made.body)
	}
	if r := h.send("controller", "POST", "/api/products", productBody(h, "x-1")); r.status != 422 || r.field("sku") == "" {
		t.Errorf("the same number in another case: %d %v", r.status, r.body)
	}
	bad := productBody(h, "")
	bad["name"], bad["unit"], bad["unitPrice"], bad["accountId"], bad["vatCode"], bad["kind"] = "", "", -1, h.accountID("6800"), "1", "other"
	r := h.send("accountant", "POST", "/api/products", bad)
	for _, field := range []string{"sku", "name", "unit", "unitPrice", "accountId", "vatCode", "kind"} {
		if r.field(field) == "" {
			t.Errorf("%s is not refused: %v", field, r.body)
		}
	}
	path := "/api/products/" + strconv.Itoa(int(made.num("id")))
	change := productBody(h, "X-1")
	change["unitPrice"], change["active"], change["version"] = 150000, false, 1
	if r := h.send("sales", "PUT", path, change); r.status != 403 {
		t.Errorf("sales changes a product: %d", r.status)
	}
	if r := h.send("accountant", "PUT", path, change); r.status != 200 || r.num("unitPrice") != 150000 || r.body["active"] != false || r.num("version") != 2 {
		t.Errorf("update: %d %v", r.status, r.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM klar_audit WHERE action IN ('product.create','product.update')`); n != 2 {
		t.Errorf("%d audit rows, want 2", n)
	}
}

func TestProductConflictHasCurrent(t *testing.T) {
	h := newHarness(t, 25)
	made := h.send("accountant", "POST", "/api/products", productBody(h, "X-1"))
	path := "/api/products/" + strconv.Itoa(int(made.num("id")))
	theirs := productBody(h, "X-1")
	theirs["unitPrice"], theirs["version"] = 130000, 1
	h.send("controller", "PUT", path, theirs)
	mine := productBody(h, "X-1")
	mine["unitPrice"], mine["version"] = 140000, 1
	r := h.send("accountant", "PUT", path, mine)
	current, _ := r.body["current"].(map[string]any)
	if r.status != 409 || current["unitPrice"] != 130000.0 || current["version"] != 2.0 {
		t.Fatalf("a stale save: %d %v", r.status, r.body)
	}
}

func companyBody() map[string]any {
	return map[string]any{"name": "Fjordvik Handel AS", "orgNo": "923456783", "address": "Strandkaien 20", "postalCode": "5013", "city": "Bergen",
		"bankAccountNo": "12345678903", "iban": "NO7112345678903", "invoiceTermsDays": 14, "billApprovalThreshold": 5000000, "reminderFee": 3500, "reminderFeeMax": 7000, "version": 1}
}

func TestCompanyUpdate(t *testing.T) {
	h := newHarness(t, 25)
	for _, role := range []string{"controller", "accountant", "sales", "auditor"} {
		if r := h.send(role, "PUT", "/api/company", companyBody()); r.status != 403 {
			t.Errorf("%s changes the company: %d", role, r.status)
		}
	}
	bad := companyBody()
	bad["name"], bad["orgNo"], bad["bankAccountNo"], bad["iban"], bad["invoiceTermsDays"], bad["billApprovalThreshold"] = "", "923456784", "12345678904", "NO1", 121, -1
	r := h.send("admin", "PUT", "/api/company", bad)
	for _, field := range []string{"name", "orgNo", "bankAccountNo", "iban", "invoiceTermsDays", "billApprovalThreshold"} {
		if r.field(field) == "" {
			t.Errorf("%s is not refused: %v", field, r.body)
		}
	}
	if r := h.send("admin", "PUT", "/api/company", companyBody()); r.status != 200 || r.str("address") != "Strandkaien 20" || r.num("billApprovalThreshold") != 5000000 || r.num("version") != 2 {
		t.Fatalf("update: %d %v", r.status, r.body)
	}
	if need, err := billThreshold(h.store.db); err != nil || need != 5000000 {
		t.Errorf("bills use the threshold %d, %v", need, err)
	}
	r = h.send("admin", "PUT", "/api/company", companyBody())
	if current, _ := r.body["current"].(map[string]any); r.status != 409 || current["version"] != 2.0 {
		t.Errorf("a stale save: %d %v", r.status, r.body)
	}
}
