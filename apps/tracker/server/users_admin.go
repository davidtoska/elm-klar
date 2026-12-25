package main

import (
	"database/sql"
	"net/http"
	"net/mail"
	"sort"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Administration of people (user.manage): the paged list with inactive people, create, and one
// update that changes the name, title, role or the active state. The demo gives nobody a password.

var userRule = &listRule{filters: map[string][]string{"role": roles, "active": {"0", "1"}}}

var userSorts = map[string]string{"name": "u.name COLLATE NOCASE", "email": "u.email", "role": "u.role", "title": "u.title COLLATE NOCASE"}

type AdminUser struct {
	ID          int64  `json:"id"`
	Name        string `json:"name"`
	Email       string `json:"email"`
	Title       string `json:"title"`
	Role        string `json:"role"`
	Active      bool   `json:"active"`
	Version     int    `json:"version"`
	OpenIssues  int    `json:"openIssues"`
	Deactivated Moment `json:"deactivatedAt"`
}

const adminUserColumns = `u.id,u.name,u.email,u.title,u.role,u.active,u.version,COALESCE(u.deactivated_at,''),
 (SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.assignee=u.id AND i.deleted_at='' AND w.category<>'done')`

func scanAdminUser(rows interface{ Scan(...any) error }) (AdminUser, error) {
	var u AdminUser
	var active int
	var at string
	err := rows.Scan(&u.ID, &u.Name, &u.Email, &u.Title, &u.Role, &active, &u.Version, &at, &u.OpenIssues)
	u.Active, u.Deactivated = active == 1, Moment(at)
	return u, err
}

func (s *Server) adminUsers(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: adminUserColumns, From: `users u`, Sorts: userSorts, Sort: "name", Key: "u.id", PageSize: listPageSize,
	}
	l.Where("u.workspace=?", c.User.Workspace)
	klar.In(l, "u.role", csv(c, "role"))
	if v := c.Param("active"); v != "" {
		l.Where("u.active=?", v)
	}
	l.Search(c.Param("q"), "u.name", "u.email")
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanAdminUser(rows) })
}

func adminUserByID(db DB, workspace, id int64) (AdminUser, error) {
	row := db.QueryRow(`SELECT `+adminUserColumns+` FROM users u WHERE u.id=? AND u.workspace=?`, id, workspace)
	u, err := scanAdminUser(row)
	if err == sql.ErrNoRows {
		return u, errMissing
	}
	return u, err
}

func validEmail(s string) bool {
	a, err := mail.ParseAddress(s)
	return err == nil && a.Address == s && strings.Contains(s, "@") && len(s) <= 120
}

func (s *Server) createUser(c *Ctx) (any, error) {
	var in struct {
		Name  string `json:"name"`
		Email string `json:"email"`
		Title string `json:"title"`
		Role  string `json:"role"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.Name, in.Email, in.Title = strings.TrimSpace(in.Name), strings.ToLower(strings.TrimSpace(in.Email)), strings.TrimSpace(in.Title)
	bad := map[string]string{}
	if n := len([]rune(in.Name)); n < 1 || n > 80 {
		bad["name"] = c.Say("Enter a name of 1 to 80 characters.", "Skriv et navn på 1 til 80 tegn.")
	}
	if !validEmail(in.Email) {
		bad["email"] = c.Say("Enter an email address like name@example.test.", "Skriv en e-postadresse som navn@eksempel.test.")
	}
	if len([]rune(in.Title)) > 80 {
		bad["title"] = c.Say("A title has at most 80 characters.", "En tittel har høyst 80 tegn.")
	}
	if !contains(roles, in.Role) {
		bad["role"] = c.Say("Choose a role.", "Velg en rolle.")
	}
	if _, taken := bad["email"]; !taken {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM users WHERE email=?`, in.Email).Scan(&n)
		if n > 0 {
			bad["email"] = c.Say("Someone already has this email address.", "Noen har allerede denne e-postadressen.")
		}
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	colors := avatarColors
	res, err := c.DB.Exec(`INSERT INTO users(workspace,email,name,role,title,color) VALUES(?,?,?,?,?,?)`,
		c.User.Workspace, in.Email, in.Name, in.Role, in.Title, colors[int(stampSum(in.Email))%len(colors)])
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.Audit("create", "user", id, "Created the user "+in.Name+" as "+in.Role, changeDetail(c, [][3]string{{"name", "", in.Name}, {"email", "", in.Email}, {"role", "", in.Role}, {"title", "", in.Title}})); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return adminUserByID(c.DB, c.User.Workspace, id)
}

func stampSum(s string) int {
	n := 0
	for _, r := range s {
		n += int(r)
	}
	return n
}

// updateUser changes a person. Nobody may demote or deactivate the last active admin or
// themselves; deactivating with "unassign" also takes the person off their open issues.
func (s *Server) updateUser(c *Ctx) (any, error) {
	id, err := pathID(c)
	if err != nil {
		return nil, err
	}
	var in struct {
		Name     Opt[string] `json:"name"`
		Title    Opt[string] `json:"title"`
		Role     Opt[string] `json:"role"`
		Active   Opt[bool]   `json:"active"`
		Unassign bool        `json:"unassign"`
		Version  int         `json:"version"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := adminUserByID(c.DB, c.User.Workspace, id)
	if err != nil {
		return nil, err
	}
	if in.Version != 0 && in.Version != cur.Version {
		p := c.Fail(http.StatusConflict, "conflict", "This person changed after you opened them.", "Denne personen ble endret etter at du åpnet vedkommende.")
		p.Current = cur
		return nil, p
	}
	next := cur
	bad := map[string]string{}
	if in.Name.Set {
		next.Name = strings.TrimSpace(in.Name.Value)
		if n := len([]rune(next.Name)); n < 1 || n > 80 {
			bad["name"] = c.Say("Enter a name of 1 to 80 characters.", "Skriv et navn på 1 til 80 tegn.")
		}
	}
	if in.Title.Set {
		next.Title = strings.TrimSpace(in.Title.Value)
		if len([]rune(next.Title)) > 80 {
			bad["title"] = c.Say("A title has at most 80 characters.", "En tittel har høyst 80 tegn.")
		}
	}
	if in.Role.Set {
		next.Role = in.Role.Value
		if !contains(roles, next.Role) {
			bad["role"] = c.Say("Choose a role.", "Velg en rolle.")
		}
	}
	if in.Active.Set {
		next.Active = in.Active.Value
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	losesAdmin := cur.Active && cur.Role == roleAdmin && (!next.Active || next.Role != roleAdmin)
	if losesAdmin {
		var others int
		_ = c.DB.QueryRow(`SELECT count(*) FROM users WHERE role='admin' AND active=1 AND id<>? AND workspace=?`, id, c.User.Workspace).Scan(&others)
		if others == 0 {
			p := c.Fail(http.StatusConflict, "lastAdmin", "The workspace needs at least one active administrator.", "Arbeidsområdet trenger minst én aktiv administrator.")
			if next.Role != roleAdmin {
				p.Fields = map[string]string{"role": p.Message}
			}
			return nil, p
		}
	}
	if id == c.User.ID && (next.Role != cur.Role || !next.Active) {
		p := c.Fail(http.StatusConflict, "self", "You cannot change your own role or deactivate yourself.", "Du kan ikke endre din egen rolle eller deaktivere deg selv.")
		if next.Role != cur.Role {
			p.Fields = map[string]string{"role": p.Message}
		}
		return nil, p
	}
	stamp := stamp(c.Now())
	deactivated := ""
	if !next.Active {
		deactivated = string(cur.Deactivated)
		if cur.Active {
			deactivated = stamp
		}
	}
	if _, err = c.DB.Exec(`UPDATE users SET name=?,title=?,role=?,active=?,deactivated_at=NULLIF(?,''),version=version+1 WHERE id=?`,
		next.Name, next.Title, next.Role, b2i(next.Active), deactivated, id); err != nil {
		return nil, err
	}
	unassigned := 0
	if cur.Active && !next.Active && in.Unassign {
		res, err := c.DB.Exec(`UPDATE issues SET assignee=NULL WHERE assignee=? AND deleted_at='' AND status IN (SELECT key FROM workflow_statuses w WHERE w.project=issues.project AND w.category<>'done')`, id)
		if err != nil {
			return nil, err
		}
		n, _ := res.RowsAffected()
		unassigned = int(n)
	}
	list := [][3]string{{"name", cur.Name, next.Name}, {"title", cur.Title, next.Title}, {"role", cur.Role, next.Role}, {"active", boolText(cur.Active), boolText(next.Active)}}
	if unassigned > 0 {
		list = append(list, [3]string{"unassigned", "0", itoa(int64(unassigned))})
	}
	what := "Changed the user " + next.Name
	switch {
	case cur.Active && !next.Active:
		what = "Deactivated the user " + next.Name
	case !cur.Active && next.Active:
		what = "Reactivated the user " + next.Name
	case cur.Role != next.Role:
		what = "Changed the role of " + next.Name + " from " + cur.Role + " to " + next.Role
	}
	if err = c.Audit("update", "user", id, what, changeDetail(c, list)); err != nil {
		return nil, err
	}
	return adminUserByID(c.DB, c.User.Workspace, id)
}

func boolText(b bool) string {
	if b {
		return "true"
	}
	return "false"
}

// ---- roles -----------------------------------------------------------------------------------

type RoleRow struct {
	Name        string   `json:"name"`
	Permissions []string `json:"permissions"`
	People      int      `json:"people"`
}

// listRoles answers GET /api/roles: the five roles, the permissions each holds and how many
// active people have it, and the sorted list of all permission names.
func (s *Server) listRoles(c *Ctx) (any, error) {
	counts := map[string]int{}
	rows, err := c.DB.Query(`SELECT role,count(*) FROM users WHERE active=1 AND workspace=? GROUP BY role`, c.User.Workspace)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var role string
		var n int
		if err = rows.Scan(&role, &n); err != nil {
			return nil, err
		}
		counts[role] = n
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	out := []RoleRow{}
	for _, r := range roles {
		out = append(out, RoleRow{Name: r, Permissions: permissionsOf(r), People: counts[r]})
	}
	names := []string{}
	for p := range permissions {
		names = append(names, p)
	}
	sort.Strings(names)
	return map[string]any{"roles": out, "permissions": names, "ownProject": ownProjectNames()}, nil
}

func ownProjectNames() []string {
	out := []string{}
	for p := range ownProjectPermissions {
		out = append(out, p)
	}
	sort.Strings(out)
	return out
}

func pathID(c *Ctx) (int64, error) {
	n, err := strconv.ParseInt(c.R.PathValue("id"), 10, 64)
	if err != nil || n <= 0 {
		return 0, c.NotFound()
	}
	return n, nil
}
