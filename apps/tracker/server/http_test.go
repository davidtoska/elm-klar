package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestWritesNeedHeaders(t *testing.T) {
	a := newApp(t, 100)
	token := a.member()
	issue := map[string]any{"projectId": 1, "title": "Header test"}
	expect(t, a.sendKey(token, "POST", "/api/v1/issues", "", issue), 400)
	// Without the request header the write is refused as cross-site.
	b, _ := json.Marshal(issue)
	r := httptest.NewRequest("POST", "/api/v1/issues", bytes.NewReader(b))
	r.Header.Set(idempotencyKey, "k")
	r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	if w.Code != 403 {
		t.Fatalf("missing header gave %d", w.Code)
	}
}

func TestIdempotencyReplayReuseMissing(t *testing.T) {
	a := newApp(t, 200)
	token := a.member()
	body := map[string]any{"projectId": 2, "title": "Only once"}
	first := a.sendKey(token, "POST", "/api/v1/issues", "same-key", body)
	expect(t, first, 201)
	second := a.sendKey(token, "POST", "/api/v1/issues", "same-key", body)
	expect(t, second, 201)
	if second.Header.Get("Idempotent-Replay") != "true" || !bytes.Equal(first.Raw, second.Raw) {
		t.Fatal("the repeat must return the stored response")
	}
	if n := a.count(`SELECT count(*) FROM issues WHERE title='Only once'`); n != 1 {
		t.Fatalf("%d issues created", n)
	}
	if n := a.count(`SELECT count(*) FROM audit WHERE idempotency_key='same-key'`); n != 1 {
		t.Fatalf("%d audit rows for one write", n)
	}
	other := a.sendKey(token, "POST", "/api/v1/issues", "same-key", map[string]any{"projectId": 2, "title": "Different"})
	expect(t, other, 422)
	// A failed request stores nothing, so the corrected request can use the same key.
	bad := a.sendKey(token, "POST", "/api/v1/issues", "fix-key", map[string]any{"projectId": 2})
	expect(t, bad, 422)
	good := a.sendKey(token, "POST", "/api/v1/issues", "fix-key", map[string]any{"projectId": 2, "title": "Now valid"})
	expect(t, good, 201)
	// The same key from another user is another request.
	expect(t, a.sendKey(a.admin(), "POST", "/api/v1/issues", "same-key", body), 201)
	if n := a.count(`SELECT count(*) FROM issues WHERE title='Only once'`); n != 2 {
		t.Fatalf("%d issues after the second user", n)
	}
}
