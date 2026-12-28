package main

import "strings"

// The ten theme keys of Klar.Theme: what a person may choose, and an organisation.
var themeKeys = []string{"klar", "ocean", "teal", "indigo", "violet", "plum", "slate", "graphite", "sand", "contrast"}

// getPermissions is the tenant permission catalogue with the five system roles' cells.
func getPermissions(c *Ctx) (any, error) {
	roles := []map[string]any{}
	for _, r := range systemRoles() {
		roles = append(roles, map[string]any{"id": r.ID, "key": r.Key, "name": r.Name, "description": r.Description,
			"locked": true, "permissions": r.Permissions})
	}
	return map[string]any{"groups": tenantGroups, "roles": roles}, nil
}

type demoAccount struct {
	Email, Name, Kind, Role, Tenant, Password string
}

// demoAccounts are the eight demo users (section 2). Passwords are synthetic and listed in the README.
var demoAccounts = []demoAccount{
	{"astrid@fjordbase.example", "Astrid Lund", "staff", "admin", "", "console-admin-1"},
	{"ingrid@fjordbase.example", "Ingrid Solberg", "staff", "support", "", "console-support-1"},
	{"jonas@fjordbase.example", "Jonas Berg", "staff", "billing", "", "console-billing-1"},
	{"marte@fjordbase.example", "Marte Nilsen", "staff", "engineer", "", "console-engineer-1"},
	{"sindre@fjordbase.example", "Sindre Aas", "staff", "viewer", "", "console-viewer-1"},
	{"kari@nordlys.example", "Kari Nordmann", "member", "owner", "nordlys", "console-owner-1"},
	{"ola@nordlys.example", "Ola Hansen", "member", "integrations", "nordlys", "console-integrations-1"},
	{"emma@nordlys.example", "Emma Dahl", "member", "member", "nordlys", "console-member-1"},
}

// demoUsersList exists only with --demo: name, email, scope and role of the eight demo users.
func demoUsersList(c *Ctx) (any, error) {
	items := []map[string]any{}
	for _, d := range demoAccounts {
		var roleName, tenantName string
		var tenantID int64
		err := c.DB.QueryRow(`SELECT COALESCE(r.name,''), COALESCE(t.name,''), COALESCE(t.id,0) FROM users u
LEFT JOIN roles r ON r.id=u.role_id LEFT JOIN tenants t ON t.id=u.tenant_id WHERE u.email=?`, d.Email).Scan(&roleName, &tenantName, &tenantID)
		if err != nil {
			continue
		}
		if d.Kind == "staff" {
			roleName = strings.ToUpper(d.Role[:1]) + d.Role[1:]
		}
		items = append(items, map[string]any{"name": d.Name, "email": d.Email, "scope": d.Kind, "role": d.Role,
			"roleName": roleName, "tenantId": nullable(tenantID), "tenantName": tenantName})
	}
	return map[string]any{"items": items}, nil
}
