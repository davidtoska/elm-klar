package main

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"time"
)

func tokenHash(token string) string {
	h := sha256.Sum256([]byte(token))
	return hex.EncodeToString(h[:])
}

func (s *Server) authenticate(r *http.Request) (Actor, error) {
	var a Actor
	cookie, e := r.Cookie("harbor_session")
	if e != nil {
		return a, fail(401, "session_required", "Sign in to continue. Your recoverable drafts stay with your account.")
	}
	var expiry string
	e = s.store.db.QueryRow(`SELECT m.actor,m.name,m.role,m.org,m.scope,s.expires FROM sessions s JOIN memberships m ON m.actor=s.actor AND m.org=s.org WHERE s.token=? AND m.active=1`, tokenHash(cookie.Value)).Scan(&a.ID, &a.Name, &a.Role, &a.Org, &a.Scope, &expiry)
	if e != nil {
		return a, fail(401, "session_required", "Your session expired or workspace access was revoked.")
	}
	expires, e := time.Parse(time.RFC3339, expiry)
	if e != nil || time.Now().After(expires) {
		return a, fail(401, "session_expired", "Your session expired. Sign in again to recover your draft.")
	}
	return a, nil
}

func (s *Server) session(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case "GET":
		a, e := s.authenticate(r)
		if e != nil {
			respondError(w, e)
			return
		}
		respond(w, 200, a)
	case "POST":
		if !s.demo {
			respondError(w, fail(403, "demo_disabled", "Demo sign-in is disabled."))
			return
		}
		var input struct {
			Actor string `json:"actor"`
			Org   string `json:"org"`
		}
		if e := readJSON(w, r, &input); e != nil {
			respondError(w, e)
			return
		}
		var a Actor
		e := s.store.db.QueryRow(`SELECT actor,name,role,org,scope FROM memberships WHERE org=? AND actor=? AND active=1`, input.Org, input.Actor).Scan(&a.ID, &a.Name, &a.Role, &a.Org, &a.Scope)
		if e != nil {
			respondError(w, fail(403, "membership", "This demo persona has no active membership in that organization."))
			return
		}
		var bytes [32]byte
		if _, e = rand.Read(bytes[:]); e != nil {
			respondError(w, e)
			return
		}
		token := hex.EncodeToString(bytes[:])
		expiry := time.Now().Add(8 * time.Hour)
		if _, e = s.store.db.Exec(`INSERT INTO sessions VALUES(?,?,?,?)`, tokenHash(token), a.Org, a.ID, expiry.UTC().Format(time.RFC3339)); e != nil {
			respondError(w, e)
			return
		}
		http.SetCookie(w, &http.Cookie{Name: "harbor_session", Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: 8 * 3600})
		respond(w, 200, a)
	case "DELETE":
		if cookie, e := r.Cookie("harbor_session"); e == nil {
			if _, e = s.store.db.Exec(`DELETE FROM sessions WHERE token=?`, tokenHash(cookie.Value)); e != nil {
				respondError(w, e)
				return
			}
		}
		http.SetCookie(w, &http.Cookie{Name: "harbor_session", Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
		respond(w, 200, Object{"signedOut": true})
	default:
		respondError(w, fail(405, "method", "Unsupported session method."))
	}
}
