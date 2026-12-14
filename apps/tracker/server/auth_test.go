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
	expect(t, a.get("", "/api/v1/issues"), 401)
	body, _ := json.Marshal(map[string]string{"email": "ada@northwind.test", "password": "wrong"})
	r := httptest.NewRequest("POST", "/api/v1/session", bytes.NewReader(body))
	r.Header.Set(requestHeader, "1")
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	if w.Code != 401 {
		t.Fatalf("wrong password gave %d", w.Code)
	}
	token := a.admin()
	r2 := a.get(token, "/api/v1/session")
	expect(t, r2, 200)
	if got := r2.obj(t)["user"].(map[string]any)["role"]; got != "admin" {
		t.Fatalf("role %v", got)
	}
	// A seeded user without a password cannot sign in even with an empty guess.
	body, _ = json.Marshal(map[string]string{"email": "user01@northwind.test", "password": "x"})
	r = httptest.NewRequest("POST", "/api/v1/session", bytes.NewReader(body))
	r.Header.Set(requestHeader, "1")
	w = httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	if w.Code != 401 {
		t.Fatalf("user without password gave %d", w.Code)
	}
	// Sign out ends the session.
	r = httptest.NewRequest("DELETE", "/api/v1/session", nil)
	r.Header.Set(requestHeader, "1")
	r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	a.h.ServeHTTP(httptest.NewRecorder(), r)
	expect(t, a.get(token, "/api/v1/session"), 401)
	if a.count(`SELECT count(*) FROM audit WHERE action IN ('sign_in','sign_out')`) < 2 {
		t.Fatal("sign-in and sign-out should be audited")
	}
}

func TestRoles(t *testing.T) {
	a := newApp(t, 100)
	issue := map[string]any{"projectId": 1, "title": "Role test"}
	expect(t, a.send(a.viewer(), "POST", "/api/v1/issues", issue), 403)
	expect(t, a.send(a.member(), "POST", "/api/v1/issues", issue), 201)
	sprint := map[string]any{"projectId": 1, "name": "X", "startDate": "2027-01-04", "endDate": "2027-01-17"}
	expect(t, a.send(a.member(), "POST", "/api/v1/sprints", sprint), 403)
	expect(t, a.send(a.admin(), "POST", "/api/v1/sprints", sprint), 201)
	expect(t, a.get(a.member(), "/api/v1/audit"), 403)
	expect(t, a.get(a.admin(), "/api/v1/audit"), 200)
	expect(t, a.send(a.member(), "DELETE", "/api/v1/issues/1", nil), 403)
	// A viewer may still store a personal view and read everything.
	expect(t, a.send(a.viewer(), "POST", "/api/v1/saved-views", map[string]any{"name": "Mine", "filters": map[string]any{"open": "1"}}), 201)
	expect(t, a.get(a.viewer(), "/api/v1/dashboard"), 200)
}

func TestPreferences(t *testing.T) {
	a := newApp(t, 50)
	token := a.viewer()
	expect(t, a.send(token, "PUT", "/api/v1/preferences", map[string]any{"locale": "fr"}), 422)
	expect(t, a.send(token, "PUT", "/api/v1/preferences", map[string]any{"locale": "nb", "mode": "dark", "density": "normal"}), 200)
	expect(t, a.send(token, "PUT", "/api/v1/preferences", map[string]any{"density": "huge"}), 422)
	expect(t, a.send(token, "PUT", "/api/v1/preferences", map[string]any{"theme": "light"}), 200)
	s := a.get(token, "/api/v1/session").obj(t)
	p := s["preferences"].(map[string]any)
	if p["locale"] != "nb" || p["mode"] != "light" || p["density"] != "normal" {
		t.Fatalf("preferences: %v", s)
	}
}
