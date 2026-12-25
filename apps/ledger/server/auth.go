package main

import (
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func hashPassword(password string) string { return klar.HashPassword(password) }

// credentials finds the account klar signs in: only an active one.
func credentials(db DB, email string) (int64, string, error) {
	var id int64
	var hash string
	err := db.QueryRow(`SELECT id,password FROM users WHERE email=? AND active=1`, email).Scan(&id, &hash)
	return id, hash, err
}

// loadUserByID is the signed-in user of a request; a deactivated account is signed out.
func loadUserByID(db DB, id int64) (*User, error) {
	var u User
	err := db.QueryRow(`SELECT id,email,name,role,COALESCE((SELECT json_extract(json,'$.locale') FROM preferences WHERE user_id=users.id),'')
 FROM users WHERE id=? AND active=1`, id).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &u.Language)
	if err != nil {
		return nil, err
	}
	return &u, nil
}

// sessionBody is the answer of every session route: the user, the permissions, whether the
// server runs with --demo, and the stored preferences (null when there are none).
func (s *Server) sessionBody(c *Ctx) (any, error) {
	if c.R.Method == "POST" {
		// A sign-in or a switch between demo users, not the page asking who is signed in.
		if _, err := c.db.Exec(`UPDATE users SET last_login_at=? WHERE id=?`, c.stamp(), c.user.ID); err != nil {
			return nil, err
		}
	}
	return map[string]any{"user": c.user, "permissions": permissionsOf(c.user), "demo": s.demo, "preferences": preferencesOf(c.db, c.user.ID)}, nil
}

// demoUserList answers GET /api/demo-users (registered with --demo only): no passwords.
func demoUserList(c *Ctx) (any, error) {
	items := []map[string]any{}
	for _, d := range demoUsers {
		var active bool
		_ = c.db.QueryRow(`SELECT active FROM users WHERE email=?`, d.Email).Scan(&active)
		items = append(items, map[string]any{"name": d.Name, "email": d.Email, "role": d.Role, "active": active})
	}
	return map[string]any{"items": items}, nil
}

// demoSwitch ends the caller's session and starts one as another demo user, with no password.
func (s *Server) demoSwitch(c *Ctx) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	isDemo := false
	for _, d := range demoUsers {
		isDemo = isDemo || d.Email == email
	}
	var next User
	if isDemo {
		err := c.db.QueryRow(`SELECT id,email,name,role FROM users WHERE email=? AND active=1`, email).Scan(&next.ID, &next.Email, &next.Name, &next.Role)
		if err != nil {
			isDemo = false
		}
	}
	if !isDemo {
		return nil, fail(404, "notFound", "That is not a demo user.")
	}
	if err := c.SignIn(next.ID); err != nil {
		return nil, err
	}
	if err := c.audit("auth.switch", "user", next.ID, next.Email); err != nil {
		return nil, err
	}
	c.user = c.User
	return s.sessionBody(c)
}
