package main

import (
	"database/sql"
	"errors"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Passwords (plan slice X5). A person changes their own with the old one; an administrator
// gives somebody who has lost theirs a new one. Both end every session the person had.

// checkNewPassword adds what is wrong with a new password for the user with this address.
func (s *Server) checkNewPassword(f *klar.Fields, email, password string) {
	if len(password) < minPassword {
		f.Add("password", "Use at least 10 characters.", "Bruk minst 10 tegn.")
		return
	}
	if !s.demo {
		return
	}
	for _, u := range demoUsers {
		if u.email == email {
			f.Add("password", "The passwords of the demo users are fixed: the sign-in page shows them.", "Passordene til demobrukerne er faste: innloggingssiden viser dem.")
		}
	}
}

func storePassword(c *Ctx, id int64, password string) error {
	if _, err := c.DB.Exec(`UPDATE users SET password_hash=? WHERE id=?`, klar.HashPassword(password), id); err != nil {
		return err
	}
	return klar.EndSessions(c.DB, id)
}

// changeOwnPassword is PUT /me/password. The browser that asked stays signed in, on a new
// session.
func (s *Server) changeOwnPassword(c *Ctx) (any, error) {
	var in struct {
		Current  string `json:"current"`
		Password string `json:"password"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	var hash string
	if err := c.DB.QueryRow(`SELECT password_hash FROM users WHERE id=?`, c.User.ID).Scan(&hash); err != nil {
		return nil, err
	}
	f := c.Fields()
	if !klar.CheckPassword(in.Current, hash) {
		f.Add("current", "This is not your current password.", "Dette er ikke passordet du har nå.")
	}
	s.checkNewPassword(f, c.User.Email, in.Password)
	if in.Password != "" && in.Password == in.Current {
		f.Add("password", "Choose another password than the one you have.", "Velg et annet passord enn det du har.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	id := c.User.ID
	if err := storePassword(c, id, in.Password); err != nil {
		return nil, err
	}
	if err := c.Audit("user.password", "user", id, "Password changed", nil); err != nil {
		return nil, err
	}
	return map[string]any{"changed": true}, c.SignIn(id)
}

// resetPassword is PUT /users/{id}/password, for an administrator. Their own they change
// with the old one, so an unlocked screen is not enough to take the account over.
func (s *Server) resetPassword(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Password string `json:"password"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	var email string
	err = c.DB.QueryRow(`SELECT email FROM users WHERE id=?`, id).Scan(&email)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.Fail(404, "notFound", "That user does not exist.", "Brukeren finnes ikke.")
	}
	if err != nil {
		return nil, err
	}
	f := c.Fields()
	if id == c.User.ID {
		f.Add("password", "Change your own password under Settings.", "Endre ditt eget passord under Innstillinger.")
	} else {
		s.checkNewPassword(f, email, in.Password)
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	if err = storePassword(c, id, in.Password); err != nil {
		return nil, err
	}
	if err = c.Audit("user.passwordReset", "user", id, "New password from an administrator", nil); err != nil {
		return nil, err
	}
	return map[string]any{"changed": true}, nil
}
