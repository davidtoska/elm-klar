package main

import (
	"fmt"
	"net/http"
	"net/url"
	"strings"
	"testing"
)

func TestRouteTableHasPermissions(t *testing.T) {
	s, _ := newTestServer(t, 50)
	seen := map[string]bool{}
	for _, rt := range s.routes {
		if rt.perm == "" || (rt.perm != publicRoute && !knownPermission(rt.perm)) {
			t.Fatalf("%s %s names no real permission: %q", rt.method, rt.pattern, rt.perm)
		}
		if seen[rt.method+rt.pattern] {
			t.Fatalf("%s %s is registered twice", rt.method, rt.pattern)
		}
		seen[rt.method+rt.pattern] = true
		if (rt.method == "GET") != (rt.kind == kindRead) {
			t.Fatalf("%s %s has kind %s", rt.method, rt.pattern, rt.kind)
		}
	}
	if len(s.routes) < 30 {
		t.Fatalf("only %d routes", len(s.routes))
	}
}

func knownPermission(key string) bool {
	for _, p := range permissionTable {
		if p.Key == key {
			return true
		}
	}
	return false
}

func TestEveryWriteNeedsItsPermission(t *testing.T) {
	s, ts := newTestServer(t, 100)
	byRole := map[string]*client{}
	for _, a := range demoAccounts {
		byRole[a.role] = signIn(t, ts.URL, a.email, a.password)
	}
	rows := func() [3]int {
		return [3]int{count(s.db, `SELECT COUNT(*) FROM audit`), count(s.db, `SELECT COUNT(*) FROM employees`), count(s.db, `SELECT COUNT(*) FROM leave_requests`)}
	}
	tested := 0
	for _, rt := range s.routes {
		if rt.kind == kindRead || rt.perm == publicRoute {
			continue
		}
		for role, c := range byRole {
			if can(role, rt.perm) {
				continue
			}
			before := rows()
			got := c.send(rt.method, pathFor(rt.pattern, 1), map[string]any{}, fmt.Sprintf("perm-%d", keyCounter.Add(1)))
			if got.status != 403 {
				t.Fatalf("%s %s as %s: %d, want 403", rt.method, rt.pattern, role, got.status)
			}
			if rows() != before {
				t.Fatalf("%s %s as %s wrote something", rt.method, rt.pattern, role)
			}
			tested++
		}
	}
	if tested < 10 {
		t.Fatalf("only %d role/route pairs were tried", tested)
	}
}

func TestEveryRouteIsHit(t *testing.T) {
	s, ts := newTestServer(t, 100)
	for _, rt := range s.routes {
		c := signIn(t, ts.URL, "hr@people.example", "hr-demo-2026")
		var body any
		key := ""
		if rt.kind != kindRead {
			body = map[string]any{}
			if !rt.noKey {
				key = fmt.Sprintf("hit-%d", keyCounter.Add(1))
			}
		}
		got := c.send(rt.method, pathFor(rt.pattern, 1), body, key)
		if got.status >= 500 {
			t.Fatalf("%s %s: %d %s", rt.method, rt.pattern, got.status, got.raw)
		}
		if got.status == 404 && got.body["message"] == "The endpoint was not found." {
			t.Fatalf("%s %s fell through to the unknown-endpoint answer", rt.method, rt.pattern)
		}
	}
}

func TestUnknownApiPathIsJson404(t *testing.T) {
	_, r := setup(t)
	for _, p := range []string{"/api/nothing", "/api/employees/1/nothing", "/api/"} {
		got := r.hr.get(p)
		if got.status != 404 || got.body["code"] != "notFound" || !strings.HasPrefix(got.header.Get("Content-Type"), "application/json") {
			t.Fatalf("%s: %d %s", p, got.status, got.raw)
		}
	}
	if got := (&client{t: t, base: r.hr.base}).get("/api/nothing"); got.status != 404 {
		t.Fatalf("unknown path, signed out: %d", got.status)
	}
}

var listPaths = []string{"/api/employees", "/api/leave-requests", "/api/audit", "/api/reviews", "/api/onboarding"}

func TestUnknownSortIs422(t *testing.T) {
	_, r := setup(t)
	for _, p := range listPaths {
		got := r.hr.get(p + "?sort=nope")
		if got.status != 422 || fieldOf(got, "sort") == "" {
			t.Fatalf("%s?sort=nope: %d %s", p, got.status, got.raw)
		}
		if got := r.hr.get(p + "?from=31-12-2026"); (p == "/api/leave-requests" || p == "/api/audit") && (got.status != 422 || fieldOf(got, "from") == "") {
			t.Fatalf("%s with a bad date: %d %s", p, got.status, got.raw)
		}
	}
	if got := r.hr.get("/api/employees?location=Atlantis"); got.status != 422 || fieldOf(got, "location") == "" {
		t.Fatalf("unknown location: %d", got.status)
	}
}

func TestListInjection(t *testing.T) {
	s, r := setup(t)
	users := count(s.db, `SELECT COUNT(*) FROM users`)
	for _, p := range listPaths {
		for _, bad := range []string{"sort=" + url.QueryEscape("id;DROP TABLE users"), "status=" + url.QueryEscape("a' OR '1'='1"), "dir=" + url.QueryEscape("asc;DELETE FROM users")} {
			if got := r.hr.get(p + "?" + bad); got.status != 422 && got.status != 200 {
				t.Fatalf("%s?%s: %d", p, bad, got.status)
			} else if got.status == 200 && int(got.body["total"].(float64)) != 0 && !strings.HasPrefix(bad, "status=") {
				t.Fatalf("%s?%s: answered rows", p, bad)
			}
		}
		got := r.hr.get(p + "?q=" + url.QueryEscape("%' OR 1=1 --"))
		if got.status != 200 || int(got.body["total"].(float64)) != 0 {
			t.Fatalf("%s with an injected q: %d total %v", p, got.status, got.body["total"])
		}
	}
	if count(s.db, `SELECT COUNT(*) FROM users`) != users {
		t.Fatal("a table lost rows")
	}
}

// TestMomentsAreUnixMillis walks every GET route as hr: a key named at or ending
// in At holds a number or null, never text.
func TestMomentsAreUnixMillis(t *testing.T) {
	s, r := setup(t)
	found := 0
	var walk func(path string, v any)
	walk = func(path string, v any) {
		switch x := v.(type) {
		case map[string]any:
			for k, child := range x {
				if k == "at" || strings.HasSuffix(k, "At") {
					if _, isNumber := child.(float64); !isNumber && child != nil {
						t.Fatalf("%s: %s is %T (%v), want a number of milliseconds or null", path, k, child, child)
					}
					if n, ok := child.(float64); ok {
						if n < 1e12 {
							t.Fatalf("%s: %s = %v is not Unix milliseconds", path, k, n)
						}
						found++
					}
				}
				walk(path+"."+k, child)
			}
		case []any:
			for _, child := range x {
				walk(path, child)
			}
		}
	}
	for _, rt := range s.routes {
		if rt.kind != kindRead || rt.perm == publicRoute {
			continue
		}
		got := r.hr.get(pathFor(rt.pattern, 1))
		if got.status == 200 {
			walk(rt.pattern, got.body)
		}
	}
	if found < 5 {
		t.Fatalf("only %d moments were seen: the walk proves little", found)
	}
}

var _ = http.StatusOK

func TestUnknownRoutesAndMethods(t *testing.T) {
	_, r := setup(t)
	if got := r.hr.get("/api/nothing"); got.status != 404 || got.body["code"] != "notFound" {
		t.Fatalf("unknown endpoint: %d %v", got.status, got.body)
	}
	if got := (&client{t: t, base: r.hr.base}).get("/api/employees"); got.status != 401 {
		t.Fatalf("anonymous list: %d", got.status)
	}
	if got := r.hr.send("POST", "/api/employees", nil, "k-nil-body"); got.status != 400 {
		t.Fatalf("empty body: %d", got.status)
	}
	raw, _ := http.NewRequest("POST", r.hr.base+"/api/employees", strings.NewReader(`{"firstName":"A","nope":1}`))
	raw.AddCookie(r.hr.cookie)
	raw.Header.Set("Content-Type", "application/json")
	raw.Header.Set(idempotencyHeader, "k-unknown-field")
	resp, _ := http.DefaultClient.Do(raw)
	resp.Body.Close()
	if resp.StatusCode != 400 {
		t.Fatalf("unknown field: %d", resp.StatusCode)
	}
}
