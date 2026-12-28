package main

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// v1get calls the /v1 API from the test address 192.0.2.1 with an optional bearer.
func v1get(ts *testServer, path, bearer string, extra ...string) *result {
	req := httptest.NewRequest("GET", path, nil)
	if bearer != "" {
		req.Header.Set("Authorization", "Bearer "+bearer)
	}
	for i := 0; i+1 < len(extra); i += 2 {
		req.Header.Set(extra[i], extra[i+1])
	}
	rec := httptest.NewRecorder()
	ts.srv.ServeHTTP(rec, req)
	res := rec.Result()
	return &result{code: res.StatusCode, body: rec.Body.Bytes(), hdr: res.Header}
}

// newKey creates a key of Nordlys as Kari and returns its secret and id.
func newKey(t *testing.T, ts *testServer, kari *client, name string, scopes []string, ips []string) (string, int64) {
	t.Helper()
	body := map[string]any{"name": name, "env": "live", "scopes": scopes, "ipAllowlist": ips}
	r := kari.send("POST", keyPath(ts, ""), body)
	if r.code != 201 {
		t.Fatalf("create %s: %d %s", name, r.code, r.body)
	}
	out := r.obj(t)
	return out["secret"].(string), int64(out["key"].(map[string]any)["id"].(float64))
}

func (ts *testServer) requestsOf(key int64) int {
	return int(ts.one(`SELECT COUNT(*) FROM api_requests WHERE key_id=?`, key))
}

func code(r *result, t *testing.T) string {
	t.Helper()
	c, _ := r.obj(t)["code"].(string)
	return c
}

// TestV1AuthOutcomes: one row for every refusal of F4, in its order.
func TestV1AuthOutcomes(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	good, goodID := newKey(t, ts, kari, "Good", []string{"documents.read", "usage.read"}, nil)
	narrow, narrowID := newKey(t, ts, kari, "Narrow", []string{"usage.read"}, nil)
	fenced, fencedID := newKey(t, ts, kari, "Fenced", []string{"documents.read"}, []string{"203.0.113.0/24"})
	gone, goneID := newKey(t, ts, kari, "Gone", []string{"documents.read"}, nil)
	if r := kari.send("POST", keyPath(ts, fmt.Sprintf("/%d/revoke", goneID)), map[string]any{"confirm": "Gone", "version": 1}); r.code != 200 {
		t.Fatalf("revoke: %d %s", r.code, r.body)
	}
	old, oldID := newKey(t, ts, kari, "Old", []string{"documents.read"}, nil)
	if _, err := ts.store.db.Exec(`UPDATE api_keys SET expires_at=? WHERE id=?`, "2026-12-01T00:00:00Z", oldID); err != nil {
		t.Fatal(err)
	}
	rot, rotID := newKey(t, ts, kari, "Rot", []string{"documents.read"}, nil)
	if _, err := ts.store.db.Exec(`UPDATE api_keys SET status='rotating',grace_ends_at=? WHERE id=?`, "2026-12-13T11:00:00Z", rotID); err != nil {
		t.Fatal(err)
	}
	susp, suspID := newKey(t, ts, kari, "Susp", []string{"documents.read"}, nil)
	_ = suspID

	cases := []struct {
		name, path, bearer string
		status             int
		want               string
		key                int64 // the key whose log row is expected, 0: none
	}{
		{"ok whoami", "/v1/whoami", good, 200, "", goodID},
		{"ok documents", "/v1/documents", good, 200, "", goodID},
		{"no bearer", "/v1/whoami", "", 401, "invalidKey", 0},
		{"malformed", "/v1/whoami", "nonsense", 401, "invalidKey", 0},
		{"unknown", "/v1/whoami", "ck_live_" + strings.Repeat("a", 8) + "_" + strings.Repeat("b", 32), 401, "invalidKey", 0},
		{"revoked", "/v1/whoami", gone, 401, "keyRevoked", goneID},
		{"expired", "/v1/whoami", old, 401, "keyExpired", oldID},
		{"grace over", "/v1/whoami", rot, 401, "keyRevoked", rotID},
		{"address", "/v1/documents", fenced, 403, "ipNotAllowed", fencedID},
		{"scope", "/v1/documents", narrow, 403, "insufficientScope", narrowID},
		{"whoami needs no scope", "/v1/whoami", narrow, 200, "", narrowID},
	}
	for _, tc := range cases {
		before := 0
		if tc.key != 0 {
			before = ts.requestsOf(tc.key)
		}
		r := v1get(ts, tc.path, tc.bearer)
		if r.code != tc.status || tc.want != "" && code(r, t) != tc.want {
			t.Errorf("%s: %d %s, want %d %s", tc.name, r.code, r.body, tc.status, tc.want)
		}
		if tc.key != 0 {
			if got := ts.requestsOf(tc.key); got != before+1 {
				t.Errorf("%s: %d log rows, want %d", tc.name, got, before+1)
			}
			var status int
			var errCode string
			if err := ts.store.db.QueryRow(`SELECT status,error_code FROM api_requests WHERE key_id=? ORDER BY id DESC LIMIT 1`, tc.key).Scan(&status, &errCode); err != nil {
				t.Fatal(err)
			}
			if status != tc.status || errCode != tc.want {
				t.Errorf("%s: logged %d %q", tc.name, status, errCode)
			}
		}
	}
	// an unknown key logs nothing: no organisation is known
	n := ts.count("api_requests")
	v1get(ts, "/v1/whoami", "")
	if ts.count("api_requests") != n {
		t.Error("a call without a known key was logged")
	}
	// a suspended organisation
	if _, err := ts.store.db.Exec(`UPDATE tenants SET status='suspended' WHERE slug='nordlys'`); err != nil {
		t.Fatal(err)
	}
	if r := v1get(ts, "/v1/whoami", susp); r.code != 403 || code(r, t) != "tenantSuspended" {
		t.Errorf("suspended: %d %s", r.code, r.body)
	}
	// the session cookie opens nothing on /v1; a bearer opens nothing on /api
	if r := v1get(ts, "/v1/whoami", "", "Cookie", sessionCookie+"="+kari.cookie); r.code != 401 {
		t.Errorf("cookie on /v1: %d", r.code)
	}
	req := httptest.NewRequest("GET", "/api/tenants", nil)
	req.Header.Set("Authorization", "Bearer "+good)
	rec := httptest.NewRecorder()
	ts.srv.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Errorf("bearer on /api/tenants: %d", rec.Code)
	}
	// Norwegian message
	if r := v1get(ts, "/v1/whoami", "", "Accept-Language", "nb"); !strings.Contains(string(r.body), "mangler") {
		t.Errorf("no Norwegian: %s", r.body)
	}
}

// TestV1RequestLogged: a call shows up in the list and the detail, and marks the key used.
func TestV1RequestLogged(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	secret, id := newKey(t, ts, kari, "Logged", []string{"documents.read"}, nil)
	if r := v1get(ts, "/v1/documents", secret); r.code != 200 || len(r.obj(t)["items"].([]any)) != 3 {
		t.Fatalf("documents: %d %s", r.code, r.body)
	}
	if r := v1get(ts, "/v1/whoami", secret); r.code != 200 || !strings.Contains(string(r.body), "Logged") {
		t.Fatalf("whoami: %d %s", r.code, r.body)
	}
	if r := v1get(ts, "/v1/nothing", secret); r.code != 404 {
		t.Fatalf("unknown route: %d", r.code)
	}
	base := fmt.Sprintf("/api/tenants/%d/api-requests", ts.tenantID("nordlys"))
	list := kari.get(fmt.Sprintf("%s?key=%d", base, id))
	if list.code != 200 || len(list.items(t)) != 3 {
		t.Fatalf("list: %d %s", list.code, list.body)
	}
	newest := list.items(t)[0]
	if newest["status"].(float64) != 404 || !strings.HasPrefix(newest["id"].(string), "req_") || len(newest["id"].(string)) != 16 {
		t.Errorf("newest row: %v", newest)
	}
	if r := kari.get(base + "?statusClass=4xx&key=" + fmt.Sprint(id)); len(r.items(t)) != 1 {
		t.Errorf("4xx filter: %s", r.body)
	}
	if r := kari.get(base + "?statusClass=9xx"); r.code != 422 {
		t.Errorf("bad class: %d", r.code)
	}
	one := kari.get(base + "/" + newest["id"].(string))
	if one.code != 200 || one.obj(t)["explain"] != "notFound" {
		t.Errorf("detail: %d %s", one.code, one.body)
	}
	k := kari.get(keyPath(ts, fmt.Sprintf("/%d", id))).obj(t)
	days := k["requestsPerDay"].([]any)
	if len(days) != 7 || days[6].(map[string]any)["count"].(float64) != 3 || days[6].(map[string]any)["errors"].(float64) != 1 {
		t.Errorf("per day: %v", days)
	}
	var used string
	if err := ts.store.db.QueryRow(`SELECT COALESCE(last_used_at,'') FROM api_keys WHERE id=?`, id).Scan(&used); err != nil || used == "" {
		t.Errorf("last used: %q %v", used, err)
	}
	// the secret is not in the log
	if hits := ts.everyText(secret); len(hits) != 0 {
		t.Errorf("the secret is stored in %v", hits)
	}
	// the exact resolver
	if r := kari.get("/api/search?q=" + newest["id"].(string)); !strings.Contains(string(r.body), `"apiRequest"`) {
		t.Errorf("search: %s", r.body)
	}
}

// TestApiRequestsScoped: the log of another organisation is 404 for a member, and staff read any.
func TestApiRequestsScoped(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	other := ts.tenantID("big-org")
	if r := kari.get(fmt.Sprintf("/api/tenants/%d/api-requests", other)); r.code != 404 && r.code != 403 {
		t.Errorf("other organisation: %d", r.code)
	}
	if ts.count("api_requests") == 0 {
		t.Fatal("the seed has no requests")
	}
	var public string
	if err := ts.store.db.QueryRow(`SELECT public_id FROM api_requests WHERE tenant_id=? LIMIT 1`, other).Scan(&public); err != nil {
		t.Fatal(err)
	}
	if r := kari.get(fmt.Sprintf("/api/tenants/%d/api-requests/%s", ts.tenantID("nordlys"), public)); r.code != 404 {
		t.Errorf("a request of another organisation by id: %d", r.code)
	}
	list := kari.get(fmt.Sprintf("/api/tenants/%d/api-requests?pageSize=100", ts.tenantID("nordlys")))
	if list.code != 200 || len(list.items(t)) == 0 {
		t.Fatalf("own list: %d %s", list.code, list.body)
	}
	if r := ts.as("ingrid@fjordbase.example").get(fmt.Sprintf("/api/tenants/%d/api-requests", other)); r.code != 200 {
		t.Errorf("staff: %d", r.code)
	}
}

// TestRequestSweepAndKeyExpiring: the ticker keeps seven days and tells the owners once.
func TestRequestSweepAndKeyExpiring(t *testing.T) {
	ts := newTestServer(t)
	now := testNow.AddDate(0, 0, 30)
	if err := stepSweepRequests(ts.store.db, now, nil); err != nil {
		t.Fatal(err)
	}
	if n := ts.count("api_requests"); n != 0 {
		t.Errorf("%d rows older than seven days are left", n)
	}
	before := ts.count("klar_notifications")
	for i := 0; i < 2; i++ {
		if err := stepKeyExpiring(ts.store.db, testNow, nil); err != nil {
			t.Fatal(err)
		}
	}
	if got := ts.count("klar_notifications"); got <= before {
		t.Error("no key-expiring notification (Nordlys has a key that ends in 6 days)")
	}
	once := ts.count("klar_notifications")
	_ = stepKeyExpiring(ts.store.db, testNow, nil)
	if ts.count("klar_notifications") != once {
		t.Error("the same key was announced twice")
	}
}
