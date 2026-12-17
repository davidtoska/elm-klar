package main

import "sort"

// Roles of ledger.md section 2. A role is a set of named permissions; a route names the
// permission it needs and never a role.
const (
	roleAdmin      = "admin"
	roleController = "controller"
	roleAccountant = "accountant"
	roleSales      = "sales"
	roleAuditor    = "auditor"
)

var roles = []string{roleAdmin, roleController, roleAccountant, roleSales, roleAuditor}

var (
	staff      = []string{roleAdmin, roleController, roleAccountant}
	seniors    = []string{roleAdmin, roleController}
	readers    = []string{roleAdmin, roleController, roleAccountant, roleAuditor}
	everyone   = roles
	sellers    = []string{roleAdmin, roleController, roleAccountant, roleSales}
	adminsOnly = []string{roleAdmin}
)

// permissions maps each of the 30 permissions to the roles that hold it. All are declared
// here, also those whose routes arrive in later slices, so the matrix never changes shape.
var permissions = map[string][]string{
	"ledger.read":         readers,
	"customer.read":       everyone,
	"invoice.read":        everyone,
	"supplier.read":       readers,
	"bill.read":           readers,
	"bank.read":           readers,
	"account.manage":      staff,
	"journal.post":        staff,
	"journal.reverse":     seniors,
	"customer.manage":     sellers,
	"product.manage":      staff,
	"invoice.draft":       sellers,
	"invoice.issue":       sellers,
	"invoice.credit":      staff,
	"payment.register":    staff,
	"reminder.send":       sellers,
	"supplier.manage":     staff,
	"bill.enter":          staff,
	"bill.approve":        seniors,
	"bank.import":         staff,
	"bank.reconcile":      staff,
	"bankrule.manage":     staff,
	"period.requestClose": staff,
	"period.approve":      seniors,
	"period.reopen":       adminsOnly,
	"vat.file":            seniors,
	"audit.read":          {roleAdmin, roleController, roleAuditor},
	"user.manage":         adminsOnly,
	"company.manage":      adminsOnly,
	"role.manage":         adminsOnly,
}

func roleHas(role, permission string) bool {
	if allowed, known := cachedGrant(role, permission); known {
		return allowed
	}
	for _, r := range permissions[permission] {
		if r == role {
			return true
		}
	}
	return false
}

func validRole(role string) bool {
	for _, r := range roles {
		if r == role {
			return true
		}
	}
	return false
}

func (u *User) can(permission string) bool { return roleHas(u.Role, permission) }

// require is for a rule inside a handler that depends on more than the route's permission.
func (c *Ctx) require(permission string) error {
	if c.user == nil || !c.user.can(permission) {
		return fail(403, "forbidden", "Your role may not do this.")
	}
	return nil
}

// permissionsOf lists the permissions of a user, sorted; the client only uses them to hide
// or disable controls.
func permissionsOf(u *User) []string {
	out := []string{}
	for p := range permissions {
		if u.can(p) {
			out = append(out, p)
		}
	}
	sort.Strings(out)
	return out
}
