package main

import (
	"io/fs"
	"net/http"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Ctx is one request: klar-go's, with the per-request state the desk keeps beside it.
type Ctx struct {
	*klar.Ctx[*User]
	// cause says why a ticket changed when it was not a person's own act ("macro:3").
	cause string
	// solveAnyway is the person's confirmation that an incident may be solved while its
	// problem is not (S32).
	solveAnyway bool
	// The restricted queues this user may not see (queues.go), read once per request.
	hidden       []int64
	hiddenKnown  bool
	hiddenFailed bool
}

type handler func(c *Ctx) (any, error)

func handle(h handler) klar.Handler[*User] {
	return func(c *klar.Ctx[*User]) (any, error) { return h(&Ctx{Ctx: c}) }
}

// asItIs answers a press that finds things as it wants them: pressed again after its answer was lost, or
// after a colleague did it. Nothing is changed, and nothing is told in the log.
func (c *Ctx) asItIs(out any, err error) (any, error) {
	c.NoAudit()
	return out, err
}

// Server is the application: klar-go's App and the database outside a request.
type Server struct {
	app   *klar.App[*User]
	store *Store
	now   func() time.Time
	demo  bool
	// presence is who has which ticket open (collision.go); memory only.
	presence presenceBook
}

// realClock is the server's default clock: the real time, whole seconds, UTC. It is the
// only place besides main.go that reads the system clock; handlers use c.Now().
func realClock() time.Time { return time.Now().UTC().Truncate(time.Second) }

// newServer opens the database (never reset), brings its schema up to date and registers
// the routes. files is the built client; nil serves only the API.
func newServer(database string, now func() time.Time, demo bool, files fs.FS) (*Server, error) {
	s := &Server{now: now, demo: demo}
	app, err := klar.Open(klar.Config[*User]{
		Name:        "helpdesk",
		Database:    database,
		Migrations:  migrations,
		Files:       files,
		Now:         func() time.Time { return s.now() },
		LoadUser:    loadUser,
		Credentials: credentials,
		Session:     handle(s.sessionBody),
	})
	if err != nil {
		return nil, err
	}
	s.app, s.store = app, &Store{db: app.DB()}
	app.ServePreferences(nil)
	s.routes()
	return s, nil
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) { s.app.ServeHTTP(w, r) }
