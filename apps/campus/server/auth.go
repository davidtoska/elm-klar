package main

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"
)

var pbkdf2Rounds = 100_000

func hashPassword(password string) string {
	salt := make([]byte, 16)
	_, _ = rand.Read(salt)
	return hashWith(password, salt, pbkdf2Rounds)
}

func hashWith(password string, salt []byte, rounds int) string {
	key, err := pbkdf2.Key(sha256.New, password, salt, rounds, 32)
	if err != nil {
		panic(err)
	}
	return fmt.Sprintf("pbkdf2$%d$%s$%s", rounds, hex.EncodeToString(salt), hex.EncodeToString(key))
}

// checkPassword compares in constant time; an empty or unreadable hash never matches.
func checkPassword(password, stored string) bool {
	parts := strings.Split(stored, "$")
	if len(parts) != 4 || parts[0] != "pbkdf2" {
		return false
	}
	rounds, err := strconv.Atoi(parts[1])
	if err != nil || rounds < 1 {
		return false
	}
	salt, err := hex.DecodeString(parts[2])
	if err != nil {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(hashWith(password, salt, rounds)), []byte(stored)) == 1
}

// dummyHash is checked for an unknown address, so timing does not show whether it exists.
var dummyHash = hashWith("x", []byte("campus-dummy-salt"), 1000)

func hashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func newToken() string {
	b := make([]byte, 32)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func (s *Server) tooManyFailures(email string, now time.Time) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	recent := s.failures[email][:0]
	for _, t := range s.failures[email] {
		if now.Sub(t) < time.Minute {
			recent = append(recent, t)
		}
	}
	s.failures[email] = recent
	return len(recent) >= 5
}

func (s *Server) recordFailure(email string, now time.Time) {
	s.mu.Lock()
	s.failures[email] = append(s.failures[email], now)
	s.mu.Unlock()
}

// startSession ends nothing: it deletes expired rows, makes a session and sets the cookie.
func (s *Server) startSession(w http.ResponseWriter, db DB, userID int64) error {
	now := s.now()
	if _, err := db.Exec(`DELETE FROM sessions WHERE expires_at<?`, formatMoment(now)); err != nil {
		return err
	}
	token := newToken()
	if _, err := db.Exec(`INSERT INTO sessions(token_hash,user_id,created_at,expires_at) VALUES(?,?,?,?)`,
		hashToken(token), userID, formatMoment(now), formatMoment(now.Add(sessionLifetime))); err != nil {
		return err
	}
	http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true,
		SameSite: http.SameSiteStrictMode, MaxAge: int(sessionLifetime.Seconds())})
	return nil
}

type credentials struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

// signIn is POST /api/session: no Idempotency-Key (COMMON 1.8).
func (s *Server) signIn(c *Ctx) (any, error) {
	var in credentials
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	v := c.validator()
	if email == "" {
		v.add("email", c.say("Enter an email address.", "Skriv inn en e-postadresse."))
	}
	if in.Password == "" {
		v.add("password", c.say("Enter a password.", "Skriv inn et passord."))
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	now := c.now()
	if s.tooManyFailures(email, now) {
		return nil, problem(429, "tooManyAttempts", c.say("Too many attempts. Wait a minute and try again.", "For mange forsøk. Vent ett minutt og prøv igjen."))
	}
	var id int64
	var hash string
	var active int
	err := c.db.QueryRow(`SELECT id,password_hash,active FROM users WHERE email=?`, email).Scan(&id, &hash, &active)
	known := err == nil
	if !known {
		hash = dummyHash
	}
	ok := checkPassword(in.Password, hash)
	if !known || !ok || active != 1 {
		s.recordFailure(email, now)
		_ = writeAudit(c.db, formatMoment(now), nil, "", "auth.failed", "user", 0, "Failed sign-in for "+email, nil, "")
		return nil, problem(401, "badCredentials", c.say("The email or password is wrong.", "E-posten eller passordet er feil."))
	}
	if err := s.startSession(c.w, c.db, id); err != nil {
		return nil, err
	}
	u, err := loadUserByID(c.db, id)
	if err != nil {
		return nil, err
	}
	c.user = u
	_ = c.audit("auth.login", "user", id, u.Name+" signed in", nil)
	return s.sessionBody(c)
}

func loadUserByID(db DB, id int64) (*User, error) {
	var u User
	var staff, guardian sql.NullInt64
	err := db.QueryRow(`SELECT id,name,email,role,staff_id,guardian_id FROM users WHERE id=?`, id).Scan(&u.ID, &u.Name, &u.Email, &u.Role, &staff, &guardian)
	u.StaffID, u.GuardianID = staff.Int64, guardian.Int64
	return &u, err
}

// signOut is DELETE /api/session.
func (s *Server) signOut(c *Ctx) (any, error) {
	if cookie, err := c.r.Cookie(sessionCookie); err == nil {
		if _, err = c.db.Exec(`DELETE FROM sessions WHERE token_hash=?`, hashToken(cookie.Value)); err != nil {
			return nil, err
		}
	}
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
	if err := c.audit("auth.logout", "user", c.user.ID, c.user.Name+" signed out", nil); err != nil {
		return nil, err
	}
	c.status = http.StatusNoContent
	return nil, nil
}

func (s *Server) getSession(c *Ctx) (any, error) { return s.sessionBody(c) }

type schoolInfo struct {
	Name                      string `json:"name"`
	RegisterLockDays          int    `json:"registerLockDays"`
	AbsenceLimitBp            int    `json:"absenceLimitBp"`
	AbsenceWarnBp             int    `json:"absenceWarnBp"`
	AbsenceLimitFromYear      int    `json:"absenceLimitFromYear"`
	PortalShowsRunningAverage bool   `json:"portalShowsRunningAverage"`
}

func (s *Server) sessionBody(c *Ctx) (any, error) {
	u := c.user
	now := c.now()
	today := schoolDate(now)
	var prefs json.RawMessage
	var raw string
	if err := c.db.QueryRow(`SELECT json FROM preferences WHERE user_id=?`, u.ID).Scan(&raw); err == nil {
		prefs = json.RawMessage(raw)
	}
	var homeroom sql.NullInt64
	if u.StaffID != 0 {
		_ = c.db.QueryRow(`SELECT id FROM groups WHERE homeroom_teacher_id=? ORDER BY id LIMIT 1`, u.StaffID).Scan(&homeroom)
	}
	var sc schoolInfo
	var portal int
	_ = c.db.QueryRow(`SELECT name,register_lock_days,absence_limit_bp,absence_warn_bp,absence_limit_from_year,portal_shows_running_average FROM school_settings WHERE id=1`).
		Scan(&sc.Name, &sc.RegisterLockDays, &sc.AbsenceLimitBp, &sc.AbsenceWarnBp, &sc.AbsenceLimitFromYear, &portal)
	sc.PortalShowsRunningAverage = portal == 1
	body := map[string]any{
		"user":            map[string]any{"id": u.ID, "name": u.Name, "email": u.Email, "role": u.Role},
		"role":            u.Role,
		"permissions":     permissionsOf(u.Role),
		"preferences":     prefs,
		"demo":            s.demo,
		"nowMs":           now.UnixMilli(),
		"zone":            zoneEras(now),
		"school":          sc,
		"staffId":         nilIfZero(u.StaffID),
		"guardianId":      nilIfZero(u.GuardianID),
		"homeroomGroupId": nullInt(homeroom),
		"currentTermId":   nilIfZero(currentTermID(c.db, today)),
		"enrolmentTermId": nilIfZero(enrolmentTermID(c.db, today)),
	}
	return body, nil
}

func nilIfZero(n int64) any {
	if n == 0 {
		return nil
	}
	return n
}

type preferencesIn struct {
	Locale  string `json:"locale"`
	Mode    string `json:"mode"`
	Density string `json:"density"`
}

// putPreferences takes the object Settings.encodePreferences writes: nine tokens in all.
func (s *Server) putPreferences(c *Ctx) (any, error) {
	var in preferencesIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	v := c.validator()
	if in.Locale != "en" && in.Locale != "nb" {
		v.add("locale", c.say("Choose en or nb.", "Velg en eller nb."))
	}
	if in.Mode != "light" && in.Mode != "dark" && in.Mode != "system" {
		v.add("mode", c.say("Choose light, dark or system.", "Velg light, dark eller system."))
	}
	if in.Density != "compact" && in.Density != "normal" && in.Density != "comfortable" {
		v.add("density", c.say("Choose compact, normal or comfortable.", "Velg compact, normal eller comfortable."))
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	b, _ := json.Marshal(in)
	if _, err := c.db.Exec(`INSERT INTO preferences(user_id,json) VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET json=excluded.json`, c.user.ID, string(b)); err != nil {
		return nil, err
	}
	if err := c.audit("preferences.update", "user", c.user.ID, "Preferences changed", nil); err != nil {
		return nil, err
	}
	return json.RawMessage(b), nil
}

type demoUser struct {
	Name  string `json:"name"`
	Email string `json:"email"`
	Role  string `json:"role"`
}

func demoUsers(db DB) ([]demoUser, error) {
	rows, err := db.Query(`SELECT name,email,role FROM users WHERE password_hash<>'' AND active=1 ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []demoUser{}
	for rows.Next() {
		var d demoUser
		if err = rows.Scan(&d.Name, &d.Email, &d.Role); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

func (s *Server) listDemoUsers(c *Ctx) (any, error) { return demoUsers(c.db) }

// demoSession is POST /api/demo-session (COMMON 1.5): only with --demo, only a demo user.
func (s *Server) demoSession(c *Ctx) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var id int64
	err := c.db.QueryRow(`SELECT id FROM users WHERE email=? AND password_hash<>'' AND active=1`, strings.ToLower(strings.TrimSpace(in.Email))).Scan(&id)
	if err != nil {
		return nil, c.notFound()
	}
	if cookie, e := c.r.Cookie(sessionCookie); e == nil {
		if _, err = c.db.Exec(`DELETE FROM sessions WHERE token_hash=?`, hashToken(cookie.Value)); err != nil {
			return nil, err
		}
	}
	if err = s.startSession(c.w, c.db, id); err != nil {
		return nil, err
	}
	old := c.user.Name
	if c.user, err = loadUserByID(c.db, id); err != nil {
		return nil, err
	}
	if err = c.audit("auth.switch", "user", id, old+" switched to "+c.user.Name, nil); err != nil {
		return nil, err
	}
	return s.sessionBody(c)
}

func (s *Server) health(c *Ctx) (any, error) {
	var one int
	if err := c.db.QueryRow(`SELECT 1`).Scan(&one); err != nil {
		return nil, err
	}
	return map[string]any{"status": "ok", "app": "campus", "schema": s.store.schemaVersion()}, nil
}
