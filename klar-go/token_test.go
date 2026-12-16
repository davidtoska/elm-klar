package klar

import (
	"net/http"
	"strings"
	"testing"
	"time"
)

// A client that is not a browser (the RealWorld spec's) carries the session in the
// Authorization header; the package reads it there as from the cookie.
func TestSessionInTheAuthorizationHeader(t *testing.T) {
	h := newHarness(t)
	h.app.cfg.SessionHeader = true
	token := func(c *Ctx[*user]) (any, error) { return map[string]string{"token": c.SessionToken()}, nil }
	h.app.Route("GET /api/token", SignedIn, token)
	h.app.Route("GET /api/open-token", Public, token)
	// A sign-in of the application's own, without a password (RealWorld's demo login).
	h.app.Query("POST /api/users/login", Public, func(c *Ctx[*user]) (any, error) {
		var in struct {
			ID int64 `json:"id"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		if err := c.SignIn(in.ID); err != nil {
			return nil, err
		}
		return map[string]any{"name": c.User.Name, "token": c.SessionToken()}, nil
	})

	h.signIn("ada@example.com")
	cookie := h.cookie
	a := h.call("GET", "/api/token", "")
	a.expect(t, 200, "")
	if a.json["token"] != cookie.Value {
		t.Fatalf("SessionToken %v, cookie %s", a.json["token"], cookie.Value)
	}
	if a = h.call("GET", "/api/open-token", ""); a.json["token"] != "" {
		t.Fatalf("a Public route that did not sign in has the token %v", a.json["token"])
	}

	// Without the cookie: the header, with either scheme word, in any case.
	h.cookie = nil
	h.call("GET", "/api/session", "").expect(t, 401, "unauthenticated")
	for _, v := range []string{"Token " + cookie.Value, "Bearer " + cookie.Value, "bearer  " + cookie.Value} {
		if a = h.call("GET", "/api/session", "", "Authorization", v); a.status != 200 || a.json["name"] != "Ada" {
			t.Fatalf("%q: %d %s", v, a.status, a.body)
		}
	}
	h.call("GET", "/api/session", "", "Authorization", "Token wrong").expect(t, 401, "unauthenticated")
	h.call("GET", "/api/session", "", "Authorization", "Basic "+cookie.Value).expect(t, 401, "unauthenticated")
	h.call("GET", "/api/orders", "", "Authorization", "Token "+cookie.Value).expect(t, 200, "")
	h.call("GET", "/api/orders", "", "Authorization", "Token").expect(t, 401, "unauthenticated")

	// The header decides alone: a wrong token there is refused even beside a good cookie;
	// another scheme (Basic) is not the package's, and the cookie holds.
	h.cookie = cookie
	h.call("GET", "/api/session", "", "Authorization", "Token wrong").expect(t, 401, "unauthenticated")
	for _, v := range []string{"Token", "Bearer ", " token \t "} {
		h.call("GET", "/api/session", "", "Authorization", v).expect(t, 401, "unauthenticated")
	}
	h.call("GET", "/api/session", "", "Authorization", "Basic d3Jvbmc=").expect(t, 200, "")
	// A Public route does not read the session, so a wrong header there is no refusal.
	h.call("GET", "/api/open-token", "", "Authorization", "Token wrong").expect(t, 200, "")
	h.cookie = nil
	h.call("GET", "/api/session", "", "Authorization", "Token\t"+cookie.Value).expect(t, 200, "")

	// A change by header is a change as any other: permission, Idempotency-Key, audit. The
	// key may be left out (a RealWorld client sends none): one transaction and its audit, no replay.
	auth := "Token " + cookie.Value
	h.call("POST", "/api/orders", `{"number":"O-8","customer":"Ny"}`, "Authorization", auth).expect(t, 201, "")
	if a = h.call("POST", "/api/orders", `{"number":"O-8","customer":"Ny"}`, "Authorization", auth); a.status != 201 || a.header.Get("Idempotent-Replay") != "" {
		t.Fatalf("a change without a key was replayed: %d %s", a.status, a.body)
	}
	if n := h.count(`SELECT count(*) FROM orders WHERE number='O-8'`); n != 2 {
		t.Fatalf("%d orders O-8", n)
	}
	h.call("POST", "/api/orders", `{"number":"O-9","customer":"Ny"}`, "Authorization", auth, "Idempotency-Key", "t-1").expect(t, 201, "")
	if a = h.call("POST", "/api/orders", `{"number":"O-9","customer":"Ny"}`, "Authorization", auth, "Idempotency-Key", "t-1"); a.header.Get("Idempotent-Replay") != "true" {
		t.Fatalf("no replay: %d %s", a.status, a.body)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='request.write' AND user_name='Ada'`); n != 3 {
		t.Fatalf("%d audit rows for the changes", n)
	}
	// The cookie always needs the key.
	h.cookie = cookie
	h.call("POST", "/api/orders", `{"number":"O-7","customer":"Ny"}`).expect(t, 400, "idempotencyKeyRequired")
	h.cookie = nil
	h.call("POST", "/api/orders", `{"number":"O-9","customer":"Ny"}`, "Authorization", auth, "Idempotency-Key", "t-2", "Origin", "http://evil.test").expect(t, 403, "forbidden")

	// The application's own sign-in answers the new token, which then works by header, and
	// the session it was called with (the header's) has ended.
	a = h.call("POST", "/api/users/login", `{"id":2}`, "Authorization", auth)
	a.expect(t, 200, "")
	carl, _ := a.json["token"].(string)
	if a.json["name"] != "Carl" || carl == "" || carl == cookie.Value || h.cookie == nil || h.cookie.Value != carl {
		t.Fatalf("login answer %s, cookie %+v", a.body, h.cookie)
	}
	h.cookie = nil
	h.call("GET", "/api/session", "", "Authorization", auth).expect(t, 401, "unauthenticated")
	if a = h.call("GET", "/api/session", "", "Authorization", "Token "+carl); a.json["name"] != "Carl" {
		t.Fatalf("new token: %d %s", a.status, a.body)
	}

	// Signing out by header ends that session.
	if a = h.call("DELETE", "/api/session", "", "Authorization", "Token "+carl, "Idempotency-Key", "out-1"); a.status != http.StatusNoContent {
		t.Fatalf("sign out: %d %s", a.status, a.body)
	}
	h.call("GET", "/api/session", "", "Authorization", "Token "+carl).expect(t, 401, "unauthenticated")

	// The twelve hours hold for the header too.
	h.signIn("vera@example.com")
	vera := h.cookie.Value
	h.cookie = nil
	h.now = h.now.Add(13 * time.Hour)
	h.call("GET", "/api/session", "", "Authorization", "Token "+vera).expect(t, 401, "unauthenticated")
}

// The answer of POST /api/session holds no token unless Config.Session puts it there.
func TestSignInAnswerHasNoToken(t *testing.T) {
	h := newHarness(t)
	h.app.cfg.SessionHeader = true
	a := h.call("POST", "/api/session", `{"email":"ada@example.com","password":"secret"}`)
	a.expect(t, 200, "")
	if h.cookie == nil || strings.Contains(a.body, h.cookie.Value) {
		t.Fatalf("sign-in answer %s holds the token", a.body)
	}
}

// Signing out with a header and a cookie of two sessions ends both.
func TestSignOutEndsHeaderAndCookie(t *testing.T) {
	h := newHarness(t)
	h.app.cfg.SessionHeader = true
	h.signIn("ada@example.com")
	ada := h.cookie
	h.cookie = nil
	h.signIn("carl@example.com")
	carl := h.cookie
	if a := h.call("DELETE", "/api/session", "", "Authorization", "Token "+ada.Value, "Idempotency-Key", "out"); a.status != http.StatusNoContent {
		t.Fatalf("sign out: %d %s", a.status, a.body)
	}
	if n := h.count(`SELECT count(*) FROM klar_sessions`); n != 0 {
		t.Fatalf("%d sessions left", n)
	}
	h.cookie = carl
	h.call("GET", "/api/session", "").expect(t, 401, "unauthenticated")
	h.cookie = nil
	h.call("GET", "/api/session", "", "Authorization", "Token "+ada.Value).expect(t, 401, "unauthenticated")
}

// A change that answers SessionToken (RealWorld's PUT /api/user) never stores the token,
// and a replay answers the replaying session's token.
func TestStoredAnswerHoldsNoToken(t *testing.T) {
	h := newHarness(t)
	h.app.cfg.SessionHeader = true
	h.app.Route("PUT /api/me", SignedIn, func(c *Ctx[*user]) (any, error) {
		return map[string]any{"user": map[string]string{"name": c.User.Name, "token": c.SessionToken()}}, nil
	})
	h.signIn("ada@example.com")
	first := h.cookie.Value
	h.cookie = nil
	h.signIn("ada@example.com")
	second := h.cookie.Value
	h.cookie = nil

	tokenOf := func(a answer) any { return a.json["user"].(map[string]any)["token"] }
	a := h.call("PUT", "/api/me", `{}`, "Authorization", "Token "+first, "Idempotency-Key", "me-1")
	if a.status != 200 || tokenOf(a) != first {
		t.Fatalf("first: %d %s", a.status, a.body)
	}
	for _, tok := range []string{first, second} {
		if n := h.count(`SELECT count(*) FROM klar_idempotency WHERE instr(body, ?) > 0`, tok); n != 0 {
			t.Fatal("a stored answer holds a session token")
		}
	}
	a = h.call("PUT", "/api/me", `{}`, "Authorization", "Token "+second, "Idempotency-Key", "me-1")
	if a.header.Get("Idempotent-Replay") != "true" || tokenOf(a) != second {
		t.Fatalf("replay: %d %s", a.status, a.body)
	}
}

// A tenant route reached by header: the tenant rules hold as with the cookie.
func TestTenantByHeader(t *testing.T) {
	h := newTenantHarness(t)
	h.other.(*App[*person]).cfg.SessionHeader = true
	h.signIn("kari@example.com")
	auth := "Token " + h.cookie.Value
	h.cookie = nil
	a := h.call("GET", "/api/tenants/1/things", "", "Authorization", auth)
	if got := items(t, a); len(got) != 2 {
		t.Fatalf("Kari's tenant by header: %v", got)
	}
	h.call("GET", "/api/tenants/2/things", "", "Authorization", auth).expect(t, 404, "notFound")
}

// Without Config.SessionHeader (the default) the cookie is the only credential: an
// Authorization header is ignored, for good or ill, and sign-out ends only the cookie's.
func TestCookieOnlyByDefault(t *testing.T) {
	h := newHarness(t)
	h.signIn("ada@example.com")
	ada := h.cookie
	h.cookie = nil
	h.call("GET", "/api/session", "", "Authorization", "Token "+ada.Value).expect(t, 401, "unauthenticated")
	h.call("GET", "/api/session", "", "Authorization", "Bearer "+ada.Value).expect(t, 401, "unauthenticated")
	h.signIn("carl@example.com")
	carl := h.cookie
	if a := h.call("GET", "/api/session", "", "Authorization", "Token wrong"); a.status != 200 || a.json["name"] != "Carl" {
		t.Fatalf("a wrong header beside the cookie: %d %s", a.status, a.body)
	}
	if a := h.call("DELETE", "/api/session", "", "Authorization", "Token "+ada.Value, "Idempotency-Key", "out"); a.status != http.StatusNoContent {
		t.Fatalf("sign out: %d %s", a.status, a.body)
	}
	h.cookie = carl
	h.call("GET", "/api/session", "").expect(t, 401, "unauthenticated")
	h.cookie = ada
	h.call("GET", "/api/session", "").expect(t, 200, "")
}
