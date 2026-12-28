package main

import (
	"fmt"
	"strings"
	"testing"
)

func TestUsersLastAdmin(t *testing.T) {
	h := newHarness(t, 10)
	id := func(email string) int64 { return int64(h.count(`SELECT id FROM users WHERE email=?`, email)) }
	ingrid, henrik := id("ingrid.admin@ledger.example"), id("henrik.admin@ledger.example")
	if r := h.send("controller", "GET", "/api/users", nil); r.status != 403 {
		t.Fatalf("a controller lists users: %d", r.status)
	}
	if r := h.send("admin", "POST", fmt.Sprintf("/api/users/%d/deactivate", ingrid), nil); r.status != 409 || r.str("code") != "self" {
		t.Fatalf("self deactivation: %d %v", r.status, r.body)
	}
	if r := h.send("admin", "PUT", fmt.Sprintf("/api/users/%d", ingrid), map[string]any{"name": "Ingrid", "email": "ingrid.admin@ledger.example", "role": "sales"}); r.status != 409 || r.str("code") != "self" {
		t.Fatalf("self demotion: %d %v", r.status, r.body)
	}
	if n, _ := activeAdmins(h.store.db, henrik); n != 1 {
		t.Fatalf("active admins besides henrik: %d", n)
	}
	if r := h.send("admin", "POST", fmt.Sprintf("/api/users/%d/deactivate", henrik), nil); r.status != 200 || r.body["active"] != false {
		t.Fatalf("deactivate the other admin: %d %v", r.status, r.body)
	}
	if n, _ := activeAdmins(h.store.db, ingrid); n != 0 {
		t.Fatalf("the last admin is not seen as the last: %d", n)
	}
	if r := h.send("admin", "POST", "/api/users", map[string]any{"name": "Nina", "email": "nina@ledger.example", "role": "sales", "password": "short"}); r.status != 422 || r.field("password") == "" {
		t.Fatalf("short password: %d %v", r.status, r.body)
	}
	if r := h.send("admin", "POST", "/api/users", map[string]any{"name": "Nina", "email": "nina@ledger.example", "role": "sales", "password": "long-enough-1"}); r.status != 201 {
		t.Fatalf("create: %d %v", r.status, r.body)
	}
	if r := h.send("admin", "POST", "/api/users", map[string]any{"name": "Nina 2", "email": "nina@ledger.example", "role": "sales", "password": "long-enough-1"}); r.status != 422 || r.field("email") == "" {
		t.Fatalf("duplicate email: %d %v", r.status, r.body)
	}
	if r := h.login("nina@ledger.example", "long-enough-1"); r.status != 200 {
		t.Fatalf("the new user signs in: %d", r.status)
	}
}

func TestRolePermissionsTakeEffect(t *testing.T) {
	h := newHarness(t, 10)
	if r := h.send("sales", "POST", "/api/invoices/bulk/issue", map[string]any{"ids": []int64{}}); r.status == 403 {
		t.Fatalf("sales is refused before the change: %v", r.body)
	}
	got := h.get("admin", "/api/roles")
	var out []map[string]any
	for _, p := range got.items2("permissions") {
		var keep []string
		for _, r := range p["roles"].([]any) {
			if p["permission"] == "invoice.issue" && r == "sales" {
				continue
			}
			keep = append(keep, r.(string))
		}
		out = append(out, map[string]any{"permission": p["permission"], "roles": keep})
	}
	if r := h.send("controller", "PUT", "/api/roles", map[string]any{"permissions": out}); r.status != 403 {
		t.Fatalf("a controller changes roles: %d", r.status)
	}
	if r := h.send("admin", "PUT", "/api/roles", map[string]any{"permissions": out, "version": got.str("version")}); r.status != 200 {
		t.Fatalf("put roles: %d %v", r.status, r.body)
	}
	if r := h.send("sales", "POST", "/api/invoices/bulk/issue", map[string]any{"ids": []int64{}}); r.status != 403 {
		t.Fatalf("sales after the change: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM role_permissions WHERE role='sales' AND permission='invoice.issue'`) != 0 {
		t.Fatal("the row is still there")
	}
	// The admin column is fixed.
	for _, p := range out {
		if p["permission"] == "audit.read" {
			p["roles"] = []string{"auditor"}
		}
	}
	if r := h.send("admin", "PUT", "/api/roles", map[string]any{"permissions": out}); r.status != 422 || r.str("code") != "adminFixed" {
		t.Fatalf("admin dropped: %d %v", r.status, r.body)
	}
}

// ledger-r-1: the second of two administrators does not undo what the first one saved.
func TestRolesSavedFromAnOldMatrixAreRefused(t *testing.T) {
	h := newHarness(t, 10)
	old := h.get("admin", "/api/roles")
	with := func(permission string, r reply) []map[string]any {
		var out []map[string]any
		for _, p := range r.items2("permissions") {
			held := append([]any{}, p["roles"].([]any)...)
			if p["permission"] == permission {
				held = append(held, "sales")
			}
			out = append(out, map[string]any{"permission": p["permission"], "roles": held})
		}
		return out
	}
	first := h.send("admin", "PUT", "/api/roles", map[string]any{"permissions": with("bank.read", old), "version": old.str("version")})
	if first.status != 200 || first.str("version") == old.str("version") || first.str("version") == "" {
		t.Fatalf("the first save: %d, version %q after %q", first.status, first.str("version"), old.str("version"))
	}
	second := map[string]any{"permissions": with("account.manage", old), "version": old.str("version")}
	r := h.send("admin", "PUT", "/api/roles", second)
	current, _ := r.body["current"].(map[string]any)
	if r.status != 409 || r.str("code") != "conflict" || current["version"] != first.str("version") {
		t.Fatalf("the second save: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM role_permissions WHERE role='sales' AND permission='bank.read'`) != 1 {
		t.Fatal("the permission the first save gave is gone")
	}
	if nb := h.sendLang("admin", "nb", "PUT", "/api/roles", second); !strings.Contains(nb.str("message"), "endret rollene") {
		t.Fatalf("not in Norwegian: %v", nb.body)
	}
	if r := h.send("admin", "PUT", "/api/roles", map[string]any{"permissions": with("account.manage", first), "version": first.str("version")}); r.status != 200 {
		t.Fatalf("saved again from the new matrix: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM role_permissions WHERE role='sales' AND permission IN ('bank.read','account.manage')`) != 2 {
		t.Fatal("both changes should stand")
	}
}

// The matrix that is saved again after its answer was lost: said as before, and told in the log once. The
// version comes back when a change is taken back, so a save must not be taken for the one before the change.
func TestRolesSavedTwiceIsOneChange(t *testing.T) {
	h := newHarness(t, 10)
	matrix := func(sales bool, version string) map[string]any {
		var out []map[string]any
		for _, p := range h.get("admin", "/api/roles").items2("permissions") {
			held := []any{}
			for _, r := range p["roles"].([]any) {
				if p["permission"] != "bank.read" || r != "sales" {
					held = append(held, r)
				}
			}
			if sales && p["permission"] == "bank.read" {
				held = append(held, "sales")
			}
			out = append(out, map[string]any{"permission": p["permission"], "roles": held})
		}
		return map[string]any{"permissions": out, "version": version}
	}
	logged := func() int { return h.count(`SELECT COUNT(*) FROM klar_audit WHERE action='role.update'`) }
	old, start := h.get("admin", "/api/roles").str("version"), logged()
	for range 2 {
		if r := h.send("admin", "PUT", "/api/roles", matrix(true, old)); r.status != 200 || r.str("version") == old {
			t.Fatalf("saved: %d %v", r.status, r.body)
		}
	}
	if n := logged() - start; n != 1 {
		t.Fatalf("%d changes in the log for one", n)
	}
	given := h.get("admin", "/api/roles").str("version")
	if r := h.send("admin", "PUT", "/api/roles", matrix(false, given)); r.status != 200 || r.str("version") != old {
		t.Fatalf("taken back: %d, version %q, first %q", r.status, r.str("version"), old)
	}
	if r := h.send("admin", "PUT", "/api/roles", matrix(true, old)); r.status != 200 || logged()-start != 3 {
		t.Fatalf("given again: %d, %d changes", r.status, logged()-start)
	}
}

func TestOwnPasswordChange(t *testing.T) {
	h := newHarness(t, 10)
	if r := h.send("sales", "POST", "/api/session/password", map[string]any{"current": "wrong", "new": "a-new-password-1"}); r.status != 422 || r.field("current") == "" {
		t.Fatalf("wrong current: %d %v", r.status, r.body)
	}
	if r := h.send("sales", "POST", "/api/session/password", map[string]any{"current": "ledger-sales-1", "new": "short"}); r.status != 422 || r.field("new") == "" {
		t.Fatalf("short new: %d %v", r.status, r.body)
	}
	if r := h.send("sales", "POST", "/api/session/password", map[string]any{"current": "ledger-sales-1", "new": "a-new-password-1"}); r.status != 200 {
		t.Fatalf("change: %d %v", r.status, r.body)
	}
	email := ""
	for _, u := range demoUsers {
		if u.Role == "sales" {
			email = u.Email
			break
		}
	}
	if r := h.login(email, "a-new-password-1"); r.status != 200 {
		t.Fatalf("sign in with the new password: %d", r.status)
	}
	if r := h.send("sales", "PUT", "/api/session/profile", map[string]any{"name": " "}); r.status != 422 {
		t.Fatalf("empty name: %d", r.status)
	}
	if r := h.send("sales", "PUT", "/api/session/profile", map[string]any{"name": "Sara Renamed"}); r.status != 200 {
		t.Fatalf("rename: %d %v", r.status, r.body)
	}
}

func TestAuditListFilters(t *testing.T) {
	h := newHarness(t, 10)
	cust := h.get("admin", "/api/customers?pageSize=1").items()[0]
	id := int64(cust["id"].(float64))
	cur := h.get("admin", fmt.Sprintf("/api/customers/%d", id))
	body := map[string]any{}
	for _, k := range []string{"name", "email", "country", "currency", "vatNo", "paymentDays", "version", "orgNo", "address", "postalCode", "city", "contactName", "phone", "language", "creditLimit", "notes"} {
		body[k] = cur.body[k]
	}
	body["name"] = "Renamed AS"
	if r := h.send("admin", "PUT", fmt.Sprintf("/api/customers/%d", id), body); r.status != 200 {
		t.Fatalf("edit: %d %v", r.status, r.body)
	}
	r := h.get("auditor", "/api/audit?entity=customer&action=customer.update")
	rows := r.items()
	if r.status != 200 || len(rows) == 0 {
		t.Fatalf("filtered list: %d %v", r.status, r.body)
	}
	ch, _ := rows[0]["changes"].([]any)
	if len(ch) != 1 || ch[0].(map[string]any)["field"] != "name" || ch[0].(map[string]any)["to"] != "Renamed AS" {
		t.Fatalf("the row has no field diff: %v", rows[0])
	}
	if o := h.get("auditor", "/api/audit?entity=invoice&action=customer.update").items(); len(o) != 0 {
		t.Fatalf("filters do not combine: %v", o)
	}
	if o := h.get("auditor", "/api/audit?user=Nobody").items(); len(o) != 0 {
		t.Fatalf("user filter: %d rows", len(o))
	}
	if r := h.get("sales", "/api/audit"); r.status != 403 {
		t.Fatalf("sales reads the audit log: %d", r.status)
	}
	if csv := h.call(h.as("auditor"), "GET", "/api/audit/export.csv?entity=customer", nil, ""); csv.status != 200 {
		t.Fatalf("export: %d", csv.status)
	}
	_ = strings.TrimSpace
}

// Every kind of object that stands in the log can be chosen in its filter; a report's export is
// logged under the report's own name and is found by the search instead.
func TestAuditFilterKnowsEveryKind(t *testing.T) {
	h := newHarness(t, 10)
	kinds := []string{"account", "bank_batch", "bank_import", "bank_rule", "bank_transaction", "bill", "budget", "company", "customer", "invoice", "journal",
		"payment_run", "period", "product", "reminder_run", "supplier", "system", "user", "vat_return"}
	for _, kind := range kinds {
		r := h.get("auditor", "/api/audit?entity="+kind)
		if r.status != 200 {
			t.Errorf("%s: %d %v", kind, r.status, r.body)
		}
		for _, row := range r.items() {
			if row["entity"] != kind {
				t.Errorf("%s: a row of %v", kind, row["entity"])
			}
		}
	}
	if len(h.get("auditor", "/api/audit?entity=bill").items()) == 0 {
		t.Fatal("the seeded bills are not found")
	}
	if r := h.get("sales", "/api/audit?entity=bill"); r.status != 403 {
		t.Fatalf("sales: %d", r.status)
	}
}

// ledger-f1-2: a save from an old dialog does not give back a role someone else has taken.
func TestUserSavedFromAnOldDialogIsRefused(t *testing.T) {
	h := newHarness(t, 10)
	var ola map[string]any
	for _, row := range itemsOf(h.get("admin", "/api/users")) {
		if row["email"] == "ola.accountant@ledger.example" {
			ola = row
		}
	}
	path := fmt.Sprintf("/api/users/%v", ola["id"])
	body := func(name, role string, version any) map[string]any {
		return map[string]any{"name": name, "email": ola["email"], "role": role, "version": version}
	}
	// A sign-in in between is no change of what the dialog edits.
	if r := h.login("ola.accountant@ledger.example", "ledger-accountant-2"); r.status != 200 {
		t.Fatalf("Ola signs in: %d", r.status)
	}
	first := h.send("admin", "PUT", path, body("Ola Nilsen", "sales", ola["version"]))
	if first.status != 200 || first.str("version") == "" || first.str("version") == ola["version"] {
		t.Fatalf("the first save: %d %v", first.status, first.body)
	}
	old := body("Ola Ny", "accountant", ola["version"])
	r := h.send("admin", "PUT", path, old)
	current, _ := r.body["current"].(map[string]any)
	if r.status != 409 || r.str("code") != "conflict" || current["role"] != "sales" || current["version"] != first.str("version") {
		t.Fatalf("the second save: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM users WHERE email='ola.accountant@ledger.example' AND role='sales' AND name='Ola Nilsen'`) != 1 {
		t.Fatal("the refused save changed the user")
	}
	if nb := h.sendLang("admin", "nb", "PUT", path, old); !strings.Contains(nb.str("message"), "endret brukeren") {
		t.Fatalf("not in Norwegian: %v", nb.body)
	}
	if r := h.send("admin", "PUT", path, body("Ola Ny", "sales", first.str("version"))); r.status != 200 || r.str("role") != "sales" || r.str("name") != "Ola Ny" {
		t.Fatalf("saved again from the new version: %d %v", r.status, r.body)
	}
}
