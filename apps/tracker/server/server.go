package main

import (
	"database/sql"
	"io/fs"
	"net/http"
	"os"
	"time"

	"klar-tracker/public"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// DB is the database or the transaction of a request: klar's.
type DB = klar.DB

// Problem is every API error (COMMON 1.11): klar's.
type Problem = klar.Problem

// Ctx is one request: klar's, with the signed-in Actor.
type Ctx = klar.Ctx[*Actor]

// asItIs answers a press that finds things as it wants them: pressed again after its answer was lost, or
// after a colleague did it. Nothing is changed, and nothing is told in the log.
func asItIs(c *Ctx, out any, err error) (any, error) {
	c.NoAudit()
	return out, err
}

// Actor is the signed-in person.
type Actor struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	Email     string `json:"email"`
	Role      string `json:"role"`
	Workspace int64  `json:"workspaceId"`
}

// Store is the database outside a request: seeding and tests.
type Store struct{ db *sql.DB }

// Server wires the routes. now is the one clock (main sets it from --clock, tests set it).
type Server struct {
	app   *klar.App[*Actor]
	store *Store
	now   func() time.Time
	demo  bool
}

// newServer opens the database (never reset), brings its schema up to date and registers the
// routes; demo registers the two demo-only routes (COMMON 1.5). publicDir is the folder with the built client;
// empty means the files compiled into the program.
func newServer(database, publicDir string, demo bool) (*Server, error) {
	s := &Server{demo: demo, now: time.Now}
	var files fs.FS = public.Files
	if publicDir != "" {
		files = os.DirFS(publicDir)
	}
	app, err := klar.Open(klar.Config[*Actor]{
		Name:        "tracker",
		Database:    database,
		Migrations:  migrations,
		Files:       files,
		Now:         func() time.Time { return s.now() },
		LoadUser:    loadUser,
		Credentials: credentials,
		Session:     func(c *Ctx) (any, error) { return s.sessionBody(c, c.User) },
	})
	if err != nil {
		return nil, err
	}
	s.app, s.store = app, &Store{app.DB()}
	app.ServePreferences(nil)
	s.routes()
	return s, nil
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) { s.app.ServeHTTP(w, r) }

// realNow is the default clock: main replaces it with the --clock one under --demo.
func realNow() time.Time { return time.Now() }

func nullInt(v sql.NullInt64) any {
	if v.Valid {
		return v.Int64
	}
	return nil
}
