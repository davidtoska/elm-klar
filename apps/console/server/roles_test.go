package main

import (
	"fmt"
	"strings"
	"testing"
)

func rolePath(ts *testServer, suffix string) string {
	return fmt.Sprintf("/api/tenants/%d/roles%s", ts.tenantID("nordlys"), suffix)
}

// roleByName finds a role of the matrix answer.
func roleByName(t *testing.T, body map[string]any, name string) map[string]any {
	t.Helper()
	for _, r := range body["roles"].([]any) {
		if m := r.(map[string]any); m["name"] == name {
			return m
		}
	}
	t.Fatalf("no role %s", name)
	return nil
}

func sessionHas(t *testing.T, c *client, permission string) bool {
	t.Helper()
	r := c.get("/api/session")
	if r.code != 200 {
		t.Fatalf("session: %d", r.code)
	}
	for _, p := range r.obj(t)["permissions"].([]any) {
		if p == permission {
			return true
		}
	}
	return false
}

func chg(role map[string]any, permission, access string) map[string]any {
	return map[string]any{"roleId": role["id"], "permission": permission, "access": access, "version": role["version"]}
}

func TestMatrixSaveAndSelfLockout(t *testing.T) {
	ts := newTestServer(t)
	kari, ola := ts.as("kari@nordlys.example"), ts.as("ola@nordlys.example")
	m := kari.get(rolePath(ts, "/matrix")).obj(t)
	integrations := roleByName(t, m, "Integrations")
	if !sessionHas(t, ola, "apikey.create") {
		t.Fatal("Ola should hold apikey.create through Developer")
	}
	// A save changes what the session says at Ola's next request.
	r := kari.send("PUT", rolePath(ts, "/matrix"), map[string]any{"changes": []any{chg(integrations, "apikey.create", "denied")}})
	if r.code != 200 {
		t.Fatalf("save: %d %s", r.code, r.body)
	}
	if sessionHas(t, ola, "apikey.create") {
		t.Error("Ola still holds apikey.create after the save")
	}
	after := roleByName(t, r.obj(t), "Integrations")
	if after["version"].(float64) != integrations["version"].(float64)+1 {
		t.Errorf("version %v -> %v", integrations["version"], after["version"])
	}
	// The same version again is a 409 with the current matrix.
	if r := kari.send("PUT", rolePath(ts, "/matrix"), map[string]any{"changes": []any{chg(integrations, "apikey.create", "granted")}}); r.code != 409 || r.obj(t)["code"] != "conflict" {
		t.Errorf("stale version: %d %s", r.code, r.body)
	}
	// inherit removes the own row and the base's grant shows again.
	if r := kari.send("PUT", rolePath(ts, "/matrix"), map[string]any{"changes": []any{chg(after, "apikey.create", "inherit")}}); r.code != 200 {
		t.Fatalf("inherit: %d %s", r.code, r.body)
	}
	if !sessionHas(t, ola, "apikey.create") {
		t.Error("inherit did not give the base's grant back")
	}
	// System roles, unknown permissions and unknown roles are refused.
	owner := roleByName(t, m, "Owner")
	if r := kari.send("PUT", rolePath(ts, "/matrix"), map[string]any{"changes": []any{chg(owner, "apikey.create", "denied")}}); r.code != 422 || r.obj(t)["code"] != "roleLocked" {
		t.Errorf("system role: %d %s", r.code, r.body)
	}
	cur := roleByName(t, kari.get(rolePath(ts, "/matrix")).obj(t), "Integrations")
	if r := kari.send("PUT", rolePath(ts, "/matrix"), map[string]any{"changes": []any{chg(cur, "nope.read", "denied")}}); r.code != 422 || r.obj(t)["fields"].(map[string]any)["changes.0.permission"] == nil {
		t.Errorf("unknown permission: %d %s", r.code, r.body)
	}
	if r := kari.send("PUT", rolePath(ts, "/matrix"), map[string]any{"changes": []any{}}); r.code != 422 {
		t.Errorf("no changes: %d", r.code)
	}
	if r := ts.as("emma@nordlys.example").send("PUT", rolePath(ts, "/matrix"), map[string]any{"changes": []any{chg(cur, "apikey.create", "denied")}}); r.code != 403 {
		t.Errorf("a read-only member: %d", r.code)
	}
	// Self-lockout: a custom role based on Admin keeps role.manage for whoever holds it.
	r = kari.send("POST", rolePath(ts, ""), map[string]any{"name": "Roles lead", "description": "", "baseRoleId": 2})
	if r.code != 201 {
		t.Fatalf("create role: %d %s", r.code, r.body)
	}
	lead := r.obj(t)["role"].(map[string]any)
	emmaID := ts.one(`SELECT id FROM users WHERE email='emma@nordlys.example'`)
	if r := kari.send("POST", fmt.Sprintf("/api/tenants/%d/members/bulk", ts.tenantID("nordlys")), map[string]any{"action": "setRole", "roleId": lead["id"], "ids": []int64{emmaID}}); r.code != 200 {
		t.Fatalf("give the role: %d %s", r.code, r.body)
	}
	emma := ts.as("emma@nordlys.example")
	r = emma.send("PUT", rolePath(ts, "/matrix"), map[string]any{"changes": []any{chg(lead, "role.manage", "denied")}})
	if r.code != 422 || r.obj(t)["code"] != "selfLockout" || !strings.Contains(r.obj(t)["message"].(string), "role.manage") || !strings.Contains(r.obj(t)["message"].(string), "Roles lead") {
		t.Errorf("self-lockout: %d %s", r.code, r.body)
	}
	if !sessionHas(t, emma, "role.manage") {
		t.Error("a refused save changed the role")
	}
	if r := emma.send("PUT", rolePath(ts, "/matrix"), map[string]any{"changes": []any{chg(lead, "billing.cancel", "denied")}}); r.code != 200 {
		t.Errorf("another permission: %d %s", r.code, r.body)
	}
	// The member answer says where each permission comes from.
	olaID := ts.one(`SELECT id FROM users WHERE email='ola@nordlys.example'`)
	d := kari.get(fmt.Sprintf("/api/tenants/%d/members/%d", ts.tenantID("nordlys"), olaID)).obj(t)
	eff := d["effective"].([]any)
	if len(eff) == 0 || eff[0].(map[string]any)["from"] != "Developer" {
		t.Errorf("effective: %v", eff)
	}
}

func TestMatrixImpact(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	m := kari.get(rolePath(ts, "/matrix")).obj(t)
	integrations := roleByName(t, m, "Integrations")
	holders := ts.one(`SELECT COUNT(*) FROM users u JOIN roles r ON r.id=u.role_id WHERE r.name='Integrations' AND u.tenant_id=? AND u.active=1`, ts.tenantID("nordlys"))
	before := ts.snapshot()
	r := kari.send("POST", rolePath(ts, "/matrix/impact"), map[string]any{"changes": []any{chg(integrations, "apikey.create", "denied"), chg(integrations, "webhook.secret", "denied")}})
	if r.code != 200 {
		t.Fatalf("impact: %d %s", r.code, r.body)
	}
	body := r.obj(t)
	items := body["items"].([]any)
	if int64(items[0].(map[string]any)["membersAffected"].(float64)) != holders || holders == 0 {
		t.Errorf("affected %v, holders %d", items[0], holders)
	}
	if items[1].(map[string]any)["membersAffected"].(float64) != 0 {
		t.Errorf("webhook.secret is denied already: %v", items[1])
	}
	if int64(body["membersAffected"].(float64)) != holders {
		t.Errorf("total %v", body["membersAffected"])
	}
	sameSnapshot(t, before, ts.snapshot(), "impact")
	// A permission only Owner holds gives a warning when a role would lose it.
	if r := kari.send("PUT", rolePath(ts, "/matrix"), map[string]any{"changes": []any{chg(integrations, "sso.manage", "granted")}}); r.code != 200 {
		t.Fatalf("grant: %d %s", r.code, r.body)
	}
	cur := roleByName(t, kari.get(rolePath(ts, "/matrix")).obj(t), "Integrations")
	r = kari.send("POST", rolePath(ts, "/matrix/impact"), map[string]any{"changes": []any{chg(cur, "sso.manage", "inherit")}})
	warn := r.obj(t)["warnings"].([]any)
	if len(warn) != 1 || !strings.Contains(warn[0].(string), "Nobody but Owner") {
		t.Errorf("warnings: %v", warn)
	}
	nb := ts.as("kari@nordlys.example")
	nb.lang = "nb"
	if r := nb.send("POST", rolePath(ts, "/matrix/impact"), map[string]any{"changes": []any{chg(cur, "sso.manage", "inherit")}}); !strings.Contains(string(r.body), "Ingen andre enn eieren") {
		t.Errorf("Norwegian warning: %s", r.body)
	}
	if r := ts.as("emma@nordlys.example").send("POST", rolePath(ts, "/matrix/impact"), map[string]any{"changes": []any{}}); r.code != 403 {
		t.Errorf("a member without role.manage: %d", r.code)
	}
}

func TestRoleInUse(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	m := kari.get(rolePath(ts, "/matrix")).obj(t)
	integrations := roleByName(t, m, "Integrations")
	r := kari.send("DELETE", rolePath(ts, fmt.Sprintf("/%v", integrations["id"])), nil)
	if r.code != 409 || r.obj(t)["code"] != "roleInUse" {
		t.Fatalf("delete in use: %d %s", r.code, r.body)
	}
	if cur := r.obj(t)["current"].(map[string]any); cur["count"].(float64) < 1 {
		t.Errorf("count: %v", cur)
	}
	if !strings.Contains(r.obj(t)["message"].(string), "still used by 3 members and 2 open invitations") {
		t.Errorf("message: %s", r.body)
	}
	// Create, rename, duplicate names, delete.
	r = kari.send("POST", rolePath(ts, ""), map[string]any{"name": "Night shift", "description": "x", "baseRoleId": 5})
	if r.code != 201 {
		t.Fatalf("create: %d %s", r.code, r.body)
	}
	role := r.obj(t)["role"].(map[string]any)
	if r := kari.send("POST", rolePath(ts, ""), map[string]any{"name": "night SHIFT", "description": "", "baseRoleId": 5}); r.code != 422 || r.obj(t)["fields"].(map[string]any)["name"] == nil {
		t.Errorf("duplicate name: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", rolePath(ts, ""), map[string]any{"name": "Custom base", "description": "", "baseRoleId": role["id"]}); r.code != 422 || r.obj(t)["fields"].(map[string]any)["baseRoleId"] == nil {
		t.Errorf("custom base: %d %s", r.code, r.body)
	}
	path := rolePath(ts, fmt.Sprintf("/%v", role["id"]))
	r = kari.send("PUT", path, map[string]any{"version": role["version"], "name": "Night crew", "description": "y", "baseRoleId": 4})
	if r.code != 200 || r.obj(t)["role"].(map[string]any)["baseName"] != "Billing" {
		t.Fatalf("update: %d %s", r.code, r.body)
	}
	if r := kari.send("PUT", path, map[string]any{"version": role["version"], "name": "Night crew", "description": "y", "baseRoleId": 4}); r.code != 409 {
		t.Errorf("stale update: %d", r.code)
	}
	if r := kari.send("DELETE", path, nil); r.code != 200 {
		t.Errorf("delete: %d %s", r.code, r.body)
	}
	if r := kari.get(path); r.code != 404 {
		t.Errorf("deleted role: %d", r.code)
	}
	if r := kari.send("DELETE", rolePath(ts, "/1"), nil); r.code != 422 || r.obj(t)["code"] != "roleLocked" {
		t.Errorf("system role: %d %s", r.code, r.body)
	}
	// Another tenant's role is not found.
	other := ts.one(`SELECT COALESCE(MAX(id),0) FROM roles WHERE tenant_id=?`, ts.tenantID("vestkyst"))
	if other != 0 {
		if r := kari.get(rolePath(ts, fmt.Sprintf("/%d", other))); r.code != 404 {
			t.Errorf("another tenant's role: %d", r.code)
		}
	}
	// A pending invitation counts as use.
	sl := roleByName(t, kari.get(rolePath(ts, "/matrix")).obj(t), "Auditor")
	if r := kari.send("POST", fmt.Sprintf("/api/tenants/%d/invitations", ts.tenantID("nordlys")), inviteBody([2]any{"auditor.new@nordlys.example", sl["id"]})); r.code != 201 {
		t.Fatalf("invite: %d %s", r.code, r.body)
	}
	if r := kari.send("DELETE", rolePath(ts, fmt.Sprintf("/%v", sl["id"])), nil); r.code != 409 {
		t.Errorf("a role with an open invitation: %d", r.code)
	}
	// The picker of the Add members drawer.
	opt := kari.get(fmt.Sprintf("/api/tenants/%d/members/options?q=emma&notRole=%v", ts.tenantID("nordlys"), integrations["id"])).obj(t)["items"].([]any)
	if len(opt) != 1 || opt[0].(map[string]any)["email"] != "emma@nordlys.example" {
		t.Errorf("options: %v", opt)
	}
	if all := kari.get(fmt.Sprintf("/api/tenants/%d/members/options", ts.tenantID("nordlys"))).obj(t)["items"].([]any); len(all) != 25 {
		t.Errorf("options cap: %d", len(all))
	}
}
