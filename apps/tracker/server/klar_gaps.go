package main

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Everything in this file is app code that klar-go does not offer yet. Each part says what
// is missing (KLAR-GO GAP) and is the only place that works around it.

// errMissing is the answer of a function that looks a record up without a request at hand
// (issueByID, loadIssue, projectDetail, sprintByID); missing turns it into klar's 404.
var errMissing = errors.New("no such record")

// missing wraps a handler so that errMissing becomes c.NotFound().
func missing(h klar.Handler[*Actor]) klar.Handler[*Actor] {
	return func(c *Ctx) (any, error) {
		out, err := h(c)
		if errors.Is(err, errMissing) {
			return nil, c.NotFound()
		}
		return out, err
	}
}

// KLAR-GO GAP: klar.Fields takes a field's text as two languages at the moment it is added.
// Code that collects finished messages in a map (bad := map[string]string{} filled with
// c.Say) turns the map into klar's 422 here.
func invalid(c *Ctx, fields map[string]string) error {
	f := c.Fields()
	for name, message := range fields {
		f.Add(name, message, message)
	}
	return f.Err()
}

// csv reads a comma-separated parameter (klar's Values without a list of allowed values
// never fails).
func csv(c *Ctx, name string) []string {
	v, _ := c.Values(name)
	return v
}

// KLAR-GO GAP: klar_audit has no method and path columns, and the audit list shows
// "POST /api/issues". The request goes into the row's detail instead.
func request(c *Ctx) map[string]string {
	return map[string]string{"method": c.R.Method, "path": c.R.URL.Path}
}

// KLAR-GO GAP: Ctx.Page defaults to 25 rows a page, and the lists of this application to 50.
// paged sets pageSize when the request names none, then pages.
func paged(c *Ctx, l *klar.List, scan func(*sql.Rows) (any, error)) (*klar.Page, error) {
	if q := c.R.URL.Query(); q.Get("pageSize") == "" {
		q.Set("pageSize", "50")
		c.R.URL.RawQuery = q.Encode()
	}
	return c.Page(l, scan)
}

// into adds the conditions of a where to a list as one condition.
func (w *where) into(l *klar.List) {
	if len(w.parts) > 0 {
		l.Where(strings.Join(w.parts, " AND "), w.args...)
	}
}

// KLAR-GO GAP: klar.Problem has no room for more than code, message, fields and current.
// A 409 conflict also names the changed fields (changedFields) and a refused bulk change
// lists the issues that cannot take it (failures); the client reads both. The handler leaves
// them in the request's context and the writer around klar adds them to the JSON body.
type BulkFailure struct {
	ID     int64             `json:"id"`
	Key    string            `json:"key"`
	Fields map[string]string `json:"fields"`
}

type extras struct {
	changedFields []string
	failures      []BulkFailure
	set           bool
}

type extrasKey struct{}

func withChangedFields(c *Ctx, p *Problem, fields []string) *Problem {
	if x, ok := c.R.Context().Value(extrasKey{}).(*extras); ok {
		x.changedFields, x.set = fields, true
	}
	return p
}

func withFailures(c *Ctx, p *Problem, failures []BulkFailure) *Problem {
	if x, ok := c.R.Context().Value(extrasKey{}).(*extras); ok {
		x.failures, x.set = failures, true
	}
	return p
}

type extraWriter struct {
	http.ResponseWriter
	x    *extras
	code int
}

func (e *extraWriter) WriteHeader(code int) {
	e.code = code
	if !(e.x.set && code >= 400) {
		e.ResponseWriter.WriteHeader(code)
	}
}

func (e *extraWriter) Write(b []byte) (int, error) {
	if e.x.set && e.code >= 400 {
		var m map[string]any
		if json.Unmarshal(b, &m) == nil {
			if e.x.changedFields != nil {
				m["changedFields"] = e.x.changedFields
			}
			if e.x.failures != nil {
				m["failures"] = e.x.failures
			}
			if out, err := json.Marshal(m); err == nil {
				e.ResponseWriter.WriteHeader(e.code)
				_, err = e.ResponseWriter.Write(append(out, '\n'))
				return len(b), err
			}
		}
		e.ResponseWriter.WriteHeader(e.code)
	}
	return e.ResponseWriter.Write(b)
}

// KLAR-GO GAP: klar speaks the language of Accept-Language only, and a browser puts its own language in
// that header on every request and every download link. The language a person chose in Settings (stored
// in their preferences, found through the session cookie) therefore takes its place.
func (s *Server) storedLocale(r *http.Request) {
	cookie, err := r.Cookie("tracker_session")
	if err != nil || cookie.Value == "" {
		return
	}
	sum := sha256.Sum256([]byte(cookie.Value))
	var locale string
	if s.store.db.QueryRow(`SELECT COALESCE(json_extract(p.json,'$.locale'),'') FROM klar_sessions k JOIN preferences p ON p.user=k.user_id WHERE k.token_hash=?`, hex.EncodeToString(sum[:])).Scan(&locale) == nil && locale != "" {
		r.Header.Set("Accept-Language", locale)
	}
}

func serveWithExtras(h http.Handler, w http.ResponseWriter, r *http.Request) {
	if strings.HasPrefix(r.URL.Path, "/api/") {
		x := &extras{}
		r = r.WithContext(context.WithValue(r.Context(), extrasKey{}, x))
		w = &extraWriter{ResponseWriter: w, x: x, code: http.StatusOK}
	}
	h.ServeHTTP(w, r)
}

// KLAR-GO GAP: Open does not take over a schema_migrations table that predates klar (it has
// version and applied_at, no name). Before Open such a table is renamed to migrations, which
// klar adopts when its versions are exactly 1 to n.
func prepareOldSchema(database string) error {
	if _, err := os.Stat(database); err != nil {
		return nil
	}
	db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(database)+"?_pragma=busy_timeout(5000)")
	if err != nil {
		return err
	}
	defer db.Close()
	var hasName int
	if err = db.QueryRow(`SELECT count(*) FROM pragma_table_info('schema_migrations') WHERE name='name'`).Scan(&hasName); err != nil {
		return err
	}
	var n int
	if err = db.QueryRow(`SELECT count(*) FROM sqlite_master WHERE type='table' AND name='schema_migrations'`).Scan(&n); err != nil || n == 0 || hasName > 0 {
		return err
	}
	var other int
	if err = db.QueryRow(`SELECT count(*) FROM sqlite_master WHERE type='table' AND name='migrations'`).Scan(&other); err != nil || other > 0 {
		return err
	}
	_, err = db.Exec(`ALTER TABLE schema_migrations RENAME TO migrations`)
	return err
}
