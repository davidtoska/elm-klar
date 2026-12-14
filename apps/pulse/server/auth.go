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
	"net/http"
	"slices"
	"sort"
	"strconv"
	"strings"
	"time"
)

var pbkdf2Rounds = 100_000

// The five roles and the 36 permissions of plan section 2. A route names the permission it needs.
const (
	roleAdmin    = "admin"
	roleLead     = "lead"
	roleEngineer = "engineer"
	roleComms    = "comms"
	roleViewer   = "viewer"
)

var (
	everyone  = []string{roleAdmin, roleLead, roleEngineer, roleComms, roleViewer}
	operators = []string{roleAdmin, roleLead, roleEngineer, roleComms}
	crew      = []string{roleAdmin, roleLead, roleEngineer}
	managers  = []string{roleAdmin, roleLead}
	adminOnly = []string{roleAdmin}
)

var permissions = map[string][]string{
	"service.read": everyone, "metrics.read": everyone, "incident.read": everyone, "oncall.read": everyone,
	"status.read": everyone, "report.read": everyone, "slo.read": everyone, "dashboard.read": everyone,
	"logs.read": operators, "error.read": operators, "alert.read": operators,
	"logs.export": crew, "export.csv": crew,
	"service.edit": crew, "alert.edit": crew, "slo.edit": crew, "dashboard.edit": crew,
	"alert.silence": crew, "alert.ack": crew, "error.triage": crew,
	"incident.declare": operators, "incident.note": operators,
	"incident.respond":  crew,
	"incident.manage":   managers,
	"postmortem.edit":   crew,
	"postmortem.review": managers, "postmortem.publish": managers,
	"oncall.override": crew,
	"oncall.edit":     managers,
	"status.edit":     {roleAdmin, roleLead, roleComms}, "status.post": {roleAdmin, roleLead, roleComms},
	"simulator.inject": crew,
	"audit.read":       adminOnly, "user.admin": adminOnly, "team.admin": adminOnly, "service.archive": adminOnly,
}

func (u *User) can(permission string) bool {
	return slices.Contains(permissions[permission], u.Role)
}

func (u *User) permissionList() []string {
	out := []string{}
	for p, roles := range permissions {
		if slices.Contains(roles, u.Role) {
			out = append(out, p)
		}
	}
	sort.Strings(out)
	return out
}

// ownsTeam is the per-record rule: admin passes; lead and engineer only for a team they belong to.
// The answer is 403 notYourTeam naming the team.
func (c *Ctx) ownsTeam(teamID int64) error {
	if c.user.Role == roleAdmin {
		return nil
	}
	if c.user.Role == roleLead || c.user.Role == roleEngineer {
		for _, t := range c.user.Teams {
			if t.ID == teamID {
				return nil
			}
		}
	}
	var name string
	if err := c.db.QueryRow(`SELECT name FROM teams WHERE id=?`, teamID).Scan(&name); err != nil {
		return c.notFound()
	}
	return c.fail(403, "notYourTeam", "Owned by team "+name+".", "Eies av teamet "+name+".")
}

// hashPassword writes pbkdf2$<rounds>$<salt hex>$<key hex>, so the cost can change later.
func hashPassword(password, saltHex string, rounds int) string {
	salt, _ := hex.DecodeString(saltHex)
	key, err := pbkdf2.Key(sha256.New, password, salt, rounds, 32)
	if err != nil {
		panic(err)
	}
	return "pbkdf2$" + strconv.Itoa(rounds) + "$" + saltHex + "$" + hex.EncodeToString(key)
}

func checkPassword(password, stored string) bool {
	parts := strings.Split(stored, "$")
	if len(parts) != 4 || parts[0] != "pbkdf2" {
		return false
	}
	rounds, err := strconv.Atoi(parts[1])
	if err != nil || rounds < 1 {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(hashPassword(password, parts[2], rounds)), []byte(stored)) == 1
}

func newSalt() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b[:])
}

// Five wrong passwords for one address inside a minute lock it for the rest of the minute.
func (s *Server) tooManyFailures(email string) bool {
	s.failures.Lock()
	defer s.failures.Unlock()
	cut := s.wall().Add(-time.Minute)
	kept := s.failures.at[email][:0]
	for _, t := range s.failures.at[email] {
		if t.After(cut) {
			kept = append(kept, t)
		}
	}
	s.failures.at[email] = kept
	return len(kept) >= 5
}

func (s *Server) recordFailure(email string) {
	s.failures.Lock()
	s.failures.at[email] = append(s.failures.at[email], s.wall())
	s.failures.Unlock()
}

type zoneOffset struct {
	At      int64 `json:"at"`
	Minutes int   `json:"minutes"`
}

type zoneInfo struct {
	Name    string       `json:"name"`
	Offsets []zoneOffset `json:"offsets"`
}

// zoneOffsets lists the UTC offset of a zone from 400 days before now to 400 days after, as the
// moment each offset starts, so the client can show local times without a time zone database.
func zoneOffsets(name string, now time.Time) zoneInfo {
	loc, err := time.LoadLocation(name)
	if err != nil {
		loc, name = time.UTC, "UTC"
	}
	out := []zoneOffset{}
	start := now.Add(-400 * 24 * time.Hour).Truncate(time.Hour)
	last := -1 << 31
	for t := start; t.Before(now.Add(400 * 24 * time.Hour)); t = t.Add(time.Hour) {
		_, off := t.In(loc).Zone()
		if off != last {
			out = append(out, zoneOffset{At: millis(t), Minutes: off / 60})
			last = off
		}
	}
	return zoneInfo{Name: name, Offsets: out}
}

var timeZones = []string{"Europe/Oslo", "Europe/Stockholm", "Europe/Copenhagen", "Europe/Helsinki", "Europe/London", "Europe/Berlin",
	"UTC", "America/New_York", "America/Los_Angeles", "Asia/Kolkata", "Asia/Singapore", "Australia/Sydney"}

const defaultPreferences = `{"locale":"en","mode":"light","density":"normal"}`

type sessionBody struct {
	User        *User           `json:"user"`
	Permissions []string        `json:"permissions"`
	Preferences json.RawMessage `json:"preferences"`
	Demo        bool            `json:"demo"`
	Now         int64           `json:"now"`
	Zone        zoneInfo        `json:"zone"`
	Teams       []teamRow       `json:"teams"`
}

func (c *Ctx) sessionBody(u *User) (sessionBody, error) {
	prefs := defaultPreferences
	err := c.db.QueryRow(`SELECT json FROM preferences WHERE user_id=?`, u.ID).Scan(&prefs)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return sessionBody{}, err
	}
	teams, err := allTeams(c.db)
	if err != nil {
		return sessionBody{}, err
	}
	now := c.now()
	return sessionBody{User: u, Permissions: u.permissionList(), Preferences: json.RawMessage(prefs), Demo: c.s.demo,
		Now: millis(now), Zone: zoneOffsets(u.TimeZone, now), Teams: teams}, nil
}

// startSession ends the sessions that have expired and opens one for the user.
func (c *Ctx) startSession(userID int64) error {
	token := randomToken()
	now := c.now()
	if _, err := c.db.Exec(`DELETE FROM sessions WHERE expires_at<=?`, stamp(now)); err != nil {
		return err
	}
	if _, err := c.db.Exec(`INSERT INTO sessions(token_hash,user_id,created_at,expires_at) VALUES(?,?,?,?)`,
		hashToken(token), userID, stamp(now), stamp(now.Add(sessionLifetime))); err != nil {
		return err
	}
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: int(sessionLifetime.Seconds())})
	return nil
}

func (c *Ctx) loadUser(id int64) (*User, error) {
	var u User
	err := c.db.QueryRow(`SELECT id,name,email,role,title,time_zone,version FROM users WHERE id=? AND active=1`, id).
		Scan(&u.ID, &u.Name, &u.Email, &u.Role, &u.Title, &u.TimeZone, &u.Version)
	if err != nil {
		return nil, err
	}
	u.Teams, err = teamsOf(c.db, u.ID)
	return &u, err
}

var dummyHash = hashPassword("pulse-no-such-user", "00112233445566778899aabbccddeeff", 1000)

// signIn is POST /session. It takes no Idempotency-Key.
func (s *Server) signIn(c *Ctx) (any, error) {
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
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
		return nil, c.invalid(fields)
	}
	if s.tooManyFailures(email) {
		return nil, c.fail(429, "tooManyAttempts", "Too many failed attempts. Wait a minute and try again.", "For mange mislykkede forsøk. Vent ett minutt og prøv igjen.")
	}
	var id int64
	var stored string
	err := c.db.QueryRow(`SELECT id,password_hash FROM users WHERE email=? AND active=1`, email).Scan(&id, &stored)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	if stored == "" {
		stored = dummyHash // an unknown address costs one hash too
	}
	ok := checkPassword(in.Password, stored)
	if err != nil || !ok {
		s.recordFailure(email)
		_ = writeAudit(c.db, c.now(), nil, email, "auth.loginFailed", "user", "", "Failed sign-in for "+email, nil, "")
		return nil, c.fail(401, "badCredentials", "The email or password is not right.", "E-postadressen eller passordet stemmer ikke.")
	}
	tx, err := s.store.db.Begin()
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	c.db = tx
	u, err := c.loadUser(id)
	if err != nil {
		return nil, err
	}
	c.user = u
	if err = c.startSession(id); err != nil {
		return nil, err
	}
	if err = c.audit("auth.login", "user", strconv.FormatInt(id, 10), u.Name+" signed in", nil); err != nil {
		return nil, err
	}
	body, err := c.sessionBody(u)
	if err != nil {
		return nil, err
	}
	return body, tx.Commit()
}

// signOut is DELETE /session.
func (s *Server) signOut(c *Ctx) (any, error) {
	if cookie, err := c.r.Cookie(sessionCookie); err == nil {
		if _, err = c.db.Exec(`DELETE FROM sessions WHERE token_hash=?`, hashToken(cookie.Value)); err != nil {
			return nil, err
		}
	}
	if err := c.audit("auth.logout", "user", strconv.FormatInt(c.user.ID, 10), c.user.Name+" signed out", nil); err != nil {
		return nil, err
	}
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
	c.status = http.StatusNoContent
	return nil, nil
}

func (s *Server) getSession(c *Ctx) (any, error) { return c.sessionBody(c.user) }

// putPreferences is PUT /preferences: the object Settings.encodePreferences writes, the nine tokens only.
func (s *Server) putPreferences(c *Ctx) (any, error) {
	var in struct {
		Locale  string `json:"locale"`
		Mode    string `json:"mode"`
		Density string `json:"density"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	check := func(field, value string, allowed ...string) {
		if !slices.Contains(allowed, value) {
			fields[field] = c.say("Must be one of: "+strings.Join(allowed, ", ")+".", "Må være en av: "+strings.Join(allowed, ", ")+".")
		}
	}
	check("locale", in.Locale, "en", "nb")
	check("mode", in.Mode, "light", "dark", "system")
	check("density", in.Density, "compact", "normal", "comfortable")
	if len(fields) > 0 {
		return nil, c.invalid(fields)
	}
	raw, _ := json.Marshal(in)
	if _, err := c.db.Exec(`INSERT INTO preferences(user_id,json) VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET json=excluded.json`, c.user.ID, string(raw)); err != nil {
		return nil, err
	}
	if err := c.audit("preferences.update", "user", strconv.FormatInt(c.user.ID, 10), "Changed preferences", nil); err != nil {
		return nil, err
	}
	return json.RawMessage(raw), nil
}

// putProfile is PUT /profile: the person's own name and time zone, with the version they read.
func (s *Server) putProfile(c *Ctx) (any, error) {
	var in struct {
		Name     string `json:"name"`
		TimeZone string `json:"timeZone"`
		Version  int    `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	in.Name = strings.TrimSpace(in.Name)
	if in.Name == "" {
		fields["name"] = c.say("Enter your name.", "Skriv inn navnet ditt.")
	} else if len([]rune(in.Name)) > 120 {
		fields["name"] = c.say("Use 120 characters or fewer.", "Bruk høyst 120 tegn.")
	}
	if !slices.Contains(timeZones, in.TimeZone) {
		fields["timeZone"] = c.say("Choose one of the listed time zones.", "Velg en av tidssonene i listen.")
	}
	if len(fields) > 0 {
		return nil, c.invalid(fields)
	}
	res, err := c.db.Exec(`UPDATE users SET name=?,time_zone=?,version=version+1 WHERE id=? AND version=?`, in.Name, in.TimeZone, c.user.ID, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		cur, err := c.loadUser(c.user.ID)
		if err != nil {
			return nil, err
		}
		p := c.fail(409, "conflict", "Someone else changed this profile. Load the latest version.", "Noen andre har endret denne profilen. Last inn siste versjon.").(*Problem)
		p.Current = cur
		return nil, p
	}
	changes := []map[string]any{}
	if in.Name != c.user.Name {
		changes = append(changes, map[string]any{"field": "name", "from": c.user.Name, "to": in.Name})
	}
	if in.TimeZone != c.user.TimeZone {
		changes = append(changes, map[string]any{"field": "timeZone", "from": c.user.TimeZone, "to": in.TimeZone})
	}
	if err = c.audit("user.profile", "user", strconv.FormatInt(c.user.ID, 10), c.user.Name+" changed their profile", map[string]any{"changes": changes}); err != nil {
		return nil, err
	}
	return c.loadUser(c.user.ID)
}

// demoUsers is GET /demo-users; only registered with --demo.
func (s *Server) demoUsers(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT name,email,role,title FROM users WHERE password_hash<>'' AND active=1 ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]string{}
	for rows.Next() {
		var name, email, role, title string
		if err = rows.Scan(&name, &email, &role, &title); err != nil {
			return nil, err
		}
		out = append(out, map[string]string{"name": name, "email": email, "role": role, "title": title})
	}
	return map[string]any{"items": out}, rows.Err()
}

// demoSwitch is POST /demo-session: a signed-in person becomes another demo user. Only registered
// with --demo; it takes no Idempotency-Key.
func (s *Server) demoSwitch(c *Ctx) (any, error) {
	old, err := s.authenticate(c)
	if err != nil {
		return nil, err
	}
	var in struct {
		Email string `json:"email"`
	}
	if err = c.decode(&in); err != nil {
		return nil, err
	}
	tx, err := s.store.db.Begin()
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	c.db = tx
	var id int64
	err = tx.QueryRow(`SELECT id FROM users WHERE email=? AND password_hash<>'' AND active=1`, strings.ToLower(strings.TrimSpace(in.Email))).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.notFound()
	}
	if err != nil {
		return nil, err
	}
	u, err := c.loadUser(id)
	if err != nil {
		return nil, err
	}
	if cookie, e := c.r.Cookie(sessionCookie); e == nil {
		if _, err = tx.Exec(`DELETE FROM sessions WHERE token_hash=?`, hashToken(cookie.Value)); err != nil {
			return nil, err
		}
	}
	if err = c.startSession(id); err != nil {
		return nil, err
	}
	c.user = old
	if err = c.audit("auth.switch", "user", strconv.FormatInt(id, 10), old.Name+" switched to "+u.Name, nil); err != nil {
		return nil, err
	}
	c.user = u
	body, err := c.sessionBody(u)
	if err != nil {
		return nil, err
	}
	return body, tx.Commit()
}
