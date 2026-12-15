package main

import (
	"fmt"
	"strings"
	"unicode/utf8"
)

// roleModel is one role of a tenant (a system role or one of its own) with its stored
// grants and denials, as the matrix and the impact need them.
type roleModel struct {
	ID          int64
	Key         string
	Name        string
	Description string
	System      bool
	Base        int64
	Version     int
	Members     int
	Active      int
	rp          map[string]string
}

// roleSet is every role the tenant can give: the five system roles and its own.
type roleSet struct {
	list []*roleModel
	byID map[int64]*roleModel
}

func (c *Ctx) loadRoles() (*roleSet, error) {
	t := c.tenantID
	rows, err := c.db.Query(`SELECT r.id,r.key,r.name,r.description,r.tenant_id IS NULL,COALESCE(r.base_role_id,0),r.version,
(SELECT COUNT(*) FROM users u WHERE u.role_id=r.id AND u.tenant_id=? AND u.kind='member'),
(SELECT COUNT(*) FROM users u WHERE u.role_id=r.id AND u.tenant_id=? AND u.kind='member' AND u.active=1)
FROM roles r WHERE r.tenant_id IS NULL OR r.tenant_id=? ORDER BY r.tenant_id IS NOT NULL, r.id`, t, t, t)
	if err != nil {
		return nil, err
	}
	set := &roleSet{byID: map[int64]*roleModel{}}
	for rows.Next() {
		m := &roleModel{rp: map[string]string{}}
		if err := rows.Scan(&m.ID, &m.Key, &m.Name, &m.Description, &m.System, &m.Base, &m.Version, &m.Members, &m.Active); err != nil {
			_ = rows.Close()
			return nil, err
		}
		set.list = append(set.list, m)
		set.byID[m.ID] = m
	}
	if err := rows.Err(); err != nil {
		_ = rows.Close()
		return nil, err
	}
	_ = rows.Close()
	grants, err := c.db.Query(`SELECT rp.role_id,rp.permission,rp.access FROM role_permissions rp JOIN roles r ON r.id=rp.role_id WHERE r.tenant_id IS NULL OR r.tenant_id=?`, t)
	if err != nil {
		return nil, err
	}
	defer grants.Close()
	for grants.Next() {
		var id int64
		var perm, access string
		if err := grants.Scan(&id, &perm, &access); err != nil {
			return nil, err
		}
		if m := set.byID[id]; m != nil {
			m.rp[perm] = access
		}
	}
	return set, grants.Err()
}

// effective is what a member of the role may do: a system role's grants, or the base role's
// grants with the role's own rows on top (the same rule as memberPerms).
func (s *roleSet) effective(m *roleModel) map[string]bool {
	out := map[string]bool{}
	if !m.System {
		if b := s.byID[m.Base]; b != nil {
			out = s.effective(b)
		}
	}
	for p, a := range m.rp {
		if a == "granted" {
			out[p] = true
		} else if !m.System {
			delete(out, p)
		}
	}
	return out
}

// with copies the set with the changes applied, for the impact and the self-lockout check.
func (s *roleSet) with(changes []matrixChange) *roleSet {
	out := &roleSet{byID: map[int64]*roleModel{}}
	for _, m := range s.list {
		cp := *m
		cp.rp = make(map[string]string, len(m.rp))
		for k, v := range m.rp {
			cp.rp[k] = v
		}
		out.list = append(out.list, &cp)
		out.byID[cp.ID] = &cp
	}
	for _, ch := range changes {
		m := out.byID[ch.RoleID]
		if ch.Access == "inherit" {
			delete(m.rp, ch.Permission)
		} else {
			m.rp[ch.Permission] = ch.Access
		}
	}
	return out
}

func orderedPerms(set map[string]bool) []string {
	out := []string{}
	for _, p := range allTenantPermissions() {
		if set[p] {
			out = append(out, p)
		}
	}
	return out
}

func (c *Ctx) roleItem(s *roleSet, m *roleModel) map[string]any {
	baseName := ""
	if b := s.byID[m.Base]; b != nil {
		baseName = b.Name
	}
	granted, denied := map[string]bool{}, map[string]bool{}
	for p, a := range m.rp {
		if a == "granted" {
			granted[p] = true
		} else {
			denied[p] = true
		}
	}
	inherited := map[string]bool{}
	if b := s.byID[m.Base]; b != nil && !m.System {
		inherited = s.effective(b)
	}
	return map[string]any{"id": m.ID, "name": m.Name, "description": m.Description, "system": m.System,
		"baseId": nullable(m.Base), "baseName": baseName, "version": m.Version, "members": m.Members,
		"granted": orderedPerms(granted), "denied": orderedPerms(denied), "inherited": orderedPerms(inherited),
		"effective": orderedPerms(s.effective(m))}
}

// listRoles: GET T/roles (role.read).
func listRoles(c *Ctx) (any, error) {
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	items := []map[string]any{}
	for _, m := range s.list {
		items = append(items, c.roleItem(s, m))
	}
	return map[string]any{"items": items}, nil
}

// matrixAnswer is the body of GET and PUT T/roles/matrix: the roles with their own and inherited
// cells, and the catalogue of permissions in groups.
func (c *Ctx) matrixAnswer() (map[string]any, error) {
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	roles := []map[string]any{}
	for _, m := range s.list {
		roles = append(roles, c.roleItem(s, m))
	}
	return map[string]any{"roles": roles, "groups": tenantGroups}, nil
}

func getMatrix(c *Ctx) (any, error) { return c.matrixAnswer() }

// getRole: GET T/roles/{id} (role.read). A role of another tenant is 404.
func getRole(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	m := s.byID[id]
	if m == nil {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	return map[string]any{"role": c.roleItem(s, m)}, nil
}

type matrixChange struct {
	RoleID     int64  `json:"roleId"`
	Permission string `json:"permission"`
	Access     string `json:"access"`
	Version    int    `json:"version"`
}

type matrixBody struct {
	Changes []matrixChange `json:"changes"`
}

// checkChanges validates the changes of a save or an impact question. A system role is
// refused, an unknown permission is 422 on its row, and a role of another tenant is 404.
func (c *Ctx) checkChanges(s *roleSet, in matrixBody) error {
	v := fieldErrors{}
	if len(in.Changes) == 0 {
		v.add("changes", c.say("Choose at least one change.", "Velg minst én endring."))
	}
	if len(in.Changes) > 2000 {
		v.add("changes", c.say("Too many changes at once.", "For mange endringer på én gang."))
	}
	if err := v.err(); err != nil {
		return err
	}
	for i, ch := range in.Changes {
		m := s.byID[ch.RoleID]
		if m == nil {
			return fail(404, "notFound", c.msgNotFound())
		}
		if m.System {
			return fail(422, "roleLocked", c.say("The role "+m.Name+" is a system role and cannot be changed.", "Rollen "+m.Name+" er en systemrolle og kan ikke endres."))
		}
		field := fmt.Sprintf("changes.%d.", i)
		if !isTenantPermission(ch.Permission) {
			v.add(field+"permission", c.say("Unknown permission.", "Ukjent tilgang."))
		}
		if ch.Access != "granted" && ch.Access != "denied" && ch.Access != "inherit" {
			v.add(field+"access", c.say("Use granted, denied or inherit.", "Bruk granted, denied eller inherit."))
		}
	}
	return v.err()
}

// selfLockout refuses a change that takes Manage roles away from the caller's own role.
func (c *Ctx) selfLockout(before, after *roleSet) error {
	if c.user.Kind != "member" {
		return nil
	}
	b, a := before.byID[c.user.RoleID], after.byID[c.user.RoleID]
	if b == nil || a == nil {
		return nil
	}
	if before.effective(b)["role.manage"] && !after.effective(a)["role.manage"] {
		return fail(422, "selfLockout", c.say(
			"You cannot remove role.manage from your own role ("+b.Name+").",
			"Du kan ikke fjerne role.manage fra din egen rolle ("+b.Name+")."))
	}
	return nil
}

// putMatrix: PUT T/roles/matrix (role.manage). One save for every changed cell; each role's
// version must be the one the page read.
func putMatrix(c *Ctx) (any, error) {
	var in matrixBody
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	if err := c.checkChanges(s, in); err != nil {
		return nil, err
	}
	for _, ch := range in.Changes {
		if s.byID[ch.RoleID].Version != ch.Version {
			current, err := c.matrixAnswer()
			if err != nil {
				return nil, err
			}
			return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: current,
				Message: c.say("Someone else changed these roles. Reload the matrix and try again.", "Noen andre har endret disse rollene. Last matrisen på nytt og prøv igjen.")}
		}
	}
	if err := c.selfLockout(s, s.with(in.Changes)); err != nil {
		return nil, err
	}
	touched := map[int64]bool{}
	var order []int64
	for _, ch := range in.Changes {
		if ch.Access == "inherit" {
			_, err = c.db.Exec(`DELETE FROM role_permissions WHERE role_id=? AND permission=?`, ch.RoleID, ch.Permission)
		} else {
			_, err = c.db.Exec(`INSERT INTO role_permissions(role_id,permission,access) VALUES(?,?,?) ON CONFLICT(role_id,permission) DO UPDATE SET access=excluded.access`,
				ch.RoleID, ch.Permission, ch.Access)
		}
		if err != nil {
			return nil, err
		}
		if !touched[ch.RoleID] {
			touched[ch.RoleID] = true
			order = append(order, ch.RoleID)
		}
	}
	names := []string{}
	for _, id := range order {
		if _, err := c.db.Exec(`UPDATE roles SET version=version+1 WHERE id=?`, id); err != nil {
			return nil, err
		}
		names = append(names, s.byID[id].Name)
	}
	detail := make([]change, 0, len(in.Changes))
	for _, ch := range in.Changes {
		detail = append(detail, change{Field: s.byID[ch.RoleID].Name + ": " + ch.Permission, From: nil, To: ch.Access})
	}
	if err := c.audit("role.matrix", "role", 0, fmt.Sprintf("%s changed %d permissions of %s", c.user.Name, len(in.Changes), strings.Join(names, ", ")), changes(detail...)); err != nil {
		return nil, err
	}
	return c.matrixAnswer()
}

// matrixImpact: POST T/roles/matrix/impact (role.manage, a query). It answers what the changes
// would do: per change the members whose access really changes, and warnings.
func matrixImpact(c *Ctx) (any, error) {
	var in matrixBody
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	if err := c.checkChanges(s, in); err != nil {
		return nil, err
	}
	after := s.with(in.Changes)
	items := []map[string]any{}
	total := 0
	lost := map[string]bool{}
	for _, ch := range in.Changes {
		b, a := s.byID[ch.RoleID], after.byID[ch.RoleID]
		was, is := s.effective(b)[ch.Permission], after.effective(a)[ch.Permission]
		n := 0
		if was != is {
			n = b.Active
			total += n
			if was && !is {
				lost[ch.Permission] = true
			}
		}
		items = append(items, map[string]any{"roleId": b.ID, "roleName": b.Name, "permission": ch.Permission,
			"access": ch.Access, "membersAffected": n})
	}
	warnings := []string{}
	for _, p := range allTenantPermissions() {
		if !lost[p] {
			continue
		}
		others := false
		for _, m := range after.list {
			if m.ID != ownerRoleID && m.Active > 0 && after.effective(m)[p] {
				others = true
			}
		}
		if !others {
			warnings = append(warnings, c.say("Nobody but Owner would hold "+p+".", "Ingen andre enn eieren ville ha "+p+"."))
		}
	}
	return map[string]any{"items": items, "membersAffected": total, "warnings": warnings}, nil
}

// roleFields reads and checks the body of a create or an update.
type roleBody struct {
	Version     int    `json:"version"`
	Name        string `json:"name"`
	Description string `json:"description"`
	BaseRoleID  int64  `json:"baseRoleId"`
}

func (c *Ctx) checkRoleBody(s *roleSet, in *roleBody, self int64) error {
	in.Name, in.Description = strings.TrimSpace(in.Name), strings.TrimSpace(in.Description)
	v := fieldErrors{}
	if n := utf8.RuneCountInString(in.Name); n < 1 || n > 60 {
		v.add("name", c.say("Enter a name of 1 to 60 characters.", "Skriv inn et navn på 1 til 60 tegn."))
	} else {
		for _, m := range s.list {
			if m.ID != self && strings.EqualFold(m.Name, in.Name) {
				v.add("name", c.say("A role with this name exists.", "Det finnes en rolle med dette navnet."))
			}
		}
	}
	if utf8.RuneCountInString(in.Description) > 200 {
		v.add("description", c.say("Use at most 200 characters.", "Bruk høyst 200 tegn."))
	}
	if b := s.byID[in.BaseRoleID]; b == nil || !b.System {
		v.add("baseRoleId", c.say("Choose one of the system roles as the base.", "Velg en av systemrollene som grunnlag."))
	}
	return v.err()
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
	if err := c.decode(&in); err != nil {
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
	res, err := c.db.Exec(`INSERT INTO roles(tenant_id,key,name,description,base_role_id) VALUES(?,?,?,?,?)`, c.tenantID, key, in.Name, in.Description, in.BaseRoleID)
	if err != nil {
		return nil, err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	if err := c.audit("role.create", "role", id, c.user.Name+" created the role "+in.Name, changes(change{Field: "name", From: nil, To: in.Name})); err != nil {
		return nil, err
	}
	c.status = 201
	return c.roleAnswer(id)
}

func (c *Ctx) roleAnswer(id int64) (any, error) {
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	m := s.byID[id]
	if m == nil {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	return map[string]any{"role": c.roleItem(s, m)}, nil
}

// putRole: PUT T/roles/{id} (role.manage): name, description and base, with the version read.
func putRole(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in roleBody
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	m := s.byID[id]
	if m == nil {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	if m.System {
		return nil, fail(422, "roleLocked", c.say("The role "+m.Name+" is a system role and cannot be changed.", "Rollen "+m.Name+" er en systemrolle og kan ikke endres."))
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
			Message: c.say("Someone else changed this role. Reload and try again.", "Noen andre har endret denne rollen. Last inn på nytt og prøv igjen.")}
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
		if _, err := c.db.Exec(`UPDATE roles SET name=?,description=?,base_role_id=?,version=version+1 WHERE id=?`, in.Name, in.Description, in.BaseRoleID, id); err != nil {
			return nil, err
		}
		after := s.with(nil)
		after.byID[id].Base = in.BaseRoleID
		if err := c.selfLockout(s, after); err != nil {
			return nil, err
		}
	}
	if err := c.audit("role.update", "role", id, c.user.Name+" changed the role "+m.Name, changes(cs...)); err != nil {
		return nil, err
	}
	return c.roleAnswer(id)
}

// deleteRole: DELETE T/roles/{id} (role.manage). A role that members or open invitations
// still use is 409 roleInUse with the count; old invitations keep the base role.
func deleteRole(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	m := s.byID[id]
	if m == nil {
		return nil, fail(404, "notFound", c.msgNotFound())
	}
	if m.System {
		return nil, fail(422, "roleLocked", c.say("The role "+m.Name+" is a system role and cannot be deleted.", "Rollen "+m.Name+" er en systemrolle og kan ikke slettes."))
	}
	var pending int
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM invitations WHERE role_id=? AND status='pending'`, id).Scan(&pending); err != nil {
		return nil, err
	}
	if n := m.Members + pending; n > 0 {
		p := fail(409, "roleInUse", c.say(
			fmt.Sprintf("%d members or open invitations still use this role. Give them another role first.", n),
			fmt.Sprintf("%d medlemmer eller åpne invitasjoner bruker fortsatt denne rollen. Gi dem en annen rolle først.", n))).(*Problem)
		p.Current = map[string]any{"count": n, "members": m.Members, "invitations": pending}
		return nil, p
	}
	if _, err := c.db.Exec(`UPDATE invitations SET role_id=? WHERE role_id=?`, m.Base, id); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`DELETE FROM role_permissions WHERE role_id=?`, id); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`DELETE FROM roles WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.audit("role.delete", "role", id, c.user.Name+" deleted the role "+m.Name, nil); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true}, nil
}

// memberOptions: GET T/members/options?q= (member.read): at most 25 active members for a
// picker, by name or email, optionally leaving out those who already hold a role.
func memberOptions(c *Ctx) (any, error) {
	l := newList(`u.id,u.name,u.email,COALESCE(r.name,'')`, memberFrom, `u.id`, map[string]string{"name": `u.name COLLATE NOCASE`}, "name", "asc")
	l.and(`u.tenant_id = ? AND u.kind = 'member' AND u.active = 1`, c.tenantID)
	l.like(c.str("q"), "u.name", "u.email")
	if v := c.str("notRole"); v != "" {
		var id int64
		if _, err := fmt.Sscan(v, &id); err != nil {
			return nil, fieldErrors{"notRole": c.say("Not a role.", "Ikke en rolle.")}.err()
		}
		l.and(`COALESCE(u.role_id,0) <> ?`, id)
	}
	rows, err := c.db.Query(`SELECT `+l.columns+` FROM `+l.from+l.clause()+` ORDER BY u.name COLLATE NOCASE, u.id LIMIT 25`, l.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id int64
		var name, email, role string
		if err := rows.Scan(&id, &name, &email, &role); err != nil {
			return nil, err
		}
		items = append(items, map[string]any{"id": id, "name": name, "email": email, "roleName": role})
	}
	return map[string]any{"items": items}, rows.Err()
}

// effectiveOf lists a member's permissions with where each comes from: the role's name, or
// "own" for a grant of a custom role itself.
func (c *Ctx) effectiveOf(roleID int64) ([]map[string]any, error) {
	s, err := c.loadRoles()
	if err != nil {
		return nil, err
	}
	out := []map[string]any{}
	m := s.byID[roleID]
	if m == nil {
		return out, nil
	}
	eff := s.effective(m)
	for _, p := range allTenantPermissions() {
		if !eff[p] {
			continue
		}
		from, own := m.Name, false
		if !m.System {
			if m.rp[p] == "granted" {
				from, own = "", true
			} else if b := s.byID[m.Base]; b != nil {
				from = b.Name
			}
		}
		out = append(out, map[string]any{"permission": p, "from": from, "own": own})
	}
	return out, nil
}
