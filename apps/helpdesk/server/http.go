package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	idempotencyKey = "Idempotency-Key"
	timeLayout     = "2006-01-02T15:04:05Z"
)

// Problem is every error the API returns: a status, a stable code, a message and
// field messages keyed by the JSON field name.
type Problem struct {
	Status  int               `json:"-"`
	Code    string            `json:"code"`
	Message string            `json:"message"`
	Fields  map[string]string `json:"fields"`
	Current any               `json:"current,omitempty"`
}

func (p *Problem) Error() string { return p.Message }

func fail(status int, code, message string) error {
	return &Problem{Status: status, Code: code, Message: message, Fields: map[string]string{}}
}

func invalid(fields map[string]string) error {
	return &Problem{Status: 422, Code: "validation", Message: "Some fields need attention.", Fields: fields}
}

func oneInvalid(field, message string) error { return invalid(map[string]string{field: message}) }

// Server holds the shared state of the HTTP handlers.
type Server struct {
	store  *Store
	db     *sql.DB
	public string
	now    func() time.Time
	mu     sync.Mutex // one writer at a time: SQLite has one anyway
	mux    *http.ServeMux
}

func newServer(store *Store, public string) *Server {
	s := &Server{store: store, db: store.db, public: public, mux: http.NewServeMux(),
		now: realClock}
	s.routes()
	s.mux.HandleFunc("/", s.static)
	return s
}

// realClock is the server's default clock: the real time, whole seconds, UTC. It is the
// only place besides main.go that reads the system clock; handlers use c.now.
func realClock() time.Time { return time.Now().UTC().Truncate(time.Second) }

// securityHeaders are set on every answer: pages, files, API answers and errors.
var securityHeaders = [][2]string{
	{"X-Content-Type-Options", "nosniff"},
	{"Referrer-Policy", "same-origin"},
	{"X-Frame-Options", "DENY"},
	{"Cross-Origin-Opener-Policy", "same-origin"},
	{"Permissions-Policy", "camera=(), microphone=(), geolocation=()"},
	{"Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"},
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	for _, h := range securityHeaders {
		w.Header().Set(h[0], h[1])
	}
	s.mux.ServeHTTP(w, r)
}

// health answers without a session: the database answers and the schema version.
func health(c *Ctx) (any, error) {
	var one, schema int
	if err := c.db.QueryRow(`SELECT 1`).Scan(&one); err != nil {
		return nil, err
	}
	if err := c.db.QueryRow(`SELECT COALESCE(MAX(version),0) FROM schema_migrations`).Scan(&schema); err != nil {
		return nil, err
	}
	return map[string]any{"status": "ok", "app": "helpdesk", "schema": schema}, nil
}

// Ctx is what one request handler sees. db is a transaction for writes, so the
// writes, the audit rows and the stored idempotent response commit together.
type Ctx struct {
	s    *Server
	r    *http.Request
	w    http.ResponseWriter
	db   DB
	user *User
	now  time.Time
	// onFailure, when a handler sets it, runs in its own transaction after the request
	// failed and its transaction rolled back.
	onFailure func(DB) error
}

type handler func(c *Ctx) (any, error)

type created struct{ value any }
type empty struct{}

type opts struct {
	min    int  // minimum role rank; 0 with public false means any signed-in user
	public bool // no session needed
	noKey  bool // a write that needs no Idempotency-Key (sign-in)
}

func (s *Server) handle(pattern string, o opts, h handler) {
	s.mux.HandleFunc(pattern, func(w http.ResponseWriter, r *http.Request) { s.serve(w, r, o, h) })
}

func (s *Server) serve(w http.ResponseWriter, r *http.Request, o opts, h handler) {
	user, err := s.authenticate(r)
	if err != nil {
		writeProblem(w, err)
		return
	}
	if !o.public && user == nil {
		writeProblem(w, fail(401, "unauthenticated", "Sign in to continue."))
		return
	}
	if user != nil && rank(user.Role) < o.min {
		writeProblem(w, fail(403, "forbidden", "Your role may not do this."))
		return
	}
	c := &Ctx{s: s, r: r, w: w, user: user, now: s.now()}
	if r.Method == http.MethodGet || r.Method == http.MethodHead {
		c.db = s.db
		res, err := h(c)
		if err != nil {
			writeProblem(w, err)
			return
		}
		writeResult(w, res, false)
		return
	}
	s.write(c, o, h)
}

// write runs a POST/PUT/DELETE: serialised, in one transaction, with replay of a
// stored response when the same Idempotency-Key arrives again.
func (s *Server) write(c *Ctx, o opts, h handler) {
	key := c.r.Header.Get(idempotencyKey)
	if key == "" && !o.noKey {
		writeProblem(c.w, fail(400, "idempotencyKeyRequired", "Send an Idempotency-Key header with every write."))
		return
	}
	if len(key) > 120 {
		writeProblem(c.w, fail(400, "idempotencyKeyInvalid", "The Idempotency-Key is too long."))
		return
	}
	scope := ""
	if c.user != nil {
		scope = strconv.FormatInt(c.user.ID, 10) + " " + c.r.Method + " " + c.r.URL.Path
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	tx, err := s.db.Begin()
	if err != nil {
		writeProblem(c.w, err)
		return
	}
	defer tx.Rollback()
	if key != "" {
		var storedScope, body string
		var status int
		err := tx.QueryRow(`SELECT scope,status,body FROM idempotency WHERE key=?`, key).Scan(&storedScope, &status, &body)
		if err == nil {
			if storedScope != scope {
				writeProblem(c.w, fail(422, "idempotencyKeyReused", "This Idempotency-Key was already used for another request."))
				return
			}
			c.w.Header().Set("Idempotent-Replay", "true")
			c.w.Header().Set("Cache-Control", "no-store")
			if status == http.StatusNoContent {
				c.w.WriteHeader(status)
				return
			}
			c.w.Header().Set("Content-Type", "application/json; charset=utf-8")
			c.w.WriteHeader(status)
			_, _ = io.WriteString(c.w, body)
			return
		} else if !errors.Is(err, sql.ErrNoRows) {
			writeProblem(c.w, err)
			return
		}
	}
	c.db = tx
	res, err := h(c)
	if err != nil {
		// The transaction rolls back; what must outlive a refusal (a failed sign-in's
		// audit row) is written afterwards in a transaction of its own.
		if c.onFailure != nil {
			tx.Rollback()
			if tx2, e2 := s.db.Begin(); e2 == nil {
				if c.onFailure(tx2) == nil {
					tx2.Commit()
				} else {
					tx2.Rollback()
				}
			}
		}
		writeProblem(c.w, err)
		return
	}
	raw, status := encodeResult(res)
	if key != "" {
		if _, err = tx.Exec(`INSERT INTO idempotency(key,scope,status,body,created_at) VALUES(?,?,?,?,?)`, key, scope, status, string(raw), c.now.Format(timeLayout)); err != nil {
			writeProblem(c.w, err)
			return
		}
	}
	if err = tx.Commit(); err != nil {
		writeProblem(c.w, err)
		return
	}
	c.w.Header().Set("Cache-Control", "no-store")
	if status == http.StatusNoContent {
		c.w.WriteHeader(status)
		return
	}
	c.w.Header().Set("Content-Type", "application/json; charset=utf-8")
	c.w.WriteHeader(status)
	_, _ = c.w.Write(raw)
}

func encodeResult(res any) ([]byte, int) {
	status := http.StatusOK
	switch v := res.(type) {
	case created:
		status, res = http.StatusCreated, v.value
	case empty:
		return nil, http.StatusNoContent
	case nil:
		return nil, http.StatusNoContent
	}
	raw, err := json.Marshal(res)
	if err != nil {
		return []byte(`{"code":"internal","message":"Could not encode the reply.","fields":{}}`), 500
	}
	return append(raw, '\n'), status
}

func writeResult(w http.ResponseWriter, res any, _ bool) {
	raw, status := encodeResult(res)
	w.Header().Set("Cache-Control", "no-store")
	if status == http.StatusNoContent {
		w.WriteHeader(status)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_, _ = w.Write(raw)
}

func writeProblem(w http.ResponseWriter, err error) {
	var p *Problem
	if !errors.As(err, &p) {
		fmt.Fprintln(os.Stderr, "helpdesk: internal error:", err)
		p = &Problem{Status: 500, Code: "internal", Message: "Something went wrong on the server.", Fields: map[string]string{}}
	}
	raw, _ := json.Marshal(p)
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(p.Status)
	_, _ = w.Write(append(raw, '\n'))
}

// decode reads a JSON request body (at most 1 MiB).
func (c *Ctx) decode(v any) error {
	d := json.NewDecoder(io.LimitReader(c.r.Body, 1<<20))
	if err := d.Decode(v); err != nil {
		return fail(400, "badRequest", "The request body is not valid JSON.")
	}
	return nil
}

func (c *Ctx) pathID(name string) (int64, error) {
	id, err := strconv.ParseInt(c.r.PathValue(name), 10, 64)
	if err != nil || id < 1 {
		return 0, fail(404, "notFound", "Not found.")
	}
	return id, nil
}

func (c *Ctx) query(name string) string { return strings.TrimSpace(c.r.URL.Query().Get(name)) }

func (s *Server) static(w http.ResponseWriter, r *http.Request) {
	if strings.HasPrefix(r.URL.Path, "/api/") {
		writeProblem(w, fail(404, "notFound", "Not found."))
		return
	}
	clean := filepath.Join(s.public, filepath.FromSlash(strings.TrimPrefix(filepath.Clean("/"+r.URL.Path), "/")))
	if info, err := os.Stat(clean); err == nil && !info.IsDir() {
		w.Header().Set("Cache-Control", "no-cache")
		http.ServeFile(w, r, clean)
		return
	}
	if filepath.Ext(r.URL.Path) != "" {
		http.NotFound(w, r)
		return
	}
	// A route of the single-page client: serve the page, the client reads the address.
	w.Header().Set("Cache-Control", "no-cache")
	http.ServeFile(w, r, filepath.Join(s.public, "index.html"))
}
