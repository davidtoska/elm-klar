package main

import (
	"database/sql"
	"strings"
	"unicode/utf8"
)

// putProfile: PUT /api/profile. The name is 1-120 characters.
func putProfile(c *Ctx) (any, error) {
	var in struct {
		Name string `json:"name"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	name := strings.TrimSpace(in.Name)
	v := c.Fields()
	if n := utf8.RuneCountInString(name); n < 1 || n > 120 {
		v.Add("name", "Enter a name of 1 to 120 characters.", "Skriv inn et navn på 1 til 120 tegn.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	var old string
	if err := c.DB.QueryRow(`SELECT name FROM users WHERE id=?`, c.User.ID).Scan(&old); err != nil {
		return nil, err
	}
	if old == name {
		return c.asItIs(c.s.sessionAnswer(c.Ctx, c.User))
	}
	if _, err := c.DB.Exec(`UPDATE users SET name=?, version=version+1 WHERE id=?`, name, c.User.ID); err != nil {
		return nil, err
	}
	if err := c.audit("profile.update", "user", c.User.ID, old+" changed their name", changes(change{Field: "name", From: old, To: name})); err != nil {
		return nil, err
	}
	u := *c.User
	u.Name = name
	return c.s.sessionAnswer(c.Ctx, &u)
}

// listOwnSessions: GET /api/profile/sessions. The current session is marked.
func listOwnSessions(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT substr(s.token_hash,1,16),s.token_hash,s.created_at,COALESCE(s.last_seen_at,s.created_at),s.expires_at,s.address,COALESCE(i.user_agent,'')
FROM klar_sessions s LEFT JOIN session_info i ON i.token_hash=s.token_hash WHERE s.user_id=? AND s.expires_at > ?
ORDER BY COALESCE(s.last_seen_at,s.created_at) DESC, s.token_hash LIMIT 50`, c.User.ID, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id, full, created, seen, expires, ip, ua string
		if err := rows.Scan(&id, &full, &created, &seen, &expires, &ip, &ua); err != nil {
			return nil, err
		}
		items = append(items, map[string]any{"id": id, "current": full == c.User.tokenHash, "createdAt": moment(created),
			"lastSeenAt": moment(seen), "expiresAt": moment(expires), "ip": ip, "userAgent": ua})
	}
	return map[string]any{"items": items}, rows.Err()
}

// revokeOwnSession: DELETE /api/profile/sessions/{id}. Not the current session; another
// person's session is 404.
func revokeOwnSession(c *Ctx) (any, error) {
	id := c.R.PathValue("id")
	var full string
	err := c.DB.QueryRow(`SELECT token_hash FROM klar_sessions WHERE user_id=? AND substr(token_hash,1,16)=?`, c.User.ID, id).Scan(&full)
	if err == sql.ErrNoRows || len(id) != 16 {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if full == c.User.tokenHash {
		return nil, c.Fail(409, "currentSession", "This is the session you are using. Sign out instead.", "Dette er økten du bruker. Logg ut i stedet.")
	}
	if _, err := c.DB.Exec(`DELETE FROM klar_sessions WHERE token_hash=?`, full); err != nil {
		return nil, err
	}
	if err := c.audit("profile.sessionRevoke", "user", c.User.ID, c.User.Name+" ended another session", nil); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true}, nil
}

// switchDemo: POST /api/session/switch, registered only with --demo. It signs in as one of
// the eight demo users without a password.
func switchDemo(c *Ctx) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	known := false
	for _, d := range demoAccounts {
		known = known || d.Email == email
	}
	if !known {
		return nil, c.Invalid("email", "Not a demo user.", "Ikke en demobruker.")
	}
	var id int64
	var name string
	err := c.DB.QueryRow(`SELECT id,name FROM users WHERE email=? AND active=1`, email).Scan(&id, &name)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err := c.SignIn(id); err != nil {
		return nil, err
	}
	if err := c.audit("auth.switch", "user", id, name+" signed in through the demo switch", nil); err != nil {
		return nil, err
	}
	return c.s.sessionBody(c)
}
