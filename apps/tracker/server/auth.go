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
	"io"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

var pbkdf2Rounds = 100_000

// hashPassword returns pbkdf2$<rounds>$<salt hex>$<key hex>, so the cost can change without
// breaking stored hashes.
func hashPassword(password string) string {
	var salt [16]byte
	if _, err := rand.Read(salt[:]); err != nil {
		panic(err)
	}
	return hashWith(password, salt[:], pbkdf2Rounds)
}

func hashWith(password string, salt []byte, rounds int) string {
	key, err := pbkdf2.Key(sha256.New, password, salt, rounds, 32)
	if err != nil {
		panic(err)
	}
	return "pbkdf2$" + strconv.Itoa(rounds) + "$" + hex.EncodeToString(salt) + "$" + hex.EncodeToString(key)
}

// checkPassword compares in constant time, using the rounds and salt recorded in the stored hash.
// A stored value that is empty or malformed (an unknown email, a seeded person without a password)
// still costs one hash, so timing shows nothing.
func checkPassword(password, stored string) bool {
	parts := strings.Split(stored, "$")
	if len(parts) == 4 && parts[0] == "pbkdf2" {
		rounds, err := strconv.Atoi(parts[1])
		salt, err2 := hex.DecodeString(parts[2])
		if err == nil && err2 == nil && rounds > 0 {
			return subtle.ConstantTimeCompare([]byte(hashWith(password, salt, rounds)), []byte(stored)) == 1
		}
	}
	hashWith(password, []byte("unknown-account"), pbkdf2Rounds)
	return false
}

// failureLog slows down password guessing: five misses for one address in a minute lock it. It
// lives on the Server value, so every test has its own.
type failureLog struct {
	mu sync.Mutex
	at map[string][]time.Time
}

func (f *failureLog) tooMany(email string, now time.Time) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	cut := now.Add(-time.Minute)
	kept := f.at[email][:0]
	for _, t := range f.at[email] {
		if t.After(cut) {
			kept = append(kept, t)
		}
	}
	if f.at == nil {
		f.at = map[string][]time.Time{}
	}
	f.at[email] = kept
	return len(kept) >= 5
}

func (f *failureLog) record(email string, now time.Time) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.at == nil {
		f.at = map[string][]time.Time{}
	}
	f.at[email] = append(f.at[email], now)
}

// Preferences is the one JSON object the client stores per user: the nine tokens of the
// library's Settings (two locales, three modes, three densities and the object itself).
type Preferences struct {
	Locale  string `json:"locale"`
	Mode    string `json:"mode"`
	Density string `json:"density"`
}

var defaultPreferences = Preferences{Locale: "en", Mode: "system", Density: "normal"}

type sessionBody struct {
	User        *Actor      `json:"user"`
	Permissions []string    `json:"permissions"`
	LeadOf      []int64     `json:"leadOf"`
	Preferences Preferences `json:"preferences"`
	Demo        bool        `json:"demo"`
	Today       string      `json:"today"` // YYYY-MM-DD, the Oslo date of the server clock
	Zone        ZoneInfo    `json:"zone"`
}

var oslo = func() *time.Location {
	if l, err := time.LoadLocation("Europe/Oslo"); err == nil {
		return l
	}
	return time.FixedZone("CET", 3600)
}()

// osloDate is the calendar date in Oslo of an instant: what "today" means for the whole app.
func osloDate(t time.Time) string { return t.In(oslo).Format("2006-01-02") }

func (s *Server) sessionBody(db DB, a *Actor) (sessionBody, error) {
	p := defaultPreferences
	var stored string
	err := db.QueryRow(`SELECT json FROM preferences WHERE user=?`, a.ID).Scan(&stored)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return sessionBody{}, err
	}
	if err == nil {
		_ = json.Unmarshal([]byte(stored), &p) // fields the object lacks keep their defaults
	}
	lead, err := (&Ctx{}).leadOf(db, a.ID)
	if err != nil {
		return sessionBody{}, err
	}
	return sessionBody{User: a, Permissions: permissionsOf(a.Role), LeadOf: lead, Preferences: p, Demo: s.demo, Today: osloDate(s.now()), Zone: zoneInfo(s.now())}, nil
}

// startSession starts a session for a in one transaction: expired sessions go, the old one (if
// oldToken is not empty) ends, the new one and its audit row are written, and the cookie is set.
func (s *Server) startSession(w http.ResponseWriter, a *Actor, oldToken, method, path, action, summary string) error {
	at := s.now()
	token := randomToken()
	tx, err := s.store.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = tx.Exec(`DELETE FROM sessions WHERE expires_at<?`, stamp(at)); err != nil {
		return err
	}
	if oldToken != "" {
		if _, err = tx.Exec(`DELETE FROM sessions WHERE token_hash=?`, hashToken(oldToken)); err != nil {
			return err
		}
	}
	if _, err = tx.Exec(`INSERT INTO sessions(token_hash,user,created_at,expires_at) VALUES(?,?,?,?)`, hashToken(token), a.ID, stamp(at), stamp(at.Add(sessionLifetime))); err != nil {
		return err
	}
	if _, err = tx.Exec(`INSERT INTO audit_log(at,user,user_name,method,path,action,entity,entity_id,summary) VALUES(?,?,?,?,?,?,?,?,?)`, stamp(at), a.ID, a.Name, method, path, action, "user", a.ID, summary); err != nil {
		return err
	}
	if err = tx.Commit(); err != nil {
		return err
	}
	http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: int(sessionLifetime.Seconds())})
	return nil
}

func (s *Server) signIn(w http.ResponseWriter, r *http.Request) {
	if err := checkWriteHeaders(r); err != nil {
		respondError(w, r, err)
		return
	}
	c := &Ctx{w: w, r: r, s: s}
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 4096))
	if err != nil {
		respondError(w, r, fail(413, "payloadTooLarge", c.say("The request body is too large.", "Innholdet i forespørselen er for stort.")))
		return
	}
	c.body = raw
	if err := c.decode(&in); err != nil {
		respondError(w, r, err)
		return
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	fields := map[string]string{}
	if email == "" {
		fields["email"] = c.say("Enter your email address.", "Skriv inn e-postadressen din.")
	}
	if in.Password == "" {
		fields["password"] = c.say("Enter your password.", "Skriv inn passordet ditt.")
	}
	if len(fields) > 0 {
		respondError(w, r, c.invalid(fields))
		return
	}
	if s.fails.tooMany(email, s.now()) {
		respondError(w, r, fail(429, "tooManyAttempts", c.say("Too many failed attempts. Wait a minute and try again.", "For mange mislykkede forsøk. Vent ett minutt og prøv igjen.")))
		return
	}
	var a Actor
	var stored string
	err = s.store.db.QueryRow(`SELECT id,name,email,role,workspace,password_hash FROM users WHERE email=? AND active=1`, email).Scan(&a.ID, &a.Name, &a.Email, &a.Role, &a.Workspace, &stored)
	ok := checkPassword(in.Password, stored) // always computed, so timing does not show whether the user exists
	if err != nil || !ok {
		s.fails.record(email, s.now())
		_, _ = s.store.db.Exec(`INSERT INTO audit_log(at,user,user_name,method,path,action,entity,entity_id,summary) VALUES(?,NULL,?,?,?,?,?,?,?)`, stamp(s.now()), email, "POST", "/api/session", "sign_in_failed", "user", 0, "Failed sign-in for "+email)
		respondError(w, r, fail(401, "badCredentials", c.say("The email or password is not right.", "E-postadressen eller passordet stemmer ikke.")))
		return
	}
	s.answerSession(w, r, &a, "", "POST", "/api/session", "sign_in", a.Name+" signed in")
}

// answerSession starts the session and answers as GET /api/session does.
func (s *Server) answerSession(w http.ResponseWriter, r *http.Request, a *Actor, oldToken, method, path, action, summary string) {
	if err := s.startSession(w, a, oldToken, method, path, action, summary); err != nil {
		respondError(w, r, err)
		return
	}
	body, err := s.sessionBody(s.store.db, a)
	if err != nil {
		respondError(w, r, err)
		return
	}
	respond(w, 200, body)
}

func (s *Server) signOut(w http.ResponseWriter, r *http.Request) {
	if err := checkWriteHeaders(r); err != nil {
		respondError(w, r, err)
		return
	}
	if cookie, err := r.Cookie(sessionCookie); err == nil {
		a, _ := s.authenticate(r)
		_, _ = s.store.db.Exec(`DELETE FROM sessions WHERE token_hash=?`, hashToken(cookie.Value))
		if a != nil {
			_, _ = s.store.db.Exec(`INSERT INTO audit_log(at,user,user_name,method,path,action,entity,entity_id,summary) VALUES(?,?,?,?,?,?,?,?,?)`, stamp(s.now()), a.ID, a.Name, "DELETE", "/api/session", "sign_out", "user", a.ID, a.Name+" signed out")
		}
	}
	http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
	w.WriteHeader(http.StatusNoContent)
}

// demoSession switches the signed-in caller to another demo user without a password (COMMON 1.5).
// Only registered with --demo. Anything that is not a demo user is 404 and the old session stays.
func (s *Server) demoSession(w http.ResponseWriter, r *http.Request) {
	caller, err := s.authenticate(r)
	if err != nil {
		respondError(w, r, err)
		return
	}
	if err = checkWriteHeaders(r); err != nil {
		respondError(w, r, err)
		return
	}
	c := &Ctx{w: w, r: r, s: s, actor: caller}
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 4096))
	if err != nil {
		respondError(w, r, fail(413, "payloadTooLarge", c.say("The request body is too large.", "Innholdet i forespørselen er for stort.")))
		return
	}
	c.body = raw
	var in struct {
		Email string `json:"email"`
	}
	if err = c.decode(&in); err != nil {
		respondError(w, r, err)
		return
	}
	var a Actor
	err = s.store.db.QueryRow(`SELECT id,name,email,role,workspace FROM users WHERE email=? AND active=1 AND password_hash<>''`, strings.ToLower(strings.TrimSpace(in.Email))).Scan(&a.ID, &a.Name, &a.Email, &a.Role, &a.Workspace)
	if err != nil {
		respondError(w, r, errNotFound)
		return
	}
	old := ""
	if cookie, e := r.Cookie(sessionCookie); e == nil {
		old = cookie.Value
	}
	s.answerSession(w, r, &a, old, "POST", "/api/demo-session", "auth.switch", caller.Name+" switched to "+a.Name)
}

func (s *Server) getSession(c *Ctx) (any, error) { return s.sessionBody(c.db, c.actor) }

func (s *Server) putPreferences(c *Ctx) (int, any, error) {
	var in struct {
		Locale  *string `json:"locale"`
		Mode    *string `json:"mode"`
		Density *string `json:"density"`
	}
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	cur, err := s.sessionBody(c.db, c.actor)
	if err != nil {
		return 0, nil, err
	}
	p := cur.Preferences
	fields := map[string]string{}
	pick := func(field string, value *string, target *string, allowed ...string) {
		if value == nil {
			return
		}
		for _, a := range allowed {
			if *value == a {
				*target = *value
				return
			}
		}
		fields[field] = c.say("Must be one of: ", "Må være en av: ") + strings.Join(allowed, ", ") + "."
	}
	pick("locale", in.Locale, &p.Locale, "en", "nb")
	pick("mode", in.Mode, &p.Mode, "light", "dark", "system")
	pick("density", in.Density, &p.Density, "compact", "normal", "comfortable")
	if len(fields) > 0 {
		return 0, nil, c.invalid(fields)
	}
	raw, _ := json.Marshal(p)
	if _, err = c.db.Exec(`INSERT INTO preferences(user,json) VALUES(?,?) ON CONFLICT(user) DO UPDATE SET json=excluded.json`, c.actor.ID, string(raw)); err != nil {
		return 0, nil, err
	}
	c.note("update", "preferences", c.actor.ID, "Changed preferences")
	return 200, p, nil
}

// demoUsers lists the sign-in personas (name, email, role; never a password). It is only registered with --demo.
func (s *Server) demoUsers(w http.ResponseWriter, r *http.Request) {
	rows, err := s.store.db.Query(`SELECT name,email,role FROM users WHERE password_hash<>'' AND active=1 ORDER BY id`)
	if err != nil {
		respondError(w, r, err)
		return
	}
	defer rows.Close()
	out := []map[string]string{}
	for rows.Next() {
		var name, email, role string
		if err = rows.Scan(&name, &email, &role); err != nil {
			respondError(w, r, err)
			return
		}
		out = append(out, map[string]string{"name": name, "email": email, "role": role})
	}
	respond(w, 200, map[string]any{"items": out})
}
