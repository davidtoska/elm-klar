package main

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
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
	"time"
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
	mux    *http.ServeMux
}

type User struct {
	ID         int64  `json:"id"`
	EmployeeID int64  `json:"employeeId"`
	Email      string `json:"email"`
	Name       string `json:"name"`
	Role       string `json:"role"`
}

// apiErr is the one error shape of the API.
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

type req struct {
	w    http.ResponseWriter
	r    *http.Request
	s    *Server
	user *User
	body []byte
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

// handler is shared by reads (db is the pool) and writes (db is the request's transaction).
type handler func(q *req, db DB) (any, error)

// created answers 201.
type created struct{ body any }

type route struct {
	perm   string // permission key; "" = any signed-in user; "-" = public
	write  bool
	handle handler
}

func (s *Server) handle(pattern string, rt route) {
	s.mux.HandleFunc(pattern, func(w http.ResponseWriter, r *http.Request) {
		q := &req{w: w, r: r, s: s}
		if rt.perm != "-" {
			q.user = s.authenticate(r)
			if q.user == nil {
				writeError(w, httpErr(401, "unauthenticated", "Sign in to continue."))
				return
			}
			if rt.perm != "" && !can(q.user.Role, rt.perm) {
				writeError(w, forbidden())
				return
			}
		}
		if rt.write {
			raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
			if err != nil {
				writeError(w, httpErr(413, "tooLarge", "The request body is too large."))
				return
			}
			q.body = raw
			s.runWrite(q, rt)
			return
		}
		result, err := rt.handle(q, s.db)
		if err != nil {
			writeError(w, err)
			return
		}
		writeJSON(w, 200, result)
	})
}

func (s *Server) get(pattern, perm string, h handler) {
	s.handle("GET "+pattern, route{perm: perm, handle: h})
}
func (s *Server) post(pattern, perm string, h handler) {
	s.handle("POST "+pattern, route{perm: perm, write: true, handle: h})
}
func (s *Server) put(pattern, perm string, h handler) {
	s.handle("PUT "+pattern, route{perm: perm, write: true, handle: h})
}
func (s *Server) del(pattern, perm string, h handler) {
	s.handle("DELETE "+pattern, route{perm: perm, write: true, handle: h})
}

type replay struct {
	status int
	body   []byte
}

// runWrite runs a write handler in one transaction together with the audit rows
// it writes and the idempotency record. Failed requests store nothing.
func (s *Server) runWrite(q *req, rt route) {
	key := q.r.Header.Get(idempotencyHeader)
	if key == "" && rt.perm != "-" {
		writeError(q.w, httpErr(400, "idempotencyKeyRequired", "Send an Idempotency-Key header with every write."))
		return
	}
	if len(key) > 200 {
		writeError(q.w, httpErr(400, "idempotencyKeyInvalid", "The Idempotency-Key is too long."))
		return
	}
	tx, err := s.db.Begin()
	if err != nil {
		writeError(q.w, err)
		return
	}
	defer tx.Rollback()
	scope := ""
	if key != "" && q.user != nil {
		sum := sha256.Sum256(q.body)
		scope = fmt.Sprintf("%d %s %s %x", q.user.ID, q.r.Method, q.r.URL.Path, sum[:8])
		var stored string
		var status int
		var body string
		err := tx.QueryRow(`SELECT scope,status,body FROM idempotency WHERE key=?`, key).Scan(&stored, &status, &body)
		if err == nil {
			if stored != scope {
				writeError(q.w, httpErr(422, "idempotencyKeyReused", "This Idempotency-Key was already used for another request."))
				return
			}
			q.w.Header().Set("Idempotent-Replay", "true")
			if status == http.StatusNoContent {
				q.w.WriteHeader(status)
				return
			}
			writeRaw(q.w, status, []byte(body))
			return
		} else if !errors.Is(err, sql.ErrNoRows) {
			writeError(q.w, err)
			return
		}
	}
	result, err := rt.handle(q, tx)
	if err != nil {
		writeError(q.w, err)
		return
	}
	status := 200
	if c, ok := result.(created); ok {
		status, result = 201, c.body
	}
	var raw []byte
	if result == nil {
		status = 204
	} else if raw, err = json.Marshal(result); err != nil {
		writeError(q.w, err)
		return
	}
	if scope != "" {
		if _, err = tx.Exec(`INSERT INTO idempotency(key,scope,status,body,at) VALUES(?,?,?,?,?)`, key, scope, status, string(raw), s.stamp()); err != nil {
			writeError(q.w, err)
			return
		}
	}
	if err = tx.Commit(); err != nil {
		writeError(q.w, err)
		return
	}
	if status == 204 {
		q.w.WriteHeader(204)
		return
	}
	writeRaw(q.w, status, raw)
}

func (s *Server) stamp() string { return s.now().UTC().Format(time.RFC3339) }
func (s *Server) today() string { return s.now().UTC().Format("2006-01-02") }

func writeRaw(w http.ResponseWriter, status int, raw []byte) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	w.Write(append(raw, '\n'))
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	raw, err := json.Marshal(v)
	if err != nil {
		writeError(w, err)
		return
	}
	writeRaw(w, status, raw)
}

func writeError(w http.ResponseWriter, err error) {
	var e *apiErr
	if !errors.As(err, &e) {
		e = httpErr(500, "internal", "Something went wrong on the server.")
		fmt.Fprintln(os.Stderr, "internal error:", err)
	}
	writeJSON(w, e.Status, e)
}

// audit records a write in the same transaction as the write itself.
func (q *req) audit(db DB, action, entity string, entityID int64, summary string) error {
	_, err := db.Exec(`INSERT INTO audit(at,actor_id,actor_name,action,entity,entity_id,summary) VALUES(?,?,?,?,?,?,?)`,
		q.s.stamp(), q.user.EmployeeID, q.user.Name, action, entity, entityID, summary)
	return err
}

// ---- paging ----

type page struct {
	Items    any `json:"items"`
	Total    int `json:"total"`
	Page     int `json:"page"`
	PageSize int `json:"pageSize"`
}

type listSpec struct {
	sorts       map[string]string // sort key to SQL expression
	defaultSort string
	defaultDir  string
}

// order returns the validated ORDER BY, limit and offset of a list request.
func (q *req) paging(spec listSpec) (order string, pageNo, size, offset int, err error) {
	pageNo = q.intParam("page", 1)
	size = q.intParam("pageSize", 25)
	if pageNo < 1 || size < 1 || size > 200 {
		return "", 0, 0, 0, fieldErrors(map[string]string{"page": "page must be 1 or more and pageSize between 1 and 200"})
	}
	key := q.param("sort")
	if key == "" {
		key = spec.defaultSort
	}
	expr, ok := spec.sorts[key]
	if !ok {
		return "", 0, 0, 0, fieldErrors(map[string]string{"sort": "Unknown sort key " + key})
	}
	dir := strings.ToLower(q.param("dir"))
	if dir == "" {
		dir = spec.defaultDir
	}
	if dir != "asc" && dir != "desc" {
		return "", 0, 0, 0, fieldErrors(map[string]string{"dir": "dir must be asc or desc"})
	}
	// The id tie-breaker keeps paging stable.
	D := strings.ToUpper(dir)
	return strings.ReplaceAll(expr, ", ", " "+D+", ") + " " + D + ", 1 " + D, pageNo, size, (pageNo - 1) * size, nil
}

// filter collects WHERE clauses with their arguments.
type filter struct {
	clauses []string
	args    []any
}

func (f *filter) add(clause string, args ...any) {
	f.clauses = append(f.clauses, clause)
	f.args = append(f.args, args...)
}

func (f *filter) where() string {
	if len(f.clauses) == 0 {
		return ""
	}
	return " WHERE " + strings.Join(f.clauses, " AND ")
}

func likePattern(s string) string {
	r := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`)
	return "%" + strings.ToLower(r.Replace(s)) + "%"
}

// ---- sessions ----

func tokenHash(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func (s *Server) authenticate(r *http.Request) *User {
	token := ""
	if c, err := r.Cookie(sessionCookie); err == nil {
		token = c.Value
	}
	if h := r.Header.Get("Authorization"); strings.HasPrefix(h, "Bearer ") {
		token = strings.TrimPrefix(h, "Bearer ")
	}
	if token == "" {
		return nil
	}
	var u User
	err := s.db.QueryRow(`SELECT u.id,u.employee_id,u.email,e.first_name||' '||e.last_name,u.role
		FROM sessions x JOIN users u ON u.id=x.user_id JOIN employees e ON e.id=u.employee_id
		WHERE x.token_hash=? AND x.expires>?`, tokenHash(token), s.stamp()).Scan(&u.ID, &u.EmployeeID, &u.Email, &u.Name, &u.Role)
	if err != nil {
		return nil
	}
	return &u
}

type signInBody struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

func (s *Server) signIn(q *req, db DB) (any, error) {
	var in signInBody
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	if strings.TrimSpace(in.Email) == "" {
		fields["email"] = "Enter your email address."
	}
	if in.Password == "" {
		fields["password"] = "Enter your password."
	}
	if len(fields) > 0 {
		return nil, fieldErrors(fields)
	}
	var u User
	var hash string
	err := db.QueryRow(`SELECT u.id,u.employee_id,u.email,e.first_name||' '||e.last_name,u.role,u.password_hash
		FROM users u JOIN employees e ON e.id=u.employee_id WHERE u.email=?`, strings.TrimSpace(in.Email)).Scan(&u.ID, &u.EmployeeID, &u.Email, &u.Name, &u.Role, &hash)
	// Always verify something so that unknown users and wrong passwords take the same time.
	if errors.Is(err, sql.ErrNoRows) {
		hash = dummyHash
	} else if err != nil {
		return nil, err
	}
	okPassword := verifyPassword(in.Password, hash)
	if err != nil || !okPassword {
		return nil, httpErr(401, "badCredentials", "The email or password is not correct.")
	}
	var raw [24]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return nil, err
	}
	token := hex.EncodeToString(raw[:])
	expires := s.now().UTC().Add(12 * time.Hour)
	if _, err := db.Exec(`INSERT INTO sessions(token_hash,user_id,expires) VALUES(?,?,?)`, tokenHash(token), u.ID, expires.Format(time.RFC3339)); err != nil {
		return nil, err
	}
	q.user = &u
	if err := q.audit(db, "signin", "user", u.ID, u.Name+" signed in"); err != nil {
		return nil, err
	}
	http.SetCookie(q.w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteLaxMode, Expires: expires})
	return created{map[string]any{"token": token, "user": u, "expires": expires.Format(time.RFC3339)}}, nil
}

func (s *Server) signOut(q *req, db DB) (any, error) {
	token := ""
	if c, err := q.r.Cookie(sessionCookie); err == nil {
		token = c.Value
	}
	if h := q.r.Header.Get("Authorization"); strings.HasPrefix(h, "Bearer ") {
		token = strings.TrimPrefix(h, "Bearer ")
	}
	if _, err := db.Exec(`DELETE FROM sessions WHERE token_hash=?`, tokenHash(token)); err != nil {
		return nil, err
	}
	if err := q.audit(db, "signout", "user", q.user.ID, q.user.Name+" signed out"); err != nil {
		return nil, err
	}
	http.SetCookie(q.w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, MaxAge: -1})
	return nil, nil
}

// ---- preferences ----

// preferences are the person's choices as Klar's Settings.encodePreferences
// writes them: locale, mode (light, dark, system) and density. The table column
// for the mode is still called theme.
type preferences struct {
	Locale  string `json:"locale"`
	Mode    string `json:"mode"`
	Density string `json:"density"`
}

func (s *Server) me(q *req, db DB) (any, error) {
	p := preferences{"en", "system", "normal"}
	err := db.QueryRow(`SELECT locale,theme,density FROM preferences WHERE user_id=?`, q.user.ID).Scan(&p.Locale, &p.Mode, &p.Density)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	return map[string]any{"user": q.user, "preferences": p, "permissions": permissionsOf(q.user.Role)}, nil
}

func (s *Server) savePreferences(q *req, db DB) (any, error) {
	var p preferences
	if err := q.decode(&p); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	if p.Locale != "en" && p.Locale != "nb" {
		fields["locale"] = "Choose English (en) or Norwegian (nb)."
	}
	if p.Mode != "light" && p.Mode != "dark" && p.Mode != "system" {
		fields["mode"] = "Choose light, dark or system."
	}
	if p.Density != "comfortable" && p.Density != "normal" && p.Density != "compact" {
		fields["density"] = "Choose compact, normal or comfortable."
	}
	if len(fields) > 0 {
		return nil, fieldErrors(fields)
	}
	if _, err := db.Exec(`INSERT INTO preferences(user_id,locale,theme,density) VALUES(?,?,?,?)
		ON CONFLICT(user_id) DO UPDATE SET locale=excluded.locale, theme=excluded.theme, density=excluded.density`, q.user.ID, p.Locale, p.Mode, p.Density); err != nil {
		return nil, err
	}
	if err := q.audit(db, "update", "preferences", q.user.ID, "Changed preferences"); err != nil {
		return nil, err
	}
	return p, nil
}

// ---- static files ----

func (s *Server) static(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Content-Security-Policy", "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'")
	name := filepath.Clean(strings.TrimPrefix(r.URL.Path, "/"))
	if name == "." || strings.HasPrefix(r.URL.Path, "/api/") {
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

func newServer(db *sql.DB, public string, now func() time.Time) *Server {
	s := &Server{db: db, public: public, now: now, mux: http.NewServeMux()}
	s.handle("POST /api/session", route{perm: "-", write: true, handle: s.signIn})
	s.del("/api/session", "", s.signOut)
	s.get("/api/me", "", s.me)
	s.put("/api/me/preferences", "", s.savePreferences)
	s.get("/api/permissions", "", s.permissionsHandler)
	s.routesPeople()
	s.mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) {
		writeError(w, notFound("The endpoint"))
	})
	s.mux.HandleFunc("/", s.static)
	return s
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("X-Content-Type-Options", "nosniff")
	s.mux.ServeHTTP(w, r)
}
