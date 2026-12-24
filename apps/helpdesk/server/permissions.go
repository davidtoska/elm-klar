package main

import "sort"

// A role is a set of named permissions and a route names the one it needs (COMMON 1.6).
// Five roles, 35 permissions (plan section 2); TestEveryWriteNeedsItsPermission asserts the
// count. A route with no permission needs only a session.
var allRoles = []string{"observer", "agent", "editor", "lead", "admin"}

var (
	everyone = []string{"observer", "agent", "editor", "lead", "admin"}
	staff    = []string{"agent", "editor", "lead", "admin"}
	editors  = []string{"editor", "lead", "admin"}
	leads    = []string{"lead", "admin"}
	admins   = []string{"admin"}
)

var permissions = map[string][]string{
	// Read-only: every role.
	"ticket.read":   everyone,
	"customer.read": everyone,
	"kb.read":       everyone,
	"macro.read":    everyone,
	"report.read":   everyone,
	// Working the desk: agents and above.
	"ticket.create":     staff,
	"ticket.reply":      staff,
	"ticket.note":       staff,
	"ticket.update":     staff,
	"ticket.assignSelf": staff,
	"macro.use":         staff,
	"assist.use":        staff,
	"view.save":         staff,
	"customer.write":    staff,
	"ticket.export":     staff,
	"customer.export":   staff,
	"kb.write":          staff,
	"automation.read":   staff,
	"demo.simulate":     staff,
	// Knowledge and macros: editors and above.
	"kb.publish":  editors,
	"macro.write": editors,
	"tag.manage":  editors,
	// Team leads and above.
	"ticket.assignAny":   leads,
	"ticket.bulk":        leads,
	"ticket.merge":       leads,
	"view.share":         leads,
	"customer.block":     leads,
	"customer.import":    leads,
	"shift.write":        leads,
	"organisation.write": leads,
	"automation.write":   leads,
	"sla.write":          leads,
	"audit.read":         leads,
	// Administrators.
	"user.manage":  admins,
	"queue.manage": admins,
}

func validRole(role string) bool { return contains(allRoles, role) }

func (u *User) Can(permission string) bool {
	if u == nil {
		return false
	}
	return contains(permissions[permission], u.Role)
}

// permissionList is what GET /api/session tells the client, sorted so it is stable.
func (u *User) permissionList() []string {
	out := []string{}
	for name := range permissions {
		if u.Can(name) {
			out = append(out, name)
		}
	}
	sort.Strings(out)
	return out
}

// require is the check a handler makes for a permission that depends on the record.
func (c *Ctx) require(permission string) error {
	if c.User.Can(permission) {
		return nil
	}
	return c.Fail(403, "forbidden", "Your role may not do this.", "Rollen din har ikke lov til dette.")
}

// rolesAnswer is GET /api/roles: the permission table both ways round.
func rolesAnswer(c *Ctx) (any, error) {
	type roleRow struct {
		Name        string   `json:"name"`
		Permissions []string `json:"permissions"`
	}
	type permissionRow struct {
		Name  string   `json:"name"`
		Roles []string `json:"roles"`
	}
	names := make([]string, 0, len(permissions))
	for name := range permissions {
		names = append(names, name)
	}
	sort.Strings(names)
	roles := []roleRow{}
	for _, role := range allRoles {
		row := roleRow{Name: role, Permissions: []string{}}
		for _, name := range names {
			if contains(permissions[name], role) {
				row.Permissions = append(row.Permissions, name)
			}
		}
		roles = append(roles, row)
	}
	perms := []permissionRow{}
	for _, name := range names {
		perms = append(perms, permissionRow{Name: name, Roles: permissions[name]})
	}
	return map[string]any{"roles": roles, "permissions": perms}, nil
}
