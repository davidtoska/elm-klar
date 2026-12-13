package main

import (
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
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
	idempotencyHeader = "Idempotency-Key"
	sessionCookie     = "fleet_session"
	maxBody           = 1 << 20
)

type Server struct {
	store   *Store
	public  string
	dataDir string
	demo    bool
	now     func() time.Time
	mux     *http.ServeMux
}

type user struct {
	ID       int64  `json:"id"`
	Email    string `json:"email"`
	Name     string `json:"name"`
	Role     string `json:"role"`
	DriverID *int64 `json:"driverId"`
}

type request struct {
	w      http.ResponseWriter
	r      *http.Request
	db     querier
	u      *user
	s      *Server
	status int
}

type fieldError struct {
	Field   string `json:"field"`
	Message string `json:"message"`
}

type apiErr struct {
	Status  int          `json:"-"`
	Code    string       `json:"code"`
	Message string       `json:"message"`
	Fields  []fieldError `json:"fields,omitempty"`
}

func (e *apiErr) Error() string { return e.Code + ": " + e.Message }

func apiError(status int, code, message string) *apiErr {
	return &apiErr{Status: status, Code: code, Message: message}
}

func validation(fields ...fieldError) *apiErr {
	return &apiErr{Status: 422, Code: "validation", Message: "Some fields need attention.", Fields: fields}
}

func fieldProblem(field, message string) *apiErr { return validation(fieldError{field, message}) }

type handler func(q *request) (any, error)

func newServer(store *Store, public, dataDir string, demo bool) *Server {
	s := &Server{store: store, public: public, dataDir: dataDir, demo: demo, now: time.Now, mux: http.NewServeMux()}
	s.routes()
	return s
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if strings.HasPrefix(r.URL.Path, "/api/") {
		w.Header().Set("Cache-Control", "no-store")
		s.mux.ServeHTTP(w, r)
		return
	}
	s.static(w, r)
}

func (s *Server) static(w http.ResponseWriter, r *http.Request) {
	clean := strings.TrimPrefix(filepath.ToSlash(filepath.Clean("/"+r.URL.Path)), "/")
	if clean != "" && clean != "index.html" {
		file := filepath.Join(s.public, filepath.FromSlash(clean))
		if info, err := os.Stat(file); err == nil && !info.IsDir() {
			http.ServeFile(w, r, file)
			return
		}
	}
	http.ServeFile(w, r, filepath.Join(s.public, "index.html"))
}

// handle registers a handler. Writes run in one transaction with the idempotency
// check, the handler's changes and the audit entries; any error rolls it all back.
func (s *Server) handle(pattern string, h handler, roles ...string) {
	method := strings.SplitN(pattern, " ", 2)[0]
	write := method != "GET"
	s.mux.HandleFunc(pattern, func(w http.ResponseWriter, r *http.Request) {
		u := s.currentUser(r)
		if u == nil {
			respondError(w, apiError(401, "unauthenticated", "Sign in to continue."))
			return
		}
		if len(roles) > 0 && !contains(roles, u.Role) {
			respondError(w, apiError(403, "forbidden", "Your role may not do this."))
			return
		}
		limit := int64(maxBody)
		if strings.HasSuffix(pattern, "/files") {
			limit = 8 << 20
		}
		r.Body = http.MaxBytesReader(w, r.Body, limit)
		q := &request{w: w, r: r, u: u, s: s, status: 200}
		if !write {
			q.db = s.store.db
			result, err := h(q)
			respond(w, q.status, result, err)
			return
		}
		key := r.Header.Get(idempotencyHeader)
		if key == "" || len(key) > 200 {
			respondError(w, apiError(400, "idempotencyKeyRequired", "Send an Idempotency-Key header (1 to 200 characters) with every write."))
			return
		}
		scope := fmt.Sprintf("%d %s %s", u.ID, method, r.URL.Path)
		tx, err := s.store.db.Begin()
		if err != nil {
			respondError(w, err)
			return
		}
		defer tx.Rollback()
		if rp, err := findReplay(tx, key, scope); err != nil {
			respondError(w, err)
			return
		} else if rp != nil {
			writeReplay(w, rp)
			return
		}
		q.db = tx
		result, err := h(q)
		if err != nil {
			respondError(w, err)
			return
		}
		body, _ := json.Marshal(result)
		if result == nil {
			q.status, body = 204, nil
		}
		if err := storeReplay(tx, key, scope, q.status, body); err != nil {
			respondError(w, err)
			return
		}
		if err := tx.Commit(); err != nil {
			respondError(w, err)
			return
		}
		respond(w, q.status, result, nil)
	})
}

type replay struct {
	status int
	body   []byte
}

func findReplay(tx *sql.Tx, key, scope string) (*replay, error) {
	var stored, body string
	var status int
	err := tx.QueryRow("SELECT scope,status,body FROM idempotency WHERE key=?", key).Scan(&stored, &status, &body)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	if stored != scope {
		return nil, apiError(422, "idempotencyKeyReused", "This Idempotency-Key was already used for another request.")
	}
	return &replay{status, []byte(body)}, nil
}

func storeReplay(tx *sql.Tx, key, scope string, status int, body []byte) error {
	_, err := tx.Exec("INSERT INTO idempotency(key,scope,status,body,at) VALUES(?,?,?,?,?)", key, scope, status, string(body), time.Now().UTC().Format(time.RFC3339Nano))
	return err
}

func writeReplay(w http.ResponseWriter, rp *replay) {
	w.Header().Set("Idempotent-Replay", "true")
	if rp.status == http.StatusNoContent {
		w.WriteHeader(rp.status)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(rp.status)
	_, _ = w.Write(rp.body)
}

func respond(w http.ResponseWriter, status int, result any, err error) {
	if err != nil {
		respondError(w, err)
		return
	}
	if _, raw := result.(rawDone); raw {
		return
	}
	if result == nil {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(result)
}

func respondError(w http.ResponseWriter, err error) {
	var e *apiErr
	if !errors.As(err, &e) {
		var tooBig *http.MaxBytesError
		if errors.As(err, &tooBig) {
			e = apiError(413, "tooLarge", "The request is too large.")
		} else {
			e = apiError(500, "internal", "Something went wrong on the server.")
		}
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(e.Status)
	_ = json.NewEncoder(w).Encode(map[string]any{"error": e})
}

func contains(list []string, v string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}

// decode reads a JSON body; unknown fields are rejected so typos fail loudly.
func (q *request) decode(into any) error {
	raw, err := io.ReadAll(q.r.Body)
	if err != nil {
		return err
	}
	dec := json.NewDecoder(strings.NewReader(string(raw)))
	dec.DisallowUnknownFields()
	if err := dec.Decode(into); err != nil {
		return apiError(400, "badRequest", "The request body is not valid: "+err.Error())
	}
	return nil
}

func (q *request) pathID(name string) (int64, error) {
	id, err := strconv.ParseInt(q.r.PathValue(name), 10, 64)
	if err != nil || id < 1 {
		return 0, apiError(404, "notFound", "No such record.")
	}
	return id, nil
}

func (q *request) audit(action, entity string, id int64, detail string) {
	_, _ = q.db.Exec("INSERT INTO audit_log(at,user_id,user_name,role,action,entity,entity_id,detail) VALUES(?,?,?,?,?,?,?,?)",
		q.s.now().UTC().Format(time.RFC3339), q.u.ID, q.u.Name, q.u.Role, action, entity, id, detail)
}

func (s *Server) today() string { return s.now().UTC().Format("2006-01-02") }

func token() string {
	b := make([]byte, 24)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

// listParams are the shared paging and sorting parameters of every list.
type listParams struct {
	Page, Size int
	Sort, Dir  string
	Query      url.Values
}

func (q *request) listParams(sorts map[string]string, defaultSort string) (listParams, error) {
	v := q.r.URL.Query()
	p := listParams{Page: 1, Size: 25, Dir: "asc", Query: v}
	if raw := v.Get("page"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 {
			return p, fieldProblem("page", "Page must be 1 or more.")
		}
		p.Page = n
	}
	if raw := v.Get("size"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > 200 {
			return p, fieldProblem("size", "Size must be between 1 and 200.")
		}
		p.Size = n
	}
	p.Sort = v.Get("sort")
	if p.Sort == "" {
		p.Sort = defaultSort
	}
	if _, ok := sorts[p.Sort]; !ok {
		return p, fieldProblem("sort", "Unknown sort column "+p.Sort+".")
	}
	switch v.Get("dir") {
	case "", "asc":
	case "desc":
		p.Dir = "desc"
	default:
		return p, fieldProblem("dir", "Direction must be asc or desc.")
	}
	return p, nil
}

type where struct {
	parts []string
	args  []any
}

func (w *where) add(clause string, args ...any) {
	w.parts = append(w.parts, clause)
	w.args = append(w.args, args...)
}

func (w *where) sql() string {
	if len(w.parts) == 0 {
		return ""
	}
	return " WHERE " + strings.Join(w.parts, " AND ")
}

// like escapes % and _ so a search for "50%" finds that text.
func like(text string) string {
	r := strings.NewReplacer(`\`, `\\`, "%", `\%`, "_", `\_`)
	return "%" + r.Replace(text) + "%"
}

type page struct {
	Items any `json:"items"`
	Total int `json:"total"`
	Page  int `json:"page"`
	Size  int `json:"size"`
}

// pagedQuery runs a counted, sorted, paged list. selectSQL ends before WHERE;
// countSQL is the matching "SELECT COUNT(*) FROM ..." prefix.
func (q *request) paged(p listParams, sorts map[string]string, w *where, countSQL, selectSQL string, scan func(*sql.Rows) (any, error)) (any, error) {
	var total int
	if err := q.db.QueryRow(countSQL+w.sql(), w.args...).Scan(&total); err != nil {
		return nil, err
	}
	order := sorts[p.Sort] + " " + strings.ToUpper(p.Dir) + ", 1 ASC"
	args := append(append([]any{}, w.args...), p.Size, (p.Page-1)*p.Size)
	rows, err := q.db.Query(selectSQL+w.sql()+" ORDER BY "+order+" LIMIT ? OFFSET ?", args...)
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
	return page{items, total, p.Page, p.Size}, nil
}

func notFound() error { return apiError(404, "notFound", "No such record.") }

func conflict(message string) error { return apiError(409, "conflict", message) }

func isDate(v string) bool {
	_, err := time.Parse("2006-01-02", v)
	return err == nil
}

func isTime(v string) bool {
	_, err := time.Parse(time.RFC3339, v)
	return err == nil
}

func (s *Server) routes() {
	s.registerAuth()
	s.registerOrders()
	s.registerFleet()
	s.registerRoutes()
	s.registerReports()
}
