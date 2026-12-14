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
	"mime"
	"net/http"
	"os"
	"path"
	"strconv"
	"strings"
	"sync"
	"time"

	"klar-campus/public"
)

const (
	sessionCookie   = "campus_session"
	maxBody         = 1 << 20
	sessionLifetime = 12 * time.Hour
	permPublic      = "public"  // needs no session
	permSession     = "session" // any signed-in user
)

// Problem is the one error body (COMMON 1.11).
type Problem struct {
	Status  int               `json:"-"`
	Code    string            `json:"code"`
	Message string            `json:"message"`
	Fields  map[string]string `json:"fields"`
	Current any               `json:"current,omitempty"`
}

func (p *Problem) Error() string { return p.Message }

func problem(status int, code, message string) *Problem {
	return &Problem{Status: status, Code: code, Message: message, Fields: map[string]string{}}
}

type handler func(*Ctx) (any, error)

type Server struct {
	store    *Store
	now      func() time.Time
	demo     bool
	public   string // directory; empty means the embedded files
	mux      *http.ServeMux
	routes   []route
	mu       sync.Mutex
	failures map[string][]time.Time
}

func newServer(store *Store, now func() time.Time, demo bool, publicDir string) *Server {
	s := &Server{store: store, now: now, demo: demo, public: publicDir, mux: http.NewServeMux(), failures: map[string][]time.Time{}}
	s.routes = routeTable(s)
	for _, r := range s.routes {
		s.mux.HandleFunc(r.method+" "+r.pattern, s.wrap(r))
	}
	s.mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) {
		writeProblem(w, problem(404, "notFound", "No such route."))
	})
	return s
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	h := w.Header()
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Referrer-Policy", "same-origin")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Cross-Origin-Opener-Policy", "same-origin")
	h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
	h.Set("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
	if strings.HasPrefix(r.URL.Path, "/api/") {
		h.Set("Cache-Control", "no-store")
		s.mux.ServeHTTP(w, r)
		return
	}
	h.Set("Cache-Control", "no-cache")
	s.static(w, r)
}

func (s *Server) static(w http.ResponseWriter, r *http.Request) {
	var files fs.FS = public.Files
	if s.public != "" {
		files = os.DirFS(s.public)
	}
	name := strings.TrimPrefix(path.Clean("/"+r.URL.Path), "/")
	if name == "" {
		name = "index.html"
	}
	data, err := fs.ReadFile(files, name)
	if err != nil {
		name = "index.html"
		data, err = fs.ReadFile(files, name)
		if err != nil {
			http.Error(w, "Not found", 404)
			return
		}
	}
	if path.Ext(name) == ".html" {
		// The page itself is never kept by the back/forward cache: after sign-out, Back must not show data.
		w.Header().Set("Cache-Control", "no-store")
	}
	if t := mime.TypeByExtension(path.Ext(name)); t != "" {
		w.Header().Set("Content-Type", t)
	}
	_, _ = w.Write(data)
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	if v != nil {
		_ = json.NewEncoder(w).Encode(v)
	}
}

func writeProblem(w http.ResponseWriter, err error) {
	var p *Problem
	if errors.As(err, &p) {
		writeJSON(w, p.Status, p)
		return
	}
	log.Printf("campus: %v", err)
	writeJSON(w, 500, problem(500, "internal", "The server could not complete the request."))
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
	lang    string
	status  int
	audited bool
}

func (c *Ctx) now() time.Time { return c.s.now() }

func (c *Ctx) say(en, nb string) string {
	if c.lang == "nb" {
		return nb
	}
	return en
}

func langOf(r *http.Request) string {
	al := strings.ToLower(strings.TrimSpace(r.Header.Get("Accept-Language")))
	if strings.HasPrefix(al, "nb") || strings.HasPrefix(al, "no") || strings.HasPrefix(al, "nn") {
		return "nb"
	}
	return "en"
}

func (c *Ctx) decode(v any) error {
	d := json.NewDecoder(bytes.NewReader(c.body))
	d.DisallowUnknownFields()
	if err := d.Decode(v); err != nil {
		return problem(400, "badRequest", c.say("The request body is not valid.", "Forespørselen er ugyldig."))
	}
	if d.More() {
		return problem(400, "badRequest", c.say("Only one JSON value is allowed.", "Bare én JSON-verdi er tillatt."))
	}
	return nil
}

func (c *Ctx) pathID(name string) (int64, error) {
	id, err := strconv.ParseInt(c.r.PathValue(name), 10, 64)
	if err != nil || id <= 0 {
		return 0, c.notFound()
	}
	return id, nil
}

func (c *Ctx) notFound() error {
	return problem(404, "notFound", c.say("That record does not exist.", "Posten finnes ikke."))
}

func (c *Ctx) forbidden(permission string) error {
	p := problem(403, "forbidden", c.say("Your role may not do this. It needs "+permission+".", "Rollen din har ikke lov til dette. Det krever "+permission+"."))
	return p
}

func (c *Ctx) require(permission string) error {
	if c.user == nil || !c.user.can(permission) {
		return c.forbidden(permission)
	}
	return nil
}

func (c *Ctx) q(name string) string { return strings.TrimSpace(c.r.URL.Query().Get(name)) }

func (c *Ctx) csvParam(name string) []string {
	var out []string
	for _, part := range strings.Split(c.q(name), ",") {
		if part = strings.TrimSpace(part); part != "" {
			out = append(out, part)
		}
	}
	return out
}

// fieldErrors collects every field problem of a request before answering 422.
type fieldErrors struct {
	c      *Ctx
	fields map[string]string
}

func (c *Ctx) validator() *fieldErrors { return &fieldErrors{c: c, fields: map[string]string{}} }

func (v *fieldErrors) add(field, message string) {
	if _, ok := v.fields[field]; !ok {
		v.fields[field] = message
	}
}

func (v *fieldErrors) err() error {
	if len(v.fields) == 0 {
		return nil
	}
	return &Problem{Status: 422, Code: "validation", Message: v.c.say("Some fields need attention.", "Noen felt må rettes."), Fields: v.fields}
}

func (c *Ctx) invalidParam(name, en, nb string) error {
	p := problem(422, "validation", c.say("Some fields need attention.", "Noen felt må rettes."))
	p.Fields[name] = c.say(en, nb)
	return p
}

// authenticate resolves the cookie to a user whose account is active.
func (s *Server) authenticate(r *http.Request, db DB) (*User, error) {
	cookie, err := r.Cookie(sessionCookie)
	if err != nil || cookie.Value == "" {
		return nil, problem(401, "unauthenticated", say(langOf(r), "Sign in to continue.", "Logg inn for å fortsette."))
	}
	u, err := loadUserBySession(db, hashToken(cookie.Value), s.now())
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, problem(401, "unauthenticated", say(langOf(r), "Your session has ended. Sign in again.", "Økten er avsluttet. Logg inn på nytt."))
		}
		return nil, err
	}
	return u, nil
}

func say(lang, en, nb string) string {
	if lang == "nb" {
		return nb
	}
	return en
}

func isJSON(r *http.Request) bool {
	t, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
	return err == nil && t == "application/json"
}

func sameOrigin(r *http.Request) bool {
	o := r.Header.Get("Origin")
	if o == "" {
		return true
	}
	return strings.HasSuffix(o, "//"+r.Host)
}

// prepare does what every non-GET route does first: session, permission, origin, media type, body.
func (s *Server) prepare(w http.ResponseWriter, r *http.Request, permission string, needJSON bool) (*Ctx, error) {
	c := &Ctx{w: w, r: r, s: s, db: s.store.db, lang: langOf(r)}
	if permission != permPublic {
		u, err := s.authenticate(r, s.store.db)
		if err != nil {
			return nil, err
		}
		c.user = u
		if permission != permSession && !u.can(permission) {
			return nil, c.forbidden(permission)
		}
	}
	if r.Method == http.MethodGet {
		return c, nil
	}
	if !sameOrigin(r) {
		return nil, problem(403, "forbidden", c.say("The request origin does not match.", "Opprinnelsen til forespørselen stemmer ikke."))
	}
	if needJSON && !isJSON(r) {
		return nil, problem(415, "unsupportedMedia", c.say("Send application/json.", "Send application/json."))
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
	if err != nil {
		return nil, problem(413, "payloadTooLarge", c.say("The request body is too large.", "Forespørselen er for stor."))
	}
	c.body = body
	return c, nil
}

// read registers a GET.
func (s *Server) read(permission string, h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, err := s.prepare(w, r, permission, false)
		if err == nil {
			var out any
			if out, err = h(c); err == nil {
				writeJSON(w, 200, out)
				return
			}
		}
		writeProblem(w, err)
	}
}

// query registers a POST that only reads: JSON body, permission, no key, no transaction, no audit.
func (s *Server) query(permission string, h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, err := s.prepare(w, r, permission, true)
		if err == nil {
			var out any
			if out, err = h(c); err == nil {
				writeJSON(w, 200, out)
				return
			}
		}
		writeProblem(w, err)
	}
}

// write registers a change: key, one transaction with the audit rows and the stored answer.
func (s *Server) write(permission string, h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, err := s.prepare(w, r, permission, true)
		if err != nil {
			writeProblem(w, err)
			return
		}
		key := r.Header.Get("Idempotency-Key")
		if key == "" || len(key) > 120 {
			writeProblem(w, problem(400, "idempotencyKeyRequired", c.say("Writes need an Idempotency-Key header of 1 to 120 characters.", "Endringer trenger en Idempotency-Key på 1 til 120 tegn.")))
			return
		}
		c.key = key
		sum := sha256.Sum256(append([]byte(r.Method+" "+r.URL.Path+"\n"), c.body...))
		hash := hex.EncodeToString(sum[:])
		status, out, replay, err := s.transact(c, hash, h)
		if err != nil {
			writeProblem(w, err)
			return
		}
		if replay {
			w.Header().Set("Idempotent-Replay", "true")
		}
		if status == http.StatusNoContent {
			w.WriteHeader(status)
			return
		}
		writeJSON(w, status, out)
	}
}

func (s *Server) transact(c *Ctx, hash string, h handler) (int, any, bool, error) {
	tx, err := s.store.db.Begin()
	if err != nil {
		return 0, nil, false, err
	}
	defer tx.Rollback()
	var storedHash, storedBody string
	var storedStatus int
	err = tx.QueryRow(`SELECT body_hash,status,body FROM idempotency WHERE user_id=? AND key=?`, c.user.ID, c.key).Scan(&storedHash, &storedStatus, &storedBody)
	if err == nil {
		if storedHash != hash {
			p := problem(422, "idempotencyKeyReused", c.say("This Idempotency-Key was used for a different request.", "Denne Idempotency-Key er brukt for en annen forespørsel."))
			p.Fields["Idempotency-Key"] = c.say("Use a new key.", "Bruk en ny nøkkel.")
			return 0, nil, false, p
		}
		return storedStatus, json.RawMessage(storedBody), true, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return 0, nil, false, err
	}
	c.db = tx
	c.status = 200
	out, err := h(c)
	if err != nil {
		return 0, nil, false, err
	}
	if !c.audited {
		if err = c.audit("request.write", "request", 0, c.r.Method+" "+c.r.URL.Path, nil); err != nil {
			return 0, nil, false, err
		}
	}
	raw := ""
	if out != nil {
		b, e := json.Marshal(out)
		if e != nil {
			return 0, nil, false, e
		}
		raw = string(b)
	}
	if _, err = tx.Exec(`INSERT INTO idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(?,?,?,?,?,?,?,?)`,
		c.user.ID, c.key, c.r.Method, c.r.URL.Path, hash, c.status, raw, formatMoment(c.now())); err != nil {
		return 0, nil, false, err
	}
	if err = tx.Commit(); err != nil {
		return 0, nil, false, err
	}
	return c.status, out, false, nil
}

// pruneIdempotency deletes keys older than 24 hours.
func pruneIdempotency(db DB, now time.Time) error {
	_, err := db.Exec(`DELETE FROM idempotency WHERE at < ?`, formatMoment(now.Add(-24*time.Hour)))
	return err
}
