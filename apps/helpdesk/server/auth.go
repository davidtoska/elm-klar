package main

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"
)

const sessionCookie = "helpdesk_session"

// pbkdf2Rounds is the PBKDF2 cost of a new hash; test files lower it. A stored hash
// carries its own rounds, so the cost can change without breaking stored hashes.
var pbkdf2Rounds = 100_000

// User is the signed-in staff member as the API shows it. The hash never leaves the store.
type User struct {
	ID      int64  `json:"id"`
	Email   string `json:"email"`
	Name    string `json:"name"`
	Role    string `json:"role"`
	Active  bool   `json:"active"`
	Version int    `json:"version"`
}

func rank(role string) int {
	switch role {
	case "agent":
		return 1
	case "lead":
		return 2
	case "admin":
		return 3
	}
	return 0
}

// ---- passwords and sessions ----

func hashPassword(password string) (string, error) {
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		return "", err
	}
	return hashWith(password, salt, pbkdf2Rounds)
}

func hashWith(password string, salt []byte, rounds int) (string, error) {
	sum, err := pbkdf2.Key(sha256.New, password, salt, rounds, 32)
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("pbkdf2$%d$%s$%s", rounds, hex.EncodeToString(salt), hex.EncodeToString(sum)), nil
}

func checkPassword(stored, password string) bool {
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
	again, err := hashWith(password, salt, rounds)
	return err == nil && subtle.ConstantTimeCompare([]byte(again), []byte(stored)) == 1
}

// unknownHash makes an unknown address cost one hash too, so the time of an answer does
// not show whether the account exists.
var unknownHash = func() string { h, _ := hashWith("x", make([]byte, 16), pbkdf2Rounds); return h }

func newToken() string {
	b := make([]byte, 32)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func tokenHash(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func (s *Server) authenticate(r *http.Request) (*User, error) {
	ck, err := r.Cookie(sessionCookie)
	if err != nil || ck.Value == "" {
		return nil, nil
	}
	var u User
	var active int
	err = s.db.QueryRow(`SELECT u.id,u.email,u.name,u.role,u.active,u.version FROM sessions s JOIN users u ON u.id=s.user_id WHERE s.token_hash=? AND s.expires_at>? AND u.active=1`,
		tokenHash(ck.Value), stamp(s.now())).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &active, &u.Version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	u.Active = active == 1
	return &u, nil
}

// startSession stores a new session for the user and sets the cookie.
func (c *Ctx) startSession(u *User) error {
	token := newToken()
	if _, err := c.db.Exec(`DELETE FROM sessions WHERE expires_at<=?`, stamp(c.now)); err != nil {
		return err
	}
	if _, err := c.db.Exec(`INSERT INTO sessions(token_hash,user_id,created_at,expires_at) VALUES(?,?,?,?)`, tokenHash(token), u.ID, stamp(c.now), stamp(c.now.Add(12*time.Hour))); err != nil {
		return err
	}
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: 12 * 3600})
	return nil
}

func (c *Ctx) endSession() error {
	if ck, err := c.r.Cookie(sessionCookie); err == nil {
		if _, err = c.db.Exec(`DELETE FROM sessions WHERE token_hash=?`, tokenHash(ck.Value)); err != nil {
			return err
		}
	}
	return nil
}

type credentials struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

// tooMany answers whether five wrong passwords for this address came inside a minute.
func (s *Server) tooMany(email string, now time.Time) bool {
	s.attemptsMu.Lock()
	defer s.attemptsMu.Unlock()
	var recent []time.Time
	for _, t := range s.attempts[email] {
		if now.Sub(t) < time.Minute {
			recent = append(recent, t)
		}
	}
	s.attempts[email] = recent
	return len(recent) >= 5
}

func (s *Server) failedAttempt(email string, now time.Time) {
	s.attemptsMu.Lock()
	defer s.attemptsMu.Unlock()
	s.attempts[email] = append(s.attempts[email], now)
}

func signIn(c *Ctx) (any, error) {
	var in credentials
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	f := map[string]string{}
	if email == "" {
		f["email"] = c.say("Enter your email address.", "Skriv inn e-postadressen din.")
	}
	if in.Password == "" {
		f["password"] = c.say("Enter your password.", "Skriv inn passordet ditt.")
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	if c.s.tooMany(email, c.now) {
		return nil, fail(429, "tooManyAttempts", "Too many failed sign-ins. Wait a minute and try again.", "For mange mislykkede innloggingsforsøk. Vent ett minutt og prøv igjen.")
	}
	var u User
	var hash string
	var active int
	err := c.db.QueryRow(`SELECT id,email,name,role,active,version,password_hash FROM users WHERE email=?`, email).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &active, &u.Version, &hash)
	if errors.Is(err, sql.ErrNoRows) {
		hash = unknownHash()
	} else if err != nil {
		return nil, err
	}
	if !checkPassword(hash, in.Password) || active != 1 || u.ID == 0 {
		c.s.failedAttempt(email, c.now)
		// The transaction rolls back on an error, so the failure is recorded on its own.
		c.onFailure = func(db DB) error {
			anon := &Ctx{db: db, now: c.now}
			return anon.audit("auth.failed", "session", 0, email, "")
		}
		return nil, fail(401, "badCredentials", "The email or password is not right.", "E-postadressen eller passordet stemmer ikke.")
	}
	u.Active = true
	if err = c.startSession(&u); err != nil {
		return nil, err
	}
	c.user = &u
	if err = c.audit("auth.login", "session", u.ID, "Signed in", ""); err != nil {
		return nil, err
	}
	return c.sessionAnswer()
}

// sessionAnswer is what GET /api/session, sign-in and the demo switch all answer.
func (c *Ctx) sessionAnswer() (any, error) {
	var prefs sql.NullString
	err := c.db.QueryRow(`SELECT json FROM preferences WHERE user_id=?`, c.user.ID).Scan(&prefs)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	var raw json.RawMessage = []byte("null")
	if prefs.Valid {
		raw = json.RawMessage(prefs.String)
	}
	return map[string]any{"user": c.user, "permissions": c.user.permissionList(), "preferences": raw, "demo": c.s.demo, "zone": zoneAnswer(c.now)}, nil
}

func currentSession(c *Ctx) (any, error) { return c.sessionAnswer() }

func signOut(c *Ctx) (any, error) {
	if err := c.endSession(); err != nil {
		return nil, err
	}
	if err := c.audit("auth.logout", "session", c.user.ID, "Signed out", ""); err != nil {
		return nil, err
	}
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
	return empty{}, nil
}

// ---- demo facilities (registered only with --demo) ----

func demoUserList(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT name,email,role FROM users WHERE active=1 AND password_hash<>'' ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type demoUser struct {
		Name     string `json:"name"`
		Email    string `json:"email"`
		Role     string `json:"role"`
		Password string `json:"password"`
	}
	items := []demoUser{}
	for rows.Next() {
		var d demoUser
		if err = rows.Scan(&d.Name, &d.Email, &d.Role); err != nil {
			return nil, err
		}
		// Demo mode only: the passwords are the synthetic ones of seed.go, shown on the sign-in page.
		for _, u := range demoUsers {
			if u.email == d.Email {
				d.Password = u.password
			}
		}
		items = append(items, d)
	}
	return map[string]any{"items": items}, rows.Err()
}

// demoSwitch ends the caller's session and starts one as another demo user.
func demoSwitch(c *Ctx) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var u User
	var active int
	err := c.db.QueryRow(`SELECT id,email,name,role,active,version FROM users WHERE email=? AND active=1 AND password_hash<>''`, strings.ToLower(strings.TrimSpace(in.Email))).
		Scan(&u.ID, &u.Email, &u.Name, &u.Role, &active, &u.Version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, fail(404, "notFound", "That is not a demo user.", "Det er ikke en demobruker.")
	}
	if err != nil {
		return nil, err
	}
	u.Active = true
	if err = c.audit("auth.switch", "session", u.ID, c.user.Email+" to "+u.Email, ""); err != nil {
		return nil, err
	}
	if err = c.endSession(); err != nil {
		return nil, err
	}
	if err = c.startSession(&u); err != nil {
		return nil, err
	}
	c.user = &u
	return c.sessionAnswer()
}

// ---- preferences ----

type preferences struct {
	Locale  string `json:"locale"`
	Mode    string `json:"mode"`
	Density string `json:"density"`
}

func savePreferences(c *Ctx) (any, error) {
	var in preferences
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	f := map[string]string{}
	if !contains([]string{"en", "nb"}, in.Locale) {
		f["locale"] = c.say("Choose en or nb.", "Velg en eller nb.")
	}
	if !contains([]string{"light", "dark", "system"}, in.Mode) {
		f["mode"] = c.say("Choose light, dark or system.", "Velg light, dark eller system.")
	}
	if !contains([]string{"compact", "normal", "comfortable"}, in.Density) {
		f["density"] = c.say("Choose compact, normal or comfortable.", "Velg compact, normal eller comfortable.")
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	raw, _ := json.Marshal(in)
	if _, err := c.db.Exec(`INSERT INTO preferences(user_id,json) VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET json=excluded.json`, c.user.ID, string(raw)); err != nil {
		return nil, err
	}
	if err := c.audit("user.preferences", "user", c.user.ID, in.Locale+" "+in.Mode+" "+in.Density, ""); err != nil {
		return nil, err
	}
	return in, nil
}
