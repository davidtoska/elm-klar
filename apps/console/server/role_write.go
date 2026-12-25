package main

import (
	"fmt"
	"strings"
	"unicode/utf8"
)

// roleFields reads and checks the body of a create or an update.
type roleBody struct {
	Version     int    `json:"version"`
	Name        string `json:"name"`
	Description string `json:"description"`
	BaseRoleID  int64  `json:"baseRoleId"`
}

func (c *Ctx) checkRoleBody(s *roleSet, in *roleBody, self int64) error {
	in.Name, in.Description = strings.TrimSpace(in.Name), strings.TrimSpace(in.Description)
	v := c.Fields()
	if n := utf8.RuneCountInString(in.Name); n < 1 || n > 60 {
		v.Add("name", "Enter a name of 1 to 60 characters.", "Skriv inn et navn på 1 til 60 tegn.")
	} else {
		for _, m := range s.list {
			if m.ID != self && strings.EqualFold(m.Name, in.Name) {
				v.Add("name", "A role with this name exists.", "Det finnes en rolle med dette navnet.")
			}
		}
	}
	if utf8.RuneCountInString(in.Description) > 200 {
		v.Add("description", "Use at most 200 characters.", "Bruk høyst 200 tegn.")
	}
	if b := s.byID[in.BaseRoleID]; b == nil || !b.System {
		v.Add("baseRoleId", "Choose one of the system roles as the base.", "Velg en av systemrollene som grunnlag.")
	}
	return v.Err()
}

func roleKeyOf(name string) string {
	var b strings.Builder
	dash := false
	for _, r := range strings.ToLower(name) {
		if r >= 'a' && r <= 'z' || r >= '0' && r <= '9' {
			b.WriteRune(r)
			dash = false
		} else if !dash && b.Len() > 0 {
			b.WriteByte('-')
			dash = true
		}
	}
	out := strings.TrimSuffix(b.String(), "-")
	if out == "" {
		return "role"
	}
	return out
}

// createRole: POST T/roles (role.manage).
func createRole(c *Ctx) (any, error) {
	var in roleBody
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	if err := c.checkRoleBody(s, &in, 0); err != nil {
		return nil, err
	}
	key := roleKeyOf(in.Name)
	taken := map[string]bool{}
	for _, m := range s.list {
		taken[m.Key] = true
	}
	for i := 2; taken[key]; i++ {
		key = fmt.Sprintf("%s-%d", roleKeyOf(in.Name), i)
	}
	res, err := c.DB.Exec(`INSERT INTO roles(tenant_id,key,name,description,base_role_id) VALUES(?,?,?,?,?)`, c.Tenant(), key, in.Name, in.Description, in.BaseRoleID)
	if err != nil {
		return nil, err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	if err := c.audit("role.create", "role", id, c.User.Name+" created the role "+in.Name, changes(change{Field: "name", From: nil, To: in.Name})); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.roleAnswer(id)
}

func (c *Ctx) roleAnswer(id int64) (any, error) {
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	m := s.byID[id]
	if m == nil {
		return nil, c.NotFound()
	}
	return map[string]any{"role": c.roleItem(s, m)}, nil
}

// putRole: PUT T/roles/{id} (role.manage): name, description and base, with the version read.
func putRole(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in roleBody
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	m := s.byID[id]
	if m == nil {
		return nil, c.NotFound()
	}
	if m.System {
		return nil, c.Fail(422, "roleLocked", "The role "+m.Name+" is a system role and cannot be changed.", "Rollen "+m.Name+" er en systemrolle og kan ikke endres.")
	}
	if err := c.checkRoleBody(s, &in, id); err != nil {
		return nil, err
	}
	if m.Version != in.Version {
		current, err := c.roleAnswer(id)
		if err != nil {
			return nil, err
		}
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: current,
			Message: c.Say("Someone else changed this role. Reload and try again.", "Noen andre har endret denne rollen. Last inn på nytt og prøv igjen.")}
	}
	var cs []change
	if in.Name != m.Name {
		cs = append(cs, change{Field: "name", From: m.Name, To: in.Name})
	}
	if in.Description != m.Description {
		cs = append(cs, change{Field: "description", From: m.Description, To: in.Description})
	}
	if in.BaseRoleID != m.Base {
		cs = append(cs, change{Field: "base", From: s.byID[m.Base].Name, To: s.byID[in.BaseRoleID].Name})
	}
	if len(cs) > 0 {
		if _, err := c.DB.Exec(`UPDATE roles SET name=?,description=?,base_role_id=?,version=version+1 WHERE id=?`, in.Name, in.Description, in.BaseRoleID, id); err != nil {
			return nil, err
		}
		after := s.with(nil)
		after.byID[id].Base = in.BaseRoleID
		if err := c.selfLockout(s, after); err != nil {
			return nil, err
		}
	}
	if err := c.audit("role.update", "role", id, c.User.Name+" changed the role "+m.Name, changes(cs...)); err != nil {
		return nil, err
	}
	return c.roleAnswer(id)
}

// deleteRole: DELETE T/roles/{id} (role.manage). A role that members or open invitations
// still use is 409 roleInUse with the count; old invitations keep the base role.
func deleteRole(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	m := s.byID[id]
	if m == nil {
		return nil, c.NotFound()
	}
	if m.System {
		return nil, c.Fail(422, "roleLocked", "The role "+m.Name+" is a system role and cannot be deleted.", "Rollen "+m.Name+" er en systemrolle og kan ikke slettes.")
	}
	var pending int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM invitations WHERE role_id=? AND status='pending'`, id).Scan(&pending); err != nil {
		return nil, err
	}
	if n := m.Members + pending; n > 0 {
		p := c.Fail(409, "roleInUse",
			"This role is still used by "+usersOfRole(m.Members, pending, "member", "members", "open invitation", "open invitations", " and ")+". Give them another role first.",
			"Denne rollen brukes fortsatt av "+usersOfRole(m.Members, pending, "medlem", "medlemmer", "åpen invitasjon", "åpne invitasjoner", " og ")+". Gi dem en annen rolle først.")
		p.Current = map[string]any{"count": n, "members": m.Members, "invitations": pending}
		return nil, p
	}
	if _, err := c.DB.Exec(`UPDATE invitations SET role_id=? WHERE role_id=?`, m.Base, id); err != nil {
		return nil, err
	}
	if _, err := c.DB.Exec(`DELETE FROM role_permissions WHERE role_id=?`, id); err != nil {
		return nil, err
	}
	if _, err := c.DB.Exec(`DELETE FROM roles WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.audit("role.delete", "role", id, c.User.Name+" deleted the role "+m.Name, nil); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true}, nil
}

// usersOfRole says "2 members and 1 open invitation", without the part that is zero.
func usersOfRole(members, invitations int, member, manyMembers, invitation, manyInvitations, and string) string {
	parts := []string{}
	if members > 0 {
		parts = append(parts, plural(members, member, manyMembers))
	}
	if invitations > 0 {
		parts = append(parts, plural(invitations, invitation, manyInvitations))
	}
	return strings.Join(parts, and)
}
