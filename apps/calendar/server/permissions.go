package main

import "sort"

// Pseudo-permissions of a route: public, and any signed-in user. Every other value must
// be a name from permissionRoles.
const (
	permNone     = "none"
	permSignedIn = "signedIn"
)

// organisationRoles are the values of work_employees.role. facilities is new (N4a);
// the legacy workplace treats it as employee.
var organisationRoles = []string{"admin", "manager", "employee", "facilities", "auditor"}

const (
	rAdmin, rManager, rEmployee, rFacilities, rAuditor = "admin", "manager", "employee", "facilities", "auditor"
)

// permissionRoles is the table of section 2: permission -> roles that hold it.
var permissionRoles = map[string][]string{
	"calendar.read":     {rAdmin, rManager, rEmployee, rFacilities, rAuditor},
	"calendar.write":    {rAdmin, rManager, rEmployee, rFacilities},
	"directory.read":    {rAdmin, rManager, rEmployee, rFacilities, rAuditor},
	"room.read":         {rAdmin, rManager, rEmployee, rFacilities, rAuditor},
	"room.book":         {rAdmin, rManager, rEmployee, rFacilities},
	"room.manage":       {rAdmin, rFacilities},
	"room.decide":       {rAdmin, rFacilities},
	"booking.manage":    {rAdmin, rManager, rEmployee, rFacilities},
	"booking.manageAny": {rAdmin},
	"people.manage":     {rAdmin},
	"org.manage":        {rAdmin},
	"work.assign":       {rAdmin, rManager},
	"work.approve":      {rAdmin, rManager},
	"report.read":       {rAdmin, rManager, rFacilities, rAuditor},
	"audit.read":        {rAdmin, rAuditor},
	"export.csv":        {rAdmin, rManager, rFacilities, rAuditor},
	"import.run":        {rAdmin, rManager, rEmployee, rFacilities},
}

func knownPermission(name string) bool {
	_, ok := permissionRoles[name]
	return ok
}

func roleHolds(role, permission string) bool {
	for _, r := range permissionRoles[permission] {
		if r == role {
			return true
		}
	}
	return false
}

// permissionsOf lists the permissions of a role, sorted (for GET api/session, N4b).
func permissionsOf(role string) []string {
	list := []string{}
	for name := range permissionRoles {
		if roleHolds(role, name) {
			list = append(list, name)
		}
	}
	sort.Strings(list)
	return list
}

// principal is the signed-in user of a new route.
type principal struct{ Email, Name, Role string }

func (p *principal) can(permission string) bool { return roleHolds(p.Role, permission) }
