package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"fmt"
	"html"
	"net/http"
	"time"
)

// Sessions (N22). The cookie holds the token; the database holds only its SHA-256, so a copy of the
// database signs nobody in. A session lasts sessionAge from the sign-in, checked at every request:
// the cookie has the same age, but a cookie is only what the browser says.

const (
	sessionCookie = "calendar_session"
	sessionAge    = 30 * 24 * time.Hour
)

// sessionKey is what a token is stored and looked up as.
func sessionKey(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// sessionSince is the oldest sign-in that still counts, in seconds.
func (a *application) sessionSince() int64 { return a.clock().Add(-sessionAge).Unix() }

// cookieOf is the session cookie. SameSite=Strict: no other site can make a request as the person.
// A link from elsewhere still opens signed in, because the page itself asks who is there.
func (a *application) cookieOf(token string, maxAge int) *http.Cookie {
	return &http.Cookie{Name: sessionCookie, Value: token, Path: a.prefix + "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: maxAge}
}

// sessionUser is the address a session token belongs to, or "" for an unknown or old one.
func sessionUser(db interface {
	QueryRow(query string, args ...any) *sql.Row
}, token string, since int64) (string, error) {
	var email string
	err := db.QueryRow("SELECT email FROM sessions WHERE token=? AND created_utc>?", sessionKey(token), since).Scan(&email)
	if err == sql.ErrNoRows {
		return "", nil
	}
	return email, err
}

func insertSession(tx *sql.Tx, token, email string, createdUtc int64) error {
	_, err := tx.Exec("INSERT OR REPLACE INTO sessions(token,email,created_utc) VALUES(?,?,?)", sessionKey(token), email, createdUtc)
	return err
}

func deleteSession(tx *sql.Tx, token string) error {
	_, err := tx.Exec("DELETE FROM sessions WHERE token=?", sessionKey(token))
	return err
}

// hashSessions is the backfill of the migration "hashed sessions": who is signed in stays signed in.
// A session from before the times were kept counts from now.
func hashSessions(tx *sql.Tx) error {
	rows, err := tx.Query("SELECT token FROM sessions")
	if err != nil {
		return err
	}
	tokens := []string{}
	for rows.Next() {
		var token string
		if err = rows.Scan(&token); err != nil {
			rows.Close()
			return err
		}
		tokens = append(tokens, token)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	for _, token := range tokens {
		if _, err = tx.Exec("UPDATE sessions SET token=?, created_utc=CASE created_utc WHEN 0 THEN ? ELSE created_utc END WHERE token=?", sessionKey(token), time.Now().Unix(), token); err != nil {
			return err
		}
	}
	return nil
}

// comeBack answers the return from Google's consent page. That request comes from another site, so
// it has no Strict cookie; the page it answers with asks for the same address again, from here.
func comeBack(w http.ResponseWriter, r *http.Request) {
	query := r.URL.Query()
	query.Set("again", "1")
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Referrer-Policy", "no-referrer")
	fmt.Fprintf(w, `<!doctype html><meta charset="utf-8"><title>Northstar</title><meta http-equiv="refresh" content="0;url=callback?%s">`, html.EscapeString(query.Encode()))
}
