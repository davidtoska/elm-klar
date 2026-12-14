package main

import (
	"bytes"
	"crypto/subtle"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

const (
	sessionCookie     = "ledger_session"
	idempotencyHeader = "Idempotency-Key"
	sessionLifetime   = 12 * time.Hour
)

// Problem is every API error. Fields maps a field name to a message the form can show;
// a line field is named "lines.1.debit".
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

// User is the signed-in person.
type User struct {
	ID    int64  `json:"id"`
	Email string `json:"email"`
	Name  string `json:"name"`
	Role  string `json:"role"`
}

// Ctx is what a handler sees. db is the pool for reads and the open transaction for writes.
type Ctx struct {
	w      http.ResponseWriter
	r      *http.Request
	db     DB
	user   *User
	status int
	today  string
	srv    *Server
}

// now is the server clock (COMMON 1.2): a handler never calls time.Now().
func (c *Ctx) now() time.Time { return c.srv.now() }

// stamp is now as stored text (UTC RFC 3339).
func (c *Ctx) stamp() string { return c.srv.now().UTC().Format(time.RFC3339) }

func (c *Ctx) str(name string) string { return strings.TrimSpace(c.r.URL.Query().Get(name)) }

func (c *Ctx) id() (int64, error) {
	id, err := strconv.ParseInt(c.r.PathValue("id"), 10, 64)
	if err != nil || id <= 0 {
		return 0, fail(404, "notFound", "Not found.")
	}
	return id, nil
}

func (c *Ctx) decode(into any) error {
	body, err := io.ReadAll(http.MaxBytesReader(c.w, c.r.Body, 1<<20))
	if err != nil {
		return fail(400, "badRequest", "The request body is too large or unreadable.")
	}
	dec := json.NewDecoder(bytes.NewReader(body))
	if err := dec.Decode(into); err != nil {
		return fail(400, "badRequest", "The request body is not valid JSON for this request.")
	}
	return nil
}

// audit writes one row to the audit log in the same transaction as the change.
func (c *Ctx) audit(action, entity string, id int64, detail string) error {
	return writeAudit(c.db, c.user, c.now(), action, entity, id, detail)
}

func writeAudit(db DB, u *User, at time.Time, action, entity string, id int64, detail string) error {
	var uid any
	name := "system"
	if u != nil {
		uid, name = u.ID, u.Name
	}
	_, err := db.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,detail) VALUES(?,?,?,?,?,?,?)`,
		at.UTC().Format(time.RFC3339Nano), uid, name, action, entity, id, detail)
	return err
}

type handler func(c *Ctx) (any, error)

// Server wires the routes. now is the one clock (main.go sets it from --clock, tests set it).
type Server struct {
	store    *Store
	public   string
	mux      *http.ServeMux
	now      func() time.Time
	demo     bool
	failures *throttle
}

// newServer builds the server; demo registers the two demo-only routes (COMMON 1.5).
func newServer(store *Store, public string, demo bool) *Server {
	s := &Server{store: store, public: public, mux: http.NewServeMux(), demo: demo, failures: &throttle{}}
	s.now = func() time.Time { return time.Now().UTC() }
	s.routes()
	return s
}

// ServeHTTP sets the headers of COMMON 1.16 on every answer and refuses a change that
// comes from another origin.
func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	h := w.Header()
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Referrer-Policy", "same-origin")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Cross-Origin-Opener-Policy", "same-origin")
	h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
	h.Set("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		if origin := r.Header.Get("Origin"); origin != "" {
			if u, err := url.Parse(origin); err != nil || u.Host != r.Host {
				writeProblem(w, fail(403, "forbidden", "The request comes from another origin."))
				return
			}
		}
	}
	s.mux.ServeHTTP(w, r)
}

// static serves the compiled client and falls back to index.html for client routes.
func (s *Server) static(w http.ResponseWriter, r *http.Request) {
	clean := filepath.Clean("/" + r.URL.Path)
	path := filepath.Join(s.public, filepath.FromSlash(clean))
	if info, err := os.Stat(path); err != nil || info.IsDir() {
		path = filepath.Join(s.public, "index.html")
	}
	w.Header().Set("Cache-Control", "no-cache")
	http.ServeFile(w, r, path)
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	raw, err := json.Marshal(v)
	if err != nil {
		writeProblem(w, fail(500, "internal", "Could not encode the response."))
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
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

type replay struct {
	status int
	body   []byte
}

func findReplay(tx *sql.Tx, key, scope string) (*replay, error) {
	var storedScope, body string
	var status int
	err := tx.QueryRow(`SELECT scope,status,body FROM idempotency WHERE key=?`, key).Scan(&storedScope, &status, &body)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	if subtle.ConstantTimeCompare([]byte(storedScope), []byte(scope)) != 1 {
		return nil, fail(422, "idempotencyKeyReused", "This Idempotency-Key was already used for a different request.")
	}
	return &replay{status, []byte(body)}, nil
}

// Page is the shape of every list reply.
type Page struct {
	Items    any `json:"items"`
	Total    int `json:"total"`
	Page     int `json:"page"`
	PageSize int `json:"pageSize"`
}

// listSpec describes one server-side list: a FROM clause, the selected columns, the
// WHERE conditions collected from the query string, and the columns the client may sort by.
type listSpec struct {
	columns     string
	from        string
	where       []string
	args        []any
	sorts       map[string]string
	defaultSort string
	defaultDir  string
}

func (l *listSpec) and(cond string, args ...any) {
	l.where = append(l.where, cond)
	l.args = append(l.args, args...)
}

// like adds a case-insensitive contains match over several columns.
func (l *listSpec) like(q string, columns ...string) {
	if q == "" {
		return
	}
	parts := make([]string, len(columns))
	args := make([]any, len(columns))
	esc := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q)
	for i, col := range columns {
		parts[i] = col + ` LIKE ? ESCAPE '\'`
		args[i] = "%" + esc + "%"
	}
	l.and("("+strings.Join(parts, " OR ")+")", args...)
}

func (c *Ctx) paged(l *listSpec, scan func(*sql.Rows) (any, error)) (*Page, error) {
	page, _ := strconv.Atoi(c.str("page"))
	if page < 1 {
		page = 1
	}
	size, _ := strconv.Atoi(c.str("pageSize"))
	if size < 1 {
		size = 25
	}
	if size > 200 {
		size = 200
	}
	sortKey, dir := c.str("sort"), strings.ToLower(c.str("dir"))
	expr, ok := l.sorts[sortKey]
	if !ok {
		expr, dir = l.sorts[l.defaultSort], l.defaultDir
	}
	if dir != "asc" && dir != "desc" {
		dir = "asc"
	}
	where := ""
	if len(l.where) > 0 {
		where = " WHERE " + strings.Join(l.where, " AND ")
	}
	var total int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM "+l.from+where, l.args...).Scan(&total); err != nil {
		return nil, err
	}
	query := "SELECT " + l.columns + " FROM " + l.from + where + " ORDER BY " + expr + " " + dir + ", 1 " + dir +
		" LIMIT " + strconv.Itoa(size) + " OFFSET " + strconv.Itoa((page-1)*size)
	rows, err := c.db.Query(query, l.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []any{}
	for rows.Next() {
		item, err := scan(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, item)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return &Page{Items: items, Total: total, Page: page, PageSize: size}, nil
}

// validDate reports whether s is a calendar date YYYY-MM-DD.
func validDate(s string) bool {
	_, err := time.Parse("2006-01-02", s)
	return err == nil
}

func (c *Ctx) dateFilter(l *listSpec, column string) {
	if from := c.str("from"); validDate(from) {
		l.and(column+" >= ?", from)
	}
	if to := c.str("to"); validDate(to) {
		l.and(column+" <= ?", to)
	}
}
