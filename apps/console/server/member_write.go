package main

import (
	"database/sql"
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
	err := c.DB.QueryRow(`SELECT u.id,u.name,COALESCE(u.role_id,0),COALESCE(r.name,''),u.active,u.version FROM users u LEFT JOIN roles r ON r.id=u.role_id
WHERE u.id=? AND u.tenant_id=? AND u.kind='member'`, id, c.Tenant()).Scan(&m.ID, &m.Name, &m.RoleID, &m.RoleName, &active, &m.Version)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	m.Active = active == 1
	return &m, err
}

// otherOwners counts the active Owners of the tenant besides one member.
func (c *Ctx) otherOwners(except int64) (int, error) {
	var n int
	err := c.DB.QueryRow(`SELECT COUNT(*) FROM users WHERE tenant_id=? AND kind='member' AND active=1 AND role_id=? AND id<>?`, c.Tenant(), ownerRoleID, except).Scan(&n)
	return n, err
}

func (c *Ctx) lastOwnerProblem() error {
	return c.Fail(409, "lastOwner", "This is the last active Owner. Make someone else Owner first.", "Dette er den siste aktive eieren. Gjør noen andre til eier først.")
}

// roleName checks that a role may be given to a member of this tenant (a system role or one of
// the tenant's own) and returns its name.
func (c *Ctx) roleName(roleID int64) (string, bool, error) {
	var name string
	err := c.DB.QueryRow(`SELECT name FROM roles WHERE id=? AND (tenant_id IS NULL OR tenant_id=?)`, roleID, c.Tenant()).Scan(&name)
	if err == sql.ErrNoRows {
		return "", false, nil
	}
	return name, err == nil, err
}

// setRole is the one place a member's role changes (the page and the bulk action). Nobody changes
// their own: a role given away by oneself cannot be taken back.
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
	if m.ID == c.User.ID {
		return c.Fail(409, "self", "You cannot change your own role. Ask someone else who may.", "Du kan ikke endre din egen rolle. Be en annen med tilgang om det.")
	}
	if _, err := c.DB.Exec(`UPDATE users SET role_id=?,version=version+1 WHERE id=?`, roleID, m.ID); err != nil {
		return err
	}
	return c.audit("member.role", "user", m.ID, c.User.Name+" changed the role of "+m.Name+" to "+roleName,
		changes(change{Field: "role", From: m.RoleName, To: roleName}))
}

// putMember: PUT T/members/{id} (member.update): name and role, with the version read.
func putMember(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int    `json:"version"`
		Name    string `json:"name"`
		RoleID  int64  `json:"roleId"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	m, err := c.loadMember(id)
	if err != nil {
		return nil, err
	}
	in.Name = strings.TrimSpace(in.Name)
	v := c.Fields()
	if n := utf8.RuneCountInString(in.Name); n < 1 || n > 120 {
		v.Add("name", "Enter a name of 1 to 120 characters.", "Skriv inn et navn på 1 til 120 tegn.")
	}
	roleName, ok, err := c.roleName(in.RoleID)
	if err != nil {
		return nil, err
	}
	if !ok {
		v.Add("roleId", "Choose a role of this organisation.", "Velg en rolle i denne organisasjonen.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	if m.Version != in.Version {
		current, err := getMember(c)
		if err != nil {
			return nil, err
		}
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: current,
			Message: c.Say("Someone else changed this member. The page now shows the member as it is saved. Choose again if you still want the change.", "Noen andre har endret dette medlemmet. Siden viser nå medlemmet slik det er lagret. Velg igjen hvis du fortsatt vil endre.")}
	}
	if err := c.setRole(m, in.RoleID, roleName); err != nil {
		return nil, err
	}
	if in.Name != m.Name {
		if _, err := c.DB.Exec(`UPDATE users SET name=?,version=version+1 WHERE id=?`, in.Name, id); err != nil {
			return nil, err
		}
		if err := c.audit("member.update", "user", id, c.User.Name+" renamed "+m.Name, changes(change{Field: "name", From: m.Name, To: in.Name})); err != nil {
			return nil, err
		}
	}
	return getMember(c)
}

// asItIs answers a press that finds things as it wants them: the button pressed again after its answer was
// lost, or after a colleague did it. Nothing is changed, and nothing is told in the log.
func (c *Ctx) asItIs(out any, err error) (any, error) {
	c.NoAudit()
	return out, err
}

// deactivateMember: POST T/members/{id}/deactivate (member.deactivate).
func deactivateMember(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	m, err := c.loadMember(id)
	if err != nil {
		return nil, err
	}
	was := m.Active
	if err := c.deactivate(m); err != nil {
		return nil, err
	}
	if !was {
		return c.asItIs(getMember(c))
	}
	return getMember(c)
}

func (c *Ctx) deactivate(m *memberRow) error {
	if m.ID == c.User.ID {
		return c.Fail(409, "self", "You cannot deactivate yourself.", "Du kan ikke deaktivere deg selv.")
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
	if _, err := c.DB.Exec(`UPDATE users SET active=0,version=version+1 WHERE id=?`, m.ID); err != nil {
		return err
	}
	if _, err := c.DB.Exec(`DELETE FROM klar_sessions WHERE user_id=?`, m.ID); err != nil {
		return err
	}
	return c.audit("member.deactivate", "user", m.ID, c.User.Name+" deactivated "+m.Name, changes(change{Field: "active", From: true, To: false}))
}

// reactivateMember: POST T/members/{id}/reactivate (member.update); the seats must allow it.
func reactivateMember(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	m, err := c.loadMember(id)
	if err != nil {
		return nil, err
	}
	if m.Active {
		return c.asItIs(getMember(c))
	}
	var active, seats int
	if err := c.DB.QueryRow(`SELECT (SELECT COUNT(*) FROM users WHERE tenant_id=? AND kind='member' AND active=1), seats FROM tenants WHERE id=?`, c.Tenant(), c.Tenant()).Scan(&active, &seats); err != nil {
		return nil, err
	}
	if active >= seats {
		return nil, c.Fail(409, "seatsFull", "All seats are in use. Add a seat first.", "Alle plassene er i bruk. Legg til en plass først.")
	}
	if _, err := c.DB.Exec(`UPDATE users SET active=1,version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.audit("member.reactivate", "user", id, c.User.Name+" reactivated "+m.Name, changes(change{Field: "active", From: false, To: true})); err != nil {
		return nil, err
	}
	return getMember(c)
}

// revokeMemberSessions: DELETE T/members/{id}/sessions (session.revoke).
func revokeMemberSessions(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	m, err := c.loadMember(id)
	if err != nil {
		return nil, err
	}
	if m.ID == c.User.ID {
		return nil, c.Fail(409, "self", "Use Profile to end your own sessions.", "Bruk Profil for å avslutte dine egne økter.")
	}
	res, err := c.DB.Exec(`DELETE FROM klar_sessions WHERE user_id=?`, id)
	if err != nil {
		return nil, err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		return c.asItIs(map[string]any{"revoked": 0}, nil)
	}
	if err := c.audit("member.sessions.revoke", "user", id, c.User.Name+" ended "+strconv.FormatInt(n, 10)+" sessions of "+m.Name, map[string]any{"revoked": n}); err != nil {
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
	rows, err := c.DB.Query(`SELECT id,name,tenant_id IS NULL FROM roles WHERE tenant_id IS NULL OR tenant_id=? ORDER BY tenant_id IS NOT NULL, id`, c.Tenant())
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
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v := c.Fields()
	roleName := ""
	switch in.Action {
	case "setRole":
		if err := c.Require("member.update"); err != nil {
			return nil, err
		}
		name, ok, err := c.roleName(in.RoleID)
		if err != nil {
			return nil, err
		}
		if !ok {
			v.Add("roleId", "Choose a role of this organisation.", "Velg en rolle i denne organisasjonen.")
		}
		roleName = name
	case "deactivate":
		if err := c.Require("member.deactivate"); err != nil {
			return nil, err
		}
	default:
		v.Add("action", "Unknown action.", "Ukjent handling.")
	}
	if err := v.Err(); err != nil {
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
	if changed == 0 {
		c.NoAudit()
	} else if err := c.audit("member.bulk."+in.Action, "user", 0, c.User.Name+map[string]string{"setRole": " changed the role of ", "deactivate": " deactivated "}[in.Action]+plural(changed, "member", "members"),
		map[string]any{"ids": ids, "changed": changed}); err != nil {
		return nil, err
	}
	return map[string]any{"results": results, "changed": changed, "total": len(ids)}, nil
}

// exportMembers: GET T/members/export.csv (member.read), the list's own filters and sort.
func exportMembers(c *Ctx) (any, error) {
	l := memberList(c)
	l.Columns = `u.id,u.name,u.email,COALESCE(r.name,''),u.active,u.mfa,COALESCE(u.last_seen_at,''),u.created_at`
	file, n, err := c.csvExport(l, "members", []string{"id", c.Say("name", "navn"), c.Say("email", "e-post"), c.Say("role", "rolle"), "status", c.Say("second factor", "andre faktor"),
		c.Say("last seen", "sist sett"), c.Say("joined", "ble med")}, func(rows *sql.Rows) ([]string, error) {
		var id int64
		var active int
		var name, email, role, mfa, seen, created string
		if err := rows.Scan(&id, &name, &email, &role, &active, &mfa, &seen, &created); err != nil {
			return nil, err
		}
		status := "active"
		if active == 0 {
			status = "inactive"
		}
		return []string{strconv.FormatInt(id, 10), guardCell(name), guardCell(email), guardCell(role), status, mfa,
			seen[:min(10, len(seen))], created[:min(10, len(created))]}, nil
	})
	if err != nil {
		return nil, err
	}
	return file, c.audit("export.csv", "user", 0, c.User.Name+" exported members", map[string]any{"rows": n, "query": c.R.URL.RawQuery})
}
