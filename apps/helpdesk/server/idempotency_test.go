package main

import (
	"bytes"
	"encoding/json"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"net/http"
	"strings"
	"testing"
	"time"
)

// ---- 1.8: idempotency ----

func TestIdempotencyReplay(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	body, _ := json.Marshal(map[string]any{"name": "Replay", "params": "status=open"})
	before := count(t, e, `SELECT COUNT(*) FROM saved_views`)
	r1, b1 := c.raw("POST", "/api/views", body, jsonHeaders("replay-1"))
	r2, b2 := c.raw("POST", "/api/views", body, jsonHeaders("replay-1"))
	if r1.StatusCode != 201 || r2.StatusCode != 201 || !bytes.Equal(b1, b2) {
		t.Fatalf("replay: %d %d\n%s\n%s", r1.StatusCode, r2.StatusCode, b1, b2)
	}
	if r1.Header.Get("Idempotent-Replay") != "" || r2.Header.Get("Idempotent-Replay") != "true" {
		t.Fatalf("replay headers %q %q", r1.Header.Get("Idempotent-Replay"), r2.Header.Get("Idempotent-Replay"))
	}
	if count(t, e, `SELECT COUNT(*) FROM saved_views`) != before+1 || count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE idempotency_key='replay-1'`) != 1 {
		t.Fatal("a replay wrote again")
	}
}

func TestIdempotencyReuse(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	one, _ := json.Marshal(map[string]any{"name": "First", "params": ""})
	two, _ := json.Marshal(map[string]any{"name": "Second", "params": ""})
	c.raw("POST", "/api/views", one, jsonHeaders("reuse-1"))
	res, out := c.raw("POST", "/api/views", two, jsonHeaders("reuse-1"))
	var p klar.Problem
	decodeInto(t, out, &p)
	if res.StatusCode != 422 || p.Code != "idempotencyKeyReused" {
		t.Fatalf("reuse with another body: %d %s", res.StatusCode, out)
	}
	// Another user's keys are their own.
	if res, _ = e.lead().raw("POST", "/api/views", two, jsonHeaders("reuse-1")); res.StatusCode != 201 {
		t.Fatalf("the same key from another user: %d", res.StatusCode)
	}
}

func TestIdempotencyKeyAndMediaRules(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	body, _ := json.Marshal(map[string]any{"name": "Rules", "params": ""})
	check := func(label string, res *http.Response, out []byte, status int, code string) {
		t.Helper()
		var p klar.Problem
		decodeInto(t, out, &p)
		if res.StatusCode != status || p.Code != code {
			t.Fatalf("%s: %d %s, want %d %s", label, res.StatusCode, out, status, code)
		}
	}
	res, out := c.raw("POST", "/api/views", body, jsonHeaders(""))
	check("missing key", res, out, 400, "idempotencyKeyRequired")
	res, out = c.raw("POST", "/api/views", body, jsonHeaders(strings.Repeat("k", 121)))
	check("key of 121 characters", res, out, 400, "idempotencyKeyRequired")
	res, out = c.raw("POST", "/api/views", body, map[string]string{"Content-Type": "text/plain", idempotencyKey: "media-1"})
	check("not JSON", res, out, 415, "unsupportedMedia")
	res, out = c.raw("POST", "/api/views", []byte(`{"name":"Rules","params":"","surprise":1}`), jsonHeaders("media-2"))
	check("unknown field", res, out, 400, "badRequest")
	res, out = c.raw("POST", "/api/views", []byte(`{"name":"`+strings.Repeat("x", 1<<20)+`"}`), jsonHeaders("media-3"))
	check("body over 1 MiB", res, out, 413, "payloadTooLarge")
	h := jsonHeaders("origin-1")
	h["Origin"] = "http://evil.example"
	res, out = c.raw("POST", "/api/views", body, h)
	check("foreign origin", res, out, 403, "forbidden")
	// Sign-in takes no key.
	if res, _ = e.anon().raw("POST", "/api/session", []byte(`{"email":"agent@helpdesk.test","password":"helpdesk-agent-1"}`), jsonHeaders("")); res.StatusCode != 200 {
		t.Fatalf("sign-in without a key: %d", res.StatusCode)
	}
}

func TestIdempotencyFailedStoresNothing(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	before := count(t, e, `SELECT COUNT(*) FROM klar_idempotency`)
	bad, _ := json.Marshal(map[string]any{"name": "", "params": ""})
	if res, _ := c.raw("POST", "/api/views", bad, jsonHeaders("fail-1")); res.StatusCode != 422 {
		t.Fatalf("invalid view: %d", res.StatusCode)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_idempotency`) != before {
		t.Fatal("a failed request stored its key")
	}
	good, _ := json.Marshal(map[string]any{"name": "Corrected", "params": ""})
	if res, _ := c.raw("POST", "/api/views", good, jsonHeaders("fail-1")); res.StatusCode != 201 {
		t.Fatalf("the corrected retry with the same key: %d", res.StatusCode)
	}
	// Rows older than 24 hours are deleted.
	e.store.db.Exec(`INSERT INTO klar_idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(1,'old','POST','/x','h',200,'{}',?)`, stamp(testNow.Add(-25*time.Hour)))
	// klar-go prunes on the first change of each hour.
	e.s.now = func() time.Time { return testNow.Add(2 * time.Hour) }
	c.write("POST", "/api/views", map[string]any{"name": "Prune probe", "params": ""})
	if count(t, e, `SELECT COUNT(*) FROM klar_idempotency WHERE key='old'`) != 0 {
		t.Fatal("a key older than 24 hours was not pruned")
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_idempotency WHERE key='fail-1'`) != 1 {
		t.Fatal("prune removed a fresh row")
	}
}
