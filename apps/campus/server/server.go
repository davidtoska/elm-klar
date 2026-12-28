package main

import (
	"database/sql"
	"io/fs"
	"net/http"
	"os"
	"strings"
	"time"

	"klar-campus/public"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// DB is the database or the transaction of a request.
type DB = klar.DB

// Ctx is one request. It is klar's, wrapped so the application can hang its own helpers on it.
type Ctx struct{ *klar.Ctx[*User] }

type handler func(*Ctx) (any, error)

func handle(h handler) klar.Handler[*User] {
	return func(c *klar.Ctx[*User]) (any, error) { return h(&Ctx{c}) }
}

// asItIs answers a press that finds things as it wants them: pressed again after its answer was lost, or
// after a colleague did it. Nothing is changed, and nothing is told in the log.
func (c *Ctx) asItIs(out any, err error) (any, error) {
	c.NoAudit()
	return out, err
}

// Store is the database outside a request: seeding and tests.
type Store struct{ db *sql.DB }

type Server struct {
	app   *klar.App[*User]
	store *Store
	now   func() time.Time
	demo  bool
}

// newServer opens the database (never reset) and registers the routes. publicDir empty
// means the embedded client.
func newServer(database string, now func() time.Time, demo bool, publicDir string) (*Server, error) {
	var files fs.FS = public.Files
	if publicDir != "" {
		files = os.DirFS(publicDir)
	}
	s := &Server{now: now, demo: demo}
	app, err := klar.Open(klar.Config[*User]{
		Name:        "campus",
		Database:    database,
		Migrations:  migrations,
		Files:       files,
		Now:         func() time.Time { return s.now() },
		LoadUser:    loadUserByID,
		Credentials: credentials,
		Session:     handle(s.sessionBody),
	})
	if err != nil {
		return nil, err
	}
	s.app, s.store = app, &Store{app.DB()}
	// What klar-go keeps for each person: its routes are PUT /api/preferences, /api/saved-views/{list}
	// and /api/notifications, open to everybody who is signed in and always about themselves.
	app.ServePreferences(nil)
	app.ServeViews("students", "absence-log")
	app.ServeNotifications()
	s.routes()
	return s, nil
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	s.app.ServeHTTP(w, r)
}

// forbidden is the 403 of a per-record rule; it names the permission the record needs.
func forbidden(c *Ctx, permission string) error {
	return c.Fail(403, "forbidden", "Your role may not do this. It needs "+permission+".", "Rollen din har ikke lov til dette. Det krever "+permission+".")
}

// notYours refuses one record, not the whole page: the role may read such records, but not this one. The
// reason says so, since "it needs guardian.read" is wrong for somebody who has it.
func notYours(c *Ctx, en, nb string) error { return c.Fail(403, "forbidden", en, nb) }

// nextNumber hands out the next value of a named counter ("student" gives 20001, 20002, ...).
func nextNumber(db DB, name string, first int64) (int64, error) {
	if _, err := db.Exec(`INSERT INTO counters(name,value) VALUES(?,?) ON CONFLICT(name) DO UPDATE SET value=value+1`, name, first); err != nil {
		return 0, err
	}
	var v int64
	err := db.QueryRow(`SELECT value FROM counters WHERE name=?`, name).Scan(&v)
	return v, err
}

func placeholders(n int) string {
	if n <= 0 {
		return ""
	}
	return strings.TrimSuffix(strings.Repeat("?,", n), ",")
}

func nullInt(v sql.NullInt64) any {
	if v.Valid {
		return v.Int64
	}
	return nil
}
