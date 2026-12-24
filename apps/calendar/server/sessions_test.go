package main

import (
	"database/sql"
	"encoding/base64"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// setClock moves the server to another day; who is signed in signed in then, or a session from today
// would be older than sessionAge.
func (h *testHost) setClock(at time.Time) {
	h.t.Helper()
	h.app.now = func() time.Time { return at }
	if _, err := h.app.store.db.Exec("UPDATE sessions SET created_utc=?", at.Unix()); err != nil {
		h.t.Fatal(err)
	}
}

func TestSessionsAreHashedStrictAndExpire(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "s.sqlite"), "/calendar-app", true, "")
	_, in := h.call("POST", "/auth/demo", "", object{"email": "cleo@example.com"}, 200)
	header := in.Header.Get("Set-Cookie")
	check(t, strings.Contains(header, "SameSite=Strict") && strings.Contains(header, "HttpOnly"), "the cookie: "+header)
	cookie := strings.Split(header, ";")[0]
	token := strings.TrimPrefix(cookie, sessionCookie+"=")
	check(t, h.count("SELECT COUNT(*) FROM sessions WHERE token=?", token) == 0, "the token is not in the database")
	check(t, h.count("SELECT COUNT(*) FROM sessions WHERE token=?", sessionKey(token)) == 1, "its hash is")
	h.call("GET", "/auth/me", sessionCookie+"="+sessionKey(token), nil, 401)

	routes := []string{"/auth/me", "/api/session", "/api/workplace", "/api/collaboration", "/api/connections/google"}
	real := time.Now()
	at := func(d time.Duration) { h.app.now = func() time.Time { return real.Add(d) } }
	at(sessionAge - time.Hour)
	for _, path := range routes {
		h.call("GET", path, cookie, nil, 200)
	}
	at(sessionAge + time.Hour)
	for _, path := range routes {
		h.call("GET", path, cookie, nil, 401)
	}
	if err := h.app.maintain(); err != nil {
		t.Fatal(err)
	}
	check(t, h.count("SELECT COUNT(*) FROM sessions WHERE token=?", sessionKey(token)) == 0, "an old session is swept")
}

// A database from before the migration: who is signed in stays signed in.
func TestHashingKeepsPeopleSignedIn(t *testing.T) {
	file := filepath.Join(t.TempDir(), "before.sqlite")
	h := host(t, file, "", true, "")
	for _, statement := range []string{
		"DELETE FROM schema_migrations WHERE name='hashed sessions'",
		"DROP INDEX sessions_created",
		"INSERT INTO sessions(token,email,created_utc) VALUES('raw-token','bob@example.com',0)",
	} {
		if _, err := h.app.store.db.Exec(statement); err != nil {
			t.Fatal(err)
		}
	}
	h.app.store.db.Close()
	again := host(t, file, "", true, "")
	me, _ := again.call("GET", "/auth/me", sessionCookie+"=raw-token", nil, 200)
	check(t, str(me["email"]) == "bob@example.com", "Bob is still signed in")
	check(t, again.count("SELECT COUNT(*) FROM sessions WHERE token='raw-token'") == 0, "his token is hashed")
}

// Google sends the person back from its own site, without the Strict cookie: the first answer asks
// for the address again from here.
func TestCallbackFromGoogleComesBackWithTheCookie(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "g.sqlite"), "", true, "")
	ada := h.login("ada@example.com")
	h.app.demo, h.app.googleClientID, h.app.googleSecret, h.app.googleRedirect = false, "id", "secret", h.server.URL+"/x"
	h.app.googleKey = base64.StdEncoding.EncodeToString(make([]byte, 32))
	get := func(query, cookie string) *httptest.ResponseRecorder {
		w := httptest.NewRecorder()
		r := httptest.NewRequest(http.MethodGet, "/api/connections/google/callback?"+query, nil)
		if cookie != "" {
			r.Header.Set("Cookie", cookie)
		}
		h.app.ServeHTTP(w, r)
		return w
	}
	first := get(`state=a%22%3E%3Cscript%3E&code=c`, "")
	body := first.Body.String()
	check(t, first.Code == 200 && strings.Contains(body, `url=callback?again=1&amp;code=c&amp;state=a%22%3E%3Cscript%3E"`), "the page asks again: "+body)
	check(t, get("state=a&code=c&again=1", "").Code == 401, "once: a person who is not signed in is told so")
	check(t, get("state=a&code=c&again=1", ada).Code == 400, "with the cookie the state is judged as before")
}

func queryPlan(t *testing.T, db *sql.DB, query string, args []any) []string {
	t.Helper()
	rows, err := db.Query("EXPLAIN QUERY PLAN "+query, args...)
	if err != nil {
		t.Fatalf("%s: %v", query, err)
	}
	defer rows.Close()
	lines := []string{}
	for rows.Next() {
		var id, parent, unused int
		var detail string
		if err = rows.Scan(&id, &parent, &unused, &detail); err != nil {
			t.Fatal(err)
		}
		lines = append(lines, detail)
	}
	return lines
}
