package main

import (
	"bytes"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"log"
	"math/rand/v2"
	"mime"
	"net/http"
	"path"
	"strings"
	"sync"
	"time"
)

const (
	sessionCookie   = "pulse_session"
	idempotencyKey  = "Idempotency-Key"
	maxBody         = 1 << 20
	sessionLifetime = 12 * time.Hour
	// signedIn is the "permission" of a route that needs a session and nothing more.
	signedIn = "@signedIn"
)

// Problem is the error body of every failed request (COMMON 1.11).
type Problem struct {
	Status  int               `json:"-"`
	Code    string            `json:"code"`
	Message string            `json:"message"`
	Fields  map[string]string `json:"fields"`
	Current any               `json:"current,omitempty"`
}

func (p *Problem) Error() string { return p.Message }

type Server struct {
	store *Store
	files fs.FS
	mux   *http.ServeMux
	demo  bool
	// now is the clock of every handler; main sets it from --clock, tests set it.
	now func() time.Time
	// wall is the real clock, used only by the sign-in throttle, which must not stand still under a
	// frozen demo clock.
	wall func() time.Time
	// clk is the virtual or frozen clock (nil on the wall clock); simMode is off, real, virtual or
	// frozen; stepMu serialises steps (ticker and /simulator/step) and guards rng.
	clk         *simClock
	simMode     string
	simRunning  bool
	simInterval time.Duration
	stepMu      sync.Mutex
	rng         *rand.Rand
	routes      []route
	failures    struct {
		sync.Mutex
		at map[string][]time.Time
	}
}

// User is the signed-in person.
type User struct {
	ID       int64      `json:"id"`
	Name     string     `json:"name"`
	Email    string     `json:"email"`
	Role     string     `json:"role"`
	Title    string     `json:"title"`
	TimeZone string     `json:"timeZone"`
	Version  int        `json:"version"`
	Teams    []UserTeam `json:"teams"`
}

type UserTeam struct {
	ID     int64  `json:"id"`
	Key    string `json:"key"`
	Name   string `json:"name"`
	IsLead bool   `json:"isLead"`
}

// Ctx is one request. In a write, c.db is the transaction.
type Ctx struct {
	w       http.ResponseWriter
	r       *http.Request
	s       *Server
	user    *User
	db      DB
	body    []byte
	key     string
	status  int
	audited bool
}

func (c *Ctx) now() time.Time { return c.s.now() }

func (c *Ctx) fail(status int, code, en, nb string) error {
	return &Problem{Status: status, Code: code, Message: c.say(en, nb), Fields: map[string]string{}}
}

func (c *Ctx) invalid(fields map[string]string) error {
	return &Problem{Status: 422, Code: "validation", Message: c.say("Some fields need attention.", "Noen felt trenger oppmerksomhet."), Fields: fields}
}

func (c *Ctx) notFound() error {
	return c.fail(404, "notFound", "That record does not exist.", "Den posten finnes ikke.")
}

func (c *Ctx) decode(v any) error {
	d := json.NewDecoder(bytes.NewReader(c.body))
	d.DisallowUnknownFields()
	if err := d.Decode(v); err != nil {
		return c.fail(400, "badRequest", "The request body is not valid JSON for this route.", "Innholdet i forespørselen er ikke gyldig for denne ruten.")
	}
	if d.More() {
		return c.fail(400, "badRequest", "Only one JSON value is permitted.", "Bare én JSON-verdi er tillatt.")
	}
	return nil
}

func (c *Ctx) q(name string) string { return strings.TrimSpace(c.r.URL.Query().Get(name)) }

func (c *Ctx) can(permission string) bool { return c.user != nil && c.user.can(permission) }

// require answers 403 naming the permission.
func (c *Ctx) require(permission string) error {
	if c.can(permission) {
		return nil
	}
	return c.fail(403, "forbidden", "Your role may not do this. It needs "+permission+".", "Rollen din har ikke lov til dette. Den trenger "+permission+".")
}

func respond(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	if v != nil {
		_ = json.NewEncoder(w).Encode(v)
	}
}

func respondError(c *Ctx, w http.ResponseWriter, err error) {
	var p *Problem
	if errors.As(err, &p) {
		respond(w, p.Status, p)
		return
	}
	log.Printf("pulse: %s %s: %v", c.r.Method, c.r.URL.Path, err)
	respond(w, 500, &Problem{Code: "internal", Message: c.say("The server could not complete the request. Nothing was changed; try again.", "Tjeneren klarte ikke å fullføre forespørselen. Ingenting ble endret; prøv igjen."), Fields: map[string]string{}})
}

// serverOption changes a Server before its routes are registered.
type serverOption func(*Server)

// withClock gives the server a virtual or frozen clock; a frozen one registers /simulator/step.
func withClock(c *simClock) serverOption {
	return func(s *Server) {
		s.clk, s.now, s.simMode = c, c.now, c.mode
	}
}

// withTicker records that the ticker runs, and how often.
func withTicker(interval time.Duration) serverOption {
	return func(s *Server) {
		s.simRunning, s.simInterval = true, interval
		if s.simMode == "off" {
			s.simMode = "real"
		}
	}
}

func newServer(store *Store, files fs.FS, demo bool, now func() time.Time, opts ...serverOption) *Server {
	s := &Server{store: store, files: files, mux: http.NewServeMux(), demo: demo, now: now, wall: time.Now, simMode: "off"}
	s.rng = rand.New(rand.NewPCG(20260101, 7))
	s.failures.at = map[string][]time.Time{}
	for _, o := range opts {
		o(s)
	}
	s.register()
	return s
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
	if r.URL.Path == "/api" || strings.HasPrefix(r.URL.Path, "/api/") {
		h.Set("Cache-Control", "no-store")
		c := &Ctx{w: w, r: r, s: s}
		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			if origin := r.Header.Get("Origin"); origin != "" && !strings.HasSuffix(origin, "//"+r.Host) {
				respondError(c, w, c.fail(403, "forbidden", "The request origin does not match this application.", "Opprinnelsen til forespørselen samsvarer ikke med denne applikasjonen."))
				return
			}
		}
		if _, pattern := s.mux.Handler(r); pattern == "" {
			respondError(c, w, c.notFound())
			return
		}
		s.mux.ServeHTTP(w, r)
		return
	}
	h.Set("Cache-Control", "no-cache")
	s.static(w, r)
}

// static serves a file of the public directory, or index.html for every other path.
func (s *Server) static(w http.ResponseWriter, r *http.Request) {
	name := strings.TrimPrefix(path.Clean(r.URL.Path), "/")
	if name == "" || name == "." {
		name = "index.html"
	}
	data, err := fs.ReadFile(s.files, name)
	if err != nil {
		if path.Ext(name) != "" && name != "index.html" {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		name = "index.html"
		if data, err = fs.ReadFile(s.files, name); err != nil {
			w.WriteHeader(http.StatusNotFound)
			return
		}
	}
	if ct := mime.TypeByExtension(path.Ext(name)); ct != "" {
		w.Header().Set("Content-Type", ct)
	}
	_, _ = w.Write(data)
}

// authenticate returns the signed-in person or a 401.
func (s *Server) authenticate(c *Ctx) (*User, error) {
	cookie, err := c.r.Cookie(sessionCookie)
	if err != nil || cookie.Value == "" {
		return nil, c.fail(401, "unauthenticated", "Sign in to continue.", "Logg inn for å fortsette.")
	}
	var u User
	var expires string
	err = s.store.db.QueryRow(`SELECT u.id,u.name,u.email,u.role,u.title,u.time_zone,u.version,s.expires_at FROM sessions s JOIN users u ON u.id=s.user_id WHERE s.token_hash=? AND u.active=1`, hashToken(cookie.Value)).
		Scan(&u.ID, &u.Name, &u.Email, &u.Role, &u.Title, &u.TimeZone, &u.Version, &expires)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && !s.now().Before(parseStamp(expires))) {
		return nil, c.fail(401, "unauthenticated", "Your session has ended. Sign in again.", "Økten din er avsluttet. Logg inn på nytt.")
	}
	if err != nil {
		return nil, err
	}
	if u.Teams, err = teamsOf(s.store.db, u.ID); err != nil {
		return nil, err
	}
	return &u, nil
}

func teamsOf(db DB, userID int64) ([]UserTeam, error) {
	rows, err := db.Query(`SELECT t.id,t.key,t.name,m.is_lead FROM team_members m JOIN teams t ON t.id=m.team_id WHERE m.user_id=? ORDER BY t.name`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []UserTeam{}
	for rows.Next() {
		var t UserTeam
		if err = rows.Scan(&t.ID, &t.Key, &t.Name, &t.IsLead); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

type handler func(*Ctx) (any, error)

// serve builds the http handler of one route. kind is read, write, query, public or open (a route
// that handles the session itself: health, sign-in, the demo switch).
func (s *Server) serve(kind, permission string, h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c := &Ctx{w: w, r: r, s: s, db: s.store.db, status: 200}
		out, err := s.run(c, kind, permission, h)
		if err != nil {
			respondError(c, w, err)
			return
		}
		if _, done := out.(rawDone); done {
			return // the handler wrote the whole answer (a CSV)
		}
		if c.status == http.StatusNoContent {
			w.WriteHeader(c.status)
			return
		}
		respond(w, c.status, out)
	}
}

func (s *Server) run(c *Ctx, kind, permission string, h handler) (any, error) {
	if kind != "public" && kind != "open" {
		u, err := s.authenticate(c)
		if err != nil {
			return nil, err
		}
		c.user = u
		if permission != signedIn {
			if err = c.require(permission); err != nil {
				return nil, err
			}
		}
	}
	if c.r.Method == http.MethodGet || c.r.Method == http.MethodHead {
		return h(c)
	}
	body, err := io.ReadAll(http.MaxBytesReader(c.w, c.r.Body, maxBody))
	if err != nil {
		return nil, c.fail(413, "payloadTooLarge", "The request body is too large.", "Innholdet i forespørselen er for stort.")
	}
	c.body = body
	if (c.r.Method != http.MethodDelete || len(body) > 0) && !strings.HasPrefix(c.r.Header.Get("Content-Type"), "application/json") {
		return nil, c.fail(415, "unsupportedMedia", "Send the request as application/json.", "Send forespørselen som application/json.")
	}
	if kind != "write" {
		return h(c)
	}
	return s.transact(c, h)
}

// transact is the write wrapper: key, one transaction, audit rows, stored answer (COMMON 1.8).
func (s *Server) transact(c *Ctx, h handler) (any, error) {
	key := c.r.Header.Get(idempotencyKey)
	if key == "" || len(key) > 120 {
		return nil, &Problem{Status: 400, Code: "idempotencyKeyRequired", Message: c.say("Writes need an Idempotency-Key header of 1 to 120 characters.", "Endringer trenger en Idempotency-Key-header på 1 til 120 tegn."), Fields: map[string]string{}}
	}
	c.key = key
	sum := sha256.Sum256(append([]byte(c.r.Method+" "+c.r.URL.Path+"\n"), c.body...))
	hash := hex.EncodeToString(sum[:])
	tx, err := s.store.db.Begin()
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	var storedHash, storedBody, method, p string
	var storedStatus int
	err = tx.QueryRow(`SELECT body_hash,status,body,method,path FROM idempotency WHERE user_id=? AND key=?`, c.user.ID, key).Scan(&storedHash, &storedStatus, &storedBody, &method, &p)
	if err == nil {
		if storedHash != hash {
			return nil, &Problem{Status: 422, Code: "idempotencyKeyReused", Message: c.say("This Idempotency-Key was already used for a different request.", "Denne Idempotency-Key er brukt til en annen forespørsel."), Fields: map[string]string{}}
		}
		c.w.Header().Set("Idempotent-Replay", "true")
		c.status = storedStatus
		return json.RawMessage(storedBody), nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	c.db = tx
	out, err := h(c)
	if err != nil {
		return nil, err
	}
	if !c.audited {
		if err = c.audit("request."+strings.ToLower(c.r.Method), "request", "", c.r.Method+" "+c.r.URL.Path, nil); err != nil {
			return nil, err
		}
	}
	raw := ""
	if c.status != http.StatusNoContent {
		b, e := json.Marshal(out)
		if e != nil {
			return nil, e
		}
		raw = string(b)
	}
	if _, err = tx.Exec(`INSERT INTO idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(?,?,?,?,?,?,?,?)`, c.user.ID, key, c.r.Method, c.r.URL.Path, hash, c.status, raw, stamp(c.now())); err != nil {
		return nil, err
	}
	if err = tx.Commit(); err != nil {
		return nil, err
	}
	return out, nil
}
