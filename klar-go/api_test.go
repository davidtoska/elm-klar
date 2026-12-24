package klar

import (
	"errors"
	"net/http"
	"testing"
	"time"
)

// An Anyone route reads the session when one comes and is anonymous otherwise: never a 401.
func TestAnyoneReadsTheSessionWhenPresent(t *testing.T) {
	h := newHarness(t)
	h.app.cfg.SessionHeader = true
	who := func(c *Ctx[*user]) (any, error) {
		name, may := "", c.Require("order.delete") == nil
		if c.User != nil {
			name = c.User.Name
		}
		return map[string]any{"name": name, "mayDelete": may, "token": c.SessionToken()}, nil
	}
	h.app.Route("GET /api/who", Anyone, who)
	h.app.Route("GET /api/open-who", Public, who)

	if a := h.call("GET", "/api/who", ""); a.status != 200 || a.json["name"] != "" || a.json["mayDelete"] != false {
		t.Fatalf("anonymous: %d %s", a.status, a.body)
	}
	h.signIn("ada@example.com")
	cookie := h.cookie
	if a := h.call("GET", "/api/who", ""); a.json["name"] != "Ada" || a.json["mayDelete"] != true || a.json["token"] != cookie.Value {
		t.Fatalf("by cookie: %d %s", a.status, a.body)
	}
	// Public still never reads it.
	if a := h.call("GET", "/api/open-who", ""); a.json["name"] != "" {
		t.Fatalf("a Public route read the session: %s", a.body)
	}
	h.cookie = nil
	if a := h.call("GET", "/api/who", "", "Authorization", "Token "+cookie.Value); a.json["name"] != "Ada" {
		t.Fatalf("by header: %d %s", a.status, a.body)
	}
	// A wrong token, even beside a good cookie, and an ended session: anonymous, not 401.
	h.cookie = cookie
	if a := h.call("GET", "/api/who", "", "Authorization", "Token wrong"); a.status != 200 || a.json["name"] != "" || a.json["token"] != "" {
		t.Fatalf("wrong token: %d %s", a.status, a.body)
	}
	h.now = h.now.Add(13 * time.Hour)
	if a := h.call("GET", "/api/who", ""); a.status != 200 || a.json["name"] != "" {
		t.Fatalf("ended session: %d %s", a.status, a.body)
	}
	if got := h.app.Routes(); got[len(got)-2].Permission != Anyone {
		t.Fatalf("routes: %+v", got[len(got)-2])
	}
}

// On an Anyone route a tenant that Config.Tenant refuses leaves the request anonymous.
func TestAnyoneWithTenant(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	app.Route("GET /api/who", Anyone, func(c *Ctx[*person]) (any, error) {
		name := ""
		if c.User != nil {
			name = c.User.Name
		}
		return map[string]any{"name": name, "tenant": c.Tenant()}, nil
	})
	h.signIn("kari@example.com")
	if a := h.call("GET", "/api/who", ""); a.json["name"] != "Kari" || a.json["tenant"] != float64(1) {
		t.Fatalf("member: %d %s", a.status, a.body)
	}
	app.DB().Exec(`UPDATE tenants SET status='closed' WHERE id=1`)
	if a := h.call("GET", "/api/who", ""); a.status != 200 || a.json["name"] != "" || a.json["tenant"] != float64(0) {
		t.Fatalf("closed tenant: %d %s", a.status, a.body)
	}
}

// A change anyone may call (a sign-up) is Anyone: without a session it runs without a key,
// in one transaction with its audit, signs the new user in, and is never replayed; every
// live session it ends gets auth.logout.
func TestAnyoneChange(t *testing.T) {
	h := newHarness(t)
	h.app.cfg.SessionHeader = true
	h.app.Route("POST /api/users", Anyone, func(c *Ctx[*user]) (any, error) {
		var in struct {
			Name string `json:"name"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		res, err := c.DB.Exec(`INSERT INTO users(email,name,role,password_hash) VALUES(?,?,'viewer','')`, in.Name+"@example.com", in.Name)
		if err != nil {
			return nil, err
		}
		if in.Name == "refused" {
			return nil, c.Invalid("name", "Taken.", "Opptatt.")
		}
		id, _ := res.LastInsertId()
		if err = c.SignIn(id); err != nil {
			return nil, err
		}
		c.Status = http.StatusCreated
		return map[string]any{"name": c.User.Name, "token": c.SessionToken()}, c.Audit("user.register", "user", id, in.Name+" registered", nil)
	})
	h.app.Route("POST /api/notes", Anyone, func(c *Ctx[*user]) (any, error) {
		if _, err := c.DB.Exec(`INSERT INTO orders(number,customer) VALUES('N','note')`); err != nil {
			return nil, err
		}
		return map[string]bool{"signedIn": c.User != nil}, nil
	})
	h.app.Route("DELETE /api/me/session", Anyone, func(c *Ctx[*user]) (any, error) { return nil, c.SignOut() })
	logouts := func(name string) int {
		return h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.logout' AND user_name=?`, name)
	}

	a := h.call("POST", "/api/users", `{"name":"Nina"}`)
	token, _ := a.json["token"].(string)
	if a.status != 201 || a.json["name"] != "Nina" || token == "" || h.cookie == nil || h.cookie.Value != token {
		t.Fatalf("register: %d %s", a.status, a.body)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='user.register' AND user_name='Nina'`); n != 1 {
		t.Fatalf("%d audit rows", n)
	}
	h.cookie = nil
	if a = h.call("GET", "/api/session", "", "Authorization", "Token "+token); a.json["name"] != "Nina" {
		t.Fatalf("new session: %d %s", a.status, a.body)
	}
	// Without a session a key sent anyway is not stored: the same request is a new change.
	for i := 0; i < 2; i++ {
		if a = h.call("POST", "/api/notes", `{}`, "Idempotency-Key", "k"); a.status != 200 || a.json["signedIn"] != false || a.header.Get("Idempotent-Replay") != "" {
			t.Fatalf("anonymous change %d: %d %s", i, a.status, a.body)
		}
	}
	if n := h.count(`SELECT count(*) FROM orders WHERE customer='note'`); n != 2 {
		t.Fatalf("%d rows from two anonymous changes", n)
	}
	if n := h.count(`SELECT count(*) FROM klar_idempotency`); n != 0 {
		t.Fatalf("%d stored answers", n)
	}
	// A refusal leaves nothing behind.
	h.call("POST", "/api/users", `{"name":"refused"}`).expect(t, 422, "validation")
	if n := h.count(`SELECT count(*) FROM users WHERE name='refused'`); n != 0 {
		t.Fatal("a refused change was kept")
	}
	// The origin and media checks still hold.
	h.call("POST", "/api/users", `{"name":"Eve"}`, "Origin", "http://evil.test").expect(t, 403, "forbidden")
	h.call("POST", "/api/users", `{"name":"Eve"}`, "Content-Type", "text/plain").expect(t, 415, "unsupportedMedia")
	// SignOut without any session ends nothing and does not fail.
	if a = h.call("DELETE", "/api/me/session", ""); a.status != 200 {
		t.Fatalf("anonymous sign-out: %d %s", a.status, a.body)
	}

	// With a cookie session the key is needed, and the change is replayed.
	h.signIn("ada@example.com")
	h.call("POST", "/api/notes", `{}`).expect(t, 400, "idempotencyKeyRequired")
	h.call("POST", "/api/notes", `{}`, "Idempotency-Key", "n1").expect(t, 200, "")
	if a = h.call("POST", "/api/notes", `{}`, "Idempotency-Key", "n1"); a.header.Get("Idempotent-Replay") != "true" || a.json["signedIn"] != true {
		t.Fatalf("signed-in Anyone change: %d %s", a.status, a.body)
	}
	// A sign-up while signed in ends Ada's session, with a trace.
	h.call("POST", "/api/users", `{"name":"Per"}`, "Idempotency-Key", "u1").expect(t, 201, "")
	if n := logouts("Ada"); n != 1 {
		t.Fatalf("%d auth.logout rows for Ada after a sign-up", n)
	}
	// A session the request carried but did not read (a wrong header beside it) still ends
	// with a trace.
	h.signIn("carl@example.com")
	if a = h.call("DELETE", "/api/me/session", "", "Authorization", "Token wrong"); a.status != 200 {
		t.Fatalf("sign-out: %d %s", a.status, a.body)
	}
	if n := logouts("Carl"); n != 1 {
		t.Fatalf("%d auth.logout rows for Carl", n)
	}
}

// Config.ErrorBody shapes every error answer of the API; the status stays the Problem's.
func TestErrorBody(t *testing.T) {
	h := newHarness(t)
	h.app.cfg.ErrorBody = func(_ *http.Request, p *Problem) any {
		errs := map[string][]string{"body": {p.Message}}
		if len(p.Fields) > 0 {
			errs = map[string][]string{}
			for field, message := range p.Fields {
				errs[field] = []string{message}
			}
		}
		p.Fields["mutated"] = "yes" // must not reach a kept Problem
		p.Status = 200              // nor change the status
		return map[string]any{"errors": errs}
	}
	kept := fail(409, "conflict", "Kept.")
	h.app.Route("GET /api/kept", Public, func(c *Ctx[*user]) (any, error) { return nil, kept })
	h.app.Route("GET /api/broken", Public, func(c *Ctx[*user]) (any, error) { return nil, errors.New("disk on fire") })

	body := func(a answer, status int) map[string]any {
		t.Helper()
		errs, ok := a.json["errors"].(map[string]any)
		if a.status != status || !ok || a.json["code"] != nil {
			t.Fatalf("got %d %s, want %d and an errors body", a.status, a.body, status)
		}
		return errs
	}
	h.signIn("ada@example.com")
	if errs := body(h.call("POST", "/api/orders", `{}`, "Idempotency-Key", "e1"), 422); len(errs) != 2 || errs["number"] == nil || errs["customer"] == nil {
		t.Fatalf("validation: %v", errs)
	}
	if errs := body(h.call("GET", "/api/nothing", ""), 404); errs["body"].([]any)[0] != "No such route." {
		t.Fatalf("no route: %v", errs)
	}
	body(h.call("GET", "/api/broken", ""), 500)
	body(h.call("GET", "/api/kept", ""), 409)
	body(h.call("GET", "/api/kept", ""), 409)
	if len(kept.Fields) != 0 {
		t.Fatalf("ErrorBody changed a kept Problem: %v", kept.Fields)
	}
	h.cookie = nil
	body(h.call("GET", "/api/orders", ""), 401)

	// Without ErrorBody the Problem itself is sent.
	h.app.cfg.ErrorBody = nil
	h.call("GET", "/api/kept", "").expect(t, 409, "conflict")
}

func TestPublicAndAnyoneRegistration(t *testing.T) {
	h := newHarness(t)
	noop := func(c *Ctx[*user]) (any, error) { return nil, nil }
	h.app.Route("PUT /api/any", Anyone, noop)
	for _, f := range []func(){
		func() { h.app.Route("PUT /api/open", Public, noop) },
		func() { h.app.Upload("POST /api/files", Anyone, 1<<20, noop) },
		func() { h.app.Route("GET /api/tenants/{tenant}/x", Anyone, noop) },
		func() { h.app.Route("PUT /api/tenants/{tenant}/x", Public, noop) },
	} {
		func() {
			defer func() {
				if recover() == nil {
					t.Fatal("no panic")
				}
			}()
			f()
		}()
	}
}

// A handler that streams its answer itself gets no second header or body after it returns.
func TestStreamedAnswerIsLeftAlone(t *testing.T) {
	h := newHarness(t)
	h.app.Route("GET /api/stream", Public, func(c *Ctx[*user]) (any, error) {
		c.W.Header().Set("Content-Type", "application/x-ndjson")
		c.W.WriteHeader(http.StatusAccepted)
		_, _ = c.W.Write([]byte("{\"n\":1}\n"))
		c.W.(http.Flusher).Flush()
		_, _ = c.W.Write([]byte("{\"n\":2}\n"))
		return map[string]int{"ignored": 1}, nil
	})
	a := h.call("GET", "/api/stream", "")
	if a.status != http.StatusAccepted || a.body != "{\"n\":1}\n{\"n\":2}\n" {
		t.Fatalf("stream: %d %q", a.status, a.body)
	}
}
