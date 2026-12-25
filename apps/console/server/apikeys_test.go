package main

import (
	"bytes"
	"fmt"
	"strings"
	"testing"
	"time"
)

func keyPath(ts *testServer, suffix string) string {
	return fmt.Sprintf("/api/tenants/%d/api-keys%s", ts.tenantID("nordlys"), suffix)
}

func keyBody(name string) map[string]any {
	return map[string]any{"name": name, "env": "live", "scopes": []string{"documents.read", "usage.read"}, "ipAllowlist": []string{"203.0.113.0/24", "198.51.100.7"}, "expiresInDays": 90}
}

// every text value of every table, to look for a secret.
func (ts *testServer) everyText(secret string) []string {
	var hits []string
	for _, table := range append(ts.tables(), "klar_idempotency", "klar_audit", "klar_sessions") {
		rows, err := ts.store.db.Query(`SELECT * FROM ` + table)
		if err != nil {
			ts.t.Fatal(err)
		}
		cols, _ := rows.Columns()
		for rows.Next() {
			vals := make([]any, len(cols))
			ptrs := make([]any, len(cols))
			for i := range vals {
				ptrs[i] = &vals[i]
			}
			_ = rows.Scan(ptrs...)
			for i, v := range vals {
				if s, ok := v.(string); ok && strings.Contains(s, secret) {
					hits = append(hits, table+"."+cols[i])
				}
				if b, ok := v.([]byte); ok && bytes.Contains(b, []byte(secret)) {
					hits = append(hits, table+"."+cols[i])
				}
			}
		}
		rows.Close()
	}
	return hits
}

func TestApiKeySecretOnce(t *testing.T) {
	ts := newTestServer(t)
	ts.srv.random = bytes.NewReader(bytes.Repeat([]byte{7, 99, 130, 200, 31}, 400))
	kari := ts.as("kari@nordlys.example")
	r := kari.send("POST", keyPath(ts, ""), keyBody("Orders sync"), "Idempotency-Key", "create-1")
	if r.code != 201 {
		t.Fatalf("create: %d %s", r.code, r.body)
	}
	out := r.obj(t)
	secret := out["secret"].(string)
	key := out["key"].(map[string]any)
	if len(secret) != len("ck_live_")+8+1+32 || !strings.HasPrefix(secret, "ck_live_") || secret[:16] != key["prefix"] || secret[len(secret)-4:] != key["last4"] {
		t.Fatalf("secret shape: %q %v", secret, key)
	}
	if strings.Contains(string(r.body), "secretHash") || strings.Contains(string(r.body), "secret_hash") {
		t.Error("the answer has the hash")
	}
	id := fmt.Sprint(int64(key["id"].(float64)))
	// Nowhere else: not in any table, not in a get, a list, the trail.
	if hits := ts.everyText(secret); len(hits) != 0 {
		t.Errorf("the secret is stored in %v", hits)
	}
	for _, p := range []string{"", "/" + id} {
		if g := kari.get(keyPath(ts, p)); strings.Contains(string(g.body), secret) || strings.Contains(string(g.body), tokenHash(secret)) {
			t.Errorf("GET %q shows the secret or its hash", p)
		}
	}
	// A replay answers klar-go's 409 alreadyDone (Ctx.NoReplay), never the secret, and creates nothing.
	before := ts.count("api_keys")
	rp := kari.send("POST", keyPath(ts, ""), keyBody("Orders sync"), "Idempotency-Key", "create-1")
	if rp.code != 409 || rp.obj(t)["code"] != "alreadyDone" || strings.Contains(string(rp.body), secret) {
		t.Errorf("replay: %d %s", rp.code, rp.body)
	}
	if ts.count("api_keys") != before {
		t.Error("the replay made a key")
	}
	// The hash is of the secret; Check finds it, a wrong value looks the same.
	c1 := kari.send("POST", keyPath(ts, "/check"), map[string]any{"value": secret})
	if c1.code != 200 || c1.obj(t)["found"] != true {
		t.Fatalf("check: %d %s", c1.code, c1.body)
	}
	if ts.everyText(secret) != nil {
		t.Error("check stored the value")
	}
}

func TestApiKeyRotateGrace(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	r := kari.send("POST", keyPath(ts, ""), keyBody("Rotating one"))
	old := r.obj(t)["key"].(map[string]any)
	oldSecret := r.obj(t)["secret"].(string)
	id := fmt.Sprint(int64(old["id"].(float64)))
	if bad := kari.send("POST", keyPath(ts, "/"+id+"/rotate"), map[string]any{"graceHours": 5, "version": 1}); bad.code != 422 {
		t.Errorf("grace 5: %d", bad.code)
	}
	rot := kari.send("POST", keyPath(ts, "/"+id+"/rotate"), map[string]any{"graceHours": 24, "version": 1}, "Idempotency-Key", "rotate-1")
	if rot.code != 201 {
		t.Fatalf("rotate: %d %s", rot.code, rot.body)
	}
	if again := kari.send("POST", keyPath(ts, "/"+id+"/rotate"), map[string]any{"graceHours": 24, "version": 1}, "Idempotency-Key", "rotate-1"); again.code != 409 || again.obj(t)["code"] != "alreadyDone" {
		t.Errorf("rotated again with the same key: %d %s", again.code, again.body)
	}
	body := rot.obj(t)
	fresh, prev := body["key"].(map[string]any), body["previous"].(map[string]any)
	if body["secret"] == oldSecret || fresh["name"] != "Rotating one" || prev["status"] != "rotating" || prev["rotatedTo"] != fresh["id"] {
		t.Fatalf("rotate answer: %s", rot.body)
	}
	if fmt.Sprint(fresh["scopes"]) != fmt.Sprint(old["scopes"]) || fmt.Sprint(fresh["ipAllowlist"]) != fmt.Sprint(old["ipAllowlist"]) {
		t.Error("the new key lost the scopes or addresses")
	}
	// A rotating key cannot be rotated again; the clock revokes it after the grace period.
	if again := kari.send("POST", keyPath(ts, "/"+id+"/rotate"), map[string]any{"graceHours": 1, "version": 2}); again.code != 409 {
		t.Errorf("rotate rotating: %d", again.code)
	}
	ts.clockAt(testNow.Add(23 * time.Hour))
	kari = ts.as("kari@nordlys.example")
	if g := kari.get(keyPath(ts, "/"+id)).obj(t)["key"].(map[string]any); g["status"] != "rotating" {
		t.Errorf("inside the grace: %v", g["status"])
	}
	ts.clockAt(testNow.Add(25 * time.Hour))
	kari = ts.as("kari@nordlys.example")
	if g := kari.get(keyPath(ts, "/"+id)).obj(t)["key"].(map[string]any); g["status"] != "revoked" {
		t.Errorf("after the grace: %v", g["status"])
	}
	tx, _ := ts.store.db.Begin()
	if err := stepExpireKeys(tx, ts.srv.now(), nil); err != nil {
		t.Fatal(err)
	}
	_ = tx.Commit()
	if s := ts.one(`SELECT COUNT(*) FROM api_keys WHERE id=? AND status='revoked' AND revoked_at IS NOT NULL`, int64(old["id"].(float64))); s != 1 {
		t.Error("the ticker did not store the end of the grace")
	}
	// Grace 0 revokes at once; revoke is final and needs the name.
	r2 := kari.send("POST", keyPath(ts, ""), keyBody("Zero grace"))
	id2 := fmt.Sprint(int64(r2.obj(t)["key"].(map[string]any)["id"].(float64)))
	zr := kari.send("POST", keyPath(ts, "/"+id2+"/rotate"), map[string]any{"graceHours": 0, "version": 1})
	z := zr.obj(t)
	if z["previous"].(map[string]any)["status"] != "revoked" {
		t.Errorf("grace 0: %v", z["previous"])
	}
	fid := fmt.Sprint(int64(z["key"].(map[string]any)["id"].(float64)))
	if w := kari.send("POST", keyPath(ts, "/"+fid+"/revoke"), map[string]any{"confirm": "wrong"}); w.code != 422 {
		t.Errorf("revoke without the name: %d", w.code)
	}
	if ok := kari.send("POST", keyPath(ts, "/"+fid+"/revoke"), map[string]any{"confirm": "Zero grace"}); ok.code != 200 || ok.obj(t)["status"] != "revoked" {
		t.Errorf("revoke: %d %s", ok.code, ok.body)
	}
	if again := kari.send("POST", keyPath(ts, "/"+fid+"/revoke"), map[string]any{"confirm": "Zero grace"}); again.code != 409 {
		t.Errorf("revoke twice: %d", again.code)
	}
	// Rotate and create are refused while a support view runs, in both modes.
	for mode, who := range map[string]string{"read": "ingrid@fjordbase.example", "write": "astrid@fjordbase.example"} {
		staff := ts.as(who)
		if st := ts.startAs(staff, "kari@nordlys.example", map[string]any{"mode": mode}); st.code != 201 && st.code != 200 {
			t.Fatalf("start %s: %d %s", mode, st.code, st.body)
		}
		for _, p := range []struct{ path, what string }{{keyPath(ts, ""), "create"}, {keyPath(ts, "/"+fid+"/rotate"), "rotate"}} {
			if r := staff.send("POST", p.path, keyBody("Via support")); r.code != 403 || r.obj(t)["code"] != "blockedWhileImpersonating" {
				t.Errorf("%s while %s: %d %s", p.what, mode, r.code, r.body)
			}
		}
	}
}

func TestApiKeyCheckConstantShape(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	secret := kari.send("POST", keyPath(ts, ""), keyBody("Check me")).obj(t)["secret"].(string)
	good := kari.send("POST", keyPath(ts, "/check"), map[string]any{"value": secret})
	last := "x" // another last character than the key has
	if strings.HasSuffix(secret, last) {
		last = "y"
	}
	bad := kari.send("POST", keyPath(ts, "/check"), map[string]any{"value": secret[:len(secret)-1] + last})
	if good.code != 200 || bad.code != 200 || good.obj(t)["key"].(map[string]any)["name"] != "Check me" || bad.obj(t)["result"] != "unknownKey" {
		t.Fatalf("check: %s / %s", good.body, bad.body)
	}
	keys := func(m map[string]any) string {
		s := ""
		for _, k := range []string{"found", "result", "key"} {
			_, ok := m[k]
			s += fmt.Sprint(ok)
		}
		return s
	}
	if keys(good.obj(t)) != keys(bad.obj(t)) {
		t.Error("the two answers differ in shape")
	}
	// A long value is refused.
	if long := kari.send("POST", keyPath(ts, "/check"), map[string]any{"value": strings.Repeat("a", 201)}); long.code != 413 {
		t.Errorf("long: %d", long.code)
	}
	if hits := ts.everyText(secret[8:]); hits != nil {
		t.Errorf("secret kept in %v", hits)
	}
}

func TestApiKeyLimitsAndNames(t *testing.T) {
	ts := newTestServer(t)
	kari, emma := ts.as("kari@nordlys.example"), ts.as("emma@nordlys.example")
	if r := emma.send("POST", keyPath(ts, ""), keyBody("Nope")); r.code != 403 {
		t.Errorf("Emma creates: %d", r.code)
	}
	if r := emma.get(keyPath(ts, "")); r.code != 403 && r.code != 200 {
		t.Errorf("Emma lists: %d", r.code)
	}
	list := kari.get(keyPath(ts, "")).obj(t)
	items := list["items"].([]any)
	if len(items) != 12 {
		t.Fatalf("Nordlys has %d keys", len(items))
	}
	counts := map[string]int{}
	for _, it := range items {
		counts[it.(map[string]any)["status"].(string)]++
	}
	if counts["active"] != 8 || counts["rotating"] != 1 || counts["revoked"] != 2 || counts["expired"] != 1 {
		t.Errorf("statuses: %v", counts)
	}
	// Names are unique among active keys, ignoring case; a revoked key's name is free.
	if r := kari.send("POST", keyPath(ts, ""), keyBody("production api")); r.code != 422 || r.obj(t)["fields"].(map[string]any)["name"] == nil {
		t.Errorf("duplicate: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", keyPath(ts, ""), keyBody("Old mobile app")); r.code != 201 {
		t.Errorf("revoked name: %d %s", r.code, r.body)
	}
	bad := map[string]any{"name": "", "env": "prod", "scopes": []string{"documents.delete"}, "expiresOn": "2020-01-01", "ipAllowlist": []string{"not-an-ip"}}
	r := kari.send("POST", keyPath(ts, ""), bad)
	f := r.obj(t)["fields"].(map[string]any)
	for _, k := range []string{"name", "env", "scopes", "expiresOn", "ipAllowlist.0"} {
		if f[k] == nil {
			t.Errorf("no error for %s: %s", k, r.body)
		}
	}
	many := make([]string, 21)
	for i := range many {
		many[i] = fmt.Sprintf("10.0.0.%d", i)
	}
	b := keyBody("Many")
	b["ipAllowlist"] = many
	if r := kari.send("POST", keyPath(ts, ""), b); r.code != 422 {
		t.Errorf("21 addresses: %d", r.code)
	}
	// Rename: a stale version is a conflict that carries the key.
	var id string
	for _, it := range items {
		if m := it.(map[string]any); m["name"] == "Production API" {
			id = fmt.Sprint(int64(m["id"].(float64)))
		}
	}
	if r := kari.send("PUT", keyPath(ts, "/"+id), map[string]any{"name": "Renamed", "version": 1}); r.code != 200 {
		t.Fatalf("rename: %d %s", r.code, r.body)
	}
	if r := kari.send("PUT", keyPath(ts, "/"+id), map[string]any{"name": "Renamed again", "version": 1}); r.code != 409 || r.obj(t)["current"] == nil {
		t.Errorf("stale rename: %d %s", r.code, r.body)
	}
	// The 50-key limit counts the active ones: fill Nordlys up to the limit, then one more is refused.
	for i := 0; ; i++ {
		var n int
		_ = ts.store.db.QueryRow(`SELECT COUNT(*) FROM api_keys WHERE tenant_id=? AND status IN ('active','rotating')`, ts.tenantID("nordlys")).Scan(&n)
		if n >= maxActiveKeys {
			break
		}
		if r := kari.send("POST", keyPath(ts, ""), keyBody(fmt.Sprintf("Filler %d", i))); r.code != 201 {
			t.Fatalf("filler %d: %d %s", i, r.code, r.body)
		}
	}
	if r := kari.send("POST", keyPath(ts, ""), keyBody("One too many")); r.code != 409 || r.obj(t)["code"] != "tooManyKeys" {
		t.Errorf("51st: %d %s", r.code, r.body)
	}
	// Another tenant's key is a 404.
	var other int64
	_ = ts.store.db.QueryRow(`SELECT id FROM api_keys WHERE tenant_id=?`, ts.tenantID("big-org")).Scan(&other)
	if r := kari.get(keyPath(ts, fmt.Sprintf("/%d", other))); r.code != 404 {
		t.Errorf("other tenant: %d", r.code)
	}
	// The search finds a key by its prefix, only for people who may read keys.
	prefix := fmt.Sprint(items[0].(map[string]any)["prefix"])
	if r := kari.get("/api/search?q=" + prefix[:12]); !strings.Contains(string(r.body), `"apiKey"`) {
		t.Errorf("search: %s", r.body)
	}
}
