package main

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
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
	sessionCookie  = "hd_session"
	idempotencyKey = "Idempotency-Key"
	timeLayout     = "2006-01-02T15:04:05Z"
	hashIterations = 20000
)

// User is the signed-in staff member as the API shows it. The hash never leaves the store.
type User struct {
	ID       int64  `json:"id"`
	Email    string `json:"email"`
	Name     string `json:"name"`
	Role     string `json:"role"`
	Active   bool   `json:"active"`
	Language string `json:"language"`
	Theme    string `json:"theme"`
}

func rank(role string) int {
	switch role {
	case "agent":
		return 1
	case "lead":
		return 2
	case "admin":
		return 3
	}
	return 0
}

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
		now: func() time.Time { return time.Now().UTC().Truncate(time.Second) }}
	s.routes()
	s.mux.HandleFunc("/", s.static)
	return s
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("X-Content-Type-Options", "nosniff")
	s.mux.ServeHTTP(w, r)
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

// audit records a write. Every handler that changes data calls it in the same transaction.
func (c *Ctx) audit(action, entity string, id int64, detail string) error {
	var actor sql.NullInt64
	name := "system"
	if c.user != nil {
		actor, name = sql.NullInt64{Int64: c.user.ID, Valid: true}, c.user.Name
	}
	_, err := c.db.Exec(`INSERT INTO audit(at,actor_id,actor_name,action,entity,entity_id,detail) VALUES(?,?,?,?,?,?,?)`,
		c.now.Format(timeLayout), actor, name, action, entity, id, detail)
	return err
}

// ---- passwords and sessions ----

func hashPassword(password string) (string, error) {
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		return "", err
	}
	return hashWith(password, salt)
}

func hashWith(password string, salt []byte) (string, error) {
	sum, err := pbkdf2.Key(sha256.New, password, salt, hashIterations, 32)
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("pbkdf2-sha256$%d$%s$%s", hashIterations, hex.EncodeToString(salt), hex.EncodeToString(sum)), nil
}

func checkPassword(stored, password string) bool {
	parts := strings.Split(stored, "$")
	if len(parts) != 4 {
		return false
	}
	salt, err := hex.DecodeString(parts[2])
	if err != nil {
		return false
	}
	again, err := hashWith(password, salt)
	return err == nil && subtle.ConstantTimeCompare([]byte(again), []byte(stored)) == 1
}

func newToken() string {
	b := make([]byte, 32)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func (s *Server) authenticate(r *http.Request) (*User, error) {
	ck, err := r.Cookie(sessionCookie)
	if err != nil || ck.Value == "" {
		return nil, nil
	}
	var u User
	var active int
	err = s.db.QueryRow(`SELECT u.id,u.email,u.name,u.role,u.active,u.language,u.theme FROM sessions s JOIN users u ON u.id=s.user_id WHERE s.token=? AND s.expires>? AND u.active=1`,
		ck.Value, s.now().Format(timeLayout)).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &active, &u.Language, &u.Theme)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	u.Active = active == 1
	return &u, nil
}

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
