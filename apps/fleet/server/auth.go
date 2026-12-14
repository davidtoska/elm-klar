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
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const sessionHours = 12

// pbkdf2Rounds is a variable so tests can lower it (the harness sets 1000). It applies to
// new hashes only: a stored hash carries its own rounds.
var pbkdf2Rounds = 100_000

func derive(password string, salt []byte, rounds int) []byte {
	key, err := pbkdf2.Key(sha256.New, password, salt, rounds, 32)
	if err != nil {
		panic(err)
	}
	return key
}

// hashPassword returns pbkdf2$<rounds>$<salt hex>$<key hex>, so the cost can change
// without breaking stored hashes.
func hashPassword(password string) string {
	salt := make([]byte, 16)
	_, _ = rand.Read(salt)
	return fmt.Sprintf("pbkdf2$%d$%x$%x", pbkdf2Rounds, salt, derive(password, salt, pbkdf2Rounds))
}

// checkPassword compares in constant time. An empty or malformed stored value costs one hash
// too, so timing does not show whether an account exists or can sign in.
func checkPassword(stored, password string) bool {
	parts := strings.Split(stored, "$")
	var rounds int
	var salt, key []byte
	valid := len(parts) == 4 && parts[0] == "pbkdf2"
	if valid {
		var err1, err2, err3 error
		rounds, err1 = strconv.Atoi(parts[1])
		salt, err2 = hex.DecodeString(parts[2])
		key, err3 = hex.DecodeString(parts[3])
		valid = err1 == nil && err2 == nil && err3 == nil && rounds > 0 && len(key) > 0
	}
	if !valid {
		derive(password, make([]byte, 16), pbkdf2Rounds)
		return false
	}
	return subtle.ConstantTimeCompare(derive(password, salt, rounds), key) == 1
}

func sessionToken() string {
	b := make([]byte, 32)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

// hashToken is what the sessions table stores: the token itself never is.
func hashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// throttle slows password guessing: five misses for one address in a minute lock it for
// the rest of that minute (COMMON 1.5). It lives on the Server, so each test has its own.
type throttle struct {
	mu sync.Mutex
	at map[string][]time.Time
}

func (t *throttle) locked(email string, now time.Time) bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.at == nil {
		t.at = map[string][]time.Time{}
	}
	cut := now.Add(-time.Minute)
	kept := t.at[email][:0]
	for _, at := range t.at[email] {
		if at.After(cut) {
			kept = append(kept, at)
		}
	}
	if t.at == nil {
		t.at = map[string][]time.Time{}
	}
	t.at[email] = kept
	return len(kept) >= 5
}

func (t *throttle) miss(email string, now time.Time) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.at == nil {
		t.at = map[string][]time.Time{}
	}
	t.at[email] = append(t.at[email], now)
}

func (s *Server) currentUser(r *http.Request) *user {
	c, err := r.Cookie(sessionCookie)
	if err != nil || c.Value == "" {
		return nil
	}
	hash := hashToken(c.Value)
	var u user
	var driver sql.NullInt64
	var expires string
	err = s.store.db.QueryRow(`SELECT u.id,u.email,u.name,u.role,u.driver_id,s.expires_at FROM sessions s
		JOIN users u ON u.id=s.user_id AND u.active=1 WHERE s.token_hash=?`, hash).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &driver, &expires)
	if err != nil {
		return nil
	}
	if t, err := time.Parse(time.RFC3339, expires); err != nil || !t.After(s.now()) {
		return nil
	}
	if driver.Valid {
		u.DriverID = &driver.Int64
	}
	u.Depots = s.depotsOf(u.ID)
	u.session = hash
	return &u
}

// depotsOf lists the depots a user dispatches for; none means all (plan section 2).
func (s *Server) depotsOf(userID int64) []int64 {
	rows, err := s.store.db.Query("SELECT depot_id FROM user_depots WHERE user_id=? ORDER BY depot_id", userID)
	if err != nil {
		return nil
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		if rows.Scan(&id) == nil {
			out = append(out, id)
		}
	}
	return out
}

func (u *user) permissionList() []string {
	out := []string{}
	for permission, roles := range permissions {
		if contains(roles, u.Role) {
			out = append(out, permission)
		}
	}
	sort.Strings(out)
	return out
}

// sessionAnswer is the body of GET /api/session, of sign-in and of the demo switch.
func (s *Server) sessionAnswer(db querier, u *user) (map[string]any, error) {
	var prefs, ui string
	err := db.QueryRow("SELECT json,ui FROM preferences WHERE user_id=?", u.ID).Scan(&prefs, &ui)
	if err == sql.ErrNoRows {
		prefs, ui, err = "{}", "", nil
	}
	if err != nil {
		return nil, err
	}
	if !json.Valid([]byte(prefs)) {
		prefs = "{}"
	}
	depots := u.Depots
	if depots == nil {
		depots = []int64{}
	}
	now := s.now()
	return map[string]any{
		"id": u.ID, "email": u.Email, "name": u.Name, "role": u.Role, "driverId": u.DriverID,
		"depotIds": depots, "permissions": u.permissionList(), "preferences": json.RawMessage(prefs), "ui": ui,
		"zone": zoneFor(now), "now": now.UnixMilli(), "demo": s.demo,
	}, nil
}

func (s *Server) registerAuth() {
	s.mux.HandleFunc("POST /api/session", s.signIn)
	s.mux.HandleFunc("DELETE /api/session", s.signOut)
	s.mux.HandleFunc("GET /api/session", func(w http.ResponseWriter, r *http.Request) {
		u := s.currentUser(r)
		if u == nil {
			respondError(w, apiError(401, "unauthenticated", "Sign in to continue.", "Logg inn for å fortsette."))
			return
		}
		answer, err := s.sessionAnswer(s.store.db, u)
		respond(w, 200, answer, err)
	})
	s.mux.HandleFunc("GET /api/health", func(w http.ResponseWriter, r *http.Request) {
		var one, schema int
		if err := s.store.db.QueryRow("SELECT 1, COALESCE((SELECT MAX(version) FROM schema_migrations),0)").Scan(&one, &schema); err != nil {
			respondError(w, err)
			return
		}
		respond(w, 200, map[string]any{"status": "ok", "app": "fleet", "schema": schema}, nil)
	})
	if s.demo {
		s.mux.HandleFunc("GET /api/demo-users", s.demoUserList)
		s.mux.HandleFunc("POST /api/demo-session", s.demoSwitch)
	}
}

func (s *Server) demoUserList(w http.ResponseWriter, r *http.Request) {
	out := []map[string]string{}
	for _, d := range demoUsers {
		var name, role string
		err := s.store.db.QueryRow("SELECT name,role FROM users WHERE email=? AND active=1", d.email).Scan(&name, &role)
		if err == sql.ErrNoRows {
			continue
		}
		if err != nil {
			respondError(w, err)
			return
		}
		out = append(out, map[string]string{"email": d.email, "name": name, "role": role})
	}
	respond(w, 200, out, nil)
}

// startSession stores a new session for the user and sets the cookie, in the transaction tx.
func (s *Server) startSession(w http.ResponseWriter, tx querier, userID int64, now time.Time) error {
	token := sessionToken()
	now = now.UTC()
	// Expired rows are deleted at sign-in (COMMON 1.5).
	if _, err := tx.Exec("DELETE FROM sessions WHERE expires_at<?", now.Format(time.RFC3339)); err != nil {
		return err
	}
	if _, err := tx.Exec("INSERT INTO sessions(token_hash,user_id,created_at,expires_at) VALUES(?,?,?,?)",
		hashToken(token), userID, now.Format(time.RFC3339), now.Add(sessionHours*time.Hour).Format(time.RFC3339)); err != nil {
		return err
	}
	http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: sessionHours * 3600})
	return nil
}

func (s *Server) signIn(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, 4096)
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := json.NewDecoder(r.Body).Decode(&in); err != nil {
		respondError(w, apiError(400, "badRequest", "The request body is not valid.", "Forespørselen er ikke gyldig."))
		return
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	var problems []fieldError
	if email == "" {
		problems = append(problems, fieldError{"email", "Enter your email.", "Skriv inn e-postadressen din."})
	}
	if in.Password == "" {
		problems = append(problems, fieldError{"password", "Enter your password.", "Skriv inn passordet ditt."})
	}
	if problems != nil {
		respondError(w, validation(problems...))
		return
	}
	now := s.now()
	if s.throttle.locked(email, now) {
		respondError(w, apiError(429, "tooManyAttempts", "Too many failed attempts. Wait a minute and try again.", "For mange mislykkede forsøk. Vent ett minutt og prøv igjen."))
		return
	}
	var u user
	var driver sql.NullInt64
	var stored string
	err := s.store.db.QueryRow("SELECT id,email,name,role,driver_id,password FROM users WHERE email=? AND active=1", email).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &driver, &stored)
	if err != nil && err != sql.ErrNoRows {
		respondError(w, err)
		return
	}
	// Always one hash, so timing does not show whether the account exists.
	ok := checkPassword(stored, in.Password) && err == nil
	if !ok {
		s.throttle.miss(email, now)
		_ = auditRow(s.store.db, now, 0, email, "auth.failed", "session", 0, "Failed sign-in for "+email, nil, "")
		respondError(w, apiError(401, "badCredentials", "Email or password is wrong.", "E-post eller passord er feil."))
		return
	}
	if driver.Valid {
		u.DriverID = &driver.Int64
	}
	u.Depots = s.depotsOf(u.ID)
	tx, err := s.store.db.Begin()
	if err != nil {
		respondError(w, err)
		return
	}
	defer tx.Rollback()
	err = s.startSession(w, tx, u.ID, now)
	if err == nil {
		err = auditRow(tx, now, u.ID, u.Name, "auth.login", "session", u.ID, "Signed in", nil, "")
	}
	var answer map[string]any
	if err == nil {
		answer, err = s.sessionAnswer(tx, &u)
	}
	if err == nil {
		err = tx.Commit()
	}
	respond(w, 200, answer, err)
}

func (s *Server) signOut(w http.ResponseWriter, r *http.Request) {
	if c, err := r.Cookie(sessionCookie); err == nil {
		if u := s.currentUser(r); u != nil {
			_ = auditRow(s.store.db, s.now(), u.ID, u.Name, "auth.logout", "session", u.ID, "Signed out", nil, "")
		}
		_, _ = s.store.db.Exec("DELETE FROM sessions WHERE token_hash=?", hashToken(c.Value))
	}
	http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
	w.WriteHeader(http.StatusNoContent)
}

// demoSwitch ends the caller's session and starts one as another demo user (COMMON 1.5).
// It exists only with --demo and takes no Idempotency-Key.
func (s *Server) demoSwitch(w http.ResponseWriter, r *http.Request) {
	old := s.currentUser(r)
	if old == nil {
		respondError(w, apiError(401, "unauthenticated", "Sign in to continue.", "Logg inn for å fortsette."))
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 4096)
	var in struct {
		Email string `json:"email"`
	}
	if err := json.NewDecoder(r.Body).Decode(&in); err != nil {
		respondError(w, apiError(400, "badRequest", "The request body is not valid.", "Forespørselen er ikke gyldig."))
		return
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	if _, ok := demoUserByEmail(email); !ok {
		respondError(w, notFound())
		return
	}
	var u user
	var driver sql.NullInt64
	err := s.store.db.QueryRow("SELECT id,email,name,role,driver_id FROM users WHERE email=? AND active=1", email).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &driver)
	if err == sql.ErrNoRows {
		respondError(w, notFound())
		return
	}
	if err != nil {
		respondError(w, err)
		return
	}
	if driver.Valid {
		u.DriverID = &driver.Int64
	}
	u.Depots = s.depotsOf(u.ID)
	now := s.now()
	tx, err := s.store.db.Begin()
	if err != nil {
		respondError(w, err)
		return
	}
	defer tx.Rollback()
	_, err = tx.Exec("DELETE FROM sessions WHERE token_hash=?", old.session)
	if err == nil {
		err = s.startSession(w, tx, u.ID, now)
	}
	if err == nil {
		err = auditRow(tx, now, u.ID, u.Name, "auth.switch", "session", u.ID, "Switched from "+old.Name+" to "+u.Name, nil, "")
	}
	var answer map[string]any
	if err == nil {
		answer, err = s.sessionAnswer(tx, &u)
	}
	if err == nil {
		err = tx.Commit()
	}
	respond(w, 200, answer, err)
}

var (
	localeTokens  = []string{"en", "nb"}
	modeTokens    = []string{"light", "dark", "system"}
	densityTokens = []string{"compact", "normal", "comfortable"}
)

// savePreferences is PUT /api/preferences: the one object of COMMON 1.14 and nothing else.
func (s *Server) savePreferences(c *Ctx) (any, error) {
	var in struct {
		Locale  string `json:"locale"`
		Mode    string `json:"mode"`
		Density string `json:"density"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var problems []fieldError
	check := func(field, value string, allowed []string) {
		if !contains(allowed, value) {
			problems = append(problems, fieldError{field, "Use one of: " + strings.Join(allowed, ", ") + ".", "Bruk én av: " + strings.Join(allowed, ", ") + "."})
		}
	}
	check("locale", in.Locale, localeTokens)
	check("mode", in.Mode, modeTokens)
	check("density", in.Density, densityTokens)
	if problems != nil {
		return nil, validation(problems...)
	}
	text, _ := json.Marshal(map[string]string{"locale": in.Locale, "mode": in.Mode, "density": in.Density})
	if _, err := c.db.Exec(`INSERT INTO preferences(user_id,json) VALUES(?,?)
		ON CONFLICT(user_id) DO UPDATE SET json=excluded.json`, c.u.ID, string(text)); err != nil {
		return nil, err
	}
	c.audit("preferences.update", "user", c.u.ID, "Changed preferences", nil)
	return json.RawMessage(text), nil
}

const maxUIBytes = 2048

// saveUI is PUT /api/preferences/ui: Fleet's own text (last depot, sidebar state), at most 2 KiB.
func (s *Server) saveUI(c *Ctx) (any, error) {
	var in struct {
		UI string `json:"ui"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if len(in.UI) > maxUIBytes {
		return nil, fieldProblem("ui", "Use at most 2 KiB.", "Bruk høyst 2 KiB.")
	}
	if _, err := c.db.Exec(`INSERT INTO preferences(user_id,ui) VALUES(?,?)
		ON CONFLICT(user_id) DO UPDATE SET ui=excluded.ui`, c.u.ID, in.UI); err != nil {
		return nil, err
	}
	c.audit("preferences.ui", "user", c.u.ID, "Changed interface settings", nil)
	return map[string]any{"ui": in.UI}, nil
}

const minPasswordLength = 10

// changePassword is PUT /api/session/password: the current and a new password; the user's
// other sessions end, this one stays.
func (s *Server) changePassword(c *Ctx) (any, error) {
	var in struct {
		Current string `json:"current"`
		New     string `json:"new"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var stored string
	if err := c.db.QueryRow("SELECT password FROM users WHERE id=?", c.u.ID).Scan(&stored); err != nil {
		return nil, err
	}
	var problems []fieldError
	if in.Current == "" || !checkPassword(stored, in.Current) {
		problems = append(problems, fieldError{"current", "The current password is wrong.", "Det nåværende passordet er feil."})
	}
	switch {
	case len([]rune(in.New)) < minPasswordLength:
		problems = append(problems, fieldError{"new", fmt.Sprintf("Use at least %d characters.", minPasswordLength), fmt.Sprintf("Bruk minst %d tegn.", minPasswordLength)})
	case in.New == in.Current:
		problems = append(problems, fieldError{"new", "Choose a password that is different from the current one.", "Velg et passord som er forskjellig fra det nåværende."})
	}
	if problems != nil {
		return nil, validation(problems...)
	}
	now := c.now().UTC().Format(time.RFC3339)
	if _, err := c.db.Exec("UPDATE users SET password=?,version=version+1,updated_at=? WHERE id=?", hashPassword(in.New), now, c.u.ID); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec("DELETE FROM sessions WHERE user_id=? AND token_hash<>?", c.u.ID, c.u.session); err != nil {
		return nil, err
	}
	c.audit("auth.password", "user", c.u.ID, "Changed own password", nil)
	return map[string]any{"changed": true}, nil
}

// rules is GET /api/rules: the planning rules row, camelCase, for every signed-in user.
func (s *Server) rules(c *Ctx) (any, error) {
	rows, err := c.db.Query("SELECT * FROM planning_rules WHERE id=1")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	names, err := rows.Columns()
	if err != nil {
		return nil, err
	}
	if !rows.Next() {
		return nil, notFound()
	}
	values := make([]any, len(names))
	targets := make([]any, len(names))
	for i := range values {
		targets[i] = &values[i]
	}
	if err := rows.Scan(targets...); err != nil {
		return nil, err
	}
	out := map[string]any{}
	for i, name := range names {
		if name == "id" || name == "created_at" || name == "updated_at" {
			continue
		}
		out[camel(name)] = values[i]
	}
	return out, rows.Err()
}

// camel turns a column name like max_shift_min into maxShiftMin.
func camel(name string) string {
	parts := strings.Split(name, "_")
	for i := 1; i < len(parts); i++ {
		if parts[i] != "" {
			parts[i] = strings.ToUpper(parts[i][:1]) + parts[i][1:]
		}
	}
	return strings.Join(parts, "")
}
