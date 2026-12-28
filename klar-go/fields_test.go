package klar

import (
	"database/sql"
	"errors"
	"net/http"
	"strings"
	"testing"
)

// An application's own sign-out route ends the request's session only.
func TestCtxSignOut(t *testing.T) {
	h := newHarness(t)
	h.app.Route("DELETE /api/v1/session", SignedIn, func(c *Ctx[*user]) (any, error) {
		return map[string]bool{"signedOut": true}, c.SignOut()
	})
	h.app.Route("GET /api/v1/out", SignedIn, func(c *Ctx[*user]) (any, error) {
		return nil, c.SignOut()
	})
	h.signIn("ada@example.com")
	other := h.cookie
	h.cookie = nil
	h.signIn("ada@example.com")
	mine := h.cookie

	// On a GET it is a mistake of the program, and the session goes on.
	h.call("GET", "/api/v1/out", "").expect(t, 500, "internal")
	h.call("GET", "/api/session", "").expect(t, 200, "")

	a := h.call("DELETE", "/api/v1/session", "", "Idempotency-Key", "out-1")
	if a.status != 200 || a.json["signedOut"] != true || h.cookie != nil {
		t.Fatalf("sign out: %d %s, cookie %+v", a.status, a.body, h.cookie)
	}
	h.cookie = mine
	h.call("GET", "/api/session", "").expect(t, 401, "unauthenticated")
	// The replay finds its session ended.
	h.call("DELETE", "/api/v1/session", "", "Idempotency-Key", "out-1").expect(t, 401, "unauthenticated")
	h.cookie = other
	h.call("GET", "/api/session", "").expect(t, 200, "")
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.logout' AND user_name='Ada'`); n != 1 {
		t.Fatalf("%d sign-out rows", n)
	}
}

// A sign-out whose answer was lost, a new sign-in in the same tab, and a sign-out again: the
// client sends the same key, and the replayed "signed out" ends the new session too.
func TestReplayedSignOutEndsTheNewSession(t *testing.T) {
	h := newHarness(t)
	runs := 0
	h.app.Route("DELETE /api/v1/session", SignedIn, func(c *Ctx[*user]) (any, error) {
		runs++
		return map[string]bool{"signedOut": true}, c.SignOut()
	})
	for path, want := range map[string]answer{
		"/api/session":    {status: 204},
		"/api/v1/session": {status: 200, body: `{"signedOut":true}`},
	} {
		h.signIn("ada@example.com")
		other := h.cookie // a session elsewhere goes on
		h.cookie = nil
		for i := 1; i <= 3; i++ {
			h.signIn("ada@example.com")
			mine := h.cookie
			a := h.call("DELETE", path, "", "Idempotency-Key", "out"+path)
			if a.status != want.status || strings.TrimSpace(a.body) != want.body || h.cookie != nil {
				t.Fatalf("%s, sign-out %d: %d %q, cookie %+v", path, i, a.status, a.body, h.cookie)
			}
			if replayed := a.header.Get("Idempotent-Replay") == "true"; replayed != (i > 1) {
				t.Fatalf("%s, sign-out %d: replayed is %v", path, i, replayed)
			}
			h.cookie = mine
			h.call("GET", "/api/session", "").expect(t, 401, "unauthenticated")
			h.cookie = nil
		}
		h.cookie = other
		h.call("GET", "/api/session", "").expect(t, 200, "")
		h.cookie = nil
	}
	if runs != 1 {
		t.Fatalf("the handler ran %d times", runs)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.logout' AND user_name='Ada'`); n != 6 {
		t.Fatalf("%d sign-out rows", n)
	}
}

// The same in another tenant than the first sign-out, and by a route whose answer is not
// kept: whatever the repeat is answered, the session it came with is over. A key of anything
// else is still refused in another tenant.
func TestReplayedSignOutInAnotherTenantAndWithNoReplay(t *testing.T) {
	h := newHarness(t)
	tenant := int64(5)
	h.reopen(func(cfg *Config[*user]) {
		cfg.Tenant = func(c *Ctx[*user], _ int64) (int64, *user, error) { return tenant, c.User, nil }
	})
	h.app.Route("DELETE /api/v1/session", SignedIn, func(c *Ctx[*user]) (any, error) { return nil, c.SignOut() })
	h.app.Route("POST /api/out", SignedIn, func(c *Ctx[*user]) (any, error) {
		c.NoReplay()
		return nil, c.SignOut()
	})
	h.app.Route("POST /api/touch", SignedIn, func(c *Ctx[*user]) (any, error) { return nil, nil })
	for _, out := range []struct {
		method, path  string
		first, repeat int
		code          string
	}{
		{"DELETE", "/api/session", 204, 204, ""},
		{"DELETE", "/api/v1/session", 200, 200, ""},
		{"POST", "/api/out", 200, 409, "alreadyDone"},
	} {
		tenant = 5
		h.signIn("ada@example.com")
		h.call(out.method, out.path, "", "Idempotency-Key", "out"+out.path).expect(t, out.first, "")
		tenant = 6
		h.signIn("ada@example.com")
		mine := h.cookie
		h.call(out.method, out.path, "", "Idempotency-Key", "out"+out.path).expect(t, out.repeat, out.code)
		if h.cookie != nil {
			t.Fatalf("%s: the cookie is still there", out.path)
		}
		h.cookie = mine
		h.call("GET", "/api/session", "").expect(t, 401, "unauthenticated")
		h.cookie = nil
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.logout' AND tenant_id=6`); n != 3 {
		t.Fatalf("%d sign-out rows of the repeats", n)
	}

	// The key of a sign-out, sent with something else, ends nothing.
	h.signIn("ada@example.com")
	h.call("POST", "/api/touch", "", "Idempotency-Key", "out/api/session").expect(t, 422, "idempotencyKeyReused")
	h.call("POST", "/api/touch", "", "Idempotency-Key", "touch").expect(t, 200, "")
	tenant = 5
	h.call("POST", "/api/touch", "", "Idempotency-Key", "touch").expect(t, 422, "idempotencyKeyReused")
	h.call("GET", "/api/session", "").expect(t, 200, "")
}

// fieldNames is the sorted names of a 422's fields.
func fieldNames(a answer) string {
	fields, _ := a.json["fields"].(map[string]any)
	var names []string
	for _, name := range []string{"customer", "dir", "from", "level", "number", "page", "pageSize", "sort", "status", "to"} {
		if _, ok := fields[name]; ok {
			names = append(names, name)
		}
	}
	return strings.Join(names, " ")
}

// A 422 names every query parameter that did not read, not only the first.
func TestEveryFieldInOne422(t *testing.T) {
	h := newHarness(t)
	h.app.Route("GET /api/report", SignedIn, func(c *Ctx[*user]) (any, error) {
		_, err1 := c.Values("level", "info", "warn")
		_, err2 := c.Date("from")
		_, err3 := c.Date("to")
		if err := errors.Join(err1, err2, err3); err != nil {
			return nil, err
		}
		return map[string]bool{"ok": true}, nil
	})
	h.app.Route("GET /api/loose", SignedIn, func(c *Ctx[*user]) (any, error) {
		l := List{Columns: "id,number,customer,status", From: "orders", Sorts: map[string]string{"number": "number"}, Sort: "number", Key: "id"}
		status, _ := c.Values("status", "open", "closed")
		In(&l, "status", status)
		return c.Page(&l, scanOrder)
	})
	h.app.Route("POST /api/checked", SignedIn, func(c *Ctx[*user]) (any, error) {
		_, err := c.Date("from")
		f := c.Fields()
		f.Add("number", "Enter a number.", "Skriv inn et nummer.")
		f.Add("from", "Own text.", "Egen tekst.")
		if err := errors.Join(f.Err(), err); err != nil {
			return nil, err
		}
		return nil, nil
	})
	h.signIn("carl@example.com")

	a := h.call("GET", "/api/report?level=info,loud&from=2026-13-01&to=tomorrow", "")
	a.expect(t, 422, "validation")
	if got := fieldNames(a); got != "from level to" {
		t.Fatalf("fields %q: %s", got, a.body)
	}
	h.call("GET", "/api/report?level=warn&from=2026-12-01", "").expect(t, 200, "")

	a = h.call("GET", "/api/loose?status=lost&sort=id&dir=up&page=0&pageSize=999", "")
	a.expect(t, 422, "validation")
	if got := fieldNames(a); got != "dir page pageSize sort status" {
		t.Fatalf("fields %q: %s", got, a.body)
	}

	// A change: the body's fields and the parameters in one answer; the handler's own
	// text for a field wins, as the first error joined.
	a = h.call("POST", "/api/checked?from=x", "{}", "Idempotency-Key", "c-1")
	a.expect(t, 422, "validation")
	fields := a.json["fields"].(map[string]any)
	if got := fieldNames(a); got != "from number" || fields["from"] != "Own text." {
		t.Fatalf("fields %q: %s", got, a.body)
	}
}

// A list's own page sizes, and its WHERE reused for a summary.
func TestListPageSizeAndFilter(t *testing.T) {
	h := newHarness(t)
	h.app.DB().Exec(`UPDATE orders SET status='closed' WHERE id IN (1,2)`)
	list := func(c *Ctx[*user]) List {
		l := List{Columns: "id,number,customer,status", From: "orders", Sorts: map[string]string{"number": "number"}, Sort: "number", Key: "id", PageSize: 2, MaxPageSize: 3}
		l.Search(c.Param("q"), "number", "customer")
		return l
	}
	h.app.Route("GET /api/small", SignedIn, func(c *Ctx[*user]) (any, error) {
		l := list(c)
		return c.Page(&l, scanOrder)
	})
	h.app.Route("GET /api/small/summary", SignedIn, func(c *Ctx[*user]) (any, error) {
		l := list(c)
		c.Values("status", "open", "closed") // an error not returned still refuses Filter
		cond, args, err := c.Filter(&l)
		if err != nil {
			return nil, err
		}
		rows, err := c.DB.Query("SELECT status, count(*) FROM "+l.From+cond+" GROUP BY status", args...)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		out := map[string]int{}
		for rows.Next() {
			var s string
			var n int
			if err := rows.Scan(&s, &n); err != nil {
				return nil, err
			}
			out[s] = n
		}
		return out, rows.Err()
	})
	h.app.Route("GET /api/wrong", SignedIn, func(c *Ctx[*user]) (any, error) {
		l := List{Columns: "id", From: "orders", Key: "id", PageSize: 300}
		return c.Page(&l, scanOrder)
	})
	h.app.Route("GET /api/capped", SignedIn, func(c *Ctx[*user]) (any, error) {
		l := List{Columns: "id,number,customer,status", From: "orders", Key: "id", MaxPageSize: 3}
		return c.Page(&l, scanOrder)
	})
	h.signIn("carl@example.com")

	a := h.call("GET", "/api/small", "")
	if a.status != 200 || a.json["pageSize"] != 2.0 || len(a.json["items"].([]any)) != 2 {
		t.Fatalf("default page size: %d %s", a.status, a.body)
	}
	h.call("GET", "/api/small?pageSize=3", "").expect(t, 200, "")
	a = h.call("GET", "/api/small?pageSize=4", "")
	a.expect(t, 422, "validation")
	if !strings.Contains(a.body, "1 to 3") {
		t.Fatalf("the maximum is named: %s", a.body)
	}
	h.call("GET", "/api/wrong", "").expect(t, 500, "internal")
	// A maximum below 25 alone is also the page size.
	if a = h.call("GET", "/api/capped", ""); a.status != 200 || a.json["pageSize"] != 3.0 {
		t.Fatalf("a maximum alone: %d %s", a.status, a.body)
	}
	h.call("GET", "/api/small/summary?status=lost", "").expect(t, 422, "validation")

	// The summary sees the rows the list sees: "O-" matches every order, "Nordlys" one.
	if a = h.call("GET", "/api/small/summary?q=O-", ""); a.json["open"] != 3.0 || a.json["closed"] != 2.0 {
		t.Fatalf("summary: %s", a.body)
	}
	if a = h.call("GET", "/api/small/summary?q=Nordlys&sort=whatever", ""); a.status != http.StatusOK || a.json["closed"] != 1.0 || a.json["open"] != nil {
		t.Fatalf("summary of a search: %s", a.body)
	}
}

// Filter keeps the request's tenant, with the values of From, the conditions and the tenant
// in that order.
func TestFilterInATenant(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	app.Route("GET /api/thing-names", "thing.read", func(c *Ctx[*person]) (any, error) {
		l := List{Columns: "t.name", From: "(SELECT * FROM things WHERE name <> ?) t", FromArgs: []any{"a"}, Tenant: "t.tenant_id", Key: "t.id"}
		l.Where("t.name >= ?", "b")
		cond, args, err := c.Filter(&l)
		if err != nil {
			return nil, err
		}
		rows, err := c.DB.Query("SELECT group_concat(t.name, ' ') FROM "+l.From+cond, args...)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		var names sql.NullString
		for rows.Next() {
			if err := rows.Scan(&names); err != nil {
				return nil, err
			}
		}
		return names.String, rows.Err()
	})
	for _, c := range []struct{ email, want string }{{"kari@example.com", "\"b\""}, {"vera@example.com", "\"c\""}} {
		h.cookie = nil
		h.signIn(c.email)
		if a := h.call("GET", "/api/thing-names", ""); a.status != 200 || strings.TrimSpace(a.body) != c.want {
			t.Fatalf("%s: %d %s, want %s", c.email, a.status, a.body, c.want)
		}
	}
}
