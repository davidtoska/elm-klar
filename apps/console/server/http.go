package main

import (
	"bytes"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	sessionCookie     = "console_session"
	idempotencyHeader = "Idempotency-Key"
	sessionLifetime   = 12 * time.Hour
	maxBody           = 1 << 20
)

// Problem is every API error (COMMON 1.11). Fields maps a JSON field name to a message.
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

// fieldErrors collects validation messages; err returns nil when there are none.
type fieldErrors map[string]string

func (f fieldErrors) add(field, message string) {
	if _, taken := f[field]; !taken {
		f[field] = message
	}
}

func (f fieldErrors) err() error {
	if len(f) == 0 {
		return nil
	}
	return &Problem{Status: 422, Code: "validation", Message: "Some fields need attention.", Fields: f}
}

// Ctx is what a handler sees. db is the pool for reads and the open transaction for writes.
type Ctx struct {
	w        http.ResponseWriter
	r        *http.Request
	s        *Server
	db       DB
	user     *User
	rt       *route
	tenantID int64
	tenant   *tenantState
	tperms   map[string]bool
	status   int
	key      string
	audited  bool
	lang     string
	streamed bool // a read handler that wrote its own answer (CSV)
}

type handler func(c *Ctx) (any, error)

func (c *Ctx) now() time.Time { return c.s.now() }

func (c *Ctx) str(name string) string { return strings.TrimSpace(c.r.URL.Query().Get(name)) }

// pathID reads a numeric path value; anything else is a 404 so a probe learns nothing.
func (c *Ctx) pathID(name string) (int64, error) {
	id, err := strconv.ParseInt(c.r.PathValue(name), 10, 64)
	if err != nil || id <= 0 {
		return 0, fail(404, "notFound", c.say("Not found.", "Fant ikke."))
	}
	return id, nil
}

// decode reads the JSON body; an unknown field is a 400 (COMMON 1.7).
func (c *Ctx) decode(into any) error {
	body, err := io.ReadAll(http.MaxBytesReader(c.w, c.r.Body, maxBody))
	if err != nil {
		return bodyError(err)
	}
	dec := json.NewDecoder(bytes.NewReader(body))
	dec.DisallowUnknownFields()
	if err := dec.Decode(into); err != nil {
		return fail(400, "badRequest", c.say("The request body is not valid JSON for this request.", "Forespørselen er ikke gyldig JSON for dette kallet."))
	}
	return nil
}

func bodyError(err error) error {
	var tooBig *http.MaxBytesError
	if errors.As(err, &tooBig) {
		return fail(413, "payloadTooLarge", "The request body is too large.")
	}
	return fail(400, "badRequest", "The request body is unreadable.")
}

// Server wires the routes. now is the one clock; handlers never call time.Now.
type Server struct {
	store    *Store
	mux      *http.ServeMux
	routes   []route
	now      func() time.Time
	demo     bool
	fault    string
	pollMs   int
	failures map[string][]time.Time
	hit      func(pattern string)
	tiles    sync.Map // dashboard tile answers keyed by tile and latest audit id (dashboard.go)
	mu       sync.Mutex
}

func newServer(store *Store, cfg config) *Server {
	s := &Server{store: store, mux: http.NewServeMux(), now: cfg.clock(), demo: cfg.demo, fault: cfg.fault,
		pollMs: cfg.pollMs, failures: map[string][]time.Time{}}
	for _, rt := range routeTable(cfg.demo) {
		s.register(rt)
	}
	s.mux.HandleFunc("/", staticFiles(cfg.public))
	return s
}

// register is the only way a route reaches the mux, through one of the three wrappers.
func (s *Server) register(rt route) {
	s.routes = append(s.routes, rt)
	rt2 := new(route)
	*rt2 = rt
	var h http.HandlerFunc
	switch rt.kind {
	case "read":
		h = s.read(rt2)
	case "write":
		h = s.write(rt2)
	case "query":
		h = s.query(rt2)
	default:
		panic("unknown route kind " + rt.kind)
	}
	s.mux.HandleFunc(rt.method+" "+rt.pattern, h)
}

const csp = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	h := w.Header()
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Referrer-Policy", "same-origin")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Cross-Origin-Opener-Policy", "same-origin")
	h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
	h.Set("Content-Security-Policy", csp)
	if strings.HasPrefix(r.URL.Path, "/api/") {
		h.Set("Cache-Control", "no-store")
	} else {
		h.Set("Cache-Control", "no-cache")
	}
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		if origin := r.Header.Get("Origin"); origin != "" && !sameHost(origin, r.Host) {
			writeProblem(w, fail(403, "forbidden", "Cross-origin changes are refused."))
			return
		}
	}
	if s.fault != "" && r.URL.Path == s.fault {
		writeProblem(w, fail(500, "internal", "Something went wrong on the server."))
		return
	}
	s.mux.ServeHTTP(w, r)
}

func sameHost(origin, host string) bool {
	origin = strings.TrimPrefix(strings.TrimPrefix(origin, "http://"), "https://")
	return origin == host
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	raw, err := json.Marshal(v)
	if err != nil {
		writeProblem(w, fail(500, "internal", "Could not encode the response."))
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_, _ = w.Write(append(raw, '\n'))
}

func writeProblem(w http.ResponseWriter, err error) {
	var p *Problem
	if !errors.As(err, &p) {
		p = &Problem{Status: 500, Code: "internal", Message: "Something went wrong on the server.", Fields: map[string]string{}}
	}
	if p.Fields == nil {
		p.Fields = map[string]string{}
	}
	writeJSON(w, p.Status, p)
}

// prepare does what every wrapper does first: record the hit, authenticate, and apply the
// route's scope (section 2). It answers with the context or the Problem to send.
func (s *Server) prepare(w http.ResponseWriter, r *http.Request, rt *route) (*Ctx, error) {
	if s.hit != nil {
		s.hit(rt.method + " " + rt.pattern)
	}
	c := &Ctx{w: w, r: r, s: s, db: s.store.db, rt: rt, status: 200, lang: langOf(r)}
	if rt.scope == "open" {
		return c, nil
	}
	u, err := s.authenticate(r)
	if err != nil {
		return nil, err
	}
	c.user = u
	if u.imp != nil && rt.scope != "platform" && !rt.impOK {
		if err := c.impersonationGate(); err != nil {
			return nil, err
		}
	}
	switch rt.scope {
	case "signedIn":
	case "platform":
		if u.Kind != "staff" || !u.perms[rt.permission] {
			return nil, fail(403, "forbidden", c.say("Your role may not do this.", "Rollen din har ikke tilgang til dette."))
		}
	case "tenant":
		if err := c.resolveTenant(); err != nil {
			return nil, err
		}
	default:
		panic("unknown scope " + rt.scope)
	}
	return c, nil
}

// read wraps a GET: a session with the route's scope and permission, answered from the pool.
func (s *Server) read(rt *route) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, err := s.prepare(w, r, rt)
		if err != nil {
			writeProblem(w, err)
			return
		}
		out, err := rt.handler(c)
		if err != nil {
			writeProblem(w, err)
			return
		}
		if !c.streamed {
			writeJSON(w, c.status, out)
		}
	}
}

// query wraps a POST that only reads: JSON in, no key, no transaction, no audit row.
func (s *Server) query(rt *route) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, err := s.prepare(w, r, rt)
		if err == nil && !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") {
			err = fail(415, "unsupportedMedia", "Send the request as application/json.")
		}
		if err != nil {
			writeProblem(w, err)
			return
		}
		out, err := rt.handler(c)
		if err != nil {
			writeProblem(w, err)
			return
		}
		writeJSON(w, c.status, out)
	}
}

// write wraps a POST, PUT or DELETE. It needs JSON and an Idempotency-Key (except a route
// marked noKey), runs the handler in one transaction, writes the audit row and stores the
// answer under the key in that same transaction. A failed request stores nothing.
func (s *Server) write(rt *route) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, err := s.prepare(w, r, rt)
		if err == nil && c.tenant != nil {
			err = c.tenantWriteState()
		}
		if err == nil {
			err = writeHeaders(r, rt.noKey)
		}
		if err != nil {
			writeProblem(w, err)
			return
		}
		if rt.noKey {
			out, err := rt.handler(c)
			if err != nil {
				writeProblem(w, err)
				return
			}
			writeJSON(w, c.status, out)
			return
		}
		body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
		if err != nil {
			writeProblem(w, bodyError(err))
			return
		}
		r.Body = io.NopCloser(bytes.NewReader(body))
		sum := sha256.Sum256(body)
		hash := hex.EncodeToString(sum[:])
		c.key = r.Header.Get(idempotencyHeader)
		tx, err := s.store.db.Begin()
		if err != nil {
			writeProblem(w, err)
			return
		}
		defer func() { _ = tx.Rollback() }()
		c.db = tx
		old, err := findReplay(tx, c.user.actorID(), c.key, r.Method, r.URL.Path, hash)
		if err != nil {
			writeProblem(w, err)
			return
		}
		if old != nil {
			w.Header().Set("Idempotent-Replay", "true")
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.WriteHeader(old.status)
			_, _ = w.Write(old.body)
			return
		}
		out, err := rt.handler(c)
		if err != nil {
			writeProblem(w, err)
			return
		}
		if !c.audited {
			if err := c.audit(strings.ToLower(r.Method)+".request", "request", 0, r.URL.Path, nil); err != nil {
				writeProblem(w, err)
				return
			}
		}
		if c.user.imp != nil && !rt.impOK {
			if _, err := tx.Exec(`UPDATE impersonations SET writes=writes+1 WHERE id=?`, c.user.imp.ID); err != nil {
				writeProblem(w, err)
				return
			}
		}
		raw, err := json.Marshal(out)
		if err != nil {
			writeProblem(w, err)
			return
		}
		raw = append(raw, '\n')
		if _, err := tx.Exec(`INSERT INTO idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(?,?,?,?,?,?,?,?)`,
			c.user.actorID(), c.key, r.Method, r.URL.Path, hash, c.status, string(raw), stamp(s.now())); err != nil {
			writeProblem(w, err)
			return
		}
		if err := tx.Commit(); err != nil {
			writeProblem(w, err)
			return
		}
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.WriteHeader(c.status)
		_, _ = w.Write(raw)
	}
}

func writeHeaders(r *http.Request, noKey bool) error {
	if !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") {
		return fail(415, "unsupportedMedia", "Send the request as application/json.")
	}
	if noKey {
		return nil
	}
	key := r.Header.Get(idempotencyHeader)
	if key == "" {
		return fail(400, "idempotencyKeyRequired", "Send an Idempotency-Key header with every change.")
	}
	if len(key) > 120 {
		return fail(400, "badRequest", "The Idempotency-Key is too long.")
	}
	return nil
}

type replay struct {
	status int
	body   []byte
}

func findReplay(tx *sql.Tx, userID int64, key, method, path, hash string) (*replay, error) {
	var m, p, h, body string
	var status int
	err := tx.QueryRow(`SELECT method,path,body_hash,status,body FROM idempotency WHERE user_id=? AND key=?`, userID, key).Scan(&m, &p, &h, &status, &body)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	same := m == method && p == path && subtle.ConstantTimeCompare([]byte(h), []byte(hash)) == 1
	if !same {
		return nil, fail(422, "idempotencyKeyReused", "This Idempotency-Key was already used for a different request.")
	}
	return &replay{status, []byte(body)}, nil
}

// moment turns a stored RFC 3339 text into Unix milliseconds for JSON (COMMON 1.11); an
// empty or unreadable text is null.
func moment(text string) *int64 {
	t, err := time.Parse(time.RFC3339, text)
	if err != nil {
		return nil
	}
	ms := t.UnixMilli()
	return &ms
}
