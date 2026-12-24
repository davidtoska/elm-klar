package main

import "testing"

// staffDesk is a real desk with an administrator and an agent.
func staffDesk(t *testing.T) (e *env, admin *client, perID int64) {
	t.Helper()
	e = emptyDesk(t)
	if err := createAdmin(e.store, testNow, "kari@desk.test", "Kari Moe", deskPassword); err != nil {
		t.Fatal(err)
	}
	admin = e.as("kari@desk.test", deskPassword)
	if status, raw := admin.write("POST", "/api/users", map[string]any{"name": "Per Agent", "email": "per@desk.test", "role": "agent", "password": "the-first-password"}); status != 201 {
		t.Fatalf("user: %d %s", status, raw)
	}
	return e, admin, e.userID("per@desk.test")
}

func signInStatus(e *env, email, password string) int {
	status, _ := e.anon().do("POST", "/api/session", map[string]string{"email": email, "password": password}, "")
	return status
}

func TestChangeOwnPassword(t *testing.T) {
	t.Parallel()
	e, _, _ := staffDesk(t)
	per, elsewhere := e.as("per@desk.test", "the-first-password"), e.as("per@desk.test", "the-first-password")
	for field, body := range map[string]map[string]any{
		"current":  {"current": "not-the-password", "password": "the-second-password"},
		"password": {"current": "the-first-password", "password": "short"},
	} {
		if status, raw := per.write("PUT", "/api/me/password", body); status != 422 || fieldsOf(t, raw)[field] == "" || len(fieldsOf(t, raw)) != 1 {
			t.Fatalf("%s: %d %s", field, status, raw)
		}
	}
	if status, _ := per.write("PUT", "/api/me/password", map[string]any{"current": "the-first-password", "password": "the-first-password"}); status != 422 {
		t.Fatalf("the same password again: %d", status)
	}
	if elsewhere.get("/api/session", nil) != 200 {
		t.Fatal("a refused change ended a session")
	}
	if status, raw := per.write("PUT", "/api/me/password", map[string]any{"current": "the-first-password", "password": "the-second-password"}); status != 200 {
		t.Fatalf("change: %d %s", status, raw)
	}
	if status := per.get("/api/tickets", nil); status != 200 {
		t.Fatalf("the browser that changed it: %d", status)
	}
	if status := elsewhere.get("/api/tickets", nil); status != 401 {
		t.Fatalf("the other browser: %d, want 401", status)
	}
	if old, now := signInStatus(e, "per@desk.test", "the-first-password"), signInStatus(e, "per@desk.test", "the-second-password"); old != 401 || now != 200 {
		t.Fatalf("old password %d, new %d", old, now)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='user.password'`) != 1 {
		t.Fatal("the change was not audited once")
	}
	if status, _ := e.anon().write("PUT", "/api/me/password", map[string]any{}); status != 401 {
		t.Fatalf("a stranger: %d", status)
	}
}

func TestResetPassword(t *testing.T) {
	t.Parallel()
	e, admin, perID := staffDesk(t)
	per := e.as("per@desk.test", "the-first-password")
	path := "/api/users/" + itoa(perID) + "/password"
	good := map[string]any{"password": "a-given-password"}
	if status, _ := per.write("PUT", path, good); status != 403 {
		t.Fatalf("an agent: %d, want 403", status)
	}
	if status, _ := admin.write("PUT", "/api/users/9999/password", good); status != 404 {
		t.Fatalf("nobody: %d", status)
	}
	if status, raw := admin.write("PUT", path, map[string]any{"password": "short"}); status != 422 || fieldsOf(t, raw)["password"] == "" {
		t.Fatalf("short: %d %s", status, raw)
	}
	if status, _ := admin.write("PUT", "/api/users/"+itoa(e.userID("kari@desk.test"))+"/password", good); status != 422 {
		t.Fatalf("the administrator's own: %d, want 422", status)
	}
	if status, raw := admin.write("PUT", path, good); status != 200 {
		t.Fatalf("reset: %d %s", status, raw)
	}
	if status := per.get("/api/tickets", nil); status != 401 {
		t.Fatalf("Per's session after the reset: %d, want 401", status)
	}
	if signInStatus(e, "per@desk.test", "a-given-password") != 200 {
		t.Fatal("the given password does not work")
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='user.passwordReset'`) != 1 {
		t.Fatal("the reset was not audited once")
	}
	// The sign-in page of the demo shows its passwords, so they stay what they are.
	demo := newEnv(t)
	if status, _ := demo.agent().write("PUT", "/api/me/password", map[string]any{"current": "helpdesk-agent-1", "password": "something-else-1"}); status != 422 {
		t.Fatalf("a demo user's own: %d", status)
	}
	if status, _ := demo.admin().write("PUT", "/api/users/1/password", good); status != 422 {
		t.Fatalf("a demo user's by the administrator: %d", status)
	}
}
