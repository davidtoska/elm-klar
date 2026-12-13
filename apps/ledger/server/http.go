package main

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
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

// permissions maps a permission to the roles that hold it.
var permissions = map[string][]string{
	"read":    {"accountant", "controller", "viewer"},
	"post":    {"accountant", "controller"},
	"approve": {"controller"},
	"audit":   {"controller"},
}

func (u *User) can(permission string) bool {
	for _, r := range permissions[permission] {
		if r == u.Role {
			return true
		}
	}
	return false
}

// Ctx is what a handler sees. db is the pool for reads and the open transaction for writes.
type Ctx struct {
	w      http.ResponseWriter
	r      *http.Request
	db     DB
	user   *User
	status int
	today  string
}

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
	return writeAudit(c.db, c.user, action, entity, id, detail)
}

func writeAudit(db DB, u *User, action, entity string, id int64, detail string) error {
	var uid any
	name := "system"
	if u != nil {
		uid, name = u.ID, u.Name
	}
	_, err := db.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,detail) VALUES(?,?,?,?,?,?,?)`,
		time.Now().UTC().Format(time.RFC3339Nano), uid, name, action, entity, id, detail)
	return err
}

type handler func(c *Ctx) (any, error)

// Server wires the routes.
type Server struct {
	store  *Store
	public string
	mux    *http.ServeMux
	today  func() time.Time
}

func newServer(store *Store, public string) *Server {
	s := &Server{store: store, public: public, mux: http.NewServeMux(), today: func() time.Time { return time.Now().UTC() }}
	s.routes()
	return s
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Referrer-Policy", "same-origin")
	s.mux.ServeHTTP(w, r)
}

func (s *Server) routes() {
	m := s.mux
	m.HandleFunc("POST /api/session", s.login)
	m.HandleFunc("DELETE /api/session", s.write("read", logout))
	m.HandleFunc("GET /api/me", s.read("read", me))
	m.HandleFunc("GET /api/meta", s.read("read", meta))

	m.HandleFunc("GET /api/accounts", s.read("read", listAccounts))
	m.HandleFunc("GET /api/accounts/tree", s.read("read", accountTree))
	m.HandleFunc("POST /api/accounts", s.write("post", createAccount))
	m.HandleFunc("GET /api/accounts/{id}", s.read("read", getAccount))
	m.HandleFunc("PUT /api/accounts/{id}", s.write("post", updateAccount))

	m.HandleFunc("GET /api/journal", s.read("read", listJournal))
	m.HandleFunc("POST /api/journal", s.write("post", createJournal))
	m.HandleFunc("GET /api/journal/{id}", s.read("read", getJournal))
	m.HandleFunc("POST /api/journal/{id}/reverse", s.write("approve", reverseJournal))

	m.HandleFunc("GET /api/customers", s.read("read", listCustomers))
	m.HandleFunc("POST /api/customers", s.write("post", createCustomer))
	m.HandleFunc("GET /api/customers/{id}", s.read("read", getCustomer))
	m.HandleFunc("PUT /api/customers/{id}", s.write("post", updateCustomer))

	m.HandleFunc("GET /api/invoices", s.read("read", listInvoices))
	m.HandleFunc("POST /api/invoices", s.write("post", createInvoice))
	m.HandleFunc("GET /api/invoices/{id}", s.read("read", getInvoice))
	m.HandleFunc("PUT /api/invoices/{id}", s.write("post", updateInvoice))
	m.HandleFunc("DELETE /api/invoices/{id}", s.write("post", deleteInvoice))
	m.HandleFunc("POST /api/invoices/{id}/issue", s.write("post", issueInvoice))
	m.HandleFunc("POST /api/invoices/{id}/credit-note", s.write("post", creditInvoice))
	m.HandleFunc("POST /api/invoices/{id}/payments", s.write("post", payInvoice))

	m.HandleFunc("GET /api/bank", s.read("read", listBank))
	m.HandleFunc("POST /api/bank/{id}/reconcile", s.write("post", reconcileBank))

	m.HandleFunc("GET /api/periods", s.read("read", listPeriods))
	m.HandleFunc("POST /api/periods/{id}/request-close", s.write("post", requestClose))
	m.HandleFunc("POST /api/periods/{id}/approve-close", s.write("approve", approveClose))
	m.HandleFunc("POST /api/periods/{id}/reject-close", s.write("approve", rejectClose))

	m.HandleFunc("GET /api/reports/dashboard", s.read("read", dashboard))
	m.HandleFunc("GET /api/reports/vat", s.read("read", vatReport))
	m.HandleFunc("GET /api/reports/aged-receivables", s.read("read", agedReceivables))
	m.HandleFunc("GET /api/reports/trial-balance", s.read("read", trialBalance))
	m.HandleFunc("GET /api/audit", s.read("audit", listAudit))
	m.HandleFunc("GET /api/search", s.read("read", search))

	m.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) {
		writeProblem(w, fail(404, "notFound", "No such API route."))
	})
	m.HandleFunc("/", s.static)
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

func (s *Server) authenticate(r *http.Request) (*User, error) {
	token := ""
	if c, err := r.Cookie(sessionCookie); err == nil {
		token = c.Value
	}
	if h := r.Header.Get("Authorization"); strings.HasPrefix(h, "Bearer ") {
		token = strings.TrimPrefix(h, "Bearer ")
	}
	if token == "" {
		return nil, fail(401, "unauthenticated", "Sign in to continue.")
	}
	var u User
	var expires string
	err := s.store.db.QueryRow(`SELECT u.id,u.email,u.name,u.role,s.expires FROM sessions s JOIN users u ON u.id=s.user_id WHERE s.token=? AND u.active=1`, token).
		Scan(&u.ID, &u.Email, &u.Name, &u.Role, &expires)
	if err == sql.ErrNoRows {
		return nil, fail(401, "unauthenticated", "Your session has ended. Sign in again.")
	}
	if err != nil {
		return nil, err
	}
	if t, e := time.Parse(time.RFC3339, expires); e != nil || t.Before(time.Now()) {
		return nil, fail(401, "unauthenticated", "Your session has ended. Sign in again.")
	}
	return &u, nil
}

// read wraps a GET handler: it needs a session with the permission, and uses the pool.
func (s *Server) read(permission string, h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		u, err := s.authenticate(r)
		if err == nil && !u.can(permission) {
			err = fail(403, "forbidden", "Your role may not do this.")
		}
		if err != nil {
			writeProblem(w, err)
			return
		}
		c := &Ctx{w: w, r: r, db: s.store.db, user: u, status: 200, today: s.today().Format("2006-01-02")}
		out, err := h(c)
		if err != nil {
			writeProblem(w, err)
			return
		}
		writeJSON(w, c.status, out)
	}
}

// write wraps a POST, PUT or DELETE handler. It requires JSON and an Idempotency-Key,
// runs the handler in one transaction, and stores the response under the key in that
// same transaction: a retry with the same key and body gets the stored response and
// writes nothing. Failed requests store nothing.
func (s *Server) write(permission string, h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		u, err := s.authenticate(r)
		if err == nil && !u.can(permission) {
			err = fail(403, "forbidden", "Your role may not do this.")
		}
		if err == nil {
			err = requireWriteHeaders(r)
		}
		if err != nil {
			writeProblem(w, err)
			return
		}
		body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 1<<20))
		if err != nil {
			writeProblem(w, fail(400, "badRequest", "The request body is too large or unreadable."))
			return
		}
		r.Body = io.NopCloser(bytes.NewReader(body))
		key := r.Header.Get(idempotencyHeader)
		sum := sha256.Sum256(body)
		scope := strconv.FormatInt(u.ID, 10) + " " + r.Method + " " + r.URL.Path + " " + hex.EncodeToString(sum[:])

		tx, err := s.store.db.Begin()
		if err != nil {
			writeProblem(w, err)
			return
		}
		defer func() { _ = tx.Rollback() }()
		replayed, err := findReplay(tx, key, scope)
		if err != nil {
			writeProblem(w, err)
			return
		}
		if replayed != nil {
			w.Header().Set("Idempotent-Replay", "true")
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.Header().Set("Cache-Control", "no-store")
			w.WriteHeader(replayed.status)
			_, _ = w.Write(replayed.body)
			return
		}
		c := &Ctx{w: w, r: r, db: tx, user: u, status: 200, today: s.today().Format("2006-01-02")}
		out, err := h(c)
		if err != nil {
			writeProblem(w, err)
			return
		}
		raw, err := json.Marshal(out)
		if err != nil {
			writeProblem(w, err)
			return
		}
		raw = append(raw, '\n')
		if _, err := tx.Exec(`INSERT INTO idempotency(key,scope,status,body,at) VALUES(?,?,?,?,?)`, key, scope, c.status, string(raw), now()); err != nil {
			writeProblem(w, err)
			return
		}
		if err := tx.Commit(); err != nil {
			writeProblem(w, err)
			return
		}
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		w.WriteHeader(c.status)
		_, _ = w.Write(raw)
	}
}

func requireWriteHeaders(r *http.Request) error {
	if !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") {
		return fail(415, "unsupportedMedia", "Send the request as application/json.")
	}
	key := r.Header.Get(idempotencyHeader)
	if key == "" {
		return fail(400, "idempotencyKeyRequired", "Send an Idempotency-Key header with every change.")
	}
	if len(key) > 120 {
		return fail(400, "idempotencyKeyInvalid", "The Idempotency-Key is too long.")
	}
	return nil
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

func newToken() string {
	b := make([]byte, 24)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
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
