package klar

import (
	"database/sql"
	"net/http"
	"net/netip"
	"path/filepath"
	"testing"
	"time"
)

// rules is a test policy in the shape of Console's: a lifetime, an idle limit, an address
// allow-list and a second factor, each off when zero.
type rules struct {
	lifetime, idle time.Duration
	address        string // the only address allowed; "" allows every one
	refuse         string // a user who may not sign in (a Problem)
	code           bool   // a second factor is due until confirmed
}

// openWithoutCode lists the routes that stay open while the code is due.
var openWithoutCode = map[string]bool{"POST /api/session": true, "GET /api/session": true, "POST /api/code": true, "POST /api/switch": true}

func newPolicyHarness(t *testing.T, r *rules) *harness {
	h := newHarness(t)
	h.app.cfg.SessionPolicy = func(c *Ctx[*user]) error {
		s, now := c.Session(), c.Now()
		switch {
		case r.lifetime > 0 && now.Sub(s.Started) >= r.lifetime, r.idle > 0 && now.Sub(s.LastSeen) >= r.idle:
			return sql.ErrNoRows
		case r.address != "" && s.Address != r.address:
			return c.Fail(403, "addressNotAllowed", "Not from here.", "Ikke herfra.")
		case r.refuse != "" && c.User.Name == r.refuse:
			return c.Fail(403, "refused", "Not you.", "Ikke deg.")
		case r.code && s.SecondFactor.IsZero() && !openWithoutCode[c.R.Pattern]:
			return c.Fail(403, "secondFactor", "Enter your code.", "Skriv inn koden.")
		}
		return nil
	}
	h.app.Route("POST /api/code", SignedIn, func(c *Ctx[*user]) (any, error) {
		return nil, c.ConfirmSecondFactor()
	})
	h.app.Route("GET /api/me", SignedIn, func(c *Ctx[*user]) (any, error) {
		s := c.Session()
		return map[string]any{"started": stamp(s.Started), "seen": stamp(s.LastSeen), "address": s.Address, "code": !s.SecondFactor.IsZero()}, nil
	})
	return h
}

func TestSessionPolicyDefaultUnchanged(t *testing.T) {
	h := newHarness(t)
	h.signIn("ada@example.com")
	start := h.now
	h.now = start.Add(11*time.Hour + 59*time.Minute)
	h.call("GET", "/api/orders", "").expect(t, 200, "")
	// Without a policy nothing is noted per request: last_seen_at stays at the sign-in.
	if n := h.count(`SELECT count(*) FROM klar_sessions WHERE last_seen_at=?`, stamp(start)); n != 1 {
		t.Fatal("last_seen_at moved without a policy", n)
	}
	h.now = start.Add(12 * time.Hour)
	h.call("GET", "/api/orders", "").expect(t, 401, "unauthenticated")
}

func TestSessionPolicyLifetime(t *testing.T) {
	h := newPolicyHarness(t, &rules{lifetime: 2 * time.Hour})
	h.signIn("ada@example.com")
	start := h.now
	h.now = start.Add(2*time.Hour - time.Second)
	h.call("GET", "/api/orders", "").expect(t, 200, "")
	h.now = start.Add(2 * time.Hour)
	a := h.call("GET", "/api/orders", "")
	a.expect(t, 401, "unauthenticated")
	if h.cookie != nil {
		t.Fatal("the cookie of an ended session is not cleared")
	}
	if n := h.count(`SELECT count(*) FROM klar_sessions`); n != 0 {
		t.Fatal("the ended session is not deleted", n)
	}
}

func TestSessionPolicyIdle(t *testing.T) {
	h := newPolicyHarness(t, &rules{idle: 30 * time.Minute})
	h.signIn("ada@example.com")
	start := h.now
	h.now = start.Add(20 * time.Minute)
	h.call("GET", "/api/orders", "").expect(t, 200, "")
	h.now = start.Add(45 * time.Minute) // 25 minutes after the last use
	a := h.call("GET", "/api/me", "")
	a.expect(t, 200, "")
	if a.json["seen"] != stamp(start.Add(20*time.Minute)) || a.json["started"] != stamp(start) {
		t.Fatal("Session is wrong:", a.body)
	}
	h.now = start.Add(75 * time.Minute) // 30 minutes idle
	h.call("GET", "/api/orders", "").expect(t, 401, "unauthenticated")
}

func TestSessionPolicyAddress(t *testing.T) {
	r := &rules{address: "203.0.113.7"}
	h := newPolicyHarness(t, r)
	// A sign-in from another address is refused and makes no session.
	h.call("POST", "/api/session", `{"email":"ada@example.com","password":"secret"}`).expect(t, 403, "addressNotAllowed")
	if n := h.count(`SELECT count(*) FROM klar_sessions`); n != 0 || h.cookie != nil {
		t.Fatal("a refused sign-in made a session", n)
	}
	h.addr = "203.0.113.7:5000"
	h.signIn("ada@example.com")
	if n := h.count(`SELECT count(*) FROM klar_sessions WHERE address='203.0.113.7'`); n != 1 {
		t.Fatal("the address is not stored", n)
	}
	h.call("GET", "/api/orders", "").expect(t, 200, "")
	h.addr = "198.51.100.1:5000"
	h.call("GET", "/api/orders", "").expect(t, 403, "addressNotAllowed")
	h.call("GET", "/api/session", "").expect(t, 403, "addressNotAllowed")
	if n := h.count(`SELECT count(*) FROM klar_sessions`); n != 1 || h.cookie == nil {
		t.Fatal("a refused address ended the session", n)
	}
	// Signing out always works.
	if a := h.call("DELETE", "/api/session", "", "Idempotency-Key", "out"); a.status != 204 {
		t.Fatal("sign-out refused:", a.status, a.body)
	}
	if n := h.count(`SELECT count(*) FROM klar_sessions`); n != 0 {
		t.Fatal("sign-out left the session", n)
	}
}

func TestSessionPolicySecondFactor(t *testing.T) {
	h := newPolicyHarness(t, &rules{code: true})
	h.signIn("ada@example.com") // the sign-in route is open while the code is due
	h.call("GET", "/api/orders", "").expect(t, 403, "secondFactor")
	h.call("GET", "/api/session", "").expect(t, 200, "")
	// Only the open routes answer until the code is confirmed.
	h.call("GET", "/api/me", "").expect(t, 403, "secondFactor")
	h.now = h.now.Add(time.Minute)
	if a := h.call("POST", "/api/code", "{}", "Idempotency-Key", "c1"); a.status != 200 {
		t.Fatal("confirm:", a.status, a.body)
	}
	a := h.call("GET", "/api/me", "")
	a.expect(t, 200, "")
	if a.json["code"] != true {
		t.Fatal("SecondFactor is not set:", a.body)
	}
	h.call("GET", "/api/orders", "").expect(t, 200, "")
	// A new session (another sign-in) needs its own code.
	h.signIn("carl@example.com")
	h.call("GET", "/api/orders", "").expect(t, 403, "secondFactor")
	// SignIn on a route of the application gives a new session with the code due.
	h.call("POST", "/api/code", "{}", "Idempotency-Key", "c2").expect(t, 200, "")
	if a := h.call("POST", "/api/switch", `{"id":1}`); a.status != 200 {
		t.Fatal("switch:", a.status, a.body)
	}
	h.call("GET", "/api/orders", "").expect(t, 403, "secondFactor")
}

func TestSessionPolicyAnyoneRouteIsAnonymous(t *testing.T) {
	r := &rules{lifetime: time.Hour}
	h := newPolicyHarness(t, r)
	h.app.Route("GET /api/who", Anyone, func(c *Ctx[*user]) (any, error) {
		name := ""
		if c.User != nil {
			name = c.User.Name
		}
		return map[string]any{"name": name, "started": !c.Session().Started.IsZero()}, nil
	})
	h.signIn("ada@example.com")
	if a := h.call("GET", "/api/who", ""); a.json["name"] != "Ada" || a.json["started"] != true {
		t.Fatal(a.body)
	}
	h.now = h.now.Add(time.Hour)
	if a := h.call("GET", "/api/who", ""); a.status != http.StatusOK || a.json["name"] != "" || a.json["started"] != false {
		t.Fatal(a.body)
	}
}

func TestSessionColumnsAddedToAnOldDatabase(t *testing.T) {
	path := filepath.Join(t.TempDir(), "old.sqlite")
	db, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = db.Exec(`CREATE TABLE klar_sessions(
  token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL, created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
INSERT INTO klar_sessions VALUES(?, 7, '2026-12-15T08:00:00Z', '2026-12-15T20:00:00Z');`, hashToken("old")); err != nil {
		t.Fatal(err)
	}
	db.Close()
	now := time.Date(2026, 12, 15, 9, 0, 0, 0, time.UTC)
	for i := 0; i < 2; i++ { // the second Open finds the columns and leaves them
		var seen Session
		app, err := Open(Config[*user]{
			Name: "m", Database: path, Now: func() time.Time { return now },
			LoadUser:      func(DB, int64) (*user, error) { return &user{ID: 7, Name: "Old", Role: "admin"}, nil },
			Credentials:   func(DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
			Session:       func(*Ctx[*user]) (any, error) { return map[string]int{"ok": 1}, nil },
			SessionPolicy: func(c *Ctx[*user]) error { seen = c.Session(); return nil },
		})
		if err != nil {
			t.Fatal(err)
		}
		h := &harness{t: t, other: app, cookie: &http.Cookie{Name: "m_session", Value: "old"}}
		h.call("GET", "/api/session", "").expect(t, 200, "")
		started := time.Date(2026, 12, 15, 8, 0, 0, 0, time.UTC)
		if !seen.Started.Equal(started) || (i == 0 && !seen.LastSeen.Equal(started)) || !seen.SecondFactor.IsZero() {
			t.Fatalf("open %d: the old row reads as %+v", i, seen)
		}
		app.Close()
	}
}

// An allow-list as an application writes it, with net/netip on Session.Address.
func TestSessionPolicyAddressAllowList(t *testing.T) {
	h := newHarness(t)
	allowed := netip.MustParsePrefix("203.0.113.0/24")
	h.app.cfg.SessionPolicy = func(c *Ctx[*user]) error {
		a, err := netip.ParseAddr(c.Session().Address)
		if err != nil || !allowed.Contains(a) {
			return c.Fail(403, "addressNotAllowed", "Not from here.", "Ikke herfra.")
		}
		return nil
	}
	h.app.Route("GET /api/me", SignedIn, func(c *Ctx[*user]) (any, error) {
		return map[string]any{"address": c.Session().Address}, nil
	})
	h.addr = "203.0.113.7:5000"
	h.signIn("ada@example.com")
	if a := h.call("GET", "/api/me", ""); a.json["address"] != "203.0.113.7" {
		t.Fatal("Address is not this request's host:", a.body)
	}
	h.addr = "203.0.113.9:6000"
	if a := h.call("GET", "/api/me", ""); a.json["address"] != "203.0.113.9" {
		t.Fatal("Address is not this request's host:", a.body)
	}
	h.addr = "[2001:db8::1]:443"
	h.call("GET", "/api/me", "").expect(t, 403, "addressNotAllowed")
	// Inside the minute nothing more is written, however the address alternates.
	if n := h.count(`SELECT count(*) FROM klar_sessions WHERE address='203.0.113.7'`); n != 1 {
		t.Fatal("the address was written again inside the minute", n)
	}
	h.now = h.now.Add(time.Minute)
	h.addr = "203.0.113.9:6000"
	h.call("GET", "/api/me", "").expect(t, 200, "")
	if n := h.count(`SELECT count(*) FROM klar_sessions WHERE address='203.0.113.9' AND last_seen_at=?`, stamp(h.now)); n != 1 {
		t.Fatal("the use a minute later was not noted", n)
	}
}

func TestSessionPolicyProblemAtSignInIsAFailure(t *testing.T) {
	h := newPolicyHarness(t, &rules{address: "203.0.113.7"})
	for i := 0; i < 5; i++ {
		h.call("POST", "/api/session", `{"email":"ada@example.com","password":"secret"}`).expect(t, 403, "addressNotAllowed")
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.failed' AND json_extract(detail,'$.code')='addressNotAllowed'`); n != 5 {
		t.Fatal("auth.failed rows:", n)
	}
	h.addr = "203.0.113.7:5000"
	h.call("POST", "/api/session", `{"email":"ada@example.com","password":"secret"}`).expect(t, 429, "tooManyAttempts")
}

func TestSessionPolicyRefusedSignInKeepsTheOldSession(t *testing.T) {
	h := newPolicyHarness(t, &rules{refuse: "Vera"})
	h.signIn("ada@example.com")
	h.call("POST", "/api/switch", `{"id":3}`).expect(t, 403, "refused")
	if a := h.call("GET", "/api/me", ""); a.status != 200 || h.count(`SELECT count(*) FROM klar_sessions`) != 1 {
		t.Fatal("the refused switch ended the session:", a.status, a.body)
	}
	if a := h.call("GET", "/api/session", ""); a.json["name"] != "Ada" {
		t.Fatal(a.body)
	}
}

func TestConfirmSecondFactorOnlyInAChange(t *testing.T) {
	h := newPolicyHarness(t, &rules{code: true})
	h.app.Route("GET /api/code", SignedIn, func(c *Ctx[*user]) (any, error) { return nil, c.ConfirmSecondFactor() })
	h.app.Route("POST /api/code-refused", SignedIn, func(c *Ctx[*user]) (any, error) {
		if err := c.ConfirmSecondFactor(); err != nil {
			return nil, err
		}
		return nil, c.Fail(422, "wrongCode", "Wrong code.", "Feil kode.")
	})
	openWithoutCode["GET /api/code"], openWithoutCode["POST /api/code-refused"] = true, true
	defer delete(openWithoutCode, "GET /api/code")
	defer delete(openWithoutCode, "POST /api/code-refused")
	h.signIn("ada@example.com")
	h.call("GET", "/api/code", "").expect(t, 500, "internal")
	h.call("POST", "/api/code-refused", "{}", "Idempotency-Key", "r1").expect(t, 422, "wrongCode")
	if n := h.count(`SELECT count(*) FROM klar_sessions WHERE second_factor_at IS NOT NULL`); n != 0 {
		t.Fatal("a refused change confirmed the second factor")
	}
	h.call("GET", "/api/orders", "").expect(t, 403, "secondFactor")
}
