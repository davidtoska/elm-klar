package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io/fs"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"sync/atomic"
	"syscall"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
	embedded "klar-fleet/public"
)

// DB is the database or the transaction of a request.
type DB = klar.DB

// anySignedIn is the permission of a route every signed-in user may use.
const anySignedIn = klar.SignedIn

// Server holds what every handler needs. Handlers read the clock through c.now().
type Server struct {
	app    *klar.App[*user]
	store  *Store
	public string
	demo   bool
	clock  func() time.Time
	// pinned is set only while the day roll catches up a day that has passed (dayroll.go).
	pinned atomic.Pointer[time.Time]
}

// now is the server clock; the day roll pins it to the morning of a day it is rebuilding.
func (s *Server) now() time.Time {
	if p := s.pinned.Load(); p != nil {
		return *p
	}
	return s.clock()
}

type user struct {
	ID       int64   `json:"id"`
	Email    string  `json:"email"`
	Name     string  `json:"name"`
	Role     string  `json:"role"`
	DriverID *int64  `json:"driverId"`
	Depots   []int64 `json:"-"`
}

// Can and AuditName make user a klar.Account.
func (u *user) Can(permission string) bool { return contains(permissions[permission], u.Role) }
func (u *user) AuditName() string          { return u.Name }

// Ctx is one request. It is klar's, with the short names the handlers use for what klar
// keeps in capitals (db is the transaction of a change, the database otherwise).
type Ctx struct {
	*klar.Ctx[*user]
	db       DB
	u        *user
	r        *http.Request
	w        http.ResponseWriter
	s        *Server
	auditErr error
	handover bool // the goods change vehicles on the road (a rescue), so a route that is out takes deliveries
}

type handler func(c *Ctx) (any, error)

// handle adapts a handler to klar's. An error made by the helpers of this package (apiErr,
// which holds both languages because it is made where no request is at hand) becomes a
// klar.Problem in the language of the request.
func (s *Server) handle(h handler) klar.Handler[*user] {
	return func(k *klar.Ctx[*user]) (any, error) {
		c := &Ctx{Ctx: k, db: k.DB, u: k.User, r: k.R, w: k.W, s: s}
		out, err := h(c)
		if err == nil {
			err = c.auditErr
		}
		if err != nil {
			return nil, asProblem(err, k.Say)
		}
		if out == nil && k.Status == http.StatusOK {
			k.Status = http.StatusNoContent
		}
		return out, nil
	}
}

func (c *Ctx) now() time.Time { return c.Now() }

func (c *Ctx) pathID(name string) (int64, error) { return c.PathID(name) }

func (c *Ctx) decode(into any) error { return c.Decode(into) }

// audit records a change in the transaction of the write that makes it; a failure fails the
// write when the handler returns.
func (c *Ctx) audit(action, entity string, id int64, summary string, detail any) {
	if err := c.Audit(action, entity, id, summary, detail); err != nil && c.auditErr == nil {
		c.auditErr = err
	}
}

// apiErr is a refusal with both languages, made by helpers that have no request at hand.
type apiErr struct {
	Status    int
	Code      string
	Message   string
	MessageNB string
	Fields    map[string]string
	FieldsNB  map[string]string
	Current   any
}

func (e *apiErr) Error() string { return e.Code + ": " + e.Message }

type fieldError struct {
	Field string
	En    string
	NB    string
}

func apiError(status int, code, en, nb string) *apiErr {
	return &apiErr{Status: status, Code: code, Message: en, MessageNB: nb, Fields: map[string]string{}, FieldsNB: map[string]string{}}
}

// validation reports every field problem at once; the first message of a field wins.
func validation(fields ...fieldError) *apiErr {
	e := apiError(422, "validation", "Some fields need attention.", "Noen felt må rettes.")
	for _, f := range fields {
		if _, seen := e.Fields[f.Field]; !seen {
			e.Fields[f.Field] = f.En
			e.FieldsNB[f.Field] = f.NB
		}
	}
	return e
}

func fieldProblem(field, en, nb string) *apiErr { return validation(fieldError{field, en, nb}) }

func notFound() error { return apiError(404, "notFound", "No such record.", "Fant ikke oppføringen.") }

// conflictWith is a 409 that carries the record as it is now.
func conflictWith(en, nb string, current any) error {
	e := apiError(409, "conflict", en, nb)
	e.Current = current
	return e
}

// asProblem turns an apiErr into klar's Problem with say's language; any other error is
// returned as it is.
func asProblem(err error, say func(en, nb string) string) error {
	var e *apiErr
	if !errors.As(err, &e) {
		return err
	}
	p := &klar.Problem{Status: e.Status, Code: e.Code, Message: say(e.Message, e.MessageNB), Fields: map[string]string{}, Current: e.Current}
	for k, v := range e.Fields {
		p.Fields[k] = say(v, e.FieldsNB[k])
	}
	return p
}

func (s *Server) newApp(database string, files fs.FS) error {
	app, err := klar.Open(klar.Config[*user]{
		Name:        "fleet",
		Database:    database,
		Migrations:  migrations,
		Files:       files,
		Now:         func() time.Time { return s.now() },
		LoadUser:    loadUser,
		Credentials: credentials,
		Session:     s.handle(s.sessionBody),
	})
	if err != nil {
		return err
	}
	s.app, s.store = app, &Store{app.DB()}
	return nil
}

// openServer opens the database (never reset) and registers the routes.
func openServer(database, public string, now func() time.Time, demo bool) (*Server, error) {
	s := &Server{public: public, demo: demo, clock: now}
	var files fs.FS = embedded.Files
	if public != "" { // development: a new main.js is served without a new build of the server
		files = os.DirFS(public)
	}
	if err := s.newApp(database, files); err != nil {
		return nil, err
	}
	s.routes()
	return s, nil
}

// preferLanguage lets the language the signed-in person saved win over the browser's: the page, the
// messages and the CSV files then speak the same language, also after the switch in the top bar.
func (s *Server) preferLanguage(r *http.Request) {
	cookie, err := r.Cookie("fleet_session")
	if err != nil {
		return
	}
	sum := sha256.Sum256([]byte(cookie.Value))
	var locale string
	err = s.store.db.QueryRow(`SELECT COALESCE(json_extract(p.json,'$.locale'),'') FROM klar_sessions k JOIN preferences p ON p.user_id=k.user_id WHERE k.token_hash=?`,
		hex.EncodeToString(sum[:])).Scan(&locale)
	if err == nil && (locale == langEN || locale == langNB) {
		r.Header.Set("Accept-Language", locale)
	}
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if strings.HasPrefix(r.URL.Path, "/api/") {
		// KLAR-GO GAP: Content-Language on every API answer (the client and tests read it).
		s.preferLanguage(r)
		w.Header().Set("Content-Language", languageOf(r))
	}
	s.app.ServeHTTP(w, r)
}

// serve answers on the listener until an interrupt, as klar's App.Serve does.
// KLAR-GO GAP: App.Serve serves the App itself, not a handler that wraps it (Content-Language).
func (s *Server) serve(l net.Listener) error {
	server := &http.Server{Handler: s, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	drained := make(chan struct{})
	go func() {
		defer close(drained)
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = server.Shutdown(shutdown)
	}()
	if err := server.Serve(l); err != nil && err != http.ErrServerClosed {
		return err
	}
	stop()
	<-drained
	return nil
}

// today is the local calendar date of the server's clock, as the plan's `*_on` columns hold it.
func (s *Server) today() string { return s.now().In(osloZone()).Format("2006-01-02") }

func contains(list []string, v string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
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
