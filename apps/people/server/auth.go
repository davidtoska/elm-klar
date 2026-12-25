package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func hashPassword(password string) string { return klar.HashPassword(password) }

// credentials finds the account klar signs in: only an active one with a password.
func (s *Server) credentials(db DB, email string) (int64, string, error) {
	s.ensureRolled()
	var id int64
	var hash string
	err := db.QueryRow(`SELECT id,password_hash FROM users WHERE email=? AND active=1 AND password_hash<>''`, email).Scan(&id, &hash)
	return id, hash, err
}

// loadUser is the signed-in user of a request; an inactive account is signed out. The
// day's roll-forward has run before the account is read.
func (s *Server) loadUser(db DB, id int64) (*User, error) {
	s.ensureRolled()
	var u User
	err := db.QueryRow(`SELECT u.id,u.employee_id,u.email,e.first_name||' '||e.last_name,u.role,u.must_change
		FROM users u JOIN employees e ON e.id=u.employee_id WHERE u.id=? AND u.active=1`, id).Scan(&u.ID, &u.EmployeeID, &u.Email, &u.Name, &u.Role, &u.mustChange)
	if err != nil {
		return nil, err
	}
	if u.grants, err = grantsFrom(db, u.Role); err != nil {
		return nil, err
	}
	return &u, nil
}

// ---- session and preferences ----

// preferences are the person's choices as Klar's Settings.encodePreferences
// writes them: locale, mode (light, dark, system) and density. They are stored as
// one JSON text per user.
type preferences struct {
	Locale  string `json:"locale"`
	Mode    string `json:"mode"`
	Density string `json:"density"`
}

// sessionBody is what the client gets about the signed-in user: the answer of
// GET /api/session, and of sign-in.
func (s *Server) sessionBody(c *klar.Ctx[*User]) (any, error) {
	p := preferences{"en", "system", "normal"}
	var raw string
	err := c.DB.QueryRow(`SELECT json FROM preferences WHERE user_id=?`, c.User.ID).Scan(&raw)
	if err == nil {
		_ = json.Unmarshal([]byte(raw), &p)
	} else if !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	return map[string]any{"user": c.User, "preferences": p, "permissions": permissionsFrom(c.User.grants), "mustChangePassword": c.User.mustChange, "demo": s.demo, "now": millis(s.now())}, nil
}

func (s *Server) savePreferences(q *req, db DB) (any, error) {
	var p preferences
	if err := q.decode(&p); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	if p.Locale != "en" && p.Locale != "nb" {
		fields["locale"] = q.say("Choose English (en) or Norwegian (nb).", "Velg engelsk (en) eller norsk (nb).")
	}
	if p.Mode != "light" && p.Mode != "dark" && p.Mode != "system" {
		fields["mode"] = q.say("Choose light, dark or system.", "Velg lys, mørk eller system.")
	}
	if p.Density != "comfortable" && p.Density != "normal" && p.Density != "compact" {
		fields["density"] = q.say("Choose compact, normal or comfortable.", "Velg kompakt, normal eller romslig.")
	}
	if len(fields) > 0 {
		return nil, fieldErrors(fields)
	}
	raw, _ := json.Marshal(p)
	if _, err := db.Exec(`INSERT INTO preferences(user_id,json) VALUES(?,?)
		ON CONFLICT(user_id) DO UPDATE SET json=excluded.json`, q.user.ID, string(raw)); err != nil {
		return nil, err
	}
	if err := q.audit(db, "update", "preferences", q.user.ID, "Changed preferences"); err != nil {
		return nil, err
	}
	return p, nil
}

// ---- demo users (registered only with --demo) ----

func (s *Server) demoUsers(q *req, db DB) (any, error) {
	out := []map[string]string{}
	for _, a := range demoAccounts {
		var name string
		err := db.QueryRow(`SELECT e.first_name||' '||e.last_name FROM users u JOIN employees e ON e.id=u.employee_id WHERE u.email=? AND u.active=1`, a.email()).Scan(&name)
		if errors.Is(err, sql.ErrNoRows) {
			continue
		} else if err != nil {
			return nil, err
		}
		out = append(out, map[string]string{"name": name, "email": a.email(), "role": a.role})
	}
	return out, nil
}

// demoSession ends the caller's session and starts one as another demo user,
// without a password. Anything that is not a demo user is 404.
func (s *Server) demoSession(q *req, db DB) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	isDemo := false
	for _, a := range demoAccounts {
		isDemo = isDemo || a.email() == email
	}
	var id int64
	err := db.QueryRow(`SELECT id FROM users WHERE email=? AND active=1`, email).Scan(&id)
	if !isDemo || errors.Is(err, sql.ErrNoRows) {
		return nil, notFound("The demo user")
	} else if err != nil {
		return nil, err
	}
	from := q.user
	if err := q.SignIn(id); err != nil {
		return nil, err
	}
	q.user = q.Ctx.User
	if err := q.audit(db, "auth.switch", "user", id, from.Name+" switched to "+q.user.Name); err != nil {
		return nil, err
	}
	return s.sessionBody(q.Ctx)
}
