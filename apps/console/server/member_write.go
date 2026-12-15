package main

import (
	"database/sql"
	"encoding/csv"
	"strconv"
	"strings"
	"unicode/utf8"
)

// ownerRoleID is the system role Owner (the five system roles have the ids 1 to 5).
const ownerRoleID = 1

// memberRow is what the member writes need to know of one member.
type memberRow struct {
	ID       int64
	Name     string
	RoleID   int64
	RoleName string
	Active   bool
	Version  int
}

func (c *Ctx) loadMember(id int64) (*memberRow, error) {
	var m memberRow
	var active int
	err := c.db.QueryRow(`SELECT u.id,u.name,COALESCE(u.role_id,0),COALESCE(r.name,''),u.active,u.version FROM users u LEFT JOIN roles r ON r.id=u.role_id
WHERE u.id=? AND u.tenant_id=? AND u.kind='member'`, id, c.tenantID).Scan(&m.ID, &m.Name, &m.RoleID, &m.RoleName, &active, &m.Version)
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	m.Active = active == 1
	return &m, err
}

// otherOwners counts the active Owners of the tenant besides one member.
func (c *Ctx) otherOwners(except int64) (int, error) {
	var n int
	err := c.db.QueryRow(`SELECT COUNT(*) FROM users WHERE tenant_id=? AND kind='member' AND active=1 AND role_id=? AND id<>?`, c.tenantID, ownerRoleID, except).Scan(&n)
	return n, err
}

func (c *Ctx) lastOwnerProblem() error {
	return fail(409, "lastOwner", c.say("This is the last active Owner. Make someone else Owner first.", "Dette er den siste aktive eieren. Gjør noen andre til eier først."))
}

// roleName checks that a role may be given to a member of this tenant (a system role or one of
// the tenant's own) and returns its name.
func (c *Ctx) roleName(roleID int64) (string, bool, error) {
	var name string
	err := c.db.QueryRow(`SELECT name FROM roles WHERE id=? AND (tenant_id IS NULL OR tenant_id=?)`, roleID, c.tenantID).Scan(&name)
	if err == sql.ErrNoRows {
		return "", false, nil
	}
	return name, err == nil, err
}

// setRole is the one place a member's role changes (the page and the bulk action).
func (c *Ctx) setRole(m *memberRow, roleID int64, roleName string) error {
	if m.Active && m.RoleID == ownerRoleID && roleID != ownerRoleID {
		n, err := c.otherOwners(m.ID)
		if err != nil {
			return err
		}
		if n == 0 {
			return c.lastOwnerProblem()
		}
	}
	if m.RoleID == roleID {
		return nil
	}
	if _, err := c.db.Exec(`UPDATE users SET role_id=?,version=version+1 WHERE id=?`, roleID, m.ID); err != nil {
		return err
	}
	return c.audit("member.role", "user", m.ID, c.user.Name+" changed the role of "+m.Name+" to "+roleName,
		changes(change{Field: "role", From: m.RoleName, To: roleName}))
}

// putMember: PUT T/members/{id} (member.update): name and role, with the version read.
func putMember(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int    `json:"version"`
		Name    string `json:"name"`
		RoleID  int64  `json:"roleId"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	m, err := c.loadMember(id)
	if err != nil {
		return nil, err
	}
	in.Name = strings.TrimSpace(in.Name)
	v := fieldErrors{}
	if n := utf8.RuneCountInString(in.Name); n < 1 || n > 120 {
		v.add("name", c.say("Enter a name of 1 to 120 characters.", "Skriv inn et navn på 1 til 120 tegn."))
	}
	roleName, ok, err := c.roleName(in.RoleID)
	if err != nil {
		return nil, err
	}
	if !ok {
		v.add("roleId", c.say("Choose a role of this organisation.", "Velg en rolle i denne organisasjonen."))
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	if m.Version != in.Version {
		current, err := getMember(c)
		if err != nil {
			return nil, err
		}
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: current,
			Message: c.say("Someone else changed this member. Reload and try again.", "Noen andre har endret dette medlemmet. Last inn på nytt og prøv igjen.")}
	}
	if err := c.setRole(m, in.RoleID, roleName); err != nil {
		return nil, err
	}
	if in.Name != m.Name {
		if _, err := c.db.Exec(`UPDATE users SET name=?,version=version+1 WHERE id=?`, in.Name, id); err != nil {
			return nil, err
		}
		if err := c.audit("member.update", "user", id, c.user.Name+" renamed "+m.Name, changes(change{Field: "name", From: m.Name, To: in.Name})); err != nil {
			return nil, err
		}
	}
	return getMember(c)
}

// deactivateMember: POST T/members/{id}/deactivate (member.deactivate).
func deactivateMember(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	m, err := c.loadMember(id)
	if err != nil {
		return nil, err
	}
	if err := c.deactivate(m); err != nil {
		return nil, err
	}
	return getMember(c)
}

func (c *Ctx) deactivate(m *memberRow) error {
	if m.ID == c.user.ID {
		return fail(409, "self", c.say("You cannot deactivate yourself.", "Du kan ikke deaktivere deg selv."))
	}
	if !m.Active {
		return nil
	}
	if m.RoleID == ownerRoleID {
		n, err := c.otherOwners(m.ID)
		if err != nil {
			return err
		}
		if n == 0 {
			return c.lastOwnerProblem()
		}
	}
	if _, err := c.db.Exec(`UPDATE users SET active=0,version=version+1 WHERE id=?`, m.ID); err != nil {
		return err
	}
	if _, err := c.db.Exec(`DELETE FROM sessions WHERE user_id=?`, m.ID); err != nil {
		return err
	}
	return c.audit("member.deactivate", "user", m.ID, c.user.Name+" deactivated "+m.Name, changes(change{Field: "active", From: true, To: false}))
}

// reactivateMember: POST T/members/{id}/reactivate (member.update); the seats must allow it.
func reactivateMember(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	m, err := c.loadMember(id)
	if err != nil {
		return nil, err
	}
	if m.Active {
		return getMember(c)
	}
	var active, seats int
	if err := c.db.QueryRow(`SELECT (SELECT COUNT(*) FROM users WHERE tenant_id=? AND kind='member' AND active=1), seats FROM tenants WHERE id=?`, c.tenantID, c.tenantID).Scan(&active, &seats); err != nil {
		return nil, err
	}
	if active >= seats {
		return nil, fail(409, "seatsFull", c.say("All seats are in use. Add a seat first.", "Alle plassene er i bruk. Legg til en plass først."))
	}
	if _, err := c.db.Exec(`UPDATE users SET active=1,version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.audit("member.reactivate", "user", id, c.user.Name+" reactivated "+m.Name, changes(change{Field: "active", From: false, To: true})); err != nil {
		return nil, err
	}
	return getMember(c)
}

// revokeMemberSessions: DELETE T/members/{id}/sessions (session.revoke).
func revokeMemberSessions(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	m, err := c.loadMember(id)
	if err != nil {
		return nil, err
	}
	if m.ID == c.user.ID {
		return nil, fail(409, "self", c.say("Use Profile to end your own sessions.", "Bruk Profil for å avslutte dine egne økter."))
	}
	res, err := c.db.Exec(`DELETE FROM sessions WHERE user_id=?`, id)
	if err != nil {
		return nil, err
	}
	n, _ := res.RowsAffected()
	if err := c.audit("member.sessions.revoke", "user", id, c.user.Name+" ended "+strconv.FormatInt(n, 10)+" sessions of "+m.Name, map[string]any{"revoked": n}); err != nil {
		return nil, err
	}
	return map[string]any{"revoked": n}, nil
}

// memberRoles: GET T/members/roles (member.read), the roles a member of this tenant may have.
func memberRoles(c *Ctx) (any, error) {
	return map[string]any{"items": c.tenantRoles()}, nil
}

func (c *Ctx) tenantRoles() []map[string]any {
	out := []map[string]any{}
	rows, err := c.db.Query(`SELECT id,name,tenant_id IS NULL FROM roles WHERE tenant_id IS NULL OR tenant_id=? ORDER BY tenant_id IS NOT NULL, id`, c.tenantID)
	if err != nil {
		return out
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		var name string
		var system bool
		if rows.Scan(&id, &name, &system) == nil {
			out = append(out, map[string]any{"id": id, "name": name, "system": system})
		}
	}
	return out
}

// bulkMembers: POST T/members/bulk. setRole needs member.update, deactivate member.deactivate.
// The last Owner and the caller are skipped and reported, never half-changed.
func bulkMembers(c *Ctx) (any, error) {
	var in struct {
		bulkBody
		Action string `json:"action"`
		RoleID int64  `json:"roleId"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	v := fieldErrors{}
	roleName := ""
	switch in.Action {
	case "setRole":
		if err := c.requireTenant("member.update"); err != nil {
			return nil, err
		}
		name, ok, err := c.roleName(in.RoleID)
		if err != nil {
			return nil, err
		}
		if !ok {
			v.add("roleId", c.say("Choose a role of this organisation.", "Velg en rolle i denne organisasjonen."))
		}
		roleName = name
	case "deactivate":
		if err := c.requireTenant("member.deactivate"); err != nil {
			return nil, err
		}
	default:
		v.add("action", c.say("Unknown action.", "Ukjent handling."))
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	ids, err := bulkTarget(c, in.bulkBody, memberList, 500)
	if err != nil {
		return nil, err
	}
	results := []map[string]any{}
	changed := 0
	for _, id := range ids {
		m, err := c.loadMember(id)
		if err != nil {
			results = append(results, map[string]any{"id": id, "ok": false, "code": "notFound"})
			continue
		}
		before := m.RoleID
		wasActive := m.Active
		if in.Action == "setRole" {
			err = c.setRole(m, in.RoleID, roleName)
		} else {
			err = c.deactivate(m)
		}
		if p, ok := err.(*Problem); ok {
			results = append(results, map[string]any{"id": id, "ok": false, "code": p.Code})
			continue
		}
		if err != nil {
			return nil, err
		}
		did := in.Action == "setRole" && before != in.RoleID || in.Action == "deactivate" && wasActive
		if did {
			changed++
		}
		results = append(results, map[string]any{"id": id, "ok": true, "changed": did})
	}
	if err := c.audit("member.bulk."+in.Action, "user", 0, c.user.Name+": "+in.Action+" on "+strconv.Itoa(len(ids))+" members",
		map[string]any{"ids": ids, "changed": changed}); err != nil {
		return nil, err
	}
	return map[string]any{"results": results, "changed": changed, "total": len(ids)}, nil
}

// exportMembers: GET T/members/export.csv (member.read), the list's own filters and sort.
func exportMembers(c *Ctx) (any, error) {
	l := memberList(c)
	order := c.order(l)
	if err := l.errs.err(); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT u.id,u.name,u.email,COALESCE(r.name,''),u.active,u.mfa,COALESCE(u.last_seen_at,''),u.created_at FROM `+
		l.from+l.clause()+order+" LIMIT "+strconv.Itoa(exportLimit+1), l.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	h := c.w.Header()
	h.Set("Content-Type", "text/csv; charset=utf-8")
	h.Set("Content-Disposition", `attachment; filename="console-members-`+c.now().UTC().Format("2006-01-02")+`.csv"`)
	c.streamed = true
	_, _ = c.w.Write([]byte{0xEF, 0xBB, 0xBF})
	out := csv.NewWriter(c.w)
	_ = out.Write([]string{"id", c.say("name", "navn"), c.say("email", "e-post"), c.say("role", "rolle"), "status", c.say("second factor", "andre faktor"),
		c.say("last seen", "sist sett"), c.say("joined", "ble med")})
	n := 0
	for rows.Next() {
		var id int64
		var active int
		var name, email, role, mfa, seen, created string
		if err := rows.Scan(&id, &name, &email, &role, &active, &mfa, &seen, &created); err != nil {
			return nil, err
		}
		n++
		if n > exportLimit {
			_ = out.Write([]string{c.say("Cut at 100000 rows.", "Avkortet ved 100000 rader.")})
			break
		}
		status := "active"
		if active == 0 {
			status = "inactive"
		}
		_ = out.Write([]string{strconv.FormatInt(id, 10), guardCell(name), guardCell(email), guardCell(role), status, mfa,
			seen[:min(10, len(seen))], created[:min(10, len(created))]})
	}
	out.Flush()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	_ = rows.Close()
	_ = c.audit("export.csv", "user", 0, c.user.Name+" exported members", map[string]any{"rows": min(n, exportLimit), "query": c.r.URL.RawQuery})
	return nil, nil
}
