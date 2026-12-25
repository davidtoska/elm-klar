package main

import (
	"database/sql"
	"io/fs"
	"net/http"
	"os"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// DB is the database or the transaction of a request.
type DB = klar.DB

// Problem is every API error (COMMON 1.11): klar's.
type Problem = klar.Problem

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
	// Language is the one stored with the preferences ("en" or "nb"), empty before one is chosen. The client
	// has it in the preferences of the session.
	Language string `json:"-"`
}

func (u *User) Can(permission string) bool { return roleHas(u.Role, permission) }
func (u *User) AuditName() string          { return u.Name }

// Ctx is one request: klar's, with the short names the handlers of this app read.
type Ctx struct {
	*klar.Ctx[*User]
	db     DB
	user   *User
	r      *http.Request
	w      http.ResponseWriter
	status int
	today  string
	srv    *Server
	bad    fieldErrors // list parameters the builder refused (list.go)
}

type handler func(c *Ctx) (any, error)

// now is the server clock (COMMON 1.2): a handler never calls time.Now().
func (c *Ctx) now() time.Time { return c.Now() }

// stamp is now as stored text (UTC RFC 3339).
func (c *Ctx) stamp() string { return c.Now().UTC().Format(time.RFC3339) }

func (c *Ctx) str(name string) string { return c.Param(name) }

func (c *Ctx) id() (int64, error) { return c.PathID("id") }

func (c *Ctx) decode(into any) error { return c.Decode(into) }

func (c *Ctx) say(en, nb string) string { return c.Say(en, nb) }

// audit writes one row to the audit trail in the same transaction as the change; the text
// is the summary the audit list shows as its detail.
func (c *Ctx) audit(action, entity string, id int64, detail string) error {
	return c.Audit(action, entity, id, detail, nil)
}

// handle adapts a handler of this app to klar. A Problem written in English (fail,
// fieldErrors) is given its Norwegian text here when the request asks for it.
func (s *Server) handle(h handler) klar.Handler[*User] {
	return func(kc *klar.Ctx[*User]) (any, error) {
		if s.watch != nil {
			kc.DB = s.watch(kc.DB)
		}
		c := &Ctx{Ctx: kc, db: kc.DB, user: kc.User, r: kc.R, w: kc.W, status: http.StatusOK, today: s.localDay(), srv: s}
		out, err := h(c)
		if err != nil {
			return nil, localized(c, err)
		}
		kc.Status = c.status
		return out, nil
	}
}

// localized gives a Problem its Norwegian text for a request that asks for Norwegian.
func localized(c *Ctx, err error) error {
	p, ok := err.(*Problem)
	if !ok || c.Say("en", "nb") != "nb" {
		return err
	}
	cp := *p
	cp.Fields = map[string]string{}
	for k, v := range p.Fields {
		cp.Fields[k] = v
	}
	localize(&cp)
	return &cp
}

// localDay is today's calendar date at the company (Europe/Oslo, falling back to UTC).
func (s *Server) localDay() string {
	t := s.now()
	if loc, err := time.LoadLocation("Europe/Oslo"); err == nil {
		t = t.In(loc)
	}
	return t.Format("2006-01-02")
}

// Store is the database outside a request: seeding and tests.
type Store struct{ db *sql.DB }

// Server wires the routes. now is the one clock (main.go sets it from --clock, tests set it).
type Server struct {
	app   *klar.App[*User]
	store *Store
	now   func() time.Time
	demo  bool
	watch func(DB) DB // set by a test that reads the statements of a request
}

// clientFiles is the embedded client (public/embed.go), set by main when --public is empty; nil in tests.
var clientFiles fs.FS

// newServer opens the database (never reset) and registers the routes; demo registers the
// two demo-only routes (COMMON 1.5). publicDir is the compiled client.
func newServer(database, publicDir string, demo bool) (*Server, error) {
	s := &Server{demo: demo, now: func() time.Time { return time.Now().UTC() }}
	files := clientFiles
	if publicDir != "" {
		files = os.DirFS(publicDir)
	}
	app, err := klar.Open(klar.Config[*User]{
		Name:        "ledger",
		Database:    database,
		Migrations:  migrations,
		Files:       files,
		Now:         func() time.Time { return s.now() },
		LoadUser:    loadUserByID,
		Credentials: credentials,
		Session:     s.handle(s.sessionBody),
		// A read carries only the browser's language, which is not always the one the page is in.
		Language: func(c *klar.Ctx[*User]) string { return c.User.Language },
	})
	if err != nil {
		return nil, err
	}
	s.app, s.store = app, &Store{app.DB()}
	if err := loadGrants(app.DB()); err != nil {
		return nil, err
	}
	s.routes()
	return s, nil
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) { s.app.ServeHTTP(w, r) }
