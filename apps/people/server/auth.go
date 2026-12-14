package main

import (
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"net/http"
	"strings"
	"time"
)

const (
	sessionHours      = 12
	maxFailedSignIns  = 5
	signInThrottleFor = time.Minute
)

func tokenHash(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// authenticate reads the session cookie, the only credential.
func (s *Server) authenticate(r *http.Request) *User {
	c, err := r.Cookie(sessionCookie)
	if err != nil || c.Value == "" {
		return nil
	}
	var u User
	err = s.db.QueryRow(`SELECT u.id,u.employee_id,u.email,e.first_name||' '||e.last_name,u.role
		FROM sessions x JOIN users u ON u.id=x.user_id JOIN employees e ON e.id=u.employee_id
		WHERE x.token_hash=? AND x.expires>?`, tokenHash(c.Value), s.stamp()).Scan(&u.ID, &u.EmployeeID, &u.Email, &u.Name, &u.Role)
	if err != nil {
		return nil
	}
	return &u
}

type signInBody struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

// throttled says whether this address has failed too often in the last minute.
func (s *Server) throttled(email string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	recent := s.failures[email][:0]
	for _, t := range s.failures[email] {
		if now.Sub(t) < signInThrottleFor {
			recent = append(recent, t)
		}
	}
	s.failures[email] = recent
	return len(recent) >= maxFailedSignIns
}

func (s *Server) noteFailure(email string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.failures[email] = append(s.failures[email], s.now())
}

func (s *Server) clearFailures(email string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.failures, email)
}

func (s *Server) signIn(q *req, db DB) (any, error) {
	var in signInBody
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	if email == "" {
		fields["email"] = q.say("Enter your email address.", "Skriv inn e-postadressen din.")
	}
	if in.Password == "" {
		fields["password"] = q.say("Enter your password.", "Skriv inn passordet ditt.")
	}
	if len(fields) > 0 {
		return nil, fieldErrors(fields)
	}
	if s.throttled(email) {
		return nil, httpErr(429, "tooManyAttempts", q.say("Too many attempts. Wait a minute and try again.", "For mange forsøk. Vent ett minutt og prøv igjen."))
	}
	var u User
	var hash string
	err := db.QueryRow(`SELECT u.id,u.employee_id,u.email,e.first_name||' '||e.last_name,u.role,u.password_hash
		FROM users u JOIN employees e ON e.id=u.employee_id WHERE u.email=?`, email).Scan(&u.ID, &u.EmployeeID, &u.Email, &u.Name, &u.Role, &hash)
	// Always verify something so that unknown users and wrong passwords take the same time.
	if errors.Is(err, sql.ErrNoRows) {
		hash = dummyHash()
	} else if err != nil {
		return nil, err
	}
	okPassword := verifyPassword(in.Password, hash)
	if err != nil || !okPassword {
		s.noteFailure(email)
		return nil, httpErr(401, "badCredentials", q.say("The email or password is not correct.", "E-postadressen eller passordet er ikke riktig."))
	}
	s.clearFailures(email)
	if _, err := db.Exec(`DELETE FROM sessions WHERE expires<=?`, s.stamp()); err != nil {
		return nil, err
	}
	if err := q.startSession(db, &u); err != nil {
		return nil, err
	}
	if err := q.audit(db, "signin", "user", u.ID, u.Name+" signed in"); err != nil {
		return nil, err
	}
	body, err := q.sessionBody(db)
	return created{body}, err
}

// startSession makes a random token, stores its hash and sets the cookie.
func (q *req) startSession(db DB, u *User) error {
	var raw [32]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return err
	}
	token := hex.EncodeToString(raw[:])
	expires := q.now().UTC().Add(sessionHours * time.Hour)
	if _, err := db.Exec(`INSERT INTO sessions(token_hash,user_id,expires) VALUES(?,?,?)`, tokenHash(token), u.ID, expires.Format(time.RFC3339)); err != nil {
		return err
	}
	q.user = u
	http.SetCookie(q.w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, Expires: expires})
	return nil
}

func (q *req) endSession(db DB) error {
	if c, err := q.r.Cookie(sessionCookie); err == nil {
		_, err = db.Exec(`DELETE FROM sessions WHERE token_hash=?`, tokenHash(c.Value))
		return err
	}
	return nil
}

func (s *Server) signOut(q *req, db DB) (any, error) {
	if err := q.endSession(db); err != nil {
		return nil, err
	}
	if err := q.audit(db, "signout", "user", q.user.ID, q.user.Name+" signed out"); err != nil {
		return nil, err
	}
	http.SetCookie(q.w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
	return nil, nil
}

// ---- session and preferences ----

// preferences are the person's choices as Klar's Settings.encodePreferences
// writes them: locale, mode (light, dark, system) and density. The table column
// for the mode is still called theme.
type preferences struct {
	Locale  string `json:"locale"`
	Mode    string `json:"mode"`
	Density string `json:"density"`
}

// sessionBody is the answer of GET /api/session, and of sign-in.
func (q *req) sessionBody(db DB) (map[string]any, error) {
	p := preferences{"en", "system", "normal"}
	err := db.QueryRow(`SELECT locale,theme,density FROM preferences WHERE user_id=?`, q.user.ID).Scan(&p.Locale, &p.Mode, &p.Density)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	return map[string]any{"user": q.user, "preferences": p, "permissions": permissionsOf(q.user.Role), "demo": q.s.demo}, nil
}

func (s *Server) session(q *req, db DB) (any, error) { return q.sessionBody(db) }

func (s *Server) savePreferences(q *req, db DB) (any, error) {
	var p preferences
	if err := q.decode(&p); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	if p.Locale != "en" && p.Locale != "nb" {
		fields["locale"] = q.say("Choose English (en) or Norwegian (nb).", "Velg engelsk (en) eller norsk (nb).")
	}
	if p.Mode != "light" && p.Mode != "dark" && p.Mode != "system" {
		fields["mode"] = q.say("Choose light, dark or system.", "Velg lys, mørk eller system.")
	}
	if p.Density != "comfortable" && p.Density != "normal" && p.Density != "compact" {
		fields["density"] = q.say("Choose compact, normal or comfortable.", "Velg kompakt, normal eller romslig.")
	}
	if len(fields) > 0 {
		return nil, fieldErrors(fields)
	}
	if _, err := db.Exec(`INSERT INTO preferences(user_id,locale,theme,density) VALUES(?,?,?,?)
		ON CONFLICT(user_id) DO UPDATE SET locale=excluded.locale, theme=excluded.theme, density=excluded.density`, q.user.ID, p.Locale, p.Mode, p.Density); err != nil {
		return nil, err
	}
	if err := q.audit(db, "update", "preferences", q.user.ID, "Changed preferences"); err != nil {
		return nil, err
	}
	return p, nil
}

// ---- demo users (registered only with --demo) ----

func (s *Server) demoUsers(q *req, db DB) (any, error) {
	out := []map[string]string{}
	for _, a := range demoAccounts {
		var name string
		err := db.QueryRow(`SELECT e.first_name||' '||e.last_name FROM users u JOIN employees e ON e.id=u.employee_id WHERE u.email=?`, a.email).Scan(&name)
		if errors.Is(err, sql.ErrNoRows) {
			continue
		} else if err != nil {
			return nil, err
		}
		out = append(out, map[string]string{"name": name, "email": a.email, "role": a.role})
	}
	return out, nil
}

// demoSession ends the caller's session and starts one as another demo user,
// without a password. Anything that is not a demo user is 404.
func (s *Server) demoSession(q *req, db DB) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	isDemo := false
	for _, a := range demoAccounts {
		isDemo = isDemo || a.email == email
	}
	var u User
	err := db.QueryRow(`SELECT u.id,u.employee_id,u.email,e.first_name||' '||e.last_name,u.role
		FROM users u JOIN employees e ON e.id=u.employee_id WHERE u.email=?`, email).Scan(&u.ID, &u.EmployeeID, &u.Email, &u.Name, &u.Role)
	if !isDemo || errors.Is(err, sql.ErrNoRows) {
		return nil, notFound("The demo user")
	} else if err != nil {
		return nil, err
	}
	from := q.user
	if err := q.endSession(db); err != nil {
		return nil, err
	}
	if err := q.startSession(db, &u); err != nil {
		return nil, err
	}
	if err := q.audit(db, "auth.switch", "user", u.ID, from.Name+" switched to "+u.Name); err != nil {
		return nil, err
	}
	return q.sessionBody(db)
}
