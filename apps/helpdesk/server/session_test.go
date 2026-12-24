package main

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// ---- 1.5: sessions ----

func TestSessionCookie(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	res, _ := e.anon().raw("POST", "/api/session", []byte(`{"email":"lead@helpdesk.test","password":"helpdesk-lead-1"}`), jsonHeaders(""))
	var cookie *http.Cookie
	for _, ck := range res.Cookies() {
		if ck.Name == "helpdesk_session" {
			cookie = ck
		}
	}
	if cookie == nil || !cookie.HttpOnly || cookie.SameSite != http.SameSiteStrictMode || cookie.Path != "/" || cookie.MaxAge != 12*3600 {
		t.Fatalf("session cookie: %+v", cookie)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_sessions WHERE token_hash=?`, sha256Hex(cookie.Value)) != 1 || count(t, e, `SELECT COUNT(*) FROM klar_sessions WHERE token_hash=?`, cookie.Value) != 0 {
		t.Fatal("the table must hold the SHA-256 of the token, not the token")
	}
	var s struct {
		Permissions []string `json:"permissions"`
		Demo        bool     `json:"demo"`
		Prefs       any      `json:"preferences"`
		ServedAt    int64    `json:"servedAt"`
	}
	c := e.lead()
	c.get("/api/session", &s)
	if s.ServedAt != testNow.UnixMilli() {
		t.Errorf("servedAt = %d, want the server clock", s.ServedAt)
	}
	if !s.Demo || len(s.Permissions) == 0 || s.Permissions[0] > s.Permissions[len(s.Permissions)-1] {
		t.Fatalf("session answer: %+v", s)
	}
}

func TestSessionExpires(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	if c.get("/api/session", nil) != 200 {
		t.Fatal("fresh session")
	}
	e.s.now = func() time.Time { return testNow.Add(12*time.Hour + time.Minute) }
	if status := c.get("/api/session", nil); status != 401 {
		t.Fatalf("expired session: %d", status)
	}
	e.s.now = func() time.Time { return testNow.Add(13 * time.Hour) }
	e.agent() // signing in deletes the expired rows
	if count(t, e, `SELECT COUNT(*) FROM klar_sessions WHERE expires_at<=?`, stamp(testNow.Add(13*time.Hour))) != 0 {
		t.Fatal("expired sessions stay in the table")
	}
}

func TestSessionEndsWhenDeactivated(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, admin := e.agent(), e.admin()
	var users struct{ Items []User }
	admin.get("/api/users", &users)
	var ada User
	for _, u := range users.Items {
		if u.Email == "agent@helpdesk.test" {
			ada = u
		}
	}
	if status, body := admin.write("PUT", fmt.Sprintf("/api/users/%d", ada.ID), map[string]any{"name": ada.Name, "role": ada.Role, "active": false, "version": ada.Version}); status != 200 {
		t.Fatalf("deactivate: %d %s", status, body)
	}
	if status := agent.get("/api/session", nil); status != 401 {
		t.Fatalf("a deactivated user's session: %d", status)
	}
	if status, _ := e.anon().do("POST", "/api/session", map[string]string{"email": "vidar.wold@helpdesk.test", "password": "helpdesk-agent-9"}, ""); status != 401 {
		t.Fatalf("the seeded deactivated user signs in: %d", status)
	}
}

func TestSessionDemoSwitch(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	var list struct {
		Items []struct{ Name, Email, Role, Password string }
	}
	if e.anon().get("/api/demo-users", &list) != 200 || len(list.Items) != 6 {
		t.Fatalf("demo users: %+v", list)
	}
	for _, d := range list.Items {
		if d.Password == "" {
			t.Fatalf("the sign-in page needs the demo password of %s", d.Email)
		}
		if d.Email == "vidar.wold@helpdesk.test" {
			t.Fatal("a deactivated user is listed")
		}
	}
	if status, body := c.do("POST", "/api/demo-session", map[string]string{"email": "nobody@helpdesk.test"}, ""); status != 404 {
		t.Fatalf("not a demo user: %d %s", status, body)
	}
	if status, _ := c.do("POST", "/api/demo-session", map[string]string{"email": "customer@example.test"}, ""); status != 404 || c.get("/api/session", nil) != 200 {
		t.Fatal("a refused switch must leave the old session")
	}
	// Seeded staff without a password are not demo users either.
	if status, _ := c.do("POST", "/api/demo-session", map[string]string{"email": "vidar.wold@helpdesk.test"}, ""); status != 404 {
		t.Fatalf("deactivated demo user: %d", status)
	}
	oldCookie := c.http.Jar
	_ = oldCookie
	var after struct {
		User        User
		Permissions []string
	}
	status, body := c.do("POST", "/api/demo-session", map[string]string{"email": "admin@helpdesk.test"}, "")
	decodeInto(t, body, &after)
	if status != 200 || after.User.Role != "admin" || len(after.Permissions) < 10 {
		t.Fatalf("switch: %d %s", status, body)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='auth.switch'`) != 1 {
		t.Fatal("no auth.switch audit row")
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_sessions`) != 1 {
		t.Fatal("the old session was not ended")
	}
	if status := c.get("/api/users", nil); status != 200 {
		t.Fatalf("as the new user: %d", status)
	}
	// Without --demo the routes do not exist.
	plainApp, err := newServer(filepath.Join(t.TempDir(), "plain.sqlite"), realClock, false, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer plainApp.app.Close()
	plain := httptest.NewServer(plainApp)
	defer plain.Close()
	for _, path := range []string{"/api/demo-users", "/api/demo-session", "/api/demo/presence", "/api/demo/customer-reply"} {
		res, err := http.Post(plain.URL+path, "application/json", strings.NewReader(`{}`))
		if err != nil || res.StatusCode != 404 {
			t.Fatalf("%s without --demo: %v %v", path, err, res)
		}
	}
}

func sha256Hex(s string) string {
	sum := sha256.Sum256([]byte(s))
	return hex.EncodeToString(sum[:])
}
