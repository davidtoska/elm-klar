package main

import (
	"database/sql"
	"errors"
	"net/http"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Member is the signed-in person for klar-go: one membership (organisation and actor). Its
// session id is the membership's rowid, because klar_sessions keys a user by a whole number.
type Member struct{ Actor }

func (m *Member) Can(permission string) bool { return can(m.Actor, permission) }
func (m *Member) AuditName() string          { return m.Name }

// klarMigrations hands Harbor's migration list to klar-go, which takes over the old
// `migrations` table on the first open (it stays as migrations_before_klar).
func klarMigrations() []klar.Migration {
	out := make([]klar.Migration, len(migrationList))
	for i, m := range migrationList {
		out[i] = klar.Migration{Version: m.version, Name: m.name, SQL: m.sql}
	}
	return out
}

const memberColumns = `rowid,actor,name,role,org,scope`

func scanMember(row *sql.Row) (*Member, error) {
	m := &Member{}
	err := row.Scan(&m.UID, &m.ID, &m.Name, &m.Role, &m.Org, &m.Scope)
	return m, err
}

func loadMember(db klar.DB, id int64) (*Member, error) {
	return scanMember(db.QueryRow(`SELECT `+memberColumns+` FROM memberships WHERE rowid=? AND active=1`, id))
}

// memberTenant is the organisation the member acts in (the organisation's rowid). A route under
// the scoped prefix /api/v1/scope/{org}/{actor}/ must name the session's organisation and actor.
func memberTenant(c *klar.Ctx[*Member], _ int64) (int64, *Member, error) {
	m := c.User
	if org, actor := c.R.PathValue("org"), c.R.PathValue("actor"); org != "" && (org != m.Org || actor != m.ID) {
		return 0, nil, sessionChanged()
	}
	var tenant int64
	if err := c.DB.QueryRow(`SELECT rowid FROM organizations WHERE id=?`, m.Org).Scan(&tenant); err != nil {
		return 0, nil, err
	}
	return tenant, m, nil
}

func sessionChanged() *Problem {
	return &Problem{Status: 401, Code: "sessionChanged", Message: say("The signed-in workspace changed in another tab. Sign in again before continuing; the previous workspace has been cleared.", "Det innloggede arbeidsområdet ble byttet i en annen fane. Logg inn på nytt før du fortsetter; det forrige arbeidsområdet er tømt."), Fields: map[string]string{}}
}

// signIn answers POST /api/v1/session: email, password and organisation.
func (s *Store) signIn(c *klar.Ctx[*Member]) (any, error) {
	var input struct {
		Email    string `json:"email"`
		Password string `json:"password"`
		Org      string `json:"org"`
	}
	if e := c.Decode(&input); e != nil {
		return nil, e
	}
	email := strings.ToLower(strings.TrimSpace(input.Email))
	problems := map[string]string{}
	if email == "" {
		problems["email"] = say("Enter your email address.", "Skriv e-postadressen din.")
	}
	if input.Password == "" {
		problems["password"] = say("Enter your password.", "Skriv passordet ditt.")
	}
	if len(problems) > 0 {
		return nil, &Problem{Status: 422, Code: "validation", Message: say("Enter your email address and password.", "Skriv e-postadresse og passord."), Fields: problems}
	}
	key := input.Org + "|" + email
	if s.throttle.blocked(key) {
		return nil, fail(429, "tooManyAttempts", say("Too many failed sign-ins for this address. Wait a minute and try again.", "For mange mislykkede innlogginger med denne adressen. Vent ett minutt og prøv igjen."))
	}
	var hash string
	m := &Member{}
	e := c.DB.QueryRow(`SELECT `+memberColumns+`,password_hash FROM memberships WHERE org=? AND email=? AND active=1`, input.Org, email).Scan(&m.UID, &m.ID, &m.Name, &m.Role, &m.Org, &m.Scope, &hash)
	if errors.Is(e, sql.ErrNoRows) {
		hash, m = unknownAccountHash(), nil
	} else if e != nil {
		return nil, e
	}
	// The hash is always computed, so a wrong address and a wrong password take the same time.
	if !verifyPassword(input.Password, hash) || m == nil {
		s.throttle.fail(key)
		return nil, fail(401, "badCredentials", say("The email address or the password is not correct.", "E-postadressen eller passordet er ikke riktig."))
	}
	s.throttle.clear(key)
	if e = c.SignIn(m.UID); e != nil {
		return nil, e
	}
	if e = c.Audit("auth.login", "user", m.UID, m.Name+" signed in", nil); e != nil {
		return nil, e
	}
	return s.sessionFor(c.R, c.User.Actor)
}

// demoSwitch answers POST /api/v1/demo-session: the "Switch demo user" menu. Only the address of
// a demo user of the caller's organisation is accepted; anything else is 404 and the old session
// stays. Without --demo the route does not exist.
func (s *Store) demoSwitch(c *klar.Ctx[*Member]) (any, error) {
	if !s.demo {
		return nil, fail(404, "notFound", say("No such API route.", "API-ruten finnes ikke."))
	}
	var input struct {
		Email string `json:"email"`
	}
	if e := c.Decode(&input); e != nil {
		return nil, e
	}
	before := c.User.Actor
	email := strings.ToLower(strings.TrimSpace(input.Email))
	next, e := scanMember(c.DB.QueryRow(`SELECT `+memberColumns+` FROM memberships WHERE org=? AND email=? AND active=1 AND password_hash!=''`, before.Org, email))
	if errors.Is(e, sql.ErrNoRows) || (e == nil && !isDemoUser(next.Org, next.ID)) {
		return nil, fail(404, "notFound", say("That is not a demo user of this organisation.", "Det er ikke en demobruker i denne organisasjonen."))
	}
	if e != nil {
		return nil, e
	}
	if e = c.SignIn(next.UID); e != nil {
		return nil, e
	}
	if e = writeAudit(c.DB, auditRow{Org: next.Org, Actor: before.ID, ActorName: before.Name, Command: newID("auth"), Action: "auth.switch", At: now(), Origin: "human", Summary: before.Name + " switched to " + next.Name + " (" + next.Role + ")"}, nil); e != nil {
		return nil, e
	}
	return s.sessionFor(c.R, next.Actor)
}

// commandPath tells whether the request is a business command: POST P/{kind} (create) or
// POST P/{kind}/{id}/commands, for a known kind.
func commandPath(r *http.Request) bool {
	if r.Method != http.MethodPost {
		return false
	}
	path := segments(r.URL.Path) // "api", "v1", ...
	if len(path) < 3 || path[0] != "api" || path[1] != "v1" {
		return false
	}
	rest := path[2:]
	if len(rest) >= 3 && rest[0] == "scope" {
		rest = rest[3:]
	}
	switch {
	case len(rest) == 1:
	case len(rest) == 3 && rest[2] == "commands" && rest[1] != "":
	default:
		return false
	}
	return contains(resourceKinds, rest[0])
}

// command runs POST P/{kind} (create) and POST P/{kind}/{id}/commands as one klar-go change:
// the command's id is its Idempotency-Key, so a repeat gets the stored answer back.
func (s *Store) command(c *klar.Ctx[*Member]) (any, error) {
	kind, id := c.R.PathValue("kind"), c.R.PathValue("id")
	if !contains(resourceKinds, kind) {
		return nil, fail(404, "notFound", say("Unknown resource family.", "Ukjent type post."))
	}
	var cmd Command
	if e := c.Decode(&cmd); e != nil {
		return nil, e
	}
	if id == "" && cmd.Action != "create" {
		return nil, invalid("action", say("A new record requires create.", "En ny post krever create."))
	}
	if cmd.ID != c.R.Header.Get("Idempotency-Key") {
		return nil, invalid("command", say("The command id must be the request's Idempotency-Key.", "Kommandoens id må være lik forespørselens Idempotency-Key."))
	}
	action := cmd.Action
	if id == "" {
		action = "create"
	}
	// An unknown pair is reported by executeIn (404 for a kind, 422 for an action).
	if _, known := permissions[kind+"."+action]; known {
		if e := c.Require(kind + "." + action); e != nil {
			return nil, e
		}
	}
	out, e := executeIn(c.DB, c.User.Actor, kind, id, cmd)
	if e != nil {
		return nil, e
	}
	return out, c.Audit(kind+"."+cmd.Action, kind, out.Record, c.User.Name+": "+kind+" "+cmd.Action, nil)
}

// recorder keeps the answer of a command run under the demo fault F03 (it commits, then the connection closes with no reply).
type recorder struct {
	header http.Header
	status int
	body   []byte
}

func (l *recorder) Header() http.Header { return l.header }
func (l *recorder) WriteHeader(status int) {
	if l.status == 0 {
		l.status = status
	}
}
func (l *recorder) Write(b []byte) (int, error) {
	if l.status == 0 {
		l.status = http.StatusOK
	}
	l.body = append(l.body, b...)
	return len(b), nil
}

// serveLostReply runs the command and, when it succeeded, closes the connection unanswered.
func (s *Server) serveLostReply(w http.ResponseWriter, r *http.Request) {
	l := &recorder{header: http.Header{}}
	s.store.app.ServeHTTP(l, r)
	if l.status == http.StatusOK {
		if conn, _, e := http.NewResponseController(w).Hijack(); e == nil {
			_ = conn.Close()
			return
		}
	}
	for name, values := range l.header {
		w.Header()[name] = values
	}
	w.WriteHeader(l.status)
	_, _ = w.Write(l.body)
}
