package main

import (
	"database/sql"
	"io/fs"
	"math/rand/v2"
	"net/http"
	"strings"
	"sync"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// DB is the database or the transaction of a request.
type DB = klar.DB

// Problem is the error body of every failed request (COMMON 1.11).
type Problem = klar.Problem

// signedIn is the "permission" of a route that needs a session and nothing more.
const signedIn = klar.SignedIn

// Store is the database outside a request: seeding, the ticker and tests.
type Store struct{ db *sql.DB }

type Server struct {
	app   *klar.App[*User]
	store *Store
	demo  bool
	// now is the clock of every handler; main sets it from --clock, tests set it.
	now func() time.Time
	// clk is the virtual or frozen clock (nil on the wall clock); simMode is off, real, virtual or
	// frozen; stepMu serialises steps (ticker and /simulator/step) and guards rng.
	clk         *simClock
	simMode     string
	simRunning  bool
	simInterval time.Duration
	stepMu      sync.Mutex
	rng         *rand.Rand
}

// Ctx is one request: klar's, with the short names the handlers were written with.
type Ctx struct {
	*klar.Ctx[*User]
	db   DB // the transaction of a change, the pool of a read
	user *User
	r    *http.Request
	w    http.ResponseWriter
}

type handler func(*Ctx) (any, error)

func handle(h handler) klar.Handler[*User] {
	return func(c *klar.Ctx[*User]) (any, error) {
		return h(&Ctx{Ctx: c, db: c.DB, user: c.User, r: c.R, w: c.W})
	}
}

func (c *Ctx) now() time.Time                  { return c.Now() }
func (c *Ctx) say(en, nb string) string        { return c.Say(en, nb) }
func (c *Ctx) q(name string) string            { return c.Param(name) }
func (c *Ctx) notFound() error                 { return c.NotFound() }
func (c *Ctx) decode(v any) error              { return c.Decode(v) }
func (c *Ctx) require(permission string) error { return c.Require(permission) }
func (c *Ctx) can(permission string) bool      { return c.user != nil && c.user.Can(permission) }
func (c *Ctx) fail(status int, code, en, nb string) error {
	return c.Fail(status, code, en, nb)
}

// invalid answers 422 with one message per field, already in the request's language.
func (c *Ctx) invalid(fields map[string]string) error {
	p := c.Fail(422, "validation", "Some fields need attention.", "Noen felt trenger oppmerksomhet.")
	p.Fields = fields
	return p
}

// audit writes one row in the transaction of the change; id is the record's number or key as text.
func (c *Ctx) audit(action, entity, id, summary string, detail any) error {
	return c.Audit(action, entity, id, summary, detail)
}

// serverOption changes a Server before it opens.
type serverOption func(*Server)

// withClock gives the server a virtual or frozen clock; a frozen one registers /simulator/step.
func withClock(c *simClock) serverOption {
	return func(s *Server) {
		s.clk, s.now, s.simMode = c, c.now, c.mode
	}
}

// withTicker records that the ticker runs, and how often.
func withTicker(interval time.Duration) serverOption {
	return func(s *Server) {
		s.simRunning, s.simInterval = true, interval
		if s.simMode == "off" {
			s.simMode = "real"
		}
	}
}

// newServer opens the database (never reset), migrates it and registers the routes.
func newServer(database string, files fs.FS, demo bool, now func() time.Time, opts ...serverOption) (*Server, error) {
	s := &Server{demo: demo, now: now, simMode: "off"}
	s.rng = rand.New(rand.NewPCG(20260101, 7))
	for _, o := range opts {
		o(s)
	}
	app, err := klar.Open(klar.Config[*User]{
		Name:        "pulse",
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
	s.app, s.store = app, &Store{app.DB()}
	s.routes()
	return s, nil
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) { s.app.ServeHTTP(w, r) }

// nextNumber hands out the next integer of a named sequence (incident numbers start at 1000).
func nextNumber(db DB, name string, first int64) (int64, error) {
	if _, err := db.Exec(`INSERT OR IGNORE INTO sequences(name,next) VALUES(?,?)`, name, first); err != nil {
		return 0, err
	}
	var n int64
	if err := db.QueryRow(`UPDATE sequences SET next=next+1 WHERE name=? RETURNING next-1`, name).Scan(&n); err != nil {
		return 0, err
	}
	return n, nil
}

// stamp is the one writer of a stored moment: UTC RFC 3339 text.
func stamp(t time.Time) string { return t.UTC().Format(time.RFC3339) }

// millis is the one writer of a moment in an answer: Unix milliseconds.
func millis(t time.Time) int64 { return t.UnixMilli() }

// parseStamp reads a stored moment; a text that does not read gives the zero time.
func parseStamp(s string) time.Time {
	t, err := time.Parse(time.RFC3339, s)
	if err != nil {
		return time.Time{}
	}
	return t
}

// stampMillis turns a stored moment into milliseconds for an answer.
func stampMillis(s string) int64 { return millis(parseStamp(s)) }

// placeholders returns "?,?,?" for n values.
func placeholders(n int) string {
	if n <= 0 {
		return ""
	}
	return strings.TrimSuffix(strings.Repeat("?,", n), ",")
}

func teamsOf(db DB, userID int64) ([]UserTeam, error) {
	rows, err := db.Query(`SELECT t.id,t.key,t.name,m.is_lead FROM team_members m JOIN teams t ON t.id=m.team_id WHERE m.user_id=? ORDER BY t.name`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []UserTeam{}
	for rows.Next() {
		var t UserTeam
		if err = rows.Scan(&t.ID, &t.Key, &t.Name, &t.IsLead); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}
