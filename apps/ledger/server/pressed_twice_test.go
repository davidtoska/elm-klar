package main

import (
	"fmt"
	"testing"
)

// The page gives every press that sets a state a key of its own (Ui.writeAnew), so a press repeated after a
// lost answer runs the handler again. It finds things as it wants them: it is answered as the first, writes
// nothing in the log, and raises no version that somebody else has read.
func TestAPressRepeatedAfterALostAnswerIsNoSecondChange(t *testing.T) {
	h := newHarness(t, 10)
	inv := h.lateInvoice(30)
	henrik := int64(h.count(`SELECT id FROM users WHERE email='henrik.admin@ledger.example'`))
	var order []int64
	for _, item := range h.get("accountant", "/api/bank/rules").items() {
		order = append([]int64{int64(item["id"].(float64))}, order...)
	}
	staged := h.stage(h.sample("utf8"), "twice.csv")
	mapping, _ := staged.body["mapping"].(map[string]any)
	mapping["dateFormat"] = "iso"
	version := func() int { return h.count(`SELECT version FROM invoices WHERE id=?`, inv.id) }
	for _, c := range []struct {
		role, method, path string
		body               any
		status             int
	}{
		{"admin", "POST", fmt.Sprintf("/api/users/%d/deactivate", henrik), map[string]any{}, 200},
		{"admin", "POST", fmt.Sprintf("/api/users/%d/activate", henrik), map[string]any{}, 200},
		{"admin", "PUT", "/api/session/profile", map[string]any{"name": "Ingrid the Second"}, 200},
		{"accountant", "POST", fmt.Sprintf("/api/invoices/%d/hold", inv.id), map[string]any{"until": "2026-12-31", "reason": "Disputed"}, 200},
		{"accountant", "POST", fmt.Sprintf("/api/invoices/%d/release", inv.id), map[string]any{}, 200},
		{"accountant", "PUT", "/api/bank/rules/order", map[string]any{"ids": order}, 200},
		{"accountant", "PUT", fmt.Sprintf("/api/bank/imports/%d/mapping", int64(staged.num("id"))), mapping, 200},
		{"accountant", "POST", "/api/bank/rules/apply", map[string]any{}, 201},
		{"accountant", "POST", "/api/bank/transactions/accept-exact", map[string]any{"bankAccountId": 1}, 201},
	} {
		h.as(c.role) // the sign-in has a row of its own
		logged := h.count(`SELECT COUNT(*) FROM klar_audit`)
		if r := h.send(c.role, c.method, c.path, c.body); r.status != c.status {
			t.Fatalf("%s: %d %v", c.path, r.status, r.body)
		}
		once, seen := h.count(`SELECT COUNT(*) FROM klar_audit`), version()
		if once != logged+1 {
			t.Errorf("%s: the first press wrote %d rows in the log", c.path, once-logged)
		}
		if r := h.send(c.role, c.method, c.path, c.body); r.status != c.status {
			t.Fatalf("%s again: %d %v", c.path, r.status, r.body)
		}
		if n := h.count(`SELECT COUNT(*) FROM klar_audit`); n != once {
			t.Errorf("%s again: %d more rows in the log", c.path, n-once)
		}
		if v := version(); v != seen {
			t.Errorf("%s again: the invoice went from version %d to %d", c.path, seen, v)
		}
	}
}
