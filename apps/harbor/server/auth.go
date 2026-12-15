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
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// pbkdf2Rounds is the cost; test files set it to 1000 (COMMON 1.5).
var pbkdf2Rounds = 100_000

const sessionLifetime = 12 * time.Hour

func hashPassword(password string) string {
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		panic(err)
	}
	return hashWithSalt(password, salt, pbkdf2Rounds)
}

func hashWithSalt(password string, salt []byte, rounds int) string {
	key, err := pbkdf2.Key(sha256.New, password, salt, rounds, 32)
	if err != nil {
		panic(err)
	}
	return fmt.Sprintf("pbkdf2$%d$%s$%s", rounds, hex.EncodeToString(salt), hex.EncodeToString(key))
}

// verifyPassword compares in constant time. An empty or malformed stored hash never matches.
func verifyPassword(password, stored string) bool {
	parts := strings.Split(stored, "$")
	if len(parts) != 4 || parts[0] != "pbkdf2" {
		return false
	}
	rounds, e := strconv.Atoi(parts[1])
	if e != nil || rounds < 1 {
		return false
	}
	salt, e := hex.DecodeString(parts[2])
	if e != nil {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(hashWithSalt(password, salt, rounds)), []byte(stored)) == 1
}

// A sign-in for an unknown address costs one hash too, so timing does not show which accounts exist.
var unknownAccountHash = hashPassword("no such account")

// throttle allows five failed sign-ins per address inside a minute. It lives on the Server, so
// each test has its own.
type throttle struct {
	mu     sync.Mutex
	failed map[string][]time.Time
}

func (t *throttle) blocked(key string) bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	recent := []time.Time{}
	for _, at := range t.failed[key] {
		if clock().Sub(at) < time.Minute {
			recent = append(recent, at)
		}
	}
	t.failed[key] = recent
	return len(recent) >= 5
}

func (t *throttle) fail(key string) {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.failed[key] = append(t.failed[key], clock())
}

func (t *throttle) clear(key string) {
	t.mu.Lock()
	defer t.mu.Unlock()
	delete(t.failed, key)
}

func tokenHash(token string) string {
	h := sha256.Sum256([]byte(token))
	return hex.EncodeToString(h[:])
}

func (s *Server) authenticate(r *http.Request) (Actor, error) {
	var a Actor
	cookie, e := r.Cookie("harbor_session")
	if e != nil {
		return a, fail(401, "unauthenticated", "Sign in to continue. Your recoverable drafts stay with your account.")
	}
	var expiry string
	e = s.store.db.QueryRow(`SELECT m.actor,m.name,m.role,m.org,m.scope,s.expires FROM sessions s JOIN memberships m ON m.actor=s.actor AND m.org=s.org WHERE s.token=? AND m.active=1`, tokenHash(cookie.Value)).Scan(&a.ID, &a.Name, &a.Role, &a.Org, &a.Scope, &expiry)
	if e != nil {
		return a, fail(401, "unauthenticated", "Your session expired or workspace access was revoked.")
	}
	expires, e := time.Parse(time.RFC3339, expiry)
	if e != nil || clock().After(expires) {
		return a, fail(401, "unauthenticated", "Your session expired. Sign in again to recover your draft.")
	}
	return a, nil
}

// startSession stores the hash of a new random token and sets the cookie.
func (s *Server) startSession(w http.ResponseWriter, a Actor) error {
	var raw [32]byte
	if _, e := rand.Read(raw[:]); e != nil {
		return e
	}
	token := hex.EncodeToString(raw[:])
	expiry := clock().Add(sessionLifetime)
	if _, e := s.store.db.Exec(`DELETE FROM sessions WHERE expires<?`, clock().UTC().Format(time.RFC3339)); e != nil {
		return e
	}
	if _, e := s.store.db.Exec(`INSERT INTO sessions VALUES(?,?,?,?)`, tokenHash(token), a.Org, a.ID, expiry.UTC().Format(time.RFC3339)); e != nil {
		return e
	}
	http.SetCookie(w, &http.Cookie{Name: "harbor_session", Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: int(sessionLifetime.Seconds())})
	return nil
}

func (s *Server) endSession(w http.ResponseWriter, r *http.Request) error {
	if cookie, e := r.Cookie("harbor_session"); e == nil {
		if _, e = s.store.db.Exec(`DELETE FROM sessions WHERE token=?`, tokenHash(cookie.Value)); e != nil {
			return e
		}
	}
	http.SetCookie(w, &http.Cookie{Name: "harbor_session", Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
	return nil
}

// signIn answers POST /api/v1/session: email, password and organisation.
func (c *Ctx) signIn() {
	var input struct {
		Email    string `json:"email"`
		Password string `json:"password"`
		Org      string `json:"org"`
	}
	if e := readJSON(c.w, c.r, &input); e != nil {
		respondError(c.w, e)
		return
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
		respondError(c.w, &Problem{Status: 422, Code: "validation", Message: "Enter your email address and password.", Fields: problems})
		return
	}
	key := input.Org + "|" + email
	if c.s.throttle.blocked(key) {
		respondError(c.w, fail(429, "tooManyAttempts", "Too many failed sign-ins for this address. Wait a minute and try again."))
		return
	}
	var a Actor
	var hash string
	e := c.s.store.db.QueryRow(`SELECT actor,name,role,org,scope,password_hash FROM memberships WHERE org=? AND email=? AND active=1`, input.Org, email).Scan(&a.ID, &a.Name, &a.Role, &a.Org, &a.Scope, &hash)
	if errors.Is(e, sql.ErrNoRows) {
		hash = unknownAccountHash
		a = Actor{}
	} else if e != nil {
		respondError(c.w, e)
		return
	}
	// The hash is always computed, so a wrong address and a wrong password take the same time.
	if !verifyPassword(input.Password, hash) || a.ID == "" {
		c.s.throttle.fail(key)
		respondError(c.w, fail(401, "badCredentials", "The email address or the password is not correct."))
		return
	}
	c.s.throttle.clear(key)
	if e = c.s.startSession(c.w, a); e != nil {
		respondError(c.w, e)
		return
	}
	c.s.sessionAnswer(c.w, a)
}

// signOut answers DELETE /api/v1/session.
func (c *Ctx) signOut() {
	if e := c.s.endSession(c.w, c.r); e != nil {
		respondError(c.w, e)
		return
	}
	respond(c.w, 200, Object{"signedOut": true})
}

// demoSwitch answers POST /api/v1/demo-session: the "Switch demo user" menu. Only the address of
// a demo user of the caller's organisation is accepted; anything else is 404 and the old session
// stays. Without --demo the route does not exist.
func (c *Ctx) demoSwitch() {
	if !c.s.demo {
		respondError(c.w, fail(404, "notFound", "No such API route."))
		return
	}
	var input struct {
		Email string `json:"email"`
	}
	if e := readJSON(c.w, c.r, &input); e != nil {
		respondError(c.w, e)
		return
	}
	email := strings.ToLower(strings.TrimSpace(input.Email))
	var next Actor
	e := c.s.store.db.QueryRow(`SELECT actor,name,role,org,scope FROM memberships WHERE org=? AND email=? AND active=1 AND password_hash!=''`, c.a.Org, email).Scan(&next.ID, &next.Name, &next.Role, &next.Org, &next.Scope)
	if errors.Is(e, sql.ErrNoRows) || (e == nil && !isDemoUser(next.Org, next.ID)) {
		respondError(c.w, fail(404, "notFound", "That is not a demo user of this organisation."))
		return
	}
	if e != nil {
		respondError(c.w, e)
		return
	}
	if e = c.s.endSession(c.w, c.r); e != nil {
		respondError(c.w, e)
		return
	}
	if e = c.s.startSession(c.w, next); e != nil {
		respondError(c.w, e)
		return
	}
	if _, e = c.s.store.db.Exec(`INSERT INTO audit(org,actor,command,action,record,revision,at,origin,summary) VALUES(?,?,?,?,?,?,?,?,?)`, next.Org, c.a.ID, newID("auth"), "auth.switch", "", 0, now(), "human", c.a.Name+" switched to "+next.Name+" ("+next.Role+")"); e != nil {
		respondError(c.w, e)
		return
	}
	c.s.sessionAnswer(c.w, next)
}

// isDemoUser reports whether the person is listed by GET /api/v1/demo-users.
func isDemoUser(org, id string) bool {
	for _, u := range demoUsers() {
		if u.Org == org && u.ID == id {
			return true
		}
	}
	return false
}

type demoUser struct {
	ID    string `json:"-"`
	Name  string `json:"name"`
	Email string `json:"email"`
	Role  string `json:"role"`
	Title string `json:"title"`
	Org   string `json:"organisation"`
}

// demoUsers lists the people the sign-in page offers: names, addresses and roles, no passwords.
func demoUsers() []demoUser {
	out := []demoUser{}
	for _, org := range []string{"harbor", "cove"} {
		for _, a := range personas {
			if demoPassword(org, a) != "" {
				out = append(out, demoUser{a.ID, a.Name, demoEmail(org, a), a.Role, personaTitles[a.ID], org})
			}
		}
	}
	return out
}

func (c *Ctx) demoUsers() {
	if !c.s.demo {
		respondError(c.w, fail(404, "notFound", "No such API route."))
		return
	}
	respond(c.w, 200, Object{"users": demoUsers(), "organizations": []Option{{"harbor", "Harbor Supply"}, {"cove", "Cove Equipment"}}, "demo": true})
}

// sessionView is the answer of GET /api/v1/session (and of sign-in and the demo switch): the
// actor's fields, flat, then what the client needs to draw itself.
type sessionView struct {
	Actor
	Email         string          `json:"email"`
	Title         string          `json:"title"`
	Warehouses    []string        `json:"warehouses"`
	ApprovalLimit *int64          `json:"approvalLimit"`
	Permissions   []string        `json:"permissions"`
	Preferences   json.RawMessage `json:"preferences"`
	Zone          Object          `json:"zone"`
	Demo          bool            `json:"demo"`
	Organizations []Option        `json:"organizations"`
}

func (s *Server) sessionAnswer(w http.ResponseWriter, a Actor) {
	view, e := s.sessionFor(a)
	if e != nil {
		respondError(w, e)
		return
	}
	respond(w, 200, view)
}

func (s *Server) sessionFor(a Actor) (sessionView, error) {
	v := sessionView{Actor: a, Demo: s.demo, Warehouses: []string{}, Permissions: permissionsOf(a), Organizations: []Option{}}
	var warehouses, zone string
	var limit sql.NullInt64
	if e := s.store.db.QueryRow(`SELECT m.email,m.title,m.warehouses,m.approval_limit,o.zone FROM memberships m JOIN organizations o ON o.id=m.org WHERE m.org=? AND m.actor=?`, a.Org, a.ID).Scan(&v.Email, &v.Title, &warehouses, &limit, &zone); e != nil {
		return v, e
	}
	for _, w := range strings.Split(warehouses, ",") {
		if w = strings.TrimSpace(w); w != "" {
			v.Warehouses = append(v.Warehouses, w)
		}
	}
	if limit.Valid {
		v.ApprovalLimit = &limit.Int64
	}
	prefs, e := s.store.preferencesOf(a)
	if e != nil {
		return v, e
	}
	v.Preferences = prefs
	v.Zone = zoneAnswer(zone, clock())
	rows, e := s.store.db.Query(`SELECT o.id,o.name FROM memberships m JOIN organizations o ON o.id=m.org WHERE m.email=? AND m.active=1 ORDER BY o.name`, v.Email)
	if e != nil {
		return v, e
	}
	defer rows.Close()
	for rows.Next() {
		var o Option
		if e = rows.Scan(&o.Value, &o.Label); e != nil {
			return v, e
		}
		v.Organizations = append(v.Organizations, o)
	}
	return v, rows.Err()
}

// zoneAnswer gives the client what Time.customZone needs: the zone's name, its offset now and the
// changes of offset (UTC minutes since the epoch, offset in minutes) from two years back to three
// years ahead, newest first.
func zoneAnswer(name string, at time.Time) Object {
	location, e := time.LoadLocation(name)
	if e != nil {
		location = time.UTC
		name = "UTC"
	}
	_, now := at.In(location).Zone()
	type era struct {
		Start  int64 `json:"start"`
		Offset int   `json:"offset"`
	}
	eras := []era{}
	from := at.AddDate(-2, 0, 0).Truncate(time.Hour)
	to := at.AddDate(3, 0, 0)
	_, previous := from.In(location).Zone()
	for t := from; t.Before(to); t = t.Add(time.Hour) {
		if _, offset := t.In(location).Zone(); offset != previous {
			eras = append(eras, era{t.Unix() / 60, offset / 60})
			previous = offset
		}
	}
	sort.Slice(eras, func(i, j int) bool { return eras[i].Start > eras[j].Start })
	_, base := from.In(location).Zone()
	return Object{"name": name, "offset": now / 60, "default": base / 60, "offsets": eras}
}
