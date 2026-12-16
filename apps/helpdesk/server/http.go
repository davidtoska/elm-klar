package main

import (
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
)

const (
	idempotencyKey = "Idempotency-Key"
	timeLayout     = "2006-01-02T15:04:05Z"
)

// Problem is every error the API returns (COMMON 1.11): a status, a stable code, a
// message, and field messages keyed by the JSON field name. nb is the Norwegian message;
// the one in the request's language is chosen when the answer is written.
type Problem struct {
	Status  int               `json:"-"`
	Code    string            `json:"code"`
	Message string            `json:"message"`
	Fields  map[string]string `json:"fields"`
	Current any               `json:"current,omitempty"`
	nb      string
}

func (p *Problem) Error() string { return p.Message }

// fail makes a Problem with its message in both languages, side by side.
func fail(status int, code, en, nb string) error {
	return &Problem{Status: status, Code: code, Message: en, Fields: map[string]string{}, nb: nb}
}

// invalid is a 422 with one message per field; the messages are already in the request's
// language (made with c.say).
func invalid(fields map[string]string) error {
	return &Problem{Status: 422, Code: "validation", Message: "Some fields need attention.", Fields: fields, nb: "Noen felt må rettes."}
}

func oneInvalid(field, message string) error { return invalid(map[string]string{field: message}) }

// Server holds the shared state of the HTTP handlers.
type Server struct {
	store  *Store
	db     *sql.DB
	public string
	now    func() time.Time
	demo   bool
	mu     sync.Mutex // one writer at a time: SQLite has one anyway
	mux    *http.ServeMux
	table  []route

	attemptsMu sync.Mutex
	attempts   map[string][]time.Time // failed sign-ins per address (COMMON 1.5)
}

func newServer(store *Store, public string, demo bool) *Server {
	s := &Server{store: store, db: store.db, public: public, mux: http.NewServeMux(), now: realClock, demo: demo,
		attempts: map[string][]time.Time{}}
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
	key  string // the request's Idempotency-Key, copied into its audit rows
	// audited is set by c.audit; a write that commits without it gets a generic row.
	audited bool
	// onFailure, when a handler sets it, runs in its own transaction after the request
	// failed and its transaction rolled back.
	onFailure func(DB) error
	// cause says why a ticket changed when it was not a person's own act ("macro:3").
	cause string
	// The restricted queues this user may not see (queues.go), read once per request.
	hidden       []int64
	hiddenKnown  bool
	hiddenFailed bool
}

type handler func(c *Ctx) (any, error)

type created struct{ value any }
type empty struct{}

// wantsNorwegian reads Accept-Language: the first language the client names decides.
func wantsNorwegian(r *http.Request) bool {
	for _, part := range strings.Split(r.Header.Get("Accept-Language"), ",") {
		tag := strings.ToLower(strings.TrimSpace(strings.SplitN(part, ";", 2)[0]))
		if tag == "" || tag == "*" {
			continue
		}
		return strings.HasPrefix(tag, "nb") || strings.HasPrefix(tag, "no") || strings.HasPrefix(tag, "nn")
	}
	return false
}

// say picks the message in the request's language (COMMON 1.13).
func (c *Ctx) say(en, nb string) string {
	if wantsNorwegian(c.r) {
		return nb
	}
	return en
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

// fileResult is the answer of a route that sends a file (the CSV exports).
type fileResult struct {
	contentType, name string
	body              []byte
}

func writeResult(w http.ResponseWriter, res any) {
	if f, ok := res.(fileResult); ok {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Content-Type", f.contentType)
		w.Header().Set("Content-Disposition", `attachment; filename="`+f.name+`"`)
		_, _ = w.Write(f.body)
		return
	}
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

func writeProblem(w http.ResponseWriter, r *http.Request, err error) {
	var p *Problem
	if !errors.As(err, &p) {
		fmt.Fprintln(os.Stderr, "helpdesk: internal error:", err)
		p = &Problem{Status: 500, Code: "internal", Message: "Something went wrong on the server.", Fields: map[string]string{}, nb: "Noe gikk galt på tjeneren."}
	}
	out := *p
	if out.Fields == nil {
		out.Fields = map[string]string{}
	}
	if r != nil && wantsNorwegian(r) && p.nb != "" {
		out.Message = p.nb
	}
	raw, _ := json.Marshal(out)
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(p.Status)
	_, _ = w.Write(append(raw, '\n'))
}

// decode reads the JSON request body. A field the server does not know is a 400.
func (c *Ctx) decode(v any) error {
	d := json.NewDecoder(c.r.Body)
	d.DisallowUnknownFields()
	if err := d.Decode(v); err != nil {
		return fail(400, "badRequest", "The request body is not valid JSON.", "Forespørselen er ikke gyldig JSON.")
	}
	return nil
}

func (c *Ctx) pathID(name string) (int64, error) {
	id, err := strconv.ParseInt(c.r.PathValue(name), 10, 64)
	if err != nil || id < 1 {
		return 0, fail(404, "notFound", "Not found.", "Fant ikke siden.")
	}
	return id, nil
}

func (c *Ctx) query(name string) string { return strings.TrimSpace(c.r.URL.Query().Get(name)) }

func (s *Server) static(w http.ResponseWriter, r *http.Request) {
	if strings.HasPrefix(r.URL.Path, "/api/") {
		writeProblem(w, r, fail(404, "notFound", "Not found.", "Fant ikke siden."))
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
