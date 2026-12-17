package main

import (
	"fmt"
	"strings"
	"testing"
)

func TestSupplierBankAccountMod11(t *testing.T) {
	// A computed account is valid; changing its last digit makes it invalid.
	account, found := bankAccountFrom("1234567890")
	if !found || !validBankAccount(account) {
		t.Fatalf("computed account %q should be valid", account)
	}
	wrong := account[:10] + fmt.Sprint((int(account[10]-'0')+1)%10)
	if validBankAccount(wrong) {
		t.Errorf("%s has a wrong check digit", wrong)
	}
	if validBankAccount("1234") || validBankAccount("1234567890x") {
		t.Errorf("length and digits are checked")
	}

	h := newHarness(t, 10)
	body := func(bank string) map[string]any {
		return map[string]any{"name": "Test Supplier AS", "country": "NO", "currency": "NOK", "paymentDays": 30, "bankAccountNo": bank}
	}
	if r := h.send("accountant", "POST", "/api/suppliers", body(wrong)); r.status != 422 || r.field("bankAccountNo") == "" {
		t.Errorf("a wrong check digit lands on the field: %d %v", r.status, r.body)
	}
	r := h.send("accountant", "POST", "/api/suppliers", body(account[:4]+" "+account[4:6]+" "+account[6:]))
	if r.status != 201 || r.str("bankAccountNo") != account || !strings.HasPrefix(r.str("number"), "L-") {
		t.Fatalf("create: %d %v", r.status, r.body)
	}
}

func TestSuppliersListEditAndExport(t *testing.T) {
	h := newHarness(t, 10)
	list := h.get("controller", "/api/suppliers?pageSize=50")
	if list.status != 200 || list.num("total") != 12 {
		t.Fatalf("the small seed has twelve suppliers: %d %v", list.status, list.body["total"])
	}
	for _, s := range list.items() {
		if b, _ := s["bankAccountNo"].(string); b != "" && !validBankAccount(b) {
			t.Errorf("seeded account %s is not MOD11", b)
		}
	}
	if r := h.get("controller", "/api/suppliers?q=Marinegrossisten"); r.num("total") != 1 {
		t.Errorf("search by name: %v", r.body)
	}
	id := int64(list.items()[0]["id"].(float64))
	cur := h.get("controller", fmt.Sprintf("/api/suppliers/%d", id))
	put := func(version float64, name string) reply {
		return h.send("accountant", "PUT", fmt.Sprintf("/api/suppliers/%d", id), map[string]any{"name": name, "country": "NO", "currency": "NOK", "paymentDays": 30, "version": version})
	}
	if r := put(cur.num("version"), "Renamed AS"); r.status != 200 || r.num("version") != cur.num("version")+1 {
		t.Fatalf("update: %d %v", r.status, r.body)
	}
	if r := put(cur.num("version"), "Stale AS"); r.status != 409 || r.body["current"] == nil {
		t.Errorf("a stale version is 409 with the current record: %d", r.status)
	}
	if h.send("sales", "POST", "/api/suppliers", map[string]any{"name": "X"}).status != 403 {
		t.Errorf("sales may not manage suppliers")
	}
	if h.get("sales", "/api/suppliers").status != 403 {
		t.Errorf("sales may not read suppliers")
	}
	csv := h.call(h.as("controller"), "GET", "/api/suppliers/export.csv", nil, "")
	if csv.status != 200 {
		t.Fatalf("export: %d", csv.status)
	}
}
