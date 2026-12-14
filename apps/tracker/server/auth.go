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

var pbkdf2Rounds = 20000

// hashPassword returns "rounds$hex", so the cost can change without breaking stored hashes.
func hashPassword(password, salt string) string {
	return hashWith(password, salt, pbkdf2Rounds)
}

func hashWith(password, salt string, rounds int) string {
	key, err := pbkdf2.Key(sha256.New, password, []byte(salt), rounds, 32)
	if err != nil {
		panic(err)
	}
	return strconv.Itoa(rounds) + "$" + hex.EncodeToString(key)
}

// checkPassword compares in constant time, using the rounds recorded in the stored hash.
func checkPassword(password, salt, stored string) bool {
	rounds := pbkdf2Rounds
	if i := strings.Index(stored, "$"); i > 0 {
		if n, err := strconv.Atoi(stored[:i]); err == nil && n > 0 {
			rounds = n
		}
	}
	return stored != "" && subtle.ConstantTimeCompare([]byte(hashWith(password, salt, rounds)), []byte(stored)) == 1
}

func newSalt() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b[:])
}

// failures slows down password guessing: five misses for one address in a minute lock it.
var failures = struct {
	sync.Mutex
	at map[string][]time.Time
}{at: map[string][]time.Time{}}

func tooManyFailures(email string) bool {
	failures.Lock()
	defer failures.Unlock()
	cut := time.Now().Add(-time.Minute)
	kept := failures.at[email][:0]
	for _, t := range failures.at[email] {
		if t.After(cut) {
			kept = append(kept, t)
		}
	}
	failures.at[email] = kept
	return len(kept) >= 5
}

func recordFailure(email string) {
	failures.Lock()
	failures.at[email] = append(failures.at[email], time.Now())
	failures.Unlock()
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
}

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
	return sessionBody{User: a, Permissions: permissionsOf(a.Role), LeadOf: lead, Preferences: p, Demo: s.demo}, nil
}

func (s *Server) signIn(w http.ResponseWriter, r *http.Request) {
	if err := checkWriteHeaders(r); err != nil {
		respondError(w, err)
		return
	}
	c := &Ctx{w: w, r: r, s: s}
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 4096))
	if err != nil {
		respondError(w, fail(413, "payloadTooLarge", "The request body is too large."))
		return
	}
	c.body = raw
	if err := c.decode(&in); err != nil {
		respondError(w, err)
		return
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	fields := map[string]string{}
	if email == "" {
		fields["email"] = "Enter your email address."
	}
	if in.Password == "" {
		fields["password"] = "Enter your password."
	}
	if len(fields) > 0 {
		respondError(w, invalid(fields))
		return
	}
	if tooManyFailures(email) {
		respondError(w, fail(429, "tooManyAttempts", "Too many failed attempts. Wait a minute and try again."))
		return
	}
	var a Actor
	var salt, stored string
	err = s.store.db.QueryRow(`SELECT id,name,email,role,workspace,salt,password_hash FROM users WHERE email=? AND active=1`, email).Scan(&a.ID, &a.Name, &a.Email, &a.Role, &a.Workspace, &salt, &stored)
	ok := checkPassword(in.Password, salt, stored) // always computed, so timing does not show whether the user exists
	if err != nil || !ok {
		recordFailure(email)
		respondError(w, fail(401, "badCredentials", "The email or password is not right."))
		return
	}
	token := randomToken()
	stamp := now()
	tx, err := s.store.db.Begin()
	if err != nil {
		respondError(w, err)
		return
	}
	defer tx.Rollback()
	_, err = tx.Exec(`INSERT INTO sessions(token_hash,user,created_at,expires_at) VALUES(?,?,?,?)`, hashToken(token), a.ID, stamp, time.Now().Add(sessionLifetime).UTC().Format(time.RFC3339))
	if err == nil {
		_, err = tx.Exec(`INSERT INTO audit_log(at,user,user_name,method,path,action,entity,entity_id,summary) VALUES(?,?,?,?,?,?,?,?,?)`, stamp, a.ID, a.Name, "POST", "/api/session", "sign_in", "user", a.ID, a.Name+" signed in")
	}
	if err == nil {
		err = tx.Commit()
	}
	if err != nil {
		respondError(w, err)
		return
	}
	http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteLaxMode, MaxAge: int(sessionLifetime.Seconds())})
	body, err := s.sessionBody(s.store.db, &a)
	if err != nil {
		respondError(w, err)
		return
	}
	respond(w, 200, body)
}

func (s *Server) signOut(w http.ResponseWriter, r *http.Request) {
	if err := checkWriteHeaders(r); err != nil {
		respondError(w, err)
		return
	}
	if cookie, err := r.Cookie(sessionCookie); err == nil {
		a, _ := s.authenticate(r)
		_, _ = s.store.db.Exec(`DELETE FROM sessions WHERE token_hash=?`, hashToken(cookie.Value))
		if a != nil {
			_, _ = s.store.db.Exec(`INSERT INTO audit_log(at,user,user_name,method,path,action,entity,entity_id,summary) VALUES(?,?,?,?,?,?,?,?,?)`, now(), a.ID, a.Name, "DELETE", "/api/session", "sign_out", "user", a.ID, a.Name+" signed out")
		}
	}
	http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, MaxAge: -1})
	w.WriteHeader(http.StatusNoContent)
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
		fields[field] = "Must be one of: " + strings.Join(allowed, ", ") + "."
	}
	pick("locale", in.Locale, &p.Locale, "en", "nb")
	pick("mode", in.Mode, &p.Mode, "light", "dark", "system")
	pick("density", in.Density, &p.Density, "compact", "normal", "comfortable")
	if len(fields) > 0 {
		return 0, nil, invalid(fields)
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
	rows, err := s.store.db.Query(`SELECT name,email,role FROM users WHERE password_hash<>'' ORDER BY id`)
	if err != nil {
		respondError(w, err)
		return
	}
	defer rows.Close()
	out := []map[string]string{}
	for rows.Next() {
		var name, email, role string
		if err = rows.Scan(&name, &email, &role); err != nil {
			respondError(w, err)
			return
		}
		out = append(out, map[string]string{"name": name, "email": email, "role": role})
	}
	respond(w, 200, map[string]any{"items": out})
}
