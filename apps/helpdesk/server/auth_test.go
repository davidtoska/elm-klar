package main

import (
	"net/http"
	"strings"
	"testing"
)

func TestSignInAndSession(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	anon := &client{e: e, http: &http.Client{}}
	if status := anon.get("/api/tickets", nil); status != 401 {
		t.Fatalf("anonymous list: %d", status)
	}
	if status, _ := anon.do("POST", "/api/session", map[string]string{"email": "agent@helpdesk.test", "password": "wrong"}, ""); status != 401 {
		t.Fatalf("wrong password: %d", status)
	}
	status, body := anon.do("POST", "/api/session", map[string]string{"email": "", "password": ""}, "")
	if status != 422 || fieldsOf(t, body)["email"] == "" || fieldsOf(t, body)["password"] == "" {
		t.Fatalf("empty sign-in: %d %s", status, body)
	}
	for _, who := range []struct{ email, password, role string }{
		{"agent@helpdesk.test", "helpdesk-agent-1", "agent"}, {"lead@helpdesk.test", "helpdesk-lead-1", "lead"}, {"admin@helpdesk.test", "helpdesk-admin-1", "admin"},
	} {
		c := e.as(who.email, who.password)
		var s struct{ User User }
		if c.get("/api/session", &s) != 200 || s.User.Role != who.role {
			t.Fatalf("session of %s: %+v", who.email, s)
		}
	}
	if status, _ := e.agent().write("DELETE", "/api/session", nil); status != 204 {
		t.Fatalf("sign-out: %d", status)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='auth.failed'`) != 1 {
		t.Fatal("a failed sign-in is audited")
	}
	for i := 0; i < 6; i++ {
		anon.do("POST", "/api/session", map[string]string{"email": "lead@helpdesk.test", "password": "nope"}, "")
	}
	if status, _ := anon.do("POST", "/api/session", map[string]string{"email": "lead@helpdesk.test", "password": "helpdesk-lead-1"}, ""); status != 429 {
		t.Fatalf("too many attempts: %d", status)
	}
}

func TestPasswordsAreHashed(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	var hash string
	if err := e.store.db.QueryRow(`SELECT password_hash FROM users WHERE email='agent@helpdesk.test'`).Scan(&hash); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(hash, "helpdesk-agent-1") || !strings.HasPrefix(hash, "pbkdf2$") {
		t.Fatalf("stored hash: %s", hash)
	}
}
