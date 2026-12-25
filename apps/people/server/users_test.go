package main

import (
	"fmt"
	"strings"
	"testing"
)

// userID finds an account's id through the admin's list.
func userID(t *testing.T, admin *client, email string) int64 {
	t.Helper()
	got := admin.get("/api/users?q=" + email)
	for _, u := range items(got) {
		if u["email"] == email {
			return int64(u["id"].(float64))
		}
	}
	t.Fatalf("no account %s: %d %v", email, got.status, got.body)
	return 0
}

func TestCreateUserForEmployee(t *testing.T) {
	_, ts := newTestServer(t, 60)
	admin := signIn(t, ts.URL, "admin@people.example", "people-admin-1")
	hr := signIn(t, ts.URL, "hr@people.example", "people-hr-1")
	if got := hr.get("/api/users"); got.status != 403 {
		t.Fatalf("hr lists users: %d", got.status)
	}
	options := admin.get("/api/employee-options?withoutAccount=1&q=a")
	if options.status != 200 || len(items(options)) == 0 {
		t.Fatalf("options: %d %v", options.status, options.body)
	}
	target := items(options)[0]
	id := int64(target["id"].(float64))
	// One field problem at a time is not enough: all come at once.
	bad := admin.write("POST", "/api/users", map[string]any{"employeeId": id, "role": "boss"})
	if bad.status != 422 || fieldOf(bad, "role") == "" {
		t.Fatalf("bad body: %d %v", bad.status, bad.body)
	}
	got := admin.write("POST", "/api/users", map[string]any{"employeeId": id, "role": "payroll"})
	if got.status != 201 || got.body["user"].(map[string]any)["role"] != "payroll" || got.body["temporaryPassword"] == "" {
		t.Fatalf("create: %d %v", got.status, got.body)
	}
	again := admin.write("POST", "/api/users", map[string]any{"employeeId": id, "role": "payroll"})
	if again.status != 422 || fieldOf(again, "employeeId") == "" {
		t.Fatalf("second account for one employee: %d %v", again.status, again.body)
	}
	// The new account signs in with its own password and holds the role's permissions.
	email := got.body["user"].(map[string]any)["email"].(string)
	fresh := signIn(t, ts.URL, email, got.body["temporaryPassword"].(string))
	if own := fresh.write("PUT", "/api/me/password", map[string]any{"password": "a password of my own"}); own.status != 204 {
		t.Fatalf("choose a password: %d %s", own.status, own.raw)
	}
	fresh = signIn(t, ts.URL, email, "a password of my own")
	if fresh.get("/api/users").status != 403 || fresh.get("/api/employees?pageSize=1").status != 200 {
		t.Fatal("the new payroll account has the wrong permissions")
	}
	for _, o := range items(admin.get("/api/employee-options?withoutAccount=1&q=a")) {
		if int64(o["id"].(float64)) == id {
			t.Fatal("an employee with an account is still offered")
		}
	}
	if audit := admin.get("/api/audit?entity=user"); !strings.Contains(string(audit.raw), "Created the account of") {
		t.Fatalf("no audit row: %s", audit.raw)
	}
}

func TestCannotDeactivateLastAdmin(t *testing.T) {
	_, ts := newTestServer(t, 60)
	admin := signIn(t, ts.URL, "admin@people.example", "people-admin-1")
	own := userID(t, admin, "admin@people.example")
	get := admin.get(fmt.Sprintf("/api/users?q=admin@people.example"))
	version := items(get)[0]["version"]
	got := admin.write("PUT", fmt.Sprintf("/api/users/%d", own), map[string]any{"version": version, "active": false})
	if got.status != 422 || got.body["code"] != "ownAccount" {
		t.Fatalf("deactivate oneself: %d %v", got.status, got.body)
	}
	// A second administrator may be deactivated by the first, but not the last one.
	hrID := userID(t, admin, "hr@people.example")
	hr := items(admin.get("/api/users?q=hr@people.example"))[0]
	if got := admin.write("PUT", fmt.Sprintf("/api/users/%d", hrID), map[string]any{"version": hr["version"], "role": "admin"}); got.status != 200 {
		t.Fatalf("promote: %d %v", got.status, got.body)
	}
	second := signIn(t, ts.URL, "hr@people.example", "people-hr-1")
	if got := second.write("PUT", fmt.Sprintf("/api/users/%d", own), map[string]any{"version": version, "role": "employee"}); got.status != 200 {
		t.Fatalf("demote the first admin: %d %v", got.status, got.body)
	}
	if got := second.write("PUT", fmt.Sprintf("/api/users/%d", hrID), map[string]any{"version": 99, "role": "employee"}); got.status != 409 {
		t.Fatalf("stale version: %d %v", got.status, got.body)
	}
	cur := items(second.get("/api/users?q=hr@people.example"))[0]
	if got := second.write("PUT", fmt.Sprintf("/api/users/%d", hrID), map[string]any{"version": cur["version"], "role": "employee"}); got.status != 422 || got.body["code"] != "lastAdmin" {
		t.Fatalf("demote the last admin: %d %v", got.status, got.body)
	}
}

func TestDeactivatedUserIsSignedOutAtNextRequest(t *testing.T) {
	_, ts := newTestServer(t, 60)
	admin := signIn(t, ts.URL, "admin@people.example", "people-admin-1")
	manager := signIn(t, ts.URL, "manager@people.example", "people-manager-1")
	if manager.get("/api/employees?pageSize=1").status != 200 {
		t.Fatal("the manager cannot read")
	}
	id := userID(t, admin, "manager@people.example")
	row := items(admin.get("/api/users?q=manager@people.example"))[0]
	if got := admin.write("PUT", fmt.Sprintf("/api/users/%d", id), map[string]any{"version": row["version"], "active": false}); got.status != 200 || got.body["active"] != false {
		t.Fatalf("deactivate: %d %v", got.status, got.body)
	}
	if got := manager.get("/api/employees?pageSize=1"); got.status != 401 {
		t.Fatalf("the deactivated session still works: %d", got.status)
	}
	if got := (&client{t: t, base: ts.URL}).signInRaw("manager@people.example", "people-manager-1"); got.status == 200 {
		t.Fatal("a deactivated account signs in")
	}
}

func TestDemoSessionOnlyWithDemo(t *testing.T) {
	_, ts := newTestServerDemo(t, 60, false)
	hr := signIn(t, ts.URL, "hr@people.example", "people-hr-1")
	if got := hr.write("POST", "/api/demo-session", map[string]any{"email": "manager@people.example"}); got.status != 404 {
		t.Fatalf("demo-session without --demo: %d", got.status)
	}
	if got := hr.get("/api/demo-users"); got.status != 404 {
		t.Fatalf("demo-users without --demo: %d", got.status)
	}
	_, demo := newTestServer(t, 60)
	other := signIn(t, demo.URL, "hr@people.example", "people-hr-1")
	if got := other.write("POST", "/api/demo-session", map[string]any{"email": "manager@people.example"}); got.status != 200 || got.body["user"].(map[string]any)["role"] != "manager" {
		t.Fatalf("demo-session with --demo: %d %v", got.status, got.body)
	}
	other = signIn(t, demo.URL, "hr@people.example", "people-hr-1")
	if got := other.write("POST", "/api/demo-session", map[string]any{"email": "nobody@people.example"}); got.status != 404 {
		t.Fatalf("an unknown demo user: %d", got.status)
	}
}
