package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
	_ "time/tzdata" // so Europe/Oslo works on every machine, Windows included
)

const (
	sessionCookie     = "people_session"
	idempotencyHeader = "Idempotency-Key"
	maxBody           = 1 << 20
)

type Server struct {
	db     *sql.DB
	public string
	now    func() time.Time
	demo   bool
	mux    *http.ServeMux
	routes []routeDef

	grantsMu sync.RWMutex
	grants   map[string]map[string]bool // role -> permission, from role_permissions

	rollMu   sync.Mutex
	rolledTo string // the day roll-forward has reached

	mu       sync.Mutex
	failures map[string][]time.Time // failed sign-ins per address, for the throttle
}

type User struct {
	ID         int64  `json:"id"`
	EmployeeID int64  `json:"employeeId"`
	Email      string `json:"email"`
	Name       string `json:"name"`
	Role       string `json:"role"`

	grants map[string]bool // the role's permissions when the request began
}

// apiErr is the one error shape of the API (COMMON 1.11).
type apiErr struct {
	Status  int               `json:"-"`
	Code    string            `json:"code"`
	Message string            `json:"message"`
	Fields  map[string]string `json:"fields"`
	Current any               `json:"current,omitempty"`
}

func (e *apiErr) Error() string { return e.Message }

func httpErr(status int, code, message string) *apiErr {
	return &apiErr{Status: status, Code: code, Message: message, Fields: map[string]string{}}
}

func fieldErrors(fields map[string]string) *apiErr {
	e := httpErr(422, "validation", "Check the highlighted fields.")
	e.Fields = fields
	return e
}

func forbidden() *apiErr { return httpErr(403, "forbidden", "You are not allowed to do this.") }
func notFound(what string) *apiErr {
	return httpErr(404, "notFound", what+" was not found.")
}

// req is the context of one request (COMMON's Ctx).
type req struct {
	w       http.ResponseWriter
	r       *http.Request
	s       *Server
	user    *User
	body    []byte
	audited bool

	afterCommit []func() // run once a write has committed
}

func (q *req) decode(dst any) error {
	dec := json.NewDecoder(bytes.NewReader(q.body))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return httpErr(400, "badRequest", "The request body is not valid JSON for this operation: "+err.Error())
	}
	return nil
}

func (q *req) pathID(name string) (int64, error) {
	id, err := strconv.ParseInt(q.r.PathValue(name), 10, 64)
	if err != nil || id < 1 {
		return 0, notFound("The record")
	}
	return id, nil
}

func (q *req) param(name string) string { return strings.TrimSpace(q.r.URL.Query().Get(name)) }

func (q *req) intParam(name string, fallback int) int {
	n, err := strconv.Atoi(q.param(name))
	if err != nil {
		return fallback
	}
	return n
}

// now and today are the server's clock, never time.Now (COMMON 1.2).
func (q *req) now() time.Time { return q.s.now() }
func (q *req) today() string  { return q.s.today() }

// handler is shared by reads (db is the pool) and writes (db is the request's transaction).
type handler func(q *req, db DB) (any, error)

// created answers 201.
type created struct{ body any }

func (s *Server) stamp() string { return s.now().UTC().Format(time.RFC3339) }

var osloZone = func() *time.Location {
	loc, err := time.LoadLocation("Europe/Oslo")
	if err != nil {
		return time.UTC
	}
	return loc
}()

// today is the company's calendar day: the date in Europe/Oslo.
func (s *Server) today() string { return s.now().In(osloZone).Format("2006-01-02") }

// ---- moments ----

// Moment is a moment stored as UTC RFC 3339 text. In JSON it is Unix
// milliseconds, or null when there is none (COMMON 1.11). Every field named at or
// ending in At has this type.
type Moment string

func (m Moment) MarshalJSON() ([]byte, error) {
	if m == "" {
		return []byte("null"), nil
	}
	for _, layout := range []string{time.RFC3339, "2006-01-02 15:04:05", "2006-01-02"} {
		if t, err := time.Parse(layout, string(m)); err == nil {
			return []byte(strconv.FormatInt(millis(t), 10)), nil
		}
	}
	return nil, fmt.Errorf("moment %q is not a time", string(m))
}

// millis is the one place that turns a time into the number JSON carries.
func millis(t time.Time) int64 { return t.UnixMilli() }

// ---- answers ----

func writeRaw(w http.ResponseWriter, status int, raw []byte) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	w.Write(append(raw, '\n'))
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	raw, err := json.Marshal(v)
	if err != nil {
		writeError(w, nil, err)
		return
	}
	writeRaw(w, status, raw)
}

// writeError answers a problem, in Norwegian when the request asks for it.
func writeError(w http.ResponseWriter, r *http.Request, err error) {
	var e *apiErr
	if !errors.As(err, &e) {
		e = httpErr(500, "internal", "Something went wrong on the server.")
		fmt.Fprintln(os.Stderr, "internal error:", err)
	}
	writeJSON(w, e.Status, localized(r, e))
}

// ---- static files ----

func (s *Server) static(w http.ResponseWriter, r *http.Request) {
	name := filepath.Clean(strings.TrimPrefix(r.URL.Path, "/"))
	if name == "." {
		name = "index.html"
	}
	full := filepath.Join(s.public, name)
	if info, err := os.Stat(full); err != nil || info.IsDir() {
		if filepath.Ext(name) != "" {
			http.NotFound(w, r)
			return
		}
		full = filepath.Join(s.public, "index.html") // client-side routes
	}
	w.Header().Set("Cache-Control", "no-cache")
	http.ServeFile(w, r, full)
}

const contentSecurityPolicy = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"

// ServeHTTP sets the security headers on every answer and refuses a write
// whose Origin is not this host.
func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	h := w.Header()
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Referrer-Policy", "same-origin")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Cross-Origin-Opener-Policy", "same-origin")
	h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
	h.Set("Content-Security-Policy", contentSecurityPolicy)
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		if origin := r.Header.Get("Origin"); origin != "" && !sameHost(origin, r.Host) {
			writeError(w, r, forbidden())
			return
		}
	}
	s.mux.ServeHTTP(w, r)
}

func sameHost(origin, host string) bool {
	rest := origin
	if i := strings.Index(origin, "://"); i >= 0 {
		rest = origin[i+3:]
	}
	return rest == host
}
