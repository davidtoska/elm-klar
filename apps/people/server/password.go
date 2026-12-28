package main

import (
	"crypto/rand"
	"math/big"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// ---- passwords: one-time passwords, and choosing one's own ----

// passwordMin is the shortest password a person may choose.
const passwordMin = 10

// beforePassword are the routes somebody who signed in with a one-time password may use:
// what the page that asks for a password of one's own needs, and nothing else.
var beforePassword = map[string]bool{
	"POST /api/session": true, "GET /api/session": true, "DELETE /api/session": true,
	"GET /api/me": true, "PUT /api/me/password": true, "POST /api/demo-session": true,
}

// sessionPolicy refuses every other route until the one-time password is replaced.
func (s *Server) sessionPolicy(c *klar.Ctx[*User]) error {
	if c.User.mustChange && !beforePassword[c.R.Pattern] {
		return c.Fail(403, "choosePassword", "Choose a password of your own first.", "Velg ditt eget passord først.")
	}
	return nil
}

// changePassword answers PUT /api/me/password. The password in use is asked for, except
// from somebody who just signed in with a one-time password. Every other session of the
// person ends; this one goes on.
func (s *Server) changePassword(q *req, db DB) (any, error) {
	var in struct {
		Current  string `json:"current"`
		Password string `json:"password"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	var hash string
	if err := db.QueryRow(`SELECT password_hash FROM users WHERE id=?`, q.user.ID).Scan(&hash); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	if !q.user.mustChange && !klar.CheckPassword(in.Current, hash) {
		fields["current"] = q.say("This is not your current password.", "Dette er ikke passordet ditt nå.")
	}
	switch n := len([]rune(in.Password)); {
	case n < passwordMin || strings.TrimSpace(in.Password) == "":
		fields["password"] = q.say("Use at least 10 characters.", "Bruk minst 10 tegn.")
	case n > 200:
		fields["password"] = q.say("Use at most 200 characters.", "Bruk høyst 200 tegn.")
	case strings.EqualFold(in.Password, q.user.Email):
		fields["password"] = q.say("Your email address is not a password.", "E-postadressen din er ikke et passord.")
	case in.Password == in.Current || q.user.mustChange && klar.CheckPassword(in.Password, hash):
		fields["password"] = q.say("Choose another password than the one you have.", "Velg et annet passord enn det du har.")
	}
	if len(fields) > 0 {
		return nil, fieldErrors(fields)
	}
	if _, err := db.Exec(`UPDATE users SET password_hash=?,must_change=0 WHERE id=?`, hashPassword(in.Password), q.user.ID); err != nil {
		return nil, err
	}
	if err := klar.EndSessions(db, q.user.ID); err != nil {
		return nil, err
	}
	if err := q.SignIn(q.user.ID); err != nil {
		return nil, err
	}
	return nil, q.audit(db, "auth.password", "user", q.user.ID, q.user.Name+" chose a new password")
}

// resetPassword answers POST /api/users/{id}/password: a new one-time password for somebody
// who forgot theirs, shown once. The person is signed out everywhere.
func (s *Server) resetPassword(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	a, err := loadAccount(db, id, q.user.ID)
	if err != nil {
		return nil, err
	}
	if a.Self {
		return nil, httpErr(422, "ownAccount", q.say("Change your own password in Settings.", "Endre ditt eget passord i Innstillinger."))
	}
	password := temporaryPassword()
	q.NoReplay() // the answer is the only place the password is written
	if _, err := db.Exec(`UPDATE users SET password_hash=?,must_change=1 WHERE id=?`, hashPassword(password), id); err != nil {
		return nil, err
	}
	if err := klar.EndSessions(db, id); err != nil {
		return nil, err
	}
	if err := q.audit(db, "password.reset", "user", id, "Made a one-time password for "+a.Name); err != nil {
		return nil, err
	}
	return map[string]any{"user": a, "temporaryPassword": password}, nil
}

// temporaryPassword is the one-time password of an account, shown once to the
// administrator who made it.
func temporaryPassword() string {
	const alphabet = "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	out := make([]byte, 14)
	for i := range out {
		n, _ := rand.Int(rand.Reader, big.NewInt(int64(len(alphabet))))
		out[i] = alphabet[n.Int64()]
	}
	return string(out)
}
