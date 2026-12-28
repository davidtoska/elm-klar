package main

import (
	"database/sql"
	"fmt"
	"net/http"
	"strconv"
	"sync"
	"time"
	_ "time/tzdata" // so Europe/Oslo works on every machine, Windows included

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Server is People's application: klar's App with the handlers of the routes.
type Server struct {
	app  *klar.App[*User]
	db   *sql.DB
	now  func() time.Time
	demo bool

	rollMu   sync.Mutex
	rolledTo string // the day roll-forward has reached
}

// User is the signed-in person (klar.Account). grants holds the role's permissions
// as the request began.
type User struct {
	ID         int64  `json:"id"`
	EmployeeID int64  `json:"employeeId"`
	Email      string `json:"email"`
	Name       string `json:"name"`
	Role       string `json:"role"`

	grants     map[string]bool
	mustChange bool // signed in with a one-time password (password.go)
}

// Can tells whether the user's role holds the permission.
func (u *User) Can(permission string) bool { return u.grants[permission] }

// AuditName is the name the audit trail shows.
func (u *User) AuditName() string { return u.Name }

// apiErr is klar's Problem, the one error shape of the API (COMMON 1.11).
type apiErr = klar.Problem

func httpErr(status int, code, message string) *apiErr {
	return &apiErr{Status: status, Code: code, Message: message, Fields: map[string]string{}}
}

func fieldErrors(fields map[string]string) *apiErr {
	e := httpErr(422, "validation", "Check the highlighted fields.")
	e.Fields = fields
	return e
}

func forbidden() *apiErr { return httpErr(403, "forbidden", "You are not allowed to do this.") }
func notFound(what string) *apiErr {
	return httpErr(404, "notFound", what+" was not found.")
}

// req is one request of a handler: klar's Ctx with People's small helpers.
type req struct {
	*klar.Ctx[*User]
	s    *Server
	user *User
	r    *http.Request
	w    http.ResponseWriter
}

func (q *req) decode(dst any) error { return q.Decode(dst) }

// asItIs answers a press that finds things as it wants them: pressed again after its answer was lost, or
// after a colleague did it. Nothing is changed, and nothing is told in the log.
func (q *req) asItIs(out any, err error) (any, error) {
	q.NoAudit()
	return out, err
}

func (q *req) pathID(name string) (int64, error) { return q.PathID(name) }

func (q *req) param(name string) string { return q.Param(name) }

func (q *req) say(en, nb string) string { return q.Say(en, nb) }

func (q *req) dateParam(name string) (string, error) { return q.Date(name) }

func (q *req) intParam(name string, fallback int) int {
	n, err := strconv.Atoi(q.param(name))
	if err != nil {
		return fallback
	}
	return n
}

// now and today are the server's clock, never time.Now (COMMON 1.2).
func (q *req) now() time.Time { return q.s.now() }
func (q *req) today() string  { return q.s.today() }

// audit records a write in the same transaction as the write itself. A write that
// commits without calling it gets a generic row from klar.
func (q *req) audit(db DB, action, entity string, entityID int64, summary string) error {
	return q.Audit(action, entity, entityID, summary, nil)
}

// auditChanges records an edit with what it changed: the audit drawer shows each field
// as a Diff. Fields whose value did not change are left out.
func (q *req) auditChanges(db DB, action, entity string, entityID int64, summary string, changes ...klar.Change) error {
	kept := []klar.Change{}
	for _, c := range changes {
		if fmt.Sprint(c.From) != fmt.Sprint(c.To) {
			kept = append(kept, c)
		}
	}
	return q.Audit(action, entity, entityID, summary, kept)
}

// handler is shared by reads (db is the pool) and writes (db is the request's transaction).
type handler func(q *req, db DB) (any, error)

// created answers 201.
type created struct{ body any }

func (s *Server) newReq(c *klar.Ctx[*User]) *req {
	return &req{Ctx: c, s: s, user: c.User, r: c.R, w: c.W}
}

// handle makes klar's handler of one of People's: the problems it returns speak the
// language of the request, a created answer is 201 and a change with no answer is 204.
func (s *Server) handle(h handler) klar.Handler[*User] {
	return func(c *klar.Ctx[*User]) (any, error) {
		out, err := h(s.newReq(c), c.DB)
		if err != nil {
			return nil, localized(norwegian(c), err)
		}
		if made, ok := out.(created); ok {
			c.Status, out = http.StatusCreated, made.body
		}
		if out == nil && c.R.Method != http.MethodGet {
			c.Status = http.StatusNoContent
		}
		return out, nil
	}
}

func (s *Server) stamp() string { return s.now().UTC().Format(time.RFC3339) }

var osloZone = func() *time.Location {
	loc, err := time.LoadLocation("Europe/Oslo")
	if err != nil {
		return time.UTC
	}
	return loc
}()

// today is the company's calendar day: the date in Europe/Oslo.
func (s *Server) today() string { return s.now().In(osloZone).Format("2006-01-02") }

// ---- moments ----

// Moment is a moment stored as UTC RFC 3339 text. In JSON it is Unix
// milliseconds, or null when there is none (COMMON 1.11). Every field named at or
// ending in At has this type.
type Moment string

func (m Moment) MarshalJSON() ([]byte, error) {
	if m == "" {
		return []byte("null"), nil
	}
	for _, layout := range []string{time.RFC3339, "2006-01-02 15:04:05", "2006-01-02"} {
		if t, err := time.Parse(layout, string(m)); err == nil {
			return []byte(strconv.FormatInt(millis(t), 10)), nil
		}
	}
	return nil, fmt.Errorf("moment %q is not a time", string(m))
}

// millis is the one place that turns a time into the number JSON carries.
func millis(t time.Time) int64 { return t.UnixMilli() }

// ServeHTTP is klar's: security headers, the API and the built client.
func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) { s.app.ServeHTTP(w, r) }
