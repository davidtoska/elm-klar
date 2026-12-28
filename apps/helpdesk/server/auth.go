package main

import (
	"database/sql"
	"errors"
	"strings"
)

// User is the signed-in staff member as the API shows it. The hash never leaves the store.
type User struct {
	ID      int64  `json:"id"`
	Email   string `json:"email"`
	Name    string `json:"name"`
	Role    string `json:"role"`
	Active  bool   `json:"active"`
	Version int    `json:"version"`
}

// AuditName is the name the audit trail shows for what the user did.
func (u *User) AuditName() string { return u.Name }

// credentials is the id and password hash of the account that may sign in with this address.
func credentials(db DB, email string) (int64, string, error) {
	var id int64
	var hash string
	err := db.QueryRow(`SELECT id,password_hash FROM users WHERE email=? AND active=1`, email).Scan(&id, &hash)
	return id, hash, err
}

// loadUser is the signed-in user of a request; an inactive account is signed out.
func loadUser(db DB, id int64) (*User, error) {
	var u User
	var active int
	err := db.QueryRow(`SELECT id,email,name,role_name,active,version FROM users WHERE id=? AND active=1`, id).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &active, &u.Version)
	u.Active = active == 1
	return &u, err
}

// sessionBody is what GET /api/session, sign-in and the demo switch answer.
func (s *Server) sessionBody(c *Ctx) (any, error) {
	// null for a person who never chose: the client then keeps the browser's language and look.
	prefs, err := c.Preferences()
	if err != nil {
		return nil, err
	}
	queues, err := myQueues(c.DB, c.User.ID)
	if err != nil {
		return nil, err
	}
	prof, err := loadProfile(c.DB, c.User.ID)
	if err != nil {
		return nil, err
	}
	return map[string]any{"user": c.User, "permissions": c.User.permissionList(), "preferences": prefs, "demo": s.demo, "zone": zoneAnswer(c.Now()), "servedAt": c.Now().UnixMilli(), "queues": queues, "profile": prof}, nil
}

// ---- demo facilities (registered only with --demo) ----

func demoUserList(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT id,name,email,role_name FROM users WHERE active=1 AND password_hash<>'' ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type demoUser struct {
		ID       int64  `json:"id"`
		Name     string `json:"name"`
		Email    string `json:"email"`
		Role     string `json:"role"`
		Password string `json:"password"`
	}
	items := []demoUser{}
	for rows.Next() {
		var d demoUser
		if err = rows.Scan(&d.ID, &d.Name, &d.Email, &d.Role); err != nil {
			return nil, err
		}
		// Demo mode only: the passwords are the synthetic ones of seed.go, shown on the sign-in page.
		for _, u := range demoUsers {
			if u.email == d.Email {
				d.Password = u.password
			}
		}
		items = append(items, d)
	}
	return map[string]any{"items": items}, rows.Err()
}

// demoSwitch ends the caller's session and starts one as another demo user.
func (s *Server) demoSwitch(c *Ctx) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	var id int64
	err := c.DB.QueryRow(`SELECT id FROM users WHERE email=? AND active=1 AND password_hash<>''`, strings.ToLower(strings.TrimSpace(in.Email))).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.Fail(404, "notFound", "That is not a demo user.", "Det er ikke en demobruker.")
	}
	if err != nil {
		return nil, err
	}
	old := c.User.Email
	if err = c.SignIn(id); err != nil {
		return nil, err
	}
	if err = c.Audit("auth.switch", "user", id, old+" to "+c.User.Email, nil); err != nil {
		return nil, err
	}
	return s.sessionBody(c)
}
