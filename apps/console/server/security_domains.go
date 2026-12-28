package main

import (
	"database/sql"
	"encoding/hex"
	"io"
	"regexp"
	"strings"
)

// domainName is a lower-case host name with at least one dot.
var domainName = regexp.MustCompile(`^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$`)

// challengeHost is the name whose TXT record proves the domain.
func challengeHost(name string) string { return "_console-challenge." + name }

type domainItem struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	Status    string `json:"status"`
	CheckedAt *int64 `json:"checkedAt"`
	Record    struct {
		Type  string `json:"type"`
		Host  string `json:"host"`
		Value string `json:"value"`
	} `json:"record"`
}

func scanDomain(rows interface{ Scan(...any) error }) (domainItem, error) {
	var d domainItem
	var token string
	var checked sql.NullString
	if err := rows.Scan(&d.ID, &d.Name, &token, &d.Status, &checked); err != nil {
		return d, err
	}
	if checked.Valid {
		d.CheckedAt = moment(checked.String)
	}
	d.Record.Type, d.Record.Host, d.Record.Value = "TXT", challengeHost(d.Name), token
	return d, nil
}

const domainColumns = `id,name,token,status,checked_at`

// listDomains: GET T/domains (security.read).
func listDomains(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT `+domainColumns+` FROM domains WHERE tenant_id=? ORDER BY name`, c.Tenant())
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []domainItem{}
	for rows.Next() {
		d, err := scanDomain(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, d)
	}
	return map[string]any{"items": items}, rows.Err()
}

func (c *Ctx) loadDomain(id int64) (domainItem, error) {
	d, err := scanDomain(c.DB.QueryRow(`SELECT `+domainColumns+` FROM domains WHERE id=? AND tenant_id=?`, id, c.Tenant()))
	if err == sql.ErrNoRows {
		return d, c.NotFound()
	}
	return d, err
}

// addDomain: POST T/domains (domain.manage). The name is unique over every organisation.
func addDomain(c *Ctx) (any, error) {
	var in struct {
		Name string `json:"name"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	name := strings.ToLower(strings.TrimSpace(in.Name))
	if !domainName.MatchString(name) || len(name) > 253 {
		return nil, c.Invalid("name", "Enter a domain such as example.com.", "Skriv inn et domene som example.com.")
	}
	var taken int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM domains WHERE name=?`, name).Scan(&taken); err != nil {
		return nil, err
	}
	if taken > 0 {
		return nil, &Problem{Status: 409, Code: "domainTaken", Fields: map[string]string{"name": c.Say("This domain is already added.", "Dette domenet er allerede lagt til.")},
			Message: c.Say("This domain is already added.", "Dette domenet er allerede lagt til.")}
	}
	raw := make([]byte, 8)
	if _, err := io.ReadFull(c.s.random, raw); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO domains(tenant_id,name,token,status) VALUES(?,?,?,'pending')`, c.Tenant(), name, "console-verify="+hex.EncodeToString(raw))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.audit("domain.add", "domain", id, c.User.Name+" added the domain "+name, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.loadDomain(id)
}

// deleteDomain: DELETE T/domains/{id} (domain.manage).
func deleteDomain(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	d, err := c.loadDomain(id)
	if err != nil {
		return nil, err
	}
	if d.Status == "verified" {
		s, err := loadSso(c.DB, c.Tenant())
		if err != nil {
			return nil, err
		}
		verified, err := verifiedDomains(c.DB, c.Tenant())
		if err != nil {
			return nil, err
		}
		if s.Enforced && len(verified) < 2 {
			return nil, c.Fail(409, "ssoNeedsDomain", "Single sign-on is required and needs a verified domain. Stop requiring it first.", "Enkel pålogging er påkrevd og trenger et bekreftet domene. Slutt å kreve det først.")
		}
	}
	if _, err := c.DB.Exec(`DELETE FROM domains WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.audit("domain.delete", "domain", id, c.User.Name+" removed the domain "+d.Name, nil); err != nil {
		return nil, err
	}
	return map[string]any{"deleted": true}, nil
}

// verifyDomain: POST T/domains/{id}/verify (domain.manage). The look-up is in the simulated
// DNS table: the TXT record of the challenge host must hold the token. A miss is an answer
// (status failed), not an error.
func verifyDomain(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	d, err := c.loadDomain(id)
	if err != nil {
		return nil, err
	}
	var txt string
	err = c.DB.QueryRow(`SELECT txt FROM simulated_dns WHERE name=?`, challengeHost(d.Name)).Scan(&txt)
	if err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	status := "failed"
	if strings.TrimSpace(txt) == d.Record.Value {
		status = "verified"
	}
	if _, err := c.DB.Exec(`UPDATE domains SET status=?,checked_at=? WHERE id=?`, status, stamp(c.Now()), id); err != nil {
		return nil, err
	}
	if status == d.Status {
		return c.asItIs(c.loadDomain(id)) // another look that found the same: only its time is new
	}
	if err := c.audit("domain.verify", "domain", id, c.User.Name+" checked the domain "+d.Name+": "+status, map[string]any{"status": status}); err != nil {
		return nil, err
	}
	return c.loadDomain(id)
}

// listTenantSessions: GET T/sessions (security.read). Every live session of the organisation's members.
func listTenantSessions(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT s.token_hash,u.id,u.name,u.email,s.created_at,COALESCE(s.last_seen_at,s.created_at),s.expires_at,s.address,COALESCE(i.user_agent,'')
FROM klar_sessions s JOIN users u ON u.id=s.user_id LEFT JOIN session_info i ON i.token_hash=s.token_hash
WHERE u.tenant_id=? AND s.expires_at > ? ORDER BY COALESCE(s.last_seen_at,s.created_at) DESC, s.token_hash LIMIT 200`, c.Tenant(), stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id, name, email, created, seen, expires, ip, ua string
		var uid int64
		if err := rows.Scan(&id, &uid, &name, &email, &created, &seen, &expires, &ip, &ua); err != nil {
			return nil, err
		}
		items = append(items, map[string]any{"id": id[:16], "current": id == c.User.tokenHash, "userId": uid, "userName": name, "email": email, "createdAt": moment(created),
			"lastSeenAt": moment(seen), "expiresAt": moment(expires), "ip": ip, "userAgent": ua})
	}
	return map[string]any{"items": items}, rows.Err()
}

// revokeTenantSession: DELETE T/sessions/{id} (session.revoke). The id is the first 16 characters
// of the token hash; a session of another organisation is 404, and the caller's own is ended by signing
// out.
func revokeTenantSession(c *Ctx) (any, error) {
	id := c.R.PathValue("id")
	var full, name string
	var uid int64
	err := c.DB.QueryRow(`SELECT s.token_hash,u.id,u.name FROM klar_sessions s JOIN users u ON u.id=s.user_id
WHERE substr(s.token_hash,1,16)=? AND u.tenant_id=?`, id, c.Tenant()).Scan(&full, &uid, &name)
	if err == sql.ErrNoRows {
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
	if err := c.audit("session.revoke", "user", uid, c.User.Name+" ended a session of "+name, nil); err != nil {
		return nil, err
	}
	return map[string]any{"revoked": 1}, nil
}
