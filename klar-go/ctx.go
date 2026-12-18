package klar

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"log"
	"mime"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

const maxBody = 1 << 20

// Ctx is one request, or one App.Run (a Job).
type Ctx[U Account] struct {
	// W is the response. A handler that writes it itself (a streamed answer) gets nothing
	// more written after it returns: its answer and Status are then ignored.
	W http.ResponseWriter
	R *http.Request
	// DB is the transaction of the request in a change, and the database otherwise.
	DB DB
	// User is the signed-in user. It is the zero value on a Public route, and on an Anyone
	// route that came without a good session, and in an App.Run (never read it there, nor
	// call c.User.Can: Require already answers nil for the system).
	User U
	// Status is the HTTP status of the answer: 200 unless the handler sets it (201 for
	// something created, 204 with a nil answer).
	Status int

	app           *App[U]
	userID        int64
	signedIn      bool
	system        string  // the Job.Actor of a Run; "" in a request
	anyone        bool    // the route's permission is Anyone
	byHeader      bool    // the session came in the Authorization header (Config.SessionHeader)
	token         string  // the session token, for SessionToken
	session       Session // the session, for Session and Config.SessionPolicy
	policyRefused bool    // Config.SessionPolicy refused the last SignIn
	tenant        int64
	tenanted      bool // Config.Tenant answered this request
	body          []byte
	parts         []Part // an upload's; nil on any other route
	key           string // the change's Idempotency-Key; "" for a change that is not stored
	changing      bool   // the request is a change (Route other than GET, or Upload)
	lang          string
	audited       bool
	refused       []func() error
	refusing      bool
	committed     []func()
	params        *Fields // the problems the query readers found (badParam)
}

// Now is the application's clock (Config.Now).
func (c *Ctx[U]) Now() time.Time { return c.app.cfg.Now() }

// Say picks the text in the language the request asked for (Accept-Language): Norwegian
// Bokmål for nb, no and nn, English otherwise.
func (c *Ctx[U]) Say(en, nb string) string { return say(c.lang, en, nb) }

// Decode reads the JSON body into v. A body that is not one JSON value of that shape, or
// that has a field v does not know, is a 400.
//
// On an upload (App.Upload) there is no JSON body: Decode there is a mistake of the
// program, answered as a 500; read Ctx.Parts.
func (c *Ctx[U]) Decode(v any) error {
	if c.parts != nil {
		return errors.New("klar: Decode on an upload route; read Ctx.Parts")
	}
	d := json.NewDecoder(bytes.NewReader(c.body))
	d.DisallowUnknownFields()
	if err := d.Decode(v); err != nil {
		return c.Fail(400, "badRequest", "The request body is not valid.", "Forespørselen er ugyldig.")
	}
	if err := d.Decode(&struct{}{}); err != io.EOF {
		return c.Fail(400, "badRequest", "Only one JSON value is allowed.", "Bare én JSON-verdi er tillatt.")
	}
	return nil
}

// PathID reads a positive whole number from the path ("{id}" in the pattern). Anything
// else is a 404: there is no such record.
func (c *Ctx[U]) PathID(name string) (int64, error) {
	id, err := strconv.ParseInt(c.R.PathValue(name), 10, 64)
	if err != nil || id <= 0 {
		return 0, c.NotFound()
	}
	return id, nil
}

// Fail makes the error a handler returns for a refusal the client should show: an HTTP
// status, a code the client can match on, and the message in both languages.
func (c *Ctx[U]) Fail(status int, code, en, nb string) *Problem {
	return fail(status, code, c.Say(en, nb))
}

// NotFound is the 404 for a record that does not exist or that the user may not know of.
func (c *Ctx[U]) NotFound() *Problem {
	return c.Fail(404, "notFound", "That record does not exist.", "Posten finnes ikke.")
}

// Require returns nil when the user holds the permission, and the 403 that names it
// otherwise. A route's own permission is already checked; this is for a rule that depends
// on the request. In a Run (the system acting) it is always nil.
func (c *Ctx[U]) Require(permission string) error {
	if c.system != "" || (c.signedIn && c.User.Can(permission)) {
		return nil
	}
	return c.Fail(403, "forbidden", "Your role may not do this. It needs "+permission+".", "Rollen din har ikke lov til dette. Det krever "+permission+".")
}

// Problem is the one error body of the API, and the error type a handler returns for it.
type Problem struct {
	Status  int    `json:"-"`
	Code    string `json:"code"`
	Message string `json:"message"`
	// Fields has a message per field of the request that needs attention.
	Fields map[string]string `json:"fields"`
	// Current is the record as it is now, for a 409: the client shows what changed.
	Current any `json:"current,omitempty"`
}

func (p *Problem) Error() string { return p.Message }

func fail(status int, code, message string) *Problem {
	return &Problem{Status: status, Code: code, Message: message, Fields: map[string]string{}}
}

// Fields collects the problems of a request field by field, so the client can show them
// all at once.
type Fields struct {
	lang   string
	fields map[string]string
}

// Fields starts an empty collection.
func (c *Ctx[U]) Fields() *Fields { return &Fields{lang: c.lang, fields: map[string]string{}} }

// Add records a problem with a field. The first problem of a field is the one kept.
func (f *Fields) Add(field, en, nb string) {
	if _, ok := f.fields[field]; !ok {
		f.fields[field] = say(f.lang, en, nb)
	}
}

// Err is nil when nothing was added, and the 422 with every field otherwise.
func (f *Fields) Err() error {
	if len(f.fields) == 0 {
		return nil
	}
	p := fail(422, "validation", say(f.lang, "Some fields need attention.", "Noen felt må rettes."))
	p.Fields = f.fields
	return p
}

// Invalid is the 422 for one field or query parameter that the handler found wrong. The
// query readers Values, Ints, Date and Bool, and Page and All, make their own (see Values).
func (c *Ctx[U]) Invalid(field, en, nb string) error {
	f := c.Fields()
	f.Add(field, en, nb)
	return f.Err()
}

// Param is a query parameter with the space around it removed; "" when absent.
func (c *Ctx[U]) Param(name string) string { return strings.TrimSpace(c.R.URL.Query().Get(name)) }

// Values reads a comma-separated query parameter. With allowed values given, any other
// value is a 422.
//
// Values, Ints, Date and Bool (the query readers) answer a 422 for a parameter that does
// not read, and the request keeps that problem: any 422 "validation" the route answers
// (from a reader, Fields.Err, Ctx.Invalid, Page, All or Filter) names every parameter that
// did not read, not only the first. So a handler reads all its parameters first, then
// returns their errors joined (errors.Join, which may also hold a Fields.Err of the body):
//
//	levels, err1 := c.Values("level", "info", "warn", "error")
//	from, err2 := c.Date("from")
//	to, err3 := c.Date("to")
//	if err := errors.Join(err1, err2, err3); err != nil {
//		return nil, err // one 422 naming level, from and to, as many as were wrong
//	}
//
// Page, All and Filter refuse a request whose parameters did not read with the same 422,
// even when the handler did not return the reader's error. The readers keep that state on
// the Ctx: call them from the handler's own goroutine only.
func (c *Ctx[U]) Values(name string, allowed ...string) ([]string, error) {
	var out []string
	for _, v := range strings.Split(c.Param(name), ",") {
		if v = strings.TrimSpace(v); v == "" {
			continue
		}
		if len(allowed) > 0 && !contains(allowed, v) {
			return nil, c.badParam(name, "Unknown value "+v+".", "Ukjent verdi "+v+".")
		}
		out = append(out, v)
	}
	return out, nil
}

// Ints reads a comma-separated query parameter of whole numbers, such as ids.
func (c *Ctx[U]) Ints(name string) ([]int64, error) {
	values, _ := c.Values(name)
	var out []int64
	for _, v := range values {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			return nil, c.badParam(name, "Must be a whole number.", "Må være et heltall.")
		}
		out = append(out, n)
	}
	return out, nil
}

// Date reads a query parameter of the form YYYY-MM-DD; "" when absent.
func (c *Ctx[U]) Date(name string) (string, error) {
	v := c.Param(name)
	if v == "" {
		return "", nil
	}
	if _, err := time.Parse("2006-01-02", v); err != nil {
		return "", c.badParam(name, "Use the form YYYY-MM-DD.", "Bruk formen ÅÅÅÅ-MM-DD.")
	}
	return v, nil
}

// Bool reads a query parameter that is true or false; nil when absent.
func (c *Ctx[U]) Bool(name string) (*bool, error) {
	switch c.Param(name) {
	case "":
		return nil, nil
	case "true":
		v := true
		return &v, nil
	case "false":
		v := false
		return &v, nil
	}
	return nil, c.badParam(name, "Use true or false.", "Bruk true eller false.")
}

// badParam records a query parameter that does not read and answers the 422 that names
// every one the request has had so far.
func (c *Ctx[U]) badParam(name, en, nb string) error {
	if c.params == nil {
		c.params = c.Fields()
	}
	c.params.Add(name, en, nb)
	return c.withParams(fail(422, "validation", c.Say("Some fields need attention.", "Noen felt må rettes.")))
}

// withParams makes the answer to a 422 "validation" name every field: those of each
// validation Problem in the error (errors.Join of several), the first's text winning for
// a field named twice, and the query parameters that did not read (badParam). Any other
// error is returned as it is. The Problem is copied, never changed: an application may
// keep one in a variable.
func (c *Ctx[U]) withParams(err error) error {
	var p *Problem
	if !errors.As(err, &p) || p.Status != 422 || p.Code != "validation" {
		return err
	}
	q := *p
	q.Fields = map[string]string{}
	var walk func(error)
	walk = func(e error) {
		switch x := e.(type) {
		case *Problem:
			if x.Status == 422 && x.Code == "validation" {
				for k, v := range x.Fields {
					if _, ok := q.Fields[k]; !ok {
						q.Fields[k] = v
					}
				}
			}
		case interface{ Unwrap() []error }:
			for _, inner := range x.Unwrap() {
				walk(inner)
			}
		case interface{ Unwrap() error }:
			walk(x.Unwrap())
		}
	}
	walk(err)
	if c.params != nil {
		for k, v := range c.params.fields {
			if _, ok := q.Fields[k]; !ok {
				q.Fields[k] = v
			}
		}
	}
	return &q
}

// File is an answer the browser saves instead of JSON: an export.
type File struct {
	Name string // the file name the browser suggests
	Type string // the media type, such as "text/csv; charset=utf-8"
	Body []byte
}

// prepare does what every route does before its handler: session, permission, and for
// anything but a GET the origin, the media type and the body. upload is the limit of an
// upload's multipart body (App.Upload), 0 for a JSON route.
func (a *App[U]) prepare(w http.ResponseWriter, r *http.Request, permission string, upload int64) (*Ctx[U], error) {
	c := &Ctx[U]{W: &watched{ResponseWriter: w}, R: r, DB: a.db, Status: http.StatusOK, app: a, lang: langOf(r)}
	if permission == Anyone {
		c.anyone = true
		if err := a.authenticateIfAny(c); err != nil {
			return nil, err
		}
	} else if permission != Public {
		if err := a.authenticate(c); err != nil {
			return nil, err
		}
		if err := c.resolveTenant(); err != nil {
			// The package's own session routes go on outside any tenant, so a member of a
			// closed or deleted tenant can still read the session and sign out.
			// A real fault (the database, a wrong answer from Config.Tenant) still fails.
			var p *Problem
			refused := errors.Is(err, sql.ErrNoRows) || errors.As(err, &p)
			if !refused || (r.Pattern != "GET /api/session" && r.Pattern != "DELETE /api/session") {
				if errors.Is(err, sql.ErrNoRows) {
					return nil, c.NotFound()
				}
				return nil, err
			}
		}
		if permission != SignedIn {
			if err := c.Require(permission); err != nil {
				return nil, err
			}
		}
	}
	if r.Method == http.MethodGet || r.Method == http.MethodHead {
		return c, nil
	}
	// The session cookie is SameSite=Strict; the origin check is the second lock on a
	// change made from another site.
	if origin := r.Header.Get("Origin"); origin != "" {
		u, err := url.Parse(origin)
		if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" || !strings.EqualFold(u.Host, r.Host) || u.User != nil || u.Path != "" || u.RawQuery != "" || u.Fragment != "" {
			return nil, c.Fail(403, "forbidden", "The request origin does not match.", "Opprinnelsen til forespørselen stemmer ikke.")
		}
	}
	if upload > 0 {
		// A multipart form needs no CORS preflight: readParts checks the Idempotency-Key
		// before the body; only a session by header (Config.SessionHeader), which no other site
		// can send, may leave it out.
		if err := c.readParts(w, upload); err != nil {
			return nil, err
		}
		return c, nil
	}
	_ = http.NewResponseController(w).SetReadDeadline(time.Now().Add(30 * time.Second))
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
	if err != nil {
		var maxErr *http.MaxBytesError
		if errors.As(err, &maxErr) {
			return nil, c.Fail(413, "payloadTooLarge", "The request body is too large.", "Forespørselen er for stor.")
		}
		return nil, c.Fail(408, "requestTimeout", "The request body could not be read in time.", "Forespørselen tok for lang tid.")
	}
	c.body = body
	if r.Method != http.MethodDelete || len(body) > 0 {
		if t, _, err := mime.ParseMediaType(r.Header.Get("Content-Type")); err != nil || t != "application/json" {
			return nil, c.Fail(415, "unsupportedMedia", "Send application/json.", "Send application/json.")
		}
	}
	return c, nil
}

func (c *Ctx[U]) send(out any) {
	if w, ok := c.W.(*watched); ok && w.wrote {
		return
	}
	if f, ok := out.(File); ok {
		h := c.W.Header()
		h.Set("Content-Type", f.Type)
		disp := mime.FormatMediaType("attachment", map[string]string{"filename": safeDispositionFilename(f.Name)})
		if disp == "" {
			disp = `attachment; filename="download"`
		}
		h.Set("Content-Disposition", disp)
		c.W.WriteHeader(c.Status)
		_, _ = c.W.Write(f.Body)
		return
	}
	if c.Status == http.StatusNoContent {
		c.W.WriteHeader(c.Status)
		return
	}
	writeJSON(c.W, c.Status, out)
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

// writeProblem answers a Problem as it is and anything else as a 500 without its text,
// which goes to the log. Config.ErrorBody, when set, shapes the body; the status stays.
func (a *App[U]) writeProblem(w http.ResponseWriter, r *http.Request, err error) {
	var p *Problem
	if !errors.As(err, &p) || p.Status < 400 {
		log.Printf("%s: %s %s: %v", a.cfg.Name, r.Method, r.URL.Path, err)
		p = fail(500, "internal", say(langOf(r), "The server could not complete the request.", "Tjeneren klarte ikke å fullføre forespørselen."))
	}
	// A copy: an application may keep a Problem in a variable, and ErrorBody may not change it.
	q := *p
	q.Fields = make(map[string]string, len(p.Fields))
	for k, v := range p.Fields {
		q.Fields[k] = v
	}
	status := q.Status // ErrorBody shapes the body, never the status
	var body any = &q
	if a.cfg.ErrorBody != nil {
		body = a.cfg.ErrorBody(&q)
	}
	writeJSON(w, status, body)
}

func langOf(r *http.Request) string {
	al := strings.ToLower(strings.TrimSpace(r.Header.Get("Accept-Language")))
	if strings.HasPrefix(al, "nb") || strings.HasPrefix(al, "no") || strings.HasPrefix(al, "nn") {
		return "nb"
	}
	return "en"
}

func say(lang, en, nb string) string {
	if lang == "nb" {
		return nb
	}
	return en
}

func contains(list []string, v string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}

// watched notes whether a handler wrote the response itself, so the package does not
// write a second header after a streamed answer.
type watched struct {
	http.ResponseWriter
	wrote bool
}

func (w *watched) WriteHeader(status int) {
	w.wrote = true
	w.ResponseWriter.WriteHeader(status)
}

func (w *watched) Write(b []byte) (int, error) {
	w.wrote = true
	return w.ResponseWriter.Write(b)
}

// Flush lets a streaming handler flush through the wrapper.
func (w *watched) Flush() {
	w.wrote = true
	if f, ok := w.ResponseWriter.(http.Flusher); ok {
		f.Flush()
	}
}

// Unwrap gives http.ResponseController the writer underneath.
func (w *watched) Unwrap() http.ResponseWriter { return w.ResponseWriter }
