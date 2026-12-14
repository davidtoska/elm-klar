package main

import "sort"

// A role is a set of named permissions and a route names the one it needs (COMMON 1.6).
// Helpdesk has three roles today; the observer and editor roles of the plan arrive with
// the slice that needs them and only add names to the lists below.
var allRoles = []string{"agent", "lead", "admin"}

var permissions = map[string][]string{
	// Everyone signed in.
	"session.use":   {"agent", "lead", "admin"},
	"ticket.read":   {"agent", "lead", "admin"},
	"customer.read": {"agent", "lead", "admin"},
	"macro.read":    {"agent", "lead", "admin"},
	"report.read":   {"agent", "lead", "admin"},
	// Agents and above.
	"ticket.create": {"agent", "lead", "admin"},
	"ticket.reply":  {"agent", "lead", "admin"},
	"ticket.update": {"agent", "lead", "admin"},
	"macro.use":     {"agent", "lead", "admin"},
	"view.save":     {"agent", "lead", "admin"},
	// Team leads and above.
	"ticket.assignAny": {"lead", "admin"},
	"view.share":       {"lead", "admin"},
	"macro.write":      {"lead", "admin"},
	"tag.manage":       {"lead", "admin"},
	"sla.write":        {"lead", "admin"},
	"audit.read":       {"lead", "admin"},
	// Administrators.
	"user.manage": {"admin"},
}

func (u *User) can(permission string) bool {
	if u == nil {
		return false
	}
	for _, role := range permissions[permission] {
		if role == u.Role {
			return true
		}
	}
	return false
}

// permissionList is what GET /api/session tells the client, sorted so it is stable.
func (u *User) permissionList() []string {
	out := []string{}
	for name := range permissions {
		if u.can(name) {
			out = append(out, name)
		}
	}
	sort.Strings(out)
	return out
}

// require is the check a handler makes for a permission that depends on the record.
func (c *Ctx) require(permission string) error {
	if c.user.can(permission) {
		return nil
	}
	return fail(403, "forbidden", "Your role may not do this.", "Rollen din har ikke lov til dette.")
}
