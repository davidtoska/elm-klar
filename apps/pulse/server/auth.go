package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"slices"
	"sort"
	"strconv"
	"strings"
	"time"
)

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

// User is the signed-in person.
type User struct {
	ID       int64      `json:"id"`
	Name     string     `json:"name"`
	Email    string     `json:"email"`
	Role     string     `json:"role"`
	Title    string     `json:"title"`
	TimeZone string     `json:"timeZone"`
	Version  int        `json:"version"`
	Teams    []UserTeam `json:"teams"`
	Language string     `json:"-"` // the one chosen in the app, which a file the browser fetches itself follows too
}

type UserTeam struct {
	ID     int64  `json:"id"`
	Key    string `json:"key"`
	Name   string `json:"name"`
	IsLead bool   `json:"isLead"`
}

func (u *User) Can(permission string) bool { return slices.Contains(permissions[permission], u.Role) }

func (u *User) AuditName() string { return u.Name }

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

// credentials finds the account klar signs in: only an active one.
func credentials(db DB, email string) (int64, string, error) {
	var id int64
	var hash string
	err := db.QueryRow(`SELECT id,password_hash FROM users WHERE email=? AND active=1`, email).Scan(&id, &hash)
	return id, hash, err
}

// loadUser is the signed-in user of a request; an inactive account is signed out.
func loadUser(db DB, id int64) (*User, error) {
	var u User
	err := db.QueryRow(`SELECT u.id,u.name,u.email,u.role,u.title,u.time_zone,u.version,COALESCE(json_extract(p.json,'$.locale'),'en')
		FROM users u LEFT JOIN preferences p ON p.user_id=u.id WHERE u.id=? AND u.active=1`, id).
		Scan(&u.ID, &u.Name, &u.Email, &u.Role, &u.Title, &u.TimeZone, &u.Version, &u.Language)
	if err != nil {
		return nil, err
	}
	u.Teams, err = teamsOf(db, u.ID)
	return &u, err
}

// ownsTeam is the per-record rule: admin passes; lead and engineer only for a team they belong to.
// The answer is 403 notYourTeam naming the team.
func (c *Ctx) ownsTeam(teamID int64) error {
	if c.User.Role == roleAdmin {
		return nil
	}
	if c.User.Role == roleLead || c.User.Role == roleEngineer {
		for _, t := range c.User.Teams {
			if t.ID == teamID {
				return nil
			}
		}
	}
	var name string
	if err := c.DB.QueryRow(`SELECT name FROM teams WHERE id=?`, teamID).Scan(&name); err != nil {
		return c.NotFound()
	}
	return c.Fail(403, "notYourTeam", "Owned by team "+name+".", "Eies av teamet "+name+".")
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

type sessionAnswer struct {
	User        *User           `json:"user"`
	Permissions []string        `json:"permissions"`
	Preferences json.RawMessage `json:"preferences"`
	Demo        bool            `json:"demo"`
	Now         int64           `json:"now"`
	Zone        zoneInfo        `json:"zone"`
	Teams       []teamRow       `json:"teams"`
	Services    []serviceRef    `json:"services"` // the live ones by name, and the tags they wear: what a rule or a filter chooses from
	Tags        []string        `json:"tags"`
	PagedFor    []pagedOut      `json:"pagedFor"`
}

// sessionBody is what the client gets about the signed-in user.
func (s *Server) sessionBody(c *Ctx) (any, error) {
	u := c.User
	prefs := defaultPreferences
	err := c.DB.QueryRow(`SELECT json FROM preferences WHERE user_id=?`, u.ID).Scan(&prefs)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	teams, err := allTeams(c.DB)
	if err != nil {
		return nil, err
	}
	services, tags, err := scopeChoices(c.DB)
	if err != nil {
		return nil, err
	}
	paged, err := pagedFor(c.DB, u.ID)
	if err != nil {
		return nil, err
	}
	now := c.Now()
	return sessionAnswer{User: u, Permissions: u.permissionList(), Preferences: json.RawMessage(prefs), Demo: s.demo,
		Now: millis(now), Zone: zoneOffsets(u.TimeZone, now), Teams: teams, Services: services, Tags: tags, PagedFor: paged}, nil
}

// putPreferences is PUT /preferences: the object Settings.encodePreferences writes, the nine tokens only.
func (s *Server) putPreferences(c *Ctx) (any, error) {
	var in struct {
		Locale  string `json:"locale"`
		Mode    string `json:"mode"`
		Density string `json:"density"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	check := func(field, value string, allowed ...string) {
		if !slices.Contains(allowed, value) {
			fields[field] = c.Say("Must be one of: "+strings.Join(allowed, ", ")+".", "Må være en av: "+strings.Join(allowed, ", ")+".")
		}
	}
	check("locale", in.Locale, "en", "nb")
	check("mode", in.Mode, "light", "dark", "system")
	check("density", in.Density, "compact", "normal", "comfortable")
	if len(fields) > 0 {
		return nil, c.invalid(fields)
	}
	raw, _ := json.Marshal(in)
	if _, err := c.DB.Exec(`INSERT INTO preferences(user_id,json) VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET json=excluded.json`, c.User.ID, string(raw)); err != nil {
		return nil, err
	}
	if err := c.Audit("preferences.update", "user", strconv.FormatInt(c.User.ID, 10), "Changed preferences", nil); err != nil {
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
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	in.Name = strings.TrimSpace(in.Name)
	if in.Name == "" {
		fields["name"] = c.Say("Enter your name.", "Skriv inn navnet ditt.")
	} else if len([]rune(in.Name)) > 120 {
		fields["name"] = c.Say("Use 120 characters or fewer.", "Bruk høyst 120 tegn.")
	}
	if !slices.Contains(timeZones, in.TimeZone) {
		fields["timeZone"] = c.Say("Choose one of the listed time zones.", "Velg en av tidssonene i listen.")
	}
	if len(fields) > 0 {
		return nil, c.invalid(fields)
	}
	res, err := c.DB.Exec(`UPDATE users SET name=?,time_zone=?,version=version+1 WHERE id=? AND version=?`, in.Name, in.TimeZone, c.User.ID, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		cur, err := loadUser(c.DB, c.User.ID)
		if err != nil {
			return nil, err
		}
		p := c.Fail(409, "conflict", "Someone else changed this profile. Load the latest version.", "Noen andre har endret denne profilen. Last inn siste versjon.")
		p.Current = cur
		return nil, p
	}
	changes := []map[string]any{}
	if in.Name != c.User.Name {
		changes = append(changes, map[string]any{"field": "name", "from": c.User.Name, "to": in.Name})
	}
	if in.TimeZone != c.User.TimeZone {
		changes = append(changes, map[string]any{"field": "timeZone", "from": c.User.TimeZone, "to": in.TimeZone})
	}
	if err = c.Audit("user.profile", "user", strconv.FormatInt(c.User.ID, 10), c.User.Name+" changed their profile", map[string]any{"changes": changes}); err != nil {
		return nil, err
	}
	return loadUser(c.DB, c.User.ID)
}

// demoUsers is GET /demo-users; only registered with --demo.
func (s *Server) demoUsers(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT name,email,role,title FROM users WHERE password_hash<>'' AND active=1 ORDER BY id`)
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
// with --demo.
func (s *Server) demoSwitch(c *Ctx) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	var id int64
	err := c.DB.QueryRow(`SELECT id FROM users WHERE email=? AND password_hash<>'' AND active=1`, strings.ToLower(strings.TrimSpace(in.Email))).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	old := c.User.Name
	if err = c.SignIn(id); err != nil {
		return nil, err
	}
	if err = c.Audit("auth.switch", "user", strconv.FormatInt(id, 10), old+" switched to "+c.User.Name, nil); err != nil {
		return nil, err
	}
	return s.sessionBody(c)
}
