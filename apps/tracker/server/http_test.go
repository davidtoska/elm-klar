package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestWritesNeedKeyOriginAndJSON(t *testing.T) {
	a := newApp(t, 100)
	token := a.member()
	issue := map[string]any{"projectId": 1, "title": "Header test"}
	expect(t, a.sendKey(token, "POST", "/api/issues", "", issue), 400)
	b, _ := json.Marshal(issue)
	do := func(mutate func(*http.Request)) *httptest.ResponseRecorder {
		r := httptest.NewRequest("POST", "/api/issues", bytes.NewReader(b))
		r.Header.Set(idempotencyKey, "k-"+t.Name())
		r.Header.Set("Content-Type", "application/json")
		r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
		mutate(r)
		w := httptest.NewRecorder()
		a.h.ServeHTTP(w, r)
		return w
	}
	if w := do(func(r *http.Request) { r.Header.Set("Origin", "http://evil.example") }); w.Code != 403 {
		t.Fatalf("a foreign Origin gave %d", w.Code)
	}
	if w := do(func(r *http.Request) { r.Header.Set("Content-Type", "text/plain") }); w.Code != 415 {
		t.Fatalf("a text body gave %d", w.Code)
	}
	if w := do(func(r *http.Request) { r.Header.Set("Origin", "http://"+r.Host) }); w.Code != 201 {
		t.Fatalf("a same-origin write gave %d: %s", w.Code, w.Body.String())
	}
}

func TestIdempotencyReplayReuseMissing(t *testing.T) {
	a := newApp(t, 200)
	token := a.member()
	body := map[string]any{"projectId": 2, "title": "Only once"}
	first := a.sendKey(token, "POST", "/api/issues", "same-key", body)
	expect(t, first, 201)
	second := a.sendKey(token, "POST", "/api/issues", "same-key", body)
	expect(t, second, 201)
	if second.Header.Get("Idempotent-Replay") != "true" || !bytes.Equal(first.Raw, second.Raw) {
		t.Fatal("the repeat must return the stored response")
	}
	if n := a.count(`SELECT count(*) FROM issues WHERE title='Only once'`); n != 1 {
		t.Fatalf("%d issues created", n)
	}
	if n := a.count(`SELECT count(*) FROM klar_audit WHERE idempotency_key='same-key'`); n != 1 {
		t.Fatalf("%d audit rows for one write", n)
	}
	other := a.sendKey(token, "POST", "/api/issues", "same-key", map[string]any{"projectId": 2, "title": "Different"})
	expect(t, other, 422)
	// A failed request stores nothing, so the corrected request can use the same key.
	bad := a.sendKey(token, "POST", "/api/issues", "fix-key", map[string]any{"projectId": 2})
	expect(t, bad, 422)
	good := a.sendKey(token, "POST", "/api/issues", "fix-key", map[string]any{"projectId": 2, "title": "Now valid"})
	expect(t, good, 201)
	// The same key from another user is another request.
	expect(t, a.sendKey(a.admin(), "POST", "/api/issues", "same-key", body), 201)
	if n := a.count(`SELECT count(*) FROM issues WHERE title='Only once'`); n != 2 {
		t.Fatalf("%d issues after the second user", n)
	}
}
