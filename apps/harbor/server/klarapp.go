package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"net/http"
	"strings"
	"time"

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
	return &Problem{Status: 401, Code: "sessionChanged", Message: "The signed-in workspace changed in another tab. Sign in again before continuing; the previous workspace has been cleared.", Fields: map[string]string{}}
}

// registerKlarRoutes adds the routes that already run on klar-go. Once per store: a test may
// make several servers over one store.
func (s *Store) registerKlarRoutes() {
	s.routesOnce.Do(func() {
		s.app.Query("POST /api/v1/session", klar.Public, s.signIn)
		s.app.Route("GET /api/v1/session", klar.SignedIn, func(c *klar.Ctx[*Member]) (any, error) { return s.sessionFor(c.User.Actor) })
		s.app.Query("POST /api/v1/demo-session", klar.SignedIn, s.demoSwitch)
		for _, prefix := range []string{"/api/v1/", "/api/v1/scope/{org}/{actor}/"} {
			s.app.Route("POST "+prefix+"{kind}", klar.SignedIn, s.command)
			s.app.Route("POST "+prefix+"{kind}/{id}/commands", klar.SignedIn, s.command)
		}
	})
}

// klarPath tells whether Server.ServeHTTP hands the request to klar-go.
func klarPath(r *http.Request) bool {
	if commandPath(r) {
		return true
	}
	switch r.URL.Path {
	case "/api/health", "/api/session":
		return true
	case "/api/v1/session":
		return r.Method != http.MethodDelete
	case "/api/v1/demo-session":
		return true
	}
	return false
}

// authenticateKlar reads the klar-go session for the routes still on Harbor's own router.
// KLAR-GO GAP: the package has no exported way to resolve a session outside one of its
// routes, so this reads klar_sessions with the package's token hash (SHA-256, hex) until
// every route is on app.Route (K1 step b).
func (s *Server) authenticate(r *http.Request) (Actor, error) {
	cookie, e := r.Cookie("harbor_session")
	if e != nil || cookie.Value == "" {
		return Actor{}, fail(401, "unauthenticated", "Sign in to continue. Your recoverable drafts stay with your account.")
	}
	sum := sha256.Sum256([]byte(cookie.Value))
	var id int64
	var expires string
	e = s.store.db.QueryRow(`SELECT user_id,expires_at FROM klar_sessions WHERE token_hash=?`, hex.EncodeToString(sum[:])).Scan(&id, &expires)
	if e != nil || expires <= clock().UTC().Format(time.RFC3339) {
		return Actor{}, fail(401, "unauthenticated", "Your session expired. Sign in again to recover your draft.")
	}
	m, e := loadMember(s.store.db, id)
	if e != nil {
		return Actor{}, fail(401, "unauthenticated", "Your session expired or workspace access was revoked.")
	}
	return m.Actor, nil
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
		problems["email"] = "Enter your email address."
	}
	if input.Password == "" {
		problems["password"] = "Enter your password."
	}
	if len(problems) > 0 {
		return nil, &Problem{Status: 422, Code: "validation", Message: "Enter your email address and password.", Fields: problems}
	}
	key := input.Org + "|" + email
	if s.throttle.blocked(key) {
		return nil, fail(429, "tooManyAttempts", "Too many failed sign-ins for this address. Wait a minute and try again.")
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
		return nil, fail(401, "badCredentials", "The email address or the password is not correct.")
	}
	s.throttle.clear(key)
	if e = c.SignIn(m.UID); e != nil {
		return nil, e
	}
	return s.sessionFor(c.User.Actor)
}

// demoSwitch answers POST /api/v1/demo-session: the "Switch demo user" menu. Only the address of
// a demo user of the caller's organisation is accepted; anything else is 404 and the old session
// stays. Without --demo the route does not exist.
func (s *Store) demoSwitch(c *klar.Ctx[*Member]) (any, error) {
	if !s.demo {
		return nil, fail(404, "notFound", "No such API route.")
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
		return nil, fail(404, "notFound", "That is not a demo user of this organisation.")
	}
	if e != nil {
		return nil, e
	}
	if e = c.SignIn(next.UID); e != nil {
		return nil, e
	}
	if _, e = c.DB.Exec(`INSERT INTO audit(org,actor,command,action,record,revision,at,origin,summary) VALUES(?,?,?,?,?,?,?,?,?)`, next.Org, before.ID, newID("auth"), "auth.switch", "", 0, now(), "human", before.Name+" switched to "+next.Name+" ("+next.Role+")"); e != nil {
		return nil, e
	}
	return s.sessionFor(next.Actor)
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
		return nil, fail(404, "notFound", "Unknown resource family.")
	}
	var cmd Command
	if e := c.Decode(&cmd); e != nil {
		return nil, e
	}
	if id == "" && cmd.Action != "create" {
		return nil, invalid("action", "A new record requires create.")
	}
	if cmd.ID != c.R.Header.Get("Idempotency-Key") {
		return nil, invalid("command", "The command id must be the request's Idempotency-Key.")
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

// lostReply drops the answer of a command run under the demo fault F03: the command commits,
// then the connection closes with no reply (a lost acknowledgement).
type lostReply struct {
	header http.Header
	status int
	body   []byte
}

func (l *lostReply) Header() http.Header { return l.header }
func (l *lostReply) WriteHeader(status int) {
	if l.status == 0 {
		l.status = status
	}
}
func (l *lostReply) Write(b []byte) (int, error) {
	if l.status == 0 {
		l.status = http.StatusOK
	}
	l.body = append(l.body, b...)
	return len(b), nil
}

// serveLostReply runs the command and, when it succeeded, closes the connection unanswered.
func (s *Server) serveLostReply(w http.ResponseWriter, r *http.Request) {
	l := &lostReply{header: http.Header{}}
	s.store.app.ServeHTTP(l, r)
	if l.status == http.StatusOK {
		if h, ok := w.(http.Hijacker); ok {
			if conn, _, e := h.Hijack(); e == nil {
				_ = conn.Close()
				return
			}
		}
	}
	for name, values := range l.header {
		w.Header()[name] = values
	}
	w.WriteHeader(l.status)
	_, _ = w.Write(l.body)
}
