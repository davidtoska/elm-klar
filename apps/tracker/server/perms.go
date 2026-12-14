package main

import (
	"net/http"
	"sort"
	"strings"
)

const (
	roleGuest  = "guest"
	roleViewer = "viewer"
	roleMember = "member"
	roleLead   = "lead"
	roleAdmin  = "admin"
)

// roles lists the five workspace roles, from the least to the most able.
var roles = []string{roleGuest, roleViewer, roleMember, roleLead, roleAdmin}

// signedIn is the permission of a route every signed-in user may use (session, preferences).
const signedIn = "signedIn"

var (
	everyone   = []string{roleGuest, roleViewer, roleMember, roleLead, roleAdmin}
	readers    = []string{roleViewer, roleMember, roleLead, roleAdmin}
	editors    = []string{roleMember, roleLead, roleAdmin}
	leads      = []string{roleLead, roleAdmin}
	onlyAdmins = []string{roleAdmin}
)

// permissions maps each of the 24 named permissions to the roles that hold it. A route names the
// permission it needs; nothing compares roles. For the permissions in ownProjectPermissions a
// lead holds the permission only in the projects the lead leads (projects.lead until S6).
var permissions = map[string][]string{
	"issue.read":      everyone,
	"issue.create":    {roleGuest, roleMember, roleLead, roleAdmin},
	"issue.comment":   {roleGuest, roleMember, roleLead, roleAdmin},
	"issue.editOwn":   {roleGuest},
	"issue.edit":      editors,
	"issue.bulk":      editors,
	"board.move":      editors,
	"issue.rank":      editors,
	"issue.export":    readers,
	"report.read":     readers,
	"view.save":       readers,
	"view.share":      leads,
	"issue.import":    leads,
	"issue.delete":    leads,
	"trash.restore":   leads,
	"sprint.manage":   leads,
	"release.manage":  leads,
	"project.manage":  leads,
	"workflow.manage": leads,
	"board.override":  leads,
	"project.create":  onlyAdmins,
	"user.manage":     onlyAdmins,
	"audit.read":      onlyAdmins,
	"role.read":       readers,
}

// ownProjectPermissions are held by a lead only for projects the lead leads.
var ownProjectPermissions = map[string]bool{
	"sprint.manage": true, "release.manage": true, "project.manage": true, "workflow.manage": true, "board.override": true,
}

func roleHolds(role, permission string) bool {
	if permission == signedIn {
		return true
	}
	for _, r := range permissions[permission] {
		if r == role {
			return true
		}
	}
	return false
}

// can reports whether the user's role holds the permission, anywhere. For a lead's own-project
// permissions it means "in at least the projects the lead leads"; the handler narrows it with
// requireProject.
func (a *Actor) can(permission string) bool { return roleHolds(a.Role, permission) }

// canAny is the route check: one permission of a short list is enough.
func (a *Actor) canAny(list []string) bool {
	for _, p := range list {
		if a.can(p) {
			return true
		}
	}
	return false
}

// permissionsOf lists the permissions of a role, sorted.
func permissionsOf(role string) []string {
	out := []string{}
	for p := range permissions {
		if roleHolds(role, p) {
			out = append(out, p)
		}
	}
	sort.Strings(out)
	return out
}

func forbiddenFor(r *http.Request, a *Actor, list []string) error {
	return fail(403, "forbidden", sayFor(r, "Your role ("+a.Role+") lacks the permission "+strings.Join(list, " or ")+".", "Rollen din ("+a.Role+") mangler tillatelsen "+strings.Join(list, " eller ")+"."))
}

// require is the check inside a handler for a permission the route allowed more than one way.
func (c *Ctx) require(permission string) error {
	if !c.actor.can(permission) {
		return forbiddenFor(c.r, c.actor, []string{permission})
	}
	return nil
}

// requireProject checks a permission against one project: an admin holds it everywhere, a lead
// only where the lead leads the project, and nobody else. A project that does not exist is 404.
func (c *Ctx) requireProject(permission string, project int64) error {
	if err := c.require(permission); err != nil {
		return err
	}
	var lead int64
	if err := c.db.QueryRow(`SELECT COALESCE(lead,0) FROM projects WHERE id=?`, project).Scan(&lead); err != nil {
		return errNotFound
	}
	if ownProjectPermissions[permission] && c.actor.Role == roleLead && lead != c.actor.ID {
		return fail(403, "forbidden", c.say("Your role (lead) holds "+permission+" only in the projects you lead.", "Rollen din (lead) har "+permission+" bare i prosjektene du leder."))
	}
	return nil
}

// leadOf lists the projects the user leads.
func (c *Ctx) leadOf(db DB, userID int64) ([]int64, error) {
	rows, err := db.Query(`SELECT id FROM projects WHERE lead=? ORDER BY id`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []int64{}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}
