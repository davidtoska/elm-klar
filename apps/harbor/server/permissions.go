package main

import (
	"sort"
	"strings"
	_ "time/tzdata" // the zone database travels with the binary: Windows has none
)

// Permissions are generated from the catalogue: `<kind>.<action>` is allowed for the roles
// the catalogue names, so a role added to an action there is enough. The names below are the
// ones a route may use without a catalogue entry:
//
//	none      no session needed (health, sign-in, contract)
//	signedIn  any signed-in member; the handler narrows by scope and record
//	command   the wrapper reads the kind and the action from the request and requires
//	          `<kind>.<action>` (the command routes of the table in routes.go)
//	read      the wrapper takes the kind from the path and requires its area read permission
//	          (areaOf below); a kind without an area needs only a session
var permissions = buildPermissions()

func buildPermissions() map[string][]string {
	out := map[string][]string{}
	for _, kind := range resourceKinds {
		if create, ok := createAction(kind); ok {
			out[kind+".create"] = create.Roles
		}
		for _, a := range actionCatalog(kind) {
			if a.ID == "create" {
				continue // execute creates through createAction only
			}
			out[kind+"."+a.ID] = a.Roles
		}
	}
	out["purchases.create"] = roles("procurement") // the replenishment command (P/replenishment/commands)
	return out
}

func roles(list string) []string { return strings.Fields(list) }

// handWritten are the sixteen permissions that are not actions (SPEC section 2). They are kept
// apart from `permissions` so the write-permission test walks only real actions.
var handWritten = map[string][]string{
	"sales.read":         roles("sales commercial procurement warehouse planner quality finance manager auditor customer"),
	"supply.read":        roles("procurement warehouse planner quality finance manager auditor supplier"),
	"replenishment.read": roles("procurement warehouse planner quality finance manager auditor"),
	"stock.read":         roles("sales commercial procurement warehouse planner quality finance manager auditor"),
	"delivery.read":      roles("sales commercial procurement warehouse planner quality finance manager auditor customer"),
	"finance.read":       roles("sales commercial finance manager auditor customer"),
	"quality.read":       roles("sales warehouse planner quality finance manager auditor customer"),
	// Cost on products and purchases, and the margin on what is sold.
	"margin.read":        roles("sales commercial procurement finance manager auditor"),
	"reports.read":       roles("sales commercial procurement warehouse planner quality finance manager auditor"),
	"audit.read":         roles("manager auditor admin"),
	"admin.people":       roles("admin"),
	"admin.policies":     roles("admin"),
	"admin.integrations": roles("admin"),
	"export.csv":         roles("sales commercial procurement warehouse planner quality finance manager auditor admin"),
	"workflow.edit":      roles("admin manager"),
	"comments.write":     roles("sales commercial procurement warehouse planner quality finance manager customer"),
}

// areaOf maps a record kind to the read permission of its area. A kind that is absent (products,
// documents, notifications, workflow definitions) needs only a session; the scope rules of
// canRead and scopeSQL still apply to every record.
var areaOf = map[string]string{
	"customers": "sales.read", "requests": "sales.read", "quotations": "sales.read", "orders": "sales.read", "order-changes": "sales.read",
	"suppliers": "supply.read", "purchases": "supply.read", "rfqs": "supply.read", "offers": "supply.read",
	"stock": "stock.read", "warehouses": "stock.read", "receipts": "stock.read", "transfers": "stock.read", "counts": "stock.read",
	"shipments": "delivery.read", "work-items": "delivery.read", "projects": "delivery.read", "bookings": "delivery.read",
	"invoices": "finance.read", "credits": "finance.read", "payments": "finance.read",
	"returns": "quality.read", "incidents": "quality.read",
	"price-lists": "margin.read", "price-changes": "margin.read", "imports": "margin.read",
	"memberships": "admin.people", "policies": "audit.read",
	"connectors": "admin.integrations", "outbox": "admin.integrations", "bulk-jobs": "admin.integrations",
}

// readPermission is what a GET of the kind needs ("" when only a session is needed).
func readPermission(kind string) string { return areaOf[kind] }

// forbidden refuses a person without the permission, in the words of the table of permissions.
func forbidden(permission string) error {
	kind, action, _ := strings.Cut(permission, ".")
	name := actionName(kind, action)
	for _, right := range areaRights {
		if right.name == permission {
			name = say(right.text.En, right.text.Nb)
		}
	}
	return fail(403, "forbidden", sayf("Your role does not have the right \"%s\".", "Rollen din har ikke rettigheten «%s».", name))
}

// can reports whether the actor's role holds the named permission. An unknown name is false.
func can(a Actor, permission string) bool {
	if roles, ok := handWritten[permission]; ok {
		return contains(roles, a.Role)
	}
	return contains(permissions[permission], a.Role)
}

// permissionsOf lists every permission the actor holds, sorted: the hand-written ones and one
// `<kind>.<action>` per action the catalogue gives the role.
func permissionsOf(a Actor) []string {
	out := []string{}
	for name := range handWritten {
		if can(a, name) {
			out = append(out, name)
		}
	}
	for name, held := range permissions {
		if contains(held, a.Role) {
			out = append(out, name)
		}
	}
	sort.Strings(out)
	return out
}
