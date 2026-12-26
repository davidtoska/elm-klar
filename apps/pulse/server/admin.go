package main

import (
	"database/sql"
	"errors"
	"fmt"
	"slices"
	"sort"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Administration (plan screen 31): one person's record with the team rows, deactivating, a team's
// members seen from the team, and the role table.

// lastSignInColumn is the moment of a person's latest sign-in, read from the audit trail.
const lastSignInColumn = `(SELECT MAX(a.at) FROM klar_audit a WHERE a.user_id=users.id AND a.action='auth.login')`

// userFields is the whitelist of the users list's rule= filter.
var userFields = map[string]ruleField{
	"role":  {kind: kindChoice, column: "role", choices: []string{roleAdmin, roleLead, roleEngineer, roleComms, roleViewer}},
	"state": {kind: kindChoice, column: "active", choices: []string{"active", "inactive"}, convert: userState},
	"team":  {kind: kindText, column: "t.key", exists: "SELECT 1 FROM team_members m JOIN teams t ON t.id=m.team_id WHERE m.user_id=users.id"},
}

func userState(v string) (any, bool) {
	switch strings.TrimSpace(v) {
	case "active":
		return 1, true
	case "inactive":
		return 0, true
	}
	return nil, false
}

type userTeamIn struct {
	TeamID int64 `json:"teamId"`
	IsLead bool  `json:"isLead"`
}

type userBody struct {
	Name     string       `json:"name"`
	Email    string       `json:"email"`
	Role     string       `json:"role"`
	TimeZone string       `json:"timeZone"`
	Title    string       `json:"title"`
	Teams    []userTeamIn `json:"teams"`
	Version  int          `json:"version"`
}

// loadUserRow reads one person for the administration, active or not.
func (c *Ctx) loadUserRow(id int64) (userRow, error) {
	var u userRow
	var last sql.NullString
	err := c.DB.QueryRow(`SELECT id,name,email,role,title,time_zone,active,version,`+lastSignInColumn+` FROM users WHERE id=?`, id).
		Scan(&u.ID, &u.Name, &u.Email, &u.Role, &u.Title, &u.TimeZone, &u.Active, &u.Version, &last)
	if errors.Is(err, sql.ErrNoRows) {
		return u, c.NotFound()
	}
	if err != nil {
		return u, err
	}
	if last.Valid {
		ms := stampMillis(last.String)
		u.LastSignIn = &ms
	}
	u.Teams, err = teamsOf(c.DB, id)
	return u, err
}

func (s *Server) getUser(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	u, err := c.loadUserRow(id)
	if err != nil {
		return nil, err
	}
	u.Duties, err = c.dutiesOf(id)
	return u, err
}

// dutyOut is a schedule or an escalation policy that counts on a person; now says they are on call in it.
type dutyOut struct {
	Kind string `json:"kind"`
	Name string `json:"name"`
	Now  bool   `json:"now"`
}

// dutiesOf is where a person stands in a rotation, has an override ahead, or is a level of a policy: what
// loses its person when the account is closed.
func (c *Ctx) dutiesOf(id int64) ([]dutyOut, error) {
	now := c.Now()
	scs, err := loadSchedules(c.DB, now)
	if err != nil {
		return nil, err
	}
	out := []dutyOut{}
	for _, sc := range scs {
		in := false
		for _, l := range sc.Layers {
			in = in || slices.Contains(l.Members, id)
		}
		for _, o := range sc.Overrides {
			in = in || o.UserID == id
		}
		if in {
			out = append(out, dutyOut{"schedule", sc.Name, sc.onCall(now).UserID == id})
		}
	}
	rows, err := c.DB.Query(`SELECT DISTINCT p.name FROM escalation_levels l JOIN escalation_policies p ON p.id=l.policy_id WHERE l.user_id=? ORDER BY p.name`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		d := dutyOut{Kind: "policy"}
		if err = rows.Scan(&d.Name); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

// otherAdmins counts the active admins besides one person.
func (c *Ctx) otherAdmins(except int64) (int, error) {
	var n int
	err := c.DB.QueryRow(`SELECT COUNT(*) FROM users WHERE role='admin' AND active=1 AND id<>?`, except).Scan(&n)
	return n, err
}

// checkUser validates a body into field problems; id is 0 for a new person.
func (c *Ctx) checkUser(b *userBody, id int64) error {
	f := c.Fields()
	b.Name = strings.TrimSpace(b.Name)
	b.Email = strings.ToLower(strings.TrimSpace(b.Email))
	b.Title = strings.TrimSpace(b.Title)
	switch {
	case b.Name == "":
		f.Add("name", "Enter a name.", "Skriv inn et navn.")
	case len([]rune(b.Name)) > 120:
		f.Add("name", "Use 120 characters or fewer.", "Bruk høyst 120 tegn.")
	}
	at := strings.Index(b.Email, "@")
	switch {
	case b.Email == "":
		f.Add("email", "Enter an email address.", "Skriv inn en e-postadresse.")
	case at < 1 || at == len(b.Email)-1 || strings.ContainsAny(b.Email, " ,;") || len(b.Email) > 200:
		f.Add("email", "Enter a valid email address.", "Skriv inn en gyldig e-postadresse.")
	default:
		var taken int
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM users WHERE lower(email)=? AND id<>?`, b.Email, id).Scan(&taken); err != nil {
			return err
		}
		if taken > 0 {
			f.Add("email", "That email address is already used by someone else.", "Den e-postadressen brukes allerede av noen andre.")
		}
	}
	if !slices.Contains(everyone, b.Role) {
		f.Add("role", "Choose a role.", "Velg en rolle.")
	}
	if !slices.Contains(timeZones, b.TimeZone) {
		f.Add("timeZone", "Choose one of the listed time zones.", "Velg en av tidssonene i listen.")
	}
	if len([]rune(b.Title)) > 120 {
		f.Add("title", "Use 120 characters or fewer.", "Bruk høyst 120 tegn.")
	}
	if len(b.Teams) > 20 {
		f.Add("teams", "No more than 20 teams.", "Ikke mer enn 20 team.")
	}
	seen := map[int64]bool{}
	for i, t := range b.Teams {
		path := "teams." + strconv.Itoa(i) + ".teamId"
		var n int
		if err := c.DB.QueryRow(`SELECT COUNT(*) FROM teams WHERE id=?`, t.TeamID).Scan(&n); err != nil {
			return err
		}
		switch {
		case n == 0:
			f.Add(path, "Choose a team.", "Velg et team.")
		case seen[t.TeamID]:
			f.Add(path, "This team is already on the list.", "Dette teamet står allerede på listen.")
		}
		seen[t.TeamID] = true
	}
	if id != 0 && b.Role != roleAdmin {
		var role string
		var active bool
		if err := c.DB.QueryRow(`SELECT role,active FROM users WHERE id=?`, id).Scan(&role, &active); err == nil && role == roleAdmin && active {
			n, err := c.otherAdmins(id)
			if err != nil {
				return err
			}
			if n == 0 {
				f.Add("role", "This is the last admin. Make someone else an admin first.", "Dette er den siste administratoren. Gjør noen andre til administrator først.")
			}
		}
	}
	return f.Err()
}

// writeUserTeams replaces the teams of a person. The members of a team are edited from the team too, so a team that
// gains or loses the person, or its lead, gets a new version: whoever has it open meets a conflict.
func (c *Ctx) writeUserTeams(id int64, old []UserTeam, rows []userTeamIn) error {
	was, is := map[int64]bool{}, map[int64]bool{}
	for _, t := range old {
		was[t.ID] = t.IsLead
	}
	for _, t := range rows {
		is[t.TeamID] = t.IsLead
	}
	if err := c.newVersions("teams", changedKeys(was, is)); err != nil {
		return err
	}
	if _, err := c.DB.Exec(`DELETE FROM team_members WHERE user_id=?`, id); err != nil {
		return err
	}
	for _, t := range rows {
		if _, err := c.DB.Exec(`INSERT INTO team_members(team_id,user_id,is_lead) VALUES(?,?,?)`, t.TeamID, id, t.IsLead); err != nil {
			return err
		}
	}
	return nil
}

// changedKeys is the keys that only one of the sides has, or that have another value there.
func changedKeys(was, is map[int64]bool) []int64 {
	out := []int64{}
	for id, lead := range was {
		if now, ok := is[id]; !ok || now != lead {
			out = append(out, id)
		}
	}
	for id := range is {
		if _, ok := was[id]; !ok {
			out = append(out, id)
		}
	}
	return out
}

func (c *Ctx) newVersions(table string, ids []int64) error {
	for _, id := range ids {
		if _, err := c.DB.Exec(`UPDATE `+table+` SET version=version+1 WHERE id=?`, id); err != nil {
			return err
		}
	}
	return nil
}

func (s *Server) createUser(c *Ctx) (any, error) {
	var b userBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	if err := c.checkUser(&b, 0); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO users(email,name,role,title,time_zone,active,password_hash,version,created_at) VALUES(?,?,?,?,?,1,'',1,?)`,
		b.Email, b.Name, b.Role, b.Title, b.TimeZone, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.writeUserTeams(id, nil, b.Teams); err != nil {
		return nil, err
	}
	if err = c.Audit("user.create", "user", id, "Created user "+b.Name, []klar.Change{
		{Field: "role", From: nil, To: b.Role}, {Field: "email", From: nil, To: b.Email},
		{Field: "teams", From: []string{}, To: c.teamNames(b.Teams)}}); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.loadUserRow(id)
}

// teamNames is the names of the teams of a row list, in the order of the rows, for the audit detail.
func (c *Ctx) teamNames(rows []userTeamIn) []string {
	out := []string{}
	for _, t := range rows {
		var name string
		_ = c.DB.QueryRow(`SELECT name FROM teams WHERE id=?`, t.TeamID).Scan(&name)
		if t.IsLead {
			name += " (lead)"
		}
		out = append(out, name)
	}
	sort.Strings(out)
	return out
}

func teamLabels(teams []UserTeam) []string {
	out := []string{}
	for _, t := range teams {
		n := t.Name
		if t.IsLead {
			n += " (lead)"
		}
		out = append(out, n)
	}
	sort.Strings(out)
	return out
}

func (s *Server) updateUser(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	old, err := c.loadUserRow(id)
	if err != nil {
		return nil, err
	}
	var b userBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if b.Version != old.Version {
		p := c.Fail(409, "conflict", "Someone else saved this person first.", "Noen andre lagret denne personen først.")
		p.Current = old
		return nil, p
	}
	if err = c.checkUser(&b, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE users SET name=?,email=?,role=?,title=?,time_zone=?,version=version+1 WHERE id=?`, b.Name, b.Email, b.Role, b.Title, b.TimeZone, id); err != nil {
		return nil, err
	}
	if err = c.writeUserTeams(id, old.Teams, b.Teams); err != nil {
		return nil, err
	}
	changes := []klar.Change{}
	add := func(field string, from, to any) {
		if fmt.Sprint(from) != fmt.Sprint(to) {
			changes = append(changes, klar.Change{Field: field, From: from, To: to})
		}
	}
	add("name", old.Name, b.Name)
	add("email", old.Email, b.Email)
	add("role", old.Role, b.Role)
	add("title", old.Title, b.Title)
	add("timeZone", old.TimeZone, b.TimeZone)
	add("teams", teamLabels(old.Teams), c.teamNames(b.Teams))
	if err = c.Audit("user.update", "user", id, "Updated user "+b.Name, changes); err != nil {
		return nil, err
	}
	return c.loadUserRow(id)
}

// deactivateUser ends a person's access: the account is closed and every session of it ends. The
// last active admin and the person asking cannot be deactivated.
func (s *Server) deactivateUser(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	u, err := c.loadUserRow(id)
	if err != nil {
		return nil, err
	}
	if !u.Active {
		return nil, c.Fail(409, "inactive", "This person is already deactivated.", "Denne personen er allerede deaktivert.")
	}
	if id == c.User.ID {
		return nil, c.Fail(409, "self", "You cannot deactivate yourself.", "Du kan ikke deaktivere deg selv.")
	}
	if u.Role == roleAdmin {
		n, err := c.otherAdmins(id)
		if err != nil {
			return nil, err
		}
		if n == 0 {
			return nil, c.Fail(409, "lastAdmin", "This is the last admin and cannot be deactivated.", "Dette er den siste administratoren og kan ikke deaktiveres.")
		}
	}
	if err = c.setActive(id, false); err != nil {
		return nil, err
	}
	if err = klar.EndSessions(c.DB, id); err != nil {
		return nil, err
	}
	if err = c.Audit("user.deactivate", "user", id, "Deactivated user "+u.Name, []klar.Change{{Field: "active", From: true, To: false}}); err != nil {
		return nil, err
	}
	return c.loadUserRow(id)
}

// activateUser opens a closed account again, with the role, the teams and the password it had. The person
// signs in anew: the old sessions stay ended.
func (s *Server) activateUser(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	u, err := c.loadUserRow(id)
	if err != nil {
		return nil, err
	}
	if u.Active {
		return nil, c.Fail(409, "active", "This person is already active.", "Denne personen er allerede aktiv.")
	}
	if err = c.setActive(id, true); err != nil {
		return nil, err
	}
	if err = c.Audit("user.activate", "user", id, "Activated user "+u.Name, []klar.Change{{Field: "active", From: false, To: true}}); err != nil {
		return nil, err
	}
	return c.loadUserRow(id)
}

// setActive closes or opens an account. A team lists its active people only, so the person's teams have changed too.
func (c *Ctx) setActive(id int64, active bool) error {
	if _, err := c.DB.Exec(`UPDATE users SET active=?,version=version+1 WHERE id=?`, active, id); err != nil {
		return err
	}
	_, err := c.DB.Exec(`UPDATE teams SET version=version+1 WHERE id IN (SELECT team_id FROM team_members WHERE user_id=?)`, id)
	return err
}

type membersBody struct {
	Members []struct {
		UserID int64 `json:"userId"`
		IsLead bool  `json:"isLead"`
	} `json:"members"`
	Version int `json:"version"`
}

func memberLabels(ms []teamMember) []string {
	out := []string{}
	for _, m := range ms {
		n := m.Name
		if m.IsLead {
			n += " (lead)"
		}
		out = append(out, n)
	}
	sort.Strings(out)
	return out
}

// putTeamMembers is PUT /teams/:id/members: the team's whole member list, as the team sees it.
func (s *Server) putTeamMembers(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	teams, err := allTeams(c.DB)
	if err != nil {
		return nil, err
	}
	var old *teamRow
	for i := range teams {
		if teams[i].ID == id {
			old = &teams[i]
		}
	}
	if old == nil {
		return nil, c.NotFound()
	}
	var b membersBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if b.Version != old.Version {
		p := c.Fail(409, "conflict", "Someone else changed this team first.", "Noen andre endret dette teamet først.")
		p.Current = old
		return nil, p
	}
	f := c.Fields()
	seen := map[int64]bool{}
	for i, m := range b.Members {
		path := "members." + strconv.Itoa(i) + ".userId"
		var n int
		if err = c.DB.QueryRow(`SELECT COUNT(*) FROM users WHERE id=? AND active=1`, m.UserID).Scan(&n); err != nil {
			return nil, err
		}
		switch {
		case n == 0:
			f.Add(path, "Choose an active person.", "Velg en aktiv person.")
		case seen[m.UserID]:
			f.Add(path, "This person is already a member.", "Denne personen er allerede medlem.")
		}
		seen[m.UserID] = true
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	// Deactivated people stay in the team as they were: only the active members are the list's to change.
	if _, err = c.DB.Exec(`DELETE FROM team_members WHERE team_id=? AND user_id IN (SELECT id FROM users WHERE active=1)`, id); err != nil {
		return nil, err
	}
	for _, m := range b.Members {
		if _, err = c.DB.Exec(`INSERT INTO team_members(team_id,user_id,is_lead) VALUES(?,?,?)`, id, m.UserID, m.IsLead); err != nil {
			return nil, err
		}
	}
	was, is := map[int64]bool{}, map[int64]bool{}
	for _, m := range old.Members {
		was[m.UserID] = m.IsLead
	}
	for _, m := range b.Members {
		is[m.UserID] = m.IsLead
	}
	// the teams of a person are edited from the person too
	if err = c.newVersions("users", changedKeys(was, is)); err != nil {
		return nil, err
	}
	if err = c.newVersions("teams", []int64{id}); err != nil {
		return nil, err
	}
	after, err := allTeams(c.DB)
	if err != nil {
		return nil, err
	}
	var now teamRow
	for _, t := range after {
		if t.ID == id {
			now = t
		}
	}
	if err = c.Audit("team.members", "team", id, "Changed the members of "+old.Name, []klar.Change{{Field: "members", From: memberLabels(old.Members), To: memberLabels(now.Members)}}); err != nil {
		return nil, err
	}
	return now, nil
}

type roleRow struct {
	Key         string       `json:"key"`
	Permissions int          `json:"permissions"`
	People      []teamMember `json:"people"`
}

type permissionRow struct {
	Key   string   `json:"key"`
	Roles []string `json:"roles"`
}

// getRoles is GET /roles: every permission with the roles that hold it, and every role with its people.
func (s *Server) getRoles(c *Ctx) (any, error) {
	keys := make([]string, 0, len(permissions))
	for k := range permissions {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	perms := []permissionRow{}
	for _, k := range keys {
		perms = append(perms, permissionRow{Key: k, Roles: permissions[k]})
	}
	roles := []roleRow{}
	for _, role := range everyone {
		r := roleRow{Key: role, People: []teamMember{}}
		for _, p := range permissions {
			if slices.Contains(p, role) {
				r.Permissions++
			}
		}
		rows, err := c.DB.Query(`SELECT id,name FROM users WHERE role=? AND active=1 ORDER BY name COLLATE NOCASE`, role)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var m teamMember
			if err = rows.Scan(&m.UserID, &m.Name); err != nil {
				rows.Close()
				return nil, err
			}
			r.People = append(r.People, m)
		}
		rows.Close()
		roles = append(roles, r)
	}
	return map[string]any{"permissions": perms, "roles": roles}, nil
}
