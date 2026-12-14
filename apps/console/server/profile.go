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
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	name := strings.TrimSpace(in.Name)
	v := fieldErrors{}
	if n := utf8.RuneCountInString(name); n < 1 || n > 120 {
		v.add("name", c.say("Enter a name of 1 to 120 characters.", "Skriv inn et navn på 1 til 120 tegn."))
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	var old string
	if err := c.db.QueryRow(`SELECT name FROM users WHERE id=?`, c.user.ID).Scan(&old); err != nil {
		return nil, err
	}
	if old != name {
		if _, err := c.db.Exec(`UPDATE users SET name=?, version=version+1 WHERE id=?`, name, c.user.ID); err != nil {
			return nil, err
		}
	}
	if err := c.audit("profile.update", "user", c.user.ID, old+" changed their name", changes(change{Field: "name", From: old, To: name})); err != nil {
		return nil, err
	}
	u := *c.user
	u.Name = name
	return c.s.sessionAnswer(c.db, &u)
}

// listOwnSessions: GET /api/profile/sessions. The current session is marked.
func listOwnSessions(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT substr(token_hash,1,16),token_hash,created_at,last_seen_at,expires_at,ip,user_agent FROM sessions WHERE user_id=? AND expires_at > ? ORDER BY last_seen_at DESC, token_hash LIMIT 50`,
		c.user.ID, stamp(c.now()))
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
		items = append(items, map[string]any{"id": id, "current": full == c.user.tokenHash, "createdAt": moment(created),
			"lastSeenAt": moment(seen), "expiresAt": moment(expires), "ip": ip, "userAgent": ua})
	}
	return map[string]any{"items": items}, rows.Err()
}

// revokeOwnSession: DELETE /api/profile/sessions/{id}. Not the current session; another
// person's session is 404.
func revokeOwnSession(c *Ctx) (any, error) {
	id := c.r.PathValue("id")
	var full string
	err := c.db.QueryRow(`SELECT token_hash FROM sessions WHERE user_id=? AND substr(token_hash,1,16)=?`, c.user.ID, id).Scan(&full)
	if err == sql.ErrNoRows || len(id) != 16 {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	if err != nil {
		return nil, err
	}
	if full == c.user.tokenHash {
		return nil, fail(409, "currentSession", c.say("This is the session you are using. Sign out instead.", "Dette er økten du bruker. Logg ut i stedet."))
	}
	if _, err := c.db.Exec(`DELETE FROM sessions WHERE token_hash=?`, full); err != nil {
		return nil, err
	}
	if err := c.audit("profile.sessionRevoke", "user", c.user.ID, c.user.Name+" ended another session", nil); err != nil {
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
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	known := false
	for _, d := range demoAccounts {
		known = known || d.Email == email
	}
	if !known {
		return nil, fail(422, "validation", c.say("Choose one of the demo users.", "Velg en av demobrukerne.")).(*Problem).withField("email", c.say("Not a demo user.", "Ikke en demobruker."))
	}
	var u User
	err := c.db.QueryRow(`SELECT id,kind,COALESCE(tenant_id,0),COALESCE(staff_role,''),COALESCE(role_id,0),email,name,mfa FROM users WHERE email=? AND active=1`, email).
		Scan(&u.ID, &u.Kind, &u.TenantID, &u.StaffRole, &u.RoleID, &u.Email, &u.Name, &u.MFA)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	if err != nil {
		return nil, err
	}
	if c.r.Header.Get("Cookie") != "" {
		if ck, e := c.r.Cookie(sessionCookie); e == nil && ck.Value != "" {
			if _, err := c.db.Exec(`DELETE FROM sessions WHERE token_hash=?`, tokenHash(ck.Value)); err != nil {
				return nil, err
			}
		}
	}
	return c.openSession(&u, "auth.switch", u.Name+" signed in through the demo switch")
}

func (p *Problem) withField(field, message string) *Problem {
	p.Fields[field] = message
	return p
}
