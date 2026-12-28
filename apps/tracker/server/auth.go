package main

import (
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
	err := db.QueryRow(`SELECT id,name,email,role,workspace FROM users WHERE id=? AND active=1`, id).
		Scan(&a.ID, &a.Name, &a.Email, &a.Role, &a.Workspace)
	if err != nil {
		return nil, err
	}
	return &a, nil
}

type sessionBody struct {
	User        *Actor            `json:"user"`
	Permissions []string          `json:"permissions"`
	LeadOf      []int64           `json:"leadOf"`
	Preferences map[string]string `json:"preferences"`
	Demo        bool              `json:"demo"`
	Today       string            `json:"today"` // YYYY-MM-DD, the Oslo date of the server clock
	Zone        ZoneInfo          `json:"zone"`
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

func (s *Server) sessionBody(c *Ctx, a *Actor) (sessionBody, error) {
	// null for a person who never chose: the client then keeps the browser's language and look.
	p, err := c.Preferences()
	if err != nil {
		return sessionBody{}, err
	}
	lead, err := leadOf(c.DB, a.ID)
	if err != nil {
		return sessionBody{}, err
	}
	cur, err := currentProjectKey(c.DB, a)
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
	return s.sessionBody(c, &next)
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
