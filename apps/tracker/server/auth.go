package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func hashPassword(password string) string { return klar.HashPassword(password) }

// credentials finds the account klar signs in: only an active one.
func credentials(db DB, email string) (int64, string, error) {
	var id int64
	var hash string
	err := db.QueryRow(`SELECT id,password_hash FROM users WHERE email=? AND active=1`, email).Scan(&id, &hash)
	return id, hash, err
}

// loadUser is the signed-in person of a request; a deactivated account is signed out.
func loadUser(db DB, id int64) (*Actor, error) {
	var a Actor
	err := db.QueryRow(`SELECT u.id,u.name,u.email,u.role,u.workspace,COALESCE(json_extract(p.json,'$.locale'),'') FROM users u LEFT JOIN preferences p ON p.user=u.id WHERE u.id=? AND u.active=1`, id).
		Scan(&a.ID, &a.Name, &a.Email, &a.Role, &a.Workspace, &a.Locale)
	if err != nil {
		return nil, err
	}
	return &a, nil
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
	// CurrentProject is the key of the project the person works in, or null (S15).
	CurrentProject *string `json:"currentProject"`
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
	lead, err := leadOf(db, a.ID)
	if err != nil {
		return sessionBody{}, err
	}
	cur, err := currentProjectKey(db, a)
	if err != nil {
		return sessionBody{}, err
	}
	return sessionBody{User: a, Permissions: permissionsOf(a.Role), LeadOf: lead, Preferences: p, Demo: s.demo, Today: osloDate(s.now()), Zone: zoneInfo(s.now()), CurrentProject: cur}, nil
}

// demoSession switches the signed-in caller to another demo user without a password (COMMON 1.5).
// Only registered with --demo. Anything that is not a demo user is 404 and the old session stays.
func (s *Server) demoSession(c *Ctx) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	var next Actor
	err := c.DB.QueryRow(`SELECT id,name,email,role,workspace FROM users WHERE email=? AND active=1 AND password_hash<>''`, strings.ToLower(strings.TrimSpace(in.Email))).Scan(&next.ID, &next.Name, &next.Email, &next.Role, &next.Workspace)
	if err != nil {
		return nil, c.NotFound()
	}
	if err = c.SignIn(next.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("auth.switch", "user", next.ID, c.User.Name+" switched to "+next.Name, nil); err != nil {
		return nil, err
	}
	return s.sessionBody(c.DB, &next)
}

func (s *Server) putPreferences(c *Ctx) (any, error) {
	var in struct {
		Locale  *string `json:"locale"`
		Mode    *string `json:"mode"`
		Density *string `json:"density"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := s.sessionBody(c.DB, c.User)
	if err != nil {
		return nil, err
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
		fields[field] = c.Say("Must be one of: ", "Må være en av: ") + strings.Join(allowed, ", ") + "."
	}
	pick("locale", in.Locale, &p.Locale, "en", "nb")
	pick("mode", in.Mode, &p.Mode, "light", "dark", "system")
	pick("density", in.Density, &p.Density, "compact", "normal", "comfortable")
	if len(fields) > 0 {
		return nil, invalid(c, fields)
	}
	raw, _ := json.Marshal(p)
	if _, err = c.DB.Exec(`INSERT INTO preferences(user,json) VALUES(?,?) ON CONFLICT(user) DO UPDATE SET json=excluded.json`, c.User.ID, string(raw)); err != nil {
		return nil, err
	}
	if err = c.Audit("update", "preferences", c.User.ID, "Changed preferences", request(c)); err != nil {
		return nil, err
	}
	return p, nil
}

// demoUsers lists the sign-in personas (name, email, role; never a password). It is only registered with --demo.
func (s *Server) demoUsers(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT name,email,role FROM users WHERE password_hash<>'' AND active=1 ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]string{}
	for rows.Next() {
		var name, email, role string
		if err = rows.Scan(&name, &email, &role); err != nil {
			return nil, err
		}
		out = append(out, map[string]string{"name": name, "email": email, "role": role})
	}
	return map[string]any{"items": out}, rows.Err()
}
