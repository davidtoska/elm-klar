package main

import (
	"database/sql"
	"fmt"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"sort"
	"strings"
)

// ---- roles and permissions (plan section 2) ----

const (
	roleEmployee = "employee"
	roleManager  = "manager"
	roleHR       = "hr"
	rolePayroll  = "payroll"
	roleAuditor  = "auditor"
	roleAdmin    = "admin"
)

var allRoles = []string{roleEmployee, roleManager, roleHR, rolePayroll, roleAuditor, roleAdmin}

var roleLabels = map[string][2]string{
	roleEmployee: {"Employee", "Ansatt"},
	roleManager:  {"Manager", "Leder"},
	roleHR:       {"HR", "HR"},
	rolePayroll:  {"Payroll", "Lønn"},
	roleAuditor:  {"Auditor", "Revisor"},
	roleAdmin:    {"Administrator", "Administrator"},
}

type permission struct {
	Key   string `json:"key"`
	Group string `json:"group"`
	Label string `json:"label"`
	LabNb string `json:"labelNb"`
}

// permissionTable lists the 32 permissions. The default grants are in defaultGrants.
var permissionTable = []permission{
	{"directory.view", "Directory", "See names, titles and departments of everyone", "Se navn, titler og avdelinger for alle"},
	{"profile.editOwn", "Directory", "Edit own phone, address and emergency contacts", "Endre eget telefonnummer, adresse og nærmeste pårørende"},
	{"personal.viewTeam", "Personal data", "See the team's private phone and emergency contacts", "Se teamets private telefon og pårørende"},
	{"personal.viewAll", "Personal data", "See all personal fields of everyone", "Se alle personopplysninger for alle"},
	{"personal.editAll", "Personal data", "Edit all personal fields", "Endre alle personopplysninger"},
	{"employment.viewAll", "Employment", "See contract data and history of everyone", "Se kontraktsdata og historikk for alle"},
	{"employment.propose", "Employment", "Propose a job or pay change for a report", "Foreslå endring av stilling eller lønn for en medarbeider"},
	{"employment.change", "Employment", "Change jobs and terminate employment", "Endre stillinger og avslutte arbeidsforhold"},
	{"compensation.viewTeam", "Compensation", "See the team's pay", "Se teamets lønn"},
	{"compensation.viewAll", "Compensation", "See everyone's pay", "Se lønn for alle"},
	{"compensation.change", "Compensation", "Change pay records", "Endre lønnsposter"},
	{"bands.manage", "Compensation", "Manage salary bands", "Administrere lønnsbånd"},
	{"employee.create", "Directory", "Create employees", "Opprette ansatte"},
	{"org.manage", "Organisation", "Manage departments and shared views", "Administrere avdelinger og delte visninger"},
	{"leave.request", "Leave", "Request and cancel own leave", "Be om og avlyse egen permisjon"},
	{"leave.viewTeam", "Leave", "See the team's leave requests", "Se teamets permisjonssøknader"},
	{"leave.viewAll", "Leave", "See all leave requests", "Se alle permisjonssøknader"},
	{"leave.approve", "Leave", "Approve or reject leave of direct reports", "Godkjenne eller avslå permisjon for egne medarbeidere"},
	{"leave.override", "Leave", "Decide for an approver and act for others", "Avgjøre for en godkjenner og handle på vegne av andre"},
	{"leave.manage", "Leave", "Manage leave types, policies and holidays", "Administrere permisjonstyper, regler og helligdager"},
	{"calendar.view", "Leave", "See the absence calendar", "Se fraværskalenderen"},
	{"reviews.participate", "Reviews", "Fill in own forms and forms one writes", "Fylle ut egne skjemaer og skjemaer man skriver"},
	{"reviews.manage", "Reviews", "Manage review cycles and all forms", "Administrere vurderingssykluser og alle skjemaer"},
	{"checklists.work", "Checklists", "Work on tasks assigned to oneself", "Jobbe med oppgaver tildelt en selv"},
	{"checklists.manage", "Checklists", "Manage all checklist runs", "Administrere alle sjekklister"},
	{"documents.manage", "Documents", "Manage all documents", "Administrere alle dokumenter"},
	{"reports.view", "Reports", "See headcount, turnover and absence reports", "Se rapporter om bemanning, avgang og fravær"},
	{"reports.compensation", "Reports", "See pay figures in reports", "Se lønnstall i rapporter"},
	{"audit.view", "Administration", "See the audit log", "Se revisjonsloggen"},
	{"export.csv", "Administration", "Export lists as CSV", "Eksportere lister som CSV"},
	{"users.manage", "Administration", "Manage user accounts", "Administrere brukerkontoer"},
	{"roles.manage", "Administration", "Change which role holds which permission", "Endre hvilken rolle som har hvilken tillatelse"},
}

// permissionName is what a refusal calls a permission; its key is never in a text.
func permissionName(code string) (en, nb string) {
	for _, p := range permissionTable {
		if p.Key == code {
			return p.Label, p.LabNb
		}
	}
	return "", ""
}

// defaultGrants is the one source of the default role_permissions rows. Migration 4
// inserts them; admin holds every permission and is locked.
var defaultGrants = withAdmin(map[string][]string{
	roleEmployee: {"directory.view", "profile.editOwn", "leave.request", "calendar.view", "reviews.participate", "checklists.work"},
	roleManager: {"directory.view", "profile.editOwn", "personal.viewTeam", "employment.propose", "leave.request", "leave.viewTeam",
		"leave.approve", "calendar.view", "reviews.participate", "checklists.work"},
	roleHR: {"directory.view", "profile.editOwn", "personal.viewAll", "personal.editAll", "employment.viewAll", "employment.change",
		"compensation.viewAll", "compensation.change", "employee.create", "org.manage", "leave.request", "leave.viewAll", "leave.approve",
		"leave.override", "leave.manage", "calendar.view", "reviews.participate", "reviews.manage", "checklists.work", "checklists.manage",
		"documents.manage", "reports.view", "reports.compensation", "audit.view", "export.csv"},
	rolePayroll: {"directory.view", "profile.editOwn", "employment.viewAll", "compensation.viewAll", "compensation.change", "bands.manage",
		"leave.request", "calendar.view", "reviews.participate", "checklists.work", "reports.view", "reports.compensation", "export.csv"},
	roleAuditor: {"directory.view", "employment.viewAll", "leave.viewAll", "calendar.view", "reports.view", "audit.view", "export.csv"},
})

// withAdmin gives admin every permission. It is a function, not an init, because
// migration 4 reads defaultGrants while the package variables are set up.
func withAdmin(grants map[string][]string) map[string][]string {
	all := []string{}
	for _, p := range permissionTable {
		all = append(all, p.Key)
	}
	grants[roleAdmin] = all
	return grants
}

func knownPermission(key string) bool {
	for _, p := range permissionTable {
		if p.Key == key {
			return true
		}
	}
	return false
}

func knownRole(role string) bool {
	for _, r := range allRoles {
		if r == role {
			return true
		}
	}
	return false
}

// migration4Grants is the SQL that inserts the default rows.
func migration4Grants() string {
	var rows []string
	for _, role := range allRoles {
		perms := append([]string{}, defaultGrants[role]...)
		sort.Strings(perms)
		for _, p := range perms {
			rows = append(rows, fmt.Sprintf("('%s','%s')", role, p))
		}
	}
	return "INSERT INTO role_permissions(role, permission) VALUES " + strings.Join(rows, ",") + ";"
}

// ---- the grants of a role ----

// grantsFrom reads what a role holds from role_permissions. A request reads it once, so
// a change of the matrix takes effect with the next request and needs no cache to reload.
func grantsFrom(db DB, role string) (map[string]bool, error) {
	rows, err := db.Query(`SELECT permission FROM role_permissions WHERE role=?`, role)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	grants := map[string]bool{}
	for rows.Next() {
		var perm string
		if err := rows.Scan(&perm); err != nil {
			return nil, err
		}
		grants[perm] = true
	}
	return grants, rows.Err()
}

func (s *Server) grantsOf(role string) map[string]bool {
	grants, _ := grantsFrom(s.db, role)
	return grants
}

func (s *Server) can(role, perm string) bool { return s.grantsOf(role)[perm] }

// can says whether the user's role holds the permission.
func (u *User) can(perm string) bool { return u.Can(perm) }

func permissionsFrom(grants map[string]bool) []string {
	out := []string{}
	for _, p := range permissionTable {
		if grants[p.Key] {
			out = append(out, p.Key)
		}
	}
	return out
}

func (s *Server) permissionsOf(role string) []string { return permissionsFrom(s.grantsOf(role)) }

// ---- GET /api/roles, PUT /api/roles/grants ----

func (s *Server) rolesBody(db DB) (any, error) {
	rows, err := db.Query(`SELECT role, permission FROM role_permissions ORDER BY role, permission`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	grants := map[string][]string{}
	for _, r := range allRoles {
		grants[r] = []string{}
	}
	for rows.Next() {
		var role, perm string
		if err := rows.Scan(&role, &perm); err != nil {
			return nil, err
		}
		grants[role] = append(grants[role], perm)
	}
	roles := []map[string]any{}
	for _, r := range allRoles {
		roles = append(roles, map[string]any{"id": r, "label": roleLabels[r][0], "labelNb": roleLabels[r][1], "locked": r == roleAdmin})
	}
	return map[string]any{"roles": roles, "permissions": permissionTable, "grants": grants}, rows.Err()
}

func (s *Server) listRoles(q *req, db DB) (any, error) { return s.rolesBody(db) }

type grantChange struct {
	Role       string `json:"role"`
	Permission string `json:"permission"`
	Granted    bool   `json:"granted"`
}

// saveGrants applies changed cells of the matrix. admin is locked; directory.view
// stays with every role because nearly every route needs it.
func (s *Server) saveGrants(q *req, db DB) (any, error) {
	var in struct {
		Changes []grantChange `json:"changes"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	for i, c := range in.Changes {
		if !knownRole(c.Role) {
			fields[fmt.Sprintf("changes.%d.role", i)] = q.say("Unknown role.", "Ukjent rolle.")
		}
		if !knownPermission(c.Permission) {
			fields[fmt.Sprintf("changes.%d.permission", i)] = q.say("Unknown permission.", "Ukjent tillatelse.")
		}
	}
	if len(fields) > 0 {
		return nil, fieldErrors(fields)
	}
	for _, c := range in.Changes {
		if c.Role == roleAdmin {
			return nil, httpErr(422, "roleLocked", q.say("The administrator role is locked: its permissions cannot be changed.", "Administratorrollen er låst: tillatelsene kan ikke endres."))
		}
	}
	for i, c := range in.Changes {
		if c.Permission == "directory.view" && !c.Granted {
			return nil, fieldErrors(map[string]string{fmt.Sprintf("changes.%d.permission", i): q.say("Every role keeps this permission.", "Alle roller beholder denne tillatelsen.")})
		}
	}
	changed := []grantChange{}
	for _, c := range in.Changes {
		var res sql.Result
		var err error
		if c.Granted {
			res, err = db.Exec(`INSERT OR IGNORE INTO role_permissions(role, permission) VALUES(?,?)`, c.Role, c.Permission)
		} else {
			res, err = db.Exec(`DELETE FROM role_permissions WHERE role=? AND permission=?`, c.Role, c.Permission)
		}
		if err != nil {
			return nil, err
		}
		if n, _ := res.RowsAffected(); n > 0 {
			changed = append(changed, c)
		}
	}
	if len(changed) == 0 {
		return q.asItIs(s.rolesBody(db))
	}
	if err := q.Audit("roles.grants", "role", 0, fmt.Sprintf("Changed %d role permissions", len(changed)), grantChanges(changed)); err != nil {
		return nil, err
	}
	return s.rolesBody(db)
}

// grantChanges is the detail of a change of the matrix: one line per cell.
func grantChanges(cells []grantChange) []klar.Change {
	out := []klar.Change{}
	for _, c := range cells {
		out = append(out, klar.Change{Field: c.Role + ": " + c.Permission, From: !c.Granted, To: c.Granted})
	}
	return out
}
