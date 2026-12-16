package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestSignIn(t *testing.T) {
	a := newApp(t, 100)
	expect(t, a.get("", "/api/issues"), 401)
	body, _ := json.Marshal(map[string]string{"email": "ada@northwind.test", "password": "wrong"})
	r := httptest.NewRequest("POST", "/api/session", bytes.NewReader(body))
	r.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	if w.Code != 401 {
		t.Fatalf("wrong password gave %d", w.Code)
	}
	token := a.admin()
	r2 := a.get(token, "/api/session")
	expect(t, r2, 200)
	if got := r2.obj(t)["user"].(map[string]any)["role"]; got != "admin" {
		t.Fatalf("role %v", got)
	}
	// A seeded user without a password cannot sign in even with an empty guess.
	body, _ = json.Marshal(map[string]string{"email": "user01@northwind.test", "password": "x"})
	r = httptest.NewRequest("POST", "/api/session", bytes.NewReader(body))
	r.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	if w.Code != 401 {
		t.Fatalf("user without password gave %d", w.Code)
	}
	// Sign out ends the session.
	r = httptest.NewRequest("DELETE", "/api/session", nil)
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set(idempotencyKey, "sign-out-1")
	r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	a.h.ServeHTTP(httptest.NewRecorder(), r)
	expect(t, a.get(token, "/api/session"), 401)
	if a.count(`SELECT count(*) FROM klar_audit WHERE action IN ('auth.login','auth.logout')`) < 2 {
		t.Fatal("sign-in and sign-out should be audited")
	}
}

func TestPreferences(t *testing.T) {
	a := newApp(t, 50)
	token := a.viewer()
	expect(t, a.send(token, "PUT", "/api/preferences", map[string]any{"locale": "fr"}), 422)
	expect(t, a.send(token, "PUT", "/api/preferences", map[string]any{"locale": "nb", "mode": "dark", "density": "normal"}), 200)
	expect(t, a.send(token, "PUT", "/api/preferences", map[string]any{"density": "huge"}), 422)
	expect(t, a.send(token, "PUT", "/api/preferences", map[string]any{"theme": "light"}), 400) // the old name is gone
	expect(t, a.send(token, "PUT", "/api/preferences", map[string]any{"mode": "light"}), 200)
	s := a.get(token, "/api/session").obj(t)
	p := s["preferences"].(map[string]any)
	if p["locale"] != "nb" || p["mode"] != "light" || p["density"] != "normal" {
		t.Fatalf("preferences: %v", s)
	}
}
