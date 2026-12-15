package main

// Permissions are generated from the catalogue: `<kind>.<action>` is allowed for the roles
// the catalogue names, so a role added to an action there is enough. The names below are the
// ones a route may use without a catalogue entry:
//
//	none      no session needed (health, sign-in, contract)
//	signedIn  any signed-in member; the handler narrows by scope and record
//	command   the wrapper reads the kind and the action from the request and requires
//	          `<kind>.<action>` (the command routes of the table in routes.go)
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
	return out
}

// can reports whether the actor's role holds the named permission. An unknown name is false.
func can(a Actor, permission string) bool {
	return contains(permissions[permission], a.Role)
}
