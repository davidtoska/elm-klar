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
	l := newList(c, memberColumns, memberFrom, `u.id`, map[string]string{
		"name": `u.name COLLATE NOCASE`, "email": `u.email COLLATE NOCASE`, "role": `r.name COLLATE NOCASE`,
		"status": `u.active`, "lastSeen": `COALESCE(u.last_seen_at,'')`, "created": `u.created_at`,
	}, "name", "asc")
	l.Tenant = "u.tenant_id"
	l.Where(`u.kind = 'member'`)
	l.Search(c.Param("q"), "u.name", "u.email")
	roles := []string{}
	for _, v := range l.values("role") {
		if _, err := strconv.ParseInt(v, 10, 64); err != nil {
			l.bad("role")
			break
		}
		roles = append(roles, v)
	}
	l.in("u.role_id", roles)
	switch c.Param("status") {
	case "":
	case "active":
		l.Where(`u.active = 1`)
	case "inactive":
		l.Where(`u.active = 0`)
	default:
		l.bad("status")
	}
	l.enum("mfa", "u.mfa", []string{"none", "totp"})
	l.dateFilter("u.last_seen_at")
	return l
}

// listMembers: GET /api/tenants/{tenant}/members.
func listMembers(c *Ctx) (any, error) {
	return c.page(memberList(c), func(rows *sql.Rows) (any, error) { return scanMember(rows) })
}

// getMember: GET /api/tenants/{tenant}/members/{id}. A record of another tenant is 404.
func getMember(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	m, err := scanMember(c.DB.QueryRow(`SELECT `+memberColumns+` FROM `+memberFrom+` WHERE u.id=? AND u.tenant_id=? AND u.kind='member'`, id, c.Tenant()))
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	sessions := []map[string]any{}
	rows, err := c.DB.Query(`SELECT substr(s.token_hash,1,16),s.created_at,COALESCE(s.last_seen_at,s.created_at),s.expires_at,s.address,COALESCE(i.user_agent,'') FROM klar_sessions s LEFT JOIN session_info i ON i.token_hash=s.token_hash WHERE s.user_id=? ORDER BY COALESCE(s.last_seen_at,s.created_at) DESC, s.token_hash LIMIT 50`, id)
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
	trail, err := trailOf(c.DB, "user", id)
	if err != nil {
		return nil, err
	}
	var version int
	if err := c.DB.QueryRow(`SELECT version FROM users WHERE id=?`, id).Scan(&version); err != nil {
		return nil, err
	}
	effective, err := c.effectiveOf(m.RoleID)
	if err != nil {
		return nil, err
	}
	var support sql.NullString
	if err := c.DB.QueryRow(`SELECT support_access_until FROM tenants WHERE id=?`, c.Tenant()).Scan(&support); err != nil {
		return nil, err
	}
	return map[string]any{"supportOpen": supportOpen(support, c.Now()), "member": m, "version": version, "sessions": sessions, "trail": trail, "roles": c.tenantRoles(), "effective": effective}, nil
}

// trailOf is the audit trail of one record, newest first, at most 100 rows.
func trailOf(db DB, entity string, id int64) ([]map[string]any, error) {
	rows, err := db.Query(`SELECT id,at,user_name,actor_kind,action,summary,on_behalf_of_name FROM audit_full WHERE entity=? AND entity_id=? ORDER BY at DESC, id DESC LIMIT 100`, entity, id)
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
