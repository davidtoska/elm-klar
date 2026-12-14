package main

import (
	"bytes"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

const (
	roleViewer = "viewer"
	roleMember = "member"
	roleAdmin  = "admin"

	sessionCookie   = "tracker_session"
	idempotencyKey  = "Idempotency-Key"
	requestHeader   = "X-Tracker-Request"
	maxBody         = 1 << 20
	sessionLifetime = 12 * time.Hour
)

var roleRank = map[string]int{roleViewer: 1, roleMember: 2, roleAdmin: 3}

type Actor struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	Email     string `json:"email"`
	Role      string `json:"role"`
	Workspace int64  `json:"workspaceId"`
}

type Server struct {
	store  *Store
	public string
	mux    *http.ServeMux
	demo   bool
}

type note struct {
	action, entity string
	id             int64
	summary        string
}

// Ctx is one request. Writes run inside a transaction: c.db is then the transaction.
type Ctx struct {
	w     http.ResponseWriter
	r     *http.Request
	s     *Server
	actor *Actor
	db    DB
	body  []byte
	key   string
	notes []note
}

func (c *Ctx) note(action, entity string, id int64, summary string) {
	c.notes = append(c.notes, note{action, entity, id, summary})
}

func (c *Ctx) decode(v any) error {
	d := json.NewDecoder(bytes.NewReader(c.body))
	d.DisallowUnknownFields()
	if err := d.Decode(v); err != nil {
		return fail(400, "bad_request", "The request body is not valid: "+err.Error())
	}
	if d.More() {
		return fail(400, "bad_request", "Only one JSON value is permitted.")
	}
	return nil
}

func (c *Ctx) pathID(name string) (int64, error) {
	id, err := strconv.ParseInt(c.r.PathValue(name), 10, 64)
	if err != nil || id <= 0 {
		return 0, errNotFound
	}
	return id, nil
}

func (c *Ctx) q(name string) string { return strings.TrimSpace(c.r.URL.Query().Get(name)) }

func (c *Ctx) csv(name string) []string {
	var out []string
	for _, part := range strings.Split(c.q(name), ",") {
		if part = strings.TrimSpace(part); part != "" {
			out = append(out, part)
		}
	}
	return out
}

func respond(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	if v != nil {
		_ = json.NewEncoder(w).Encode(v)
	}
}

func newServer(store *Store, public string, demo bool) *Server {
	s := &Server{store: store, public: public, mux: http.NewServeMux(), demo: demo}
	s.routes()
	return s
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	h := w.Header()
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Referrer-Policy", "same-origin")
	h.Set("Cache-Control", "no-store")
	h.Set("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'")
	if !strings.HasPrefix(r.URL.Path, "/api/") {
		switch r.URL.Path {
		case "/main.js", "/boot.js":
			http.ServeFile(w, r, filepath.Join(s.public, strings.TrimPrefix(r.URL.Path, "/")))
		case "/favicon.ico":
			w.WriteHeader(204)
		default:
			http.ServeFile(w, r, filepath.Join(s.public, "index.html"))
		}
		return
	}
	s.mux.ServeHTTP(w, r)
}

// authenticate returns the signed-in user or a 401.
func (s *Server) authenticate(r *http.Request) (*Actor, error) {
	cookie, err := r.Cookie(sessionCookie)
	if err != nil || cookie.Value == "" {
		return nil, fail(401, "unauthenticated", "Sign in to continue.")
	}
	var a Actor
	var expires string
	err = s.store.db.QueryRow(`SELECT u.id,u.name,u.email,u.role,u.workspace,s.expires_at FROM sessions s JOIN users u ON u.id=s.user WHERE s.token_hash=? AND u.active=1`, hashToken(cookie.Value)).
		Scan(&a.ID, &a.Name, &a.Email, &a.Role, &a.Workspace, &expires)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, fail(401, "unauthenticated", "Your session has ended. Sign in again.")
	}
	if err != nil {
		return nil, err
	}
	if t, e := time.Parse(time.RFC3339, expires); e != nil || time.Now().After(t) {
		return nil, fail(401, "unauthenticated", "Your session has ended. Sign in again.")
	}
	return &a, nil
}

func requireRole(a *Actor, min string) error {
	if roleRank[a.Role] < roleRank[min] {
		return fail(403, "forbidden", "Your role ("+a.Role+") may not do this. It needs "+min+".")
	}
	return nil
}

// readHandler wraps a GET handler for a signed-in user whose role is at least min.
func (s *Server) readHandler(min string, handler func(*Ctx) (any, error)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		a, err := s.authenticate(r)
		if err != nil {
			respondError(w, err)
			return
		}
		if err = requireRole(a, min); err != nil {
			respondError(w, err)
			return
		}
		c := &Ctx{w: w, r: r, s: s, actor: a, db: s.store.db}
		out, err := handler(c)
		if err != nil {
			respondError(w, err)
			return
		}
		respond(w, 200, out)
	}
}

// writeHandler wraps a POST, PUT or DELETE handler. It is the only way to change data, so every
// write checks the role and the request header, needs an Idempotency-Key, runs in one
// transaction with its audit rows, and stores its response for replays.
func (s *Server) writeHandler(min string, handler func(*Ctx) (int, any, error)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		a, err := s.authenticate(r)
		if err != nil {
			respondError(w, err)
			return
		}
		if err = requireRole(a, min); err != nil {
			respondError(w, err)
			return
		}
		if err = checkWriteHeaders(r); err != nil {
			respondError(w, err)
			return
		}
		key := r.Header.Get(idempotencyKey)
		if key == "" || len(key) > 200 {
			respondError(w, &Problem{Status: 400, Code: "idempotency_required", Message: "Writes need an Idempotency-Key header of 1 to 200 characters.", Fields: map[string]string{idempotencyKey: "Required."}})
			return
		}
		body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
		if err != nil {
			respondError(w, fail(413, "too_large", "The request body is too large."))
			return
		}
		sum := sha256.Sum256(append([]byte(r.Method+" "+r.URL.Path+"\n"), body...))
		hash := hex.EncodeToString(sum[:])
		status, out, err := s.transact(a, r, w, key, hash, body, handler)
		if err != nil {
			respondError(w, err)
			return
		}
		if status == http.StatusNoContent {
			w.WriteHeader(status)
			return
		}
		respond(w, status, out)
	}
}

func checkWriteHeaders(r *http.Request) error {
	if r.Header.Get(requestHeader) != "1" {
		return fail(403, "csrf", "A same-origin application request is required.")
	}
	if origin := r.Header.Get("Origin"); origin != "" && !strings.HasSuffix(origin, "//"+r.Host) {
		return fail(403, "csrf", "The request origin does not match this application.")
	}
	return nil
}

func (s *Server) transact(a *Actor, r *http.Request, w http.ResponseWriter, key, hash string, body []byte, handler func(*Ctx) (int, any, error)) (int, any, error) {
	tx, err := s.store.db.Begin()
	if err != nil {
		return 0, nil, err
	}
	defer tx.Rollback()
	var storedHash, storedBody string
	var storedStatus int
	err = tx.QueryRow(`SELECT request_hash,status,body FROM idempotency WHERE user=? AND key=?`, a.ID, key).Scan(&storedHash, &storedStatus, &storedBody)
	if err == nil {
		if storedHash != hash {
			return 0, nil, &Problem{Status: 422, Code: "idempotency_key_reused", Message: "This Idempotency-Key was already used for a different request.", Fields: map[string]string{idempotencyKey: "Use a new key for a different request."}}
		}
		w.Header().Set("Idempotent-Replay", "true")
		if storedStatus == http.StatusNoContent {
			return storedStatus, nil, nil
		}
		return storedStatus, json.RawMessage(storedBody), nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return 0, nil, err
	}
	c := &Ctx{w: w, r: r, s: s, actor: a, db: tx, body: body, key: key}
	status, out, err := handler(c)
	if err != nil {
		return 0, nil, err
	}
	stamp := now()
	if err = c.writeAudit(stamp); err != nil {
		return 0, nil, err
	}
	raw := ""
	if status != http.StatusNoContent {
		b, e := json.Marshal(out)
		if e != nil {
			return 0, nil, e
		}
		raw = string(b)
	}
	if _, err = tx.Exec(`INSERT INTO idempotency(user,key,method,path,request_hash,status,body,at) VALUES(?,?,?,?,?,?,?,?)`, a.ID, key, r.Method, r.URL.Path, hash, status, raw, stamp); err != nil {
		return 0, nil, err
	}
	if err = tx.Commit(); err != nil {
		return 0, nil, err
	}
	return status, out, nil
}

func nullInt(v sql.NullInt64) any {
	if v.Valid {
		return v.Int64
	}
	return nil
}

func parseDate(s string) (time.Time, bool) {
	t, err := time.Parse("2006-01-02", s)
	return t, err == nil
}
