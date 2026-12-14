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
	"mime"
	"mime/multipart"
	"net/http"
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
	maxKeyLength      = 120
)

// Server holds what every handler needs. Handlers read the clock through c.now().
type Server struct {
	store   *Store
	public  string
	dataDir string
	demo    bool
	now     func() time.Time
	mux     *http.ServeMux
	table   []route
}

type user struct {
	ID       int64   `json:"id"`
	Email    string  `json:"email"`
	Name     string  `json:"name"`
	Role     string  `json:"role"`
	DriverID *int64  `json:"driverId"`
	Depots   []int64 `json:"-"`
}

// part is one part of a multipart upload, in the order it was sent.
type part struct {
	Name, Filename string
	Data           []byte
}

// Ctx is one request: the transaction or pool to use, the user, the body already read.
type Ctx struct {
	w        http.ResponseWriter
	r        *http.Request
	db       querier
	u        *user
	s        *Server
	status   int
	body     []byte
	parts    []part
	key      string
	audited  bool
	auditErr error
}

type fieldError struct {
	Field   string
	Message string
}

// apiErr is the flat Problem of COMMON 1.11: the whole error body and nothing else.
type apiErr struct {
	Status  int               `json:"-"`
	Code    string            `json:"code"`
	Message string            `json:"message"`
	Fields  map[string]string `json:"fields"`
	Current any               `json:"current,omitempty"`
}

func (e *apiErr) Error() string { return e.Code + ": " + e.Message }

func apiError(status int, code, message string) *apiErr {
	return &apiErr{Status: status, Code: code, Message: message, Fields: map[string]string{}}
}

// validation reports every field problem at once; the first message of a field wins.
func validation(fields ...fieldError) *apiErr {
	e := apiError(422, "validation", "Some fields need attention.")
	for _, f := range fields {
		if _, seen := e.Fields[f.Field]; !seen {
			e.Fields[f.Field] = f.Message
		}
	}
	return e
}

func fieldProblem(field, message string) *apiErr { return validation(fieldError{field, message}) }

func notFound() error { return apiError(404, "notFound", "No such record.") }

func conflict(message string) error { return apiError(409, "conflict", message) }

// conflictWith is a 409 that carries the record as it is now.
func conflictWith(message string, current any) error {
	e := apiError(409, "conflict", message)
	e.Current = current
	return e
}

type handler func(c *Ctx) (any, error)

func buildServer(store *Store, public, dataDir string, demo bool) *Server {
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

func (c *Ctx) now() time.Time { return c.s.now() }

// today is the local calendar date of the server's clock, as the plan's `*_on` columns hold it.
func (s *Server) today() string { return s.now().UTC().Format("2006-01-02") }

// The four ways to register a route. There is no other way to reach the mux.

func (s *Server) read(pattern, permission string, h handler) {
	s.register(route{kind: kindRead, pattern: pattern, permission: permission, handler: h})
}

func (s *Server) write(pattern, permission string, h handler) {
	s.register(route{kind: kindWrite, pattern: pattern, permission: permission, handler: h})
}

func (s *Server) query(pattern, permission string, h handler) {
	s.register(route{kind: kindQuery, pattern: pattern, permission: permission, handler: h})
}

func (s *Server) upload(pattern, permission string, maxBytes int64, h handler) {
	s.register(route{kind: kindUpload, pattern: pattern, permission: permission, maxBytes: maxBytes, handler: h})
}

const (
	kindRead   = "read"
	kindWrite  = "write"
	kindQuery  = "query"
	kindUpload = "upload"
)

// route is one row of the route table; pattern is "METHOD /path".
type route struct {
	kind       string
	pattern    string
	permission string
	maxBytes   int64
	handler    handler
}

func (rt route) method() string { return strings.SplitN(rt.pattern, " ", 2)[0] }

func (s *Server) register(rt route) {
	if !knownPermission(rt.permission) {
		panic("route " + rt.pattern + " has no known permission")
	}
	method := rt.method()
	switch rt.kind {
	case kindRead:
		if method != "GET" {
			panic("read route " + rt.pattern + " must be GET")
		}
	case kindWrite:
		if method == "GET" {
			panic("write route " + rt.pattern + " must not be GET")
		}
	case kindQuery, kindUpload:
		if method != "POST" {
			panic(rt.kind + " route " + rt.pattern + " must be POST")
		}
	default:
		panic("unknown route kind " + rt.kind)
	}
	s.table = append(s.table, rt)
	s.mux.HandleFunc(rt.pattern, s.wrap(rt))
}

func (s *Server) wrap(rt route) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		u := s.currentUser(r)
		if u == nil {
			respondError(w, apiError(401, "unauthenticated", "Sign in to continue."))
			return
		}
		if !u.can(rt.permission) {
			respondError(w, apiError(403, "forbidden", "You need the permission "+rt.permission+" to do this."))
			return
		}
		c := &Ctx{w: w, r: r, u: u, s: s, status: 200}
		if rt.kind == kindRead {
			c.db = s.store.db
			result, err := rt.handler(c)
			respond(w, c.status, result, err)
			return
		}
		if err := c.readBody(rt); err != nil {
			respondError(w, err)
			return
		}
		if rt.kind == kindQuery {
			c.db = s.store.db
			result, err := rt.handler(c)
			respond(w, c.status, result, err)
			return
		}
		s.runWrite(c, rt)
	}
}

// readBody checks the content type, applies the size cap and reads the body (or the parts).
func (c *Ctx) readBody(rt route) error {
	limit := int64(maxBody)
	if rt.kind == kindUpload {
		limit = rt.maxBytes
	}
	media, params, _ := mime.ParseMediaType(c.r.Header.Get("Content-Type"))
	c.r.Body = http.MaxBytesReader(c.w, c.r.Body, limit)
	if rt.kind == kindUpload {
		if media != "multipart/form-data" || params["boundary"] == "" {
			return apiError(415, "unsupportedMedia", "Send the file as multipart/form-data.")
		}
		reader := multipart.NewReader(c.r.Body, params["boundary"])
		for {
			p, err := reader.NextPart()
			if err == io.EOF {
				return nil
			}
			if err != nil {
				return readFailure(err)
			}
			data, err := io.ReadAll(p)
			if err != nil {
				return readFailure(err)
			}
			c.parts = append(c.parts, part{Name: p.FormName(), Filename: p.FileName(), Data: data})
		}
	}
	if media != "application/json" {
		return apiError(415, "unsupportedMedia", "Send the body as application/json.")
	}
	raw, err := io.ReadAll(c.r.Body)
	if err != nil {
		return readFailure(err)
	}
	c.body = raw
	return nil
}

func readFailure(err error) error {
	var tooBig *http.MaxBytesError
	if errors.As(err, &tooBig) {
		return apiError(413, "payloadTooLarge", "The request is too large.")
	}
	return apiError(400, "badRequest", "The request body could not be read.")
}

// bodyHash is the hash that decides whether a retry is the same request. An upload hashes
// its parts (name, file name, bytes), not the raw body, because the boundary changes.
func (c *Ctx) bodyHash() string {
	h := sha256.New()
	if len(c.parts) > 0 {
		for _, p := range c.parts {
			fmt.Fprintf(h, "%d:%s|%d:%s|%d|", len(p.Name), p.Name, len(p.Filename), p.Filename, len(p.Data))
			h.Write(p.Data)
		}
	} else {
		h.Write(c.body)
	}
	return hex.EncodeToString(h.Sum(nil))
}

// runWrite runs a write in one transaction with the idempotency check, the handler's
// changes, the audit rows and the stored answer. Any error rolls everything back.
func (s *Server) runWrite(c *Ctx, rt route) {
	key := c.r.Header.Get(idempotencyHeader)
	if key == "" || len(key) > maxKeyLength {
		respondError(c.w, apiError(400, "idempotencyKeyRequired", "Send an Idempotency-Key header (1 to 120 characters) with every write."))
		return
	}
	c.key = key
	method, path, hash := c.r.Method, c.r.URL.Path, c.bodyHash()
	tx, err := s.store.db.Begin()
	if err != nil {
		respondError(c.w, err)
		return
	}
	defer tx.Rollback()
	var storedMethod, storedPath, storedHash, storedBody string
	var storedStatus int
	err = tx.QueryRow("SELECT method,path,body_hash,status,body FROM idempotency WHERE user_id=? AND key=?", c.u.ID, key).
		Scan(&storedMethod, &storedPath, &storedHash, &storedStatus, &storedBody)
	if err == nil {
		if storedMethod != method || storedPath != path || storedHash != hash {
			respondError(c.w, apiError(422, "idempotencyKeyReused", "This Idempotency-Key was already used for another request."))
			return
		}
		writeReplay(c.w, storedStatus, []byte(storedBody))
		return
	}
	if !errors.Is(err, sql.ErrNoRows) {
		respondError(c.w, err)
		return
	}
	c.db = tx
	result, err := rt.handler(c)
	if err != nil {
		respondError(c.w, err)
		return
	}
	if !c.audited {
		parts := strings.Split(strings.Trim(path, "/"), "/")
		entity := "request"
		if len(parts) > 1 {
			entity = strings.TrimSuffix(parts[1], "s")
		}
		c.audit(entity+"."+strings.ToLower(method), entity, 0, method+" "+path, nil)
	}
	if c.auditErr != nil {
		respondError(c.w, c.auditErr)
		return
	}
	var body []byte
	if result == nil {
		c.status = 204
	} else if body, err = json.Marshal(result); err != nil {
		respondError(c.w, err)
		return
	}
	if _, err = tx.Exec("INSERT INTO idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(?,?,?,?,?,?,?,?)",
		c.u.ID, key, method, path, hash, c.status, string(body), c.now().UTC().Format(time.RFC3339Nano)); err != nil {
		respondError(c.w, err)
		return
	}
	if err = tx.Commit(); err != nil {
		respondError(c.w, err)
		return
	}
	writeStored(c.w, c.status, body)
}

func writeReplay(w http.ResponseWriter, status int, body []byte) {
	w.Header().Set("Idempotent-Replay", "true")
	writeStored(w, status, body)
}

// writeStored writes an answer exactly as it is stored, so a replay is byte for byte the first answer.
func writeStored(w http.ResponseWriter, status int, body []byte) {
	if status == http.StatusNoContent {
		w.WriteHeader(status)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_, _ = w.Write(body)
}

func respond(w http.ResponseWriter, status int, result any, err error) {
	if err != nil {
		respondError(w, err)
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

// respondError writes the Problem. A Go error that is not an apiErr is a 500 and its text
// is never sent.
func respondError(w http.ResponseWriter, err error) {
	var e *apiErr
	if !errors.As(err, &e) {
		var tooBig *http.MaxBytesError
		if errors.As(err, &tooBig) {
			e = apiError(413, "payloadTooLarge", "The request is too large.")
		} else {
			fmt.Fprintln(os.Stderr, "internal error:", err)
			e = apiError(500, "internal", "Something went wrong on the server.")
		}
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(e.Status)
	_ = json.NewEncoder(w).Encode(e)
}

func contains(list []string, v string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}

// decode reads the JSON body; unknown fields are rejected so typos fail loudly.
func (c *Ctx) decode(into any) error {
	dec := json.NewDecoder(bytes.NewReader(c.body))
	dec.DisallowUnknownFields()
	if err := dec.Decode(into); err != nil {
		return apiError(400, "badRequest", "The request body is not valid: "+err.Error())
	}
	return nil
}

func (c *Ctx) pathID(name string) (int64, error) {
	id, err := strconv.ParseInt(c.r.PathValue(name), 10, 64)
	if err != nil || id < 1 {
		return 0, notFound()
	}
	return id, nil
}

func token() string {
	b := make([]byte, 24)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func isDate(v string) bool {
	_, err := time.Parse("2006-01-02", v)
	return err == nil
}

func nextDay(d string) string {
	t, _ := time.Parse("2006-01-02", d)
	return t.AddDate(0, 0, 1).Format("2006-01-02")
}

// millis turns a stored RFC 3339 text into the Unix milliseconds of the JSON (COMMON 1.11).
func millis(stored string) int64 {
	t, err := time.Parse(time.RFC3339Nano, stored)
	if err != nil {
		return 0
	}
	return t.UnixMilli()
}

func splitList(v string) []string {
	var out []string
	for _, part := range strings.Split(v, ",") {
		if part = strings.TrimSpace(part); part != "" {
			out = append(out, part)
		}
	}
	return out
}

func (s *Server) routes() {
	s.registerAuth()
	s.registerTable()
	// An unknown /api/ path is a JSON 404 Problem, not the HTML page.
	s.mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) { respondError(w, notFound()) })
}
