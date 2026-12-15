package main

import (
	"bytes"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"time"
)

// The two pseudo-permissions a route may name instead of one of the 30 of permissions.go.
const (
	permNone = "none" // no session needed (health, sign-in, demo users)
	permAny  = "any"  // any signed-in user
)

// The four ways a route reaches the mux (COMMON 1.6). Nothing else registers a handler.
const (
	kindRead   = "read"
	kindWrite  = "write"
	kindQuery  = "query"
	kindUpload = "upload"
)

func hashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// authenticate finds the user of the session cookie. The table holds the SHA-256 of the
// token; a deactivated user or an ended session is 401. The cookie is the only credential.
func (s *Server) authenticate(r *http.Request) (*User, error) {
	ck, err := r.Cookie(sessionCookie)
	if err != nil || ck.Value == "" {
		return nil, fail(401, "unauthenticated", "Sign in to continue.")
	}
	var u User
	var expires string
	err = s.store.db.QueryRow(`SELECT u.id,u.email,u.name,u.role,s.expires_at FROM sessions s JOIN users u ON u.id=s.user_id WHERE s.token_hash=? AND u.active=1`, hashToken(ck.Value)).
		Scan(&u.ID, &u.Email, &u.Name, &u.Role, &expires)
	if err == sql.ErrNoRows {
		return nil, fail(401, "unauthenticated", "Your session has ended. Sign in again.")
	}
	if err != nil {
		return nil, err
	}
	if t, e := time.Parse(time.RFC3339, expires); e != nil || !t.After(s.now()) {
		return nil, fail(401, "unauthenticated", "Your session has ended. Sign in again.")
	}
	return &u, nil
}

// gate checks the session and the permission of a route.
func (s *Server) gate(permission string, r *http.Request) (*User, error) {
	if permission == permNone {
		return nil, nil
	}
	u, err := s.authenticate(r)
	if err != nil {
		return nil, err
	}
	if permission != permAny && !u.can(permission) {
		return nil, fail(403, "forbidden", "Your role may not do this.")
	}
	return u, nil
}

func (s *Server) ctx(w http.ResponseWriter, r *http.Request, db DB, u *User) *Ctx {
	return &Ctx{w: w, r: r, db: db, user: u, status: 200, today: s.localDay(), srv: s}
}

// localDay is today's calendar date at the company (Europe/Oslo, falling back to UTC).
func (s *Server) localDay() string {
	t := s.now()
	if loc, err := time.LoadLocation("Europe/Oslo"); err == nil {
		t = t.In(loc)
	}
	return t.Format("2006-01-02")
}

func answer(w http.ResponseWriter, c *Ctx, out any) {
	if _, raw := out.(rawAnswer); raw {
		return
	}
	writeJSON(w, c.status, out)
}

// read wraps a GET handler: it needs the permission and uses the pool.
func (s *Server) read(permission string, h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		u, err := s.gate(permission, r)
		if err != nil {
			writeProblem(w, err)
			return
		}
		c := s.ctx(w, r, s.store.db, u)
		out, err := h(c)
		if err != nil {
			writeProblem(w, err)
			return
		}
		answer(w, c, out)
	}
}

// query wraps a POST that only reads, or that is sign-in: it takes a JSON body under the
// limits of a write, checks the permission, needs no Idempotency-Key and opens no
// write transaction. A handler that changes anything else is a write.
func (s *Server) query(permission string, h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		u, err := s.gate(permission, r)
		if err == nil && !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") {
			err = fail(415, "unsupportedMedia", "Send the request as application/json.")
		}
		if err != nil {
			writeProblem(w, err)
			return
		}
		c := s.ctx(w, r, s.store.db, u)
		out, err := h(c)
		if err != nil {
			writeProblem(w, err)
			return
		}
		answer(w, c, out)
	}
}

// write wraps a POST, PUT or DELETE handler. It requires JSON and an Idempotency-Key,
// runs the handler in one transaction, and stores the response under the key in that
// same transaction: a retry with the same key and body gets the stored response and
// writes nothing. Failed requests store nothing.
func (s *Server) write(permission string, h handler) http.HandlerFunc {
	return s.mutate(permission, 1<<20, false, h)
}

// upload is a write whose body is a file: multipart, with its own larger cap.
func (s *Server) upload(permission string, maxBytes int64, h handler) http.HandlerFunc {
	return s.mutate(permission, maxBytes, true, h)
}

func (s *Server) mutate(permission string, maxBytes int64, multipart bool, h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		u, err := s.gate(permission, r)
		if err == nil {
			err = requireWriteHeaders(r, multipart)
		}
		if err != nil {
			writeProblem(w, err)
			return
		}
		body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBytes))
		if err != nil {
			writeProblem(w, fail(413, "payloadTooLarge", "The request body is too large or unreadable."))
			return
		}
		r.Body = io.NopCloser(bytes.NewReader(body))
		key := r.Header.Get(idempotencyHeader)
		hash, err := bodyHash(r, body, multipart)
		if err != nil {
			writeProblem(w, err)
			return
		}

		tx, err := s.store.db.Begin()
		if err != nil {
			writeProblem(w, err)
			return
		}
		defer func() { _ = tx.Rollback() }()
		replayed, err := findReplay(tx, u.ID, key, r.Method, r.URL.Path, hash)
		if err != nil {
			writeProblem(w, err)
			return
		}
		if replayed != nil {
			w.Header().Set("Idempotent-Replay", "true")
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.Header().Set("Cache-Control", "no-store")
			w.WriteHeader(replayed.status)
			_, _ = w.Write(replayed.body)
			return
		}
		var lastAudit int64
		_ = tx.QueryRow(`SELECT COALESCE(MAX(id),0) FROM audit_log`).Scan(&lastAudit)
		c := s.ctx(w, r, tx, u)
		out, err := h(c)
		if err != nil {
			writeProblem(w, err)
			return
		}
		if _, err := tx.Exec(`UPDATE audit_log SET idempotency_key=? WHERE id>? AND idempotency_key IS NULL`, key, lastAudit); err != nil {
			writeProblem(w, err)
			return
		}
		raw, err := json.Marshal(out)
		if err != nil {
			writeProblem(w, err)
			return
		}
		raw = append(raw, '\n')
		if _, err := tx.Exec(`INSERT INTO idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(?,?,?,?,?,?,?,?)`, u.ID, key, r.Method, r.URL.Path, hash, c.status, string(raw), c.stamp()); err != nil {
			writeProblem(w, err)
			return
		}
		if err := tx.Commit(); err != nil {
			writeProblem(w, err)
			return
		}
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		w.WriteHeader(c.status)
		_, _ = w.Write(raw)
	}
}

func requireWriteHeaders(r *http.Request, multipart bool) error {
	kind, want := r.Header.Get("Content-Type"), "application/json"
	if multipart {
		want = "multipart/form-data"
	}
	if !strings.HasPrefix(kind, want) {
		return fail(415, "unsupportedMedia", "Send the request as "+want+".")
	}
	key := r.Header.Get(idempotencyHeader)
	if key == "" {
		return fail(400, "idempotencyKeyRequired", "Send an Idempotency-Key header with every change.")
	}
	if len(key) > 120 {
		return fail(400, "idempotencyKeyInvalid", "The Idempotency-Key is too long.")
	}
	return nil
}
