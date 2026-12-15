package main

import (
	"database/sql"
	"strconv"
)

type memberItem struct {
	ID         int64  `json:"id"`
	Name       string `json:"name"`
	Email      string `json:"email"`
	RoleID     int64  `json:"roleId"`
	RoleName   string `json:"roleName"`
	Active     bool   `json:"active"`
	MFA        string `json:"mfa"`
	LastSeenAt *int64 `json:"lastSeenAt"`
	CreatedAt  *int64 `json:"createdAt"`
}

const memberColumns = `u.id,u.name,u.email,COALESCE(u.role_id,0),COALESCE(r.name,''),u.active,u.mfa,u.last_seen_at,u.created_at`
const memberFrom = `users u LEFT JOIN roles r ON r.id=u.role_id`

func scanMember(rows interface{ Scan(...any) error }) (memberItem, error) {
	var m memberItem
	var active int
	var seen sql.NullString
	var created string
	if err := rows.Scan(&m.ID, &m.Name, &m.Email, &m.RoleID, &m.RoleName, &active, &m.MFA, &seen, &created); err != nil {
		return m, err
	}
	m.Active, m.LastSeenAt, m.CreatedAt = active == 1, nullMoment(seen), moment(created)
	return m, nil
}

// memberList builds the members list from the request's query; the list, its CSV export and
// the bulk target share it.
func memberList(c *Ctx) *listSpec {
	l := newList(memberColumns, memberFrom, `u.id`, map[string]string{
		"name": `u.name COLLATE NOCASE`, "email": `u.email COLLATE NOCASE`, "role": `r.name COLLATE NOCASE`,
		"status": `u.active`, "lastSeen": `COALESCE(u.last_seen_at,'')`, "created": `u.created_at`,
	}, "name", "asc")
	l.and(`u.tenant_id = ? AND u.kind = 'member'`, c.tenantID)
	l.like(c.str("q"), "u.name", "u.email")
	roles := []string{}
	for _, v := range c.values("role") {
		if _, err := strconv.ParseInt(v, 10, 64); err != nil {
			c.badValue(l, "role")
			break
		}
		roles = append(roles, v)
	}
	l.in("u.role_id", roles)
	switch c.str("status") {
	case "":
	case "active":
		l.and(`u.active = 1`)
	case "inactive":
		l.and(`u.active = 0`)
	default:
		c.badValue(l, "status")
	}
	c.enumFilter(l, "mfa", "u.mfa", []string{"none", "totp"})
	c.dateFilter(l, "u.last_seen_at")
	return l
}

// listMembers: GET /api/tenants/{tenant}/members.
func listMembers(c *Ctx) (any, error) {
	return c.paged(memberList(c), func(rows *sql.Rows) (any, error) { return scanMember(rows) })
}

// getMember: GET /api/tenants/{tenant}/members/{id}. A record of another tenant is 404.
func getMember(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	m, err := scanMember(c.db.QueryRow(`SELECT `+memberColumns+` FROM `+memberFrom+` WHERE u.id=? AND u.tenant_id=? AND u.kind='member'`, id, c.tenantID))
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	if err != nil {
		return nil, err
	}
	sessions := []map[string]any{}
	rows, err := c.db.Query(`SELECT substr(token_hash,1,16),created_at,last_seen_at,expires_at,ip,user_agent FROM sessions WHERE user_id=? ORDER BY last_seen_at DESC, token_hash LIMIT 50`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var sid, created, seen, expires, ip, ua string
		if err := rows.Scan(&sid, &created, &seen, &expires, &ip, &ua); err != nil {
			_ = rows.Close()
			return nil, err
		}
		sessions = append(sessions, map[string]any{"id": sid, "createdAt": moment(created), "lastSeenAt": moment(seen),
			"expiresAt": moment(expires), "ip": ip, "userAgent": ua})
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	_ = rows.Close()
	trail, err := trailOf(c.db, "user", id)
	if err != nil {
		return nil, err
	}
	var version int
	if err := c.db.QueryRow(`SELECT version FROM users WHERE id=?`, id).Scan(&version); err != nil {
		return nil, err
	}
	effective, err := c.effectiveOf(m.RoleID)
	if err != nil {
		return nil, err
	}
	return map[string]any{"member": m, "version": version, "sessions": sessions, "trail": trail, "roles": c.tenantRoles(), "effective": effective}, nil
}

// trailOf is the audit trail of one record, newest first, at most 100 rows.
func trailOf(db DB, entity string, id int64) ([]map[string]any, error) {
	rows, err := db.Query(`SELECT id,at,user_name,actor_kind,action,summary,on_behalf_of_name FROM audit_log WHERE entity=? AND entity_id=? ORDER BY at DESC, id DESC LIMIT 100`, entity, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		var aid int64
		var at, name, kind, action, summary, behalf string
		if err := rows.Scan(&aid, &at, &name, &kind, &action, &summary, &behalf); err != nil {
			return nil, err
		}
		out = append(out, map[string]any{"id": aid, "at": moment(at), "userName": name, "actorKind": kind,
			"action": action, "summary": summary, "onBehalfOfName": behalf})
	}
	return out, rows.Err()
}
