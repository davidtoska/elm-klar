package main

import (
	"fmt"
	"net/http"
	"strings"
	"testing"
)

func (c *client) mustChange() any { return c.get("/api/me").body["mustChangePassword"] }

// TestOneTimePassword: a new account opens nothing but the choice of a password, and the
// one-time password is worth nothing afterwards.
func TestOneTimePassword(t *testing.T) {
	_, ts := newTestServer(t, 60)
	admin := signIn(t, ts.URL, "admin@people.example", "people-admin-1")
	id := items(admin.get("/api/employee-options?withoutAccount=1&q=a"))[0]["id"]
	made := admin.write("POST", "/api/users", map[string]any{"employeeId": id, "role": "manager"})
	email, once := made.body["user"].(map[string]any)["email"].(string), made.body["temporaryPassword"].(string)

	c := signIn(t, ts.URL, email, once)
	if c.mustChange() != true {
		t.Fatalf("a one-time password must be replaced: %v", c.mustChange())
	}
	for _, path := range []string{"/api/employees", "/api/inbox", "/api/me/home/summary"} {
		if got := c.get(path); got.status != 403 || got.body["code"] != "choosePassword" {
			t.Fatalf("%s before the password is chosen: %d %s", path, got.status, got.raw)
		}
	}
	if got := c.write("PUT", "/api/preferences", map[string]any{"locale": "nb", "mode": "dark", "density": "normal"}); got.status != 403 {
		t.Fatalf("a write before the password is chosen: %d", got.status)
	}
	for _, bad := range []string{"", "short", "            ", once, email} {
		if got := c.write("PUT", "/api/me/password", map[string]any{"password": bad}); got.status != 422 || fieldOf(got, "password") == "" {
			t.Fatalf("password %q: %d %s", bad, got.status, got.raw)
		}
	}
	if got := c.write("PUT", "/api/me/password", map[string]any{"password": "correct horse"}); got.status != 204 {
		t.Fatalf("choose: %d %s", got.status, got.raw)
	}
	if got := (&client{t: t, base: ts.URL}).signInRaw(email, once); got.status == 200 {
		t.Fatal("the one-time password works a second time")
	}
	if c = signIn(t, ts.URL, email, "correct horse"); c.mustChange() != false || c.get("/api/employees").status != 200 {
		t.Fatal("the chosen password does not open the application")
	}
}

// TestChangeOwnPassword asks for the password in use, keeps the session it came from and
// ends the others.
func TestChangeOwnPassword(t *testing.T) {
	_, r := setup(t)
	other := signIn(t, r.employee.base, "employee@people.example", "people-employee-1")
	if got := r.employee.write("PUT", "/api/me/password", map[string]any{"current": "wrong", "password": "correct horse"}); got.status != 422 || fieldOf(got, "current") == "" {
		t.Fatalf("a wrong current password: %d %s", got.status, got.raw)
	}
	got := r.employee.write("PUT", "/api/me/password", map[string]any{"current": "people-employee-1", "password": "correct horse"})
	if got.status != 204 {
		t.Fatalf("change: %d %s", got.status, got.raw)
	}
	for _, ck := range (&http.Response{Header: got.header}).Cookies() {
		r.employee.cookie = ck
	}
	if r.employee.get("/api/me").status != 200 {
		t.Fatal("the session that changed the password must go on")
	}
	if other.get("/api/me").status != 401 {
		t.Fatal("the other sessions must end")
	}
	if n := len(items(r.as("admin").get("/api/audit?action=auth.password"))); n != 1 {
		t.Fatalf("%d audit rows for the change", n)
	}
}

// TestResetPassword: the administrator makes a new one-time password for somebody else.
func TestResetPassword(t *testing.T) {
	_, r := setup(t)
	admin := r.as("admin")
	id := userID(t, admin, "manager@people.example")
	path := fmt.Sprintf("/api/users/%d/password", id)
	if got := r.hr.write("POST", path, nil); got.status != 403 {
		t.Fatalf("hr resets a password: %d", got.status)
	}
	got := admin.write("POST", path, nil)
	if got.status != 200 || got.body["temporaryPassword"] == "" {
		t.Fatalf("reset: %d %s", got.status, got.raw)
	}
	if r.manager.get("/api/me").status != 401 {
		t.Fatal("the person must be signed out")
	}
	if old := (&client{t: t, base: admin.base}).signInRaw("manager@people.example", "people-manager-1"); old.status == 200 {
		t.Fatal("the forgotten password still works")
	}
	if c := signIn(t, admin.base, "manager@people.example", got.body["temporaryPassword"].(string)); c.mustChange() != true {
		t.Fatal("the new password is one-time")
	}
	if own := admin.write("POST", fmt.Sprintf("/api/users/%d/password", userID(t, admin, "admin@people.example")), nil); own.status != 422 || own.body["code"] != "ownAccount" {
		t.Fatalf("one's own: %d %s", own.status, own.raw)
	}
}

// A one-time password is in the answer and nowhere else: the same request again is told that it was done, and
// the database holds neither the answer nor the password.
func TestAOneTimePasswordIsNotStored(t *testing.T) {
	s, r := setup(t)
	admin := r.as("admin")
	free := items(admin.get("/api/employee-options?withoutAccount=1&q=a"))[0]["id"]
	for _, c := range []struct {
		path string
		body map[string]any
	}{
		{"/api/users", map[string]any{"employeeId": free, "role": "employee"}},
		{fmt.Sprintf("/api/users/%d/password", userID(t, admin, "manager@people.example")), map[string]any{}},
	} {
		first := admin.send("POST", c.path, c.body, "once"+c.path)
		once, _ := first.body["temporaryPassword"].(string)
		if first.status/100 != 2 || once == "" {
			t.Fatalf("%s: %d %s", c.path, first.status, first.raw)
		}
		accounts, logged := count(s.db, `SELECT COUNT(*) FROM users`), count(s.db, `SELECT COUNT(*) FROM klar_audit`)
		again := admin.send("POST", c.path, c.body, "once"+c.path)
		if again.status != 409 || again.body["code"] != "alreadyDone" || strings.Contains(string(again.raw), once) {
			t.Errorf("%s again: %d %s", c.path, again.status, again.raw)
		}
		if count(s.db, `SELECT COUNT(*) FROM users`) != accounts || count(s.db, `SELECT COUNT(*) FROM klar_audit`) != logged {
			t.Errorf("%s again did something", c.path)
		}
		if n := count(s.db, `SELECT COUNT(*) FROM klar_idempotency WHERE instr(body,?)>0`, once); n != 0 {
			t.Errorf("%s: the password is in the stored answer", c.path)
		}
		if email, _ := first.body["user"].(map[string]any)["email"].(string); signIn(t, admin.base, email, once).mustChange() != true {
			t.Errorf("%s: the password shown does not open the account", c.path)
		}
	}
}
