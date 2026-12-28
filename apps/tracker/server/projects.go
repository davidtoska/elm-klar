package main

import (
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"regexp"
	"strings"
	"unicode/utf8"
)

// ---- users ---------------------------------------------------------------------------------

type UserRow struct {
	ID     int64  `json:"id"`
	Name   string `json:"name"`
	Email  string `json:"email"`
	Role   string `json:"role"`
	Active bool   `json:"active"`
}

func (s *Server) listUsers(c *Ctx) (any, error) {
	w := &where{}
	w.add("active=1")
	if c.User.Role == roleGuest { // only the people on the guest's own issues
		cond, args := issueScope(c, "i")
		w.add("(id=? OR id IN (SELECT i.reporter FROM issues i WHERE "+cond+") OR id IN (SELECT i.assignee FROM issues i WHERE "+cond+"))", append(append([]any{c.User.ID}, args...), args...)...)
	}
	if q := c.Param("q"); q != "" {
		w.add(`(name LIKE ? ESCAPE '\' OR email LIKE ? ESCAPE '\')`, likePattern(q), likePattern(q))
	}
	if v, ok := projectID(c.DB, c.Param("project")); ok {
		w.add("id IN (SELECT user FROM project_members WHERE project=?)", v)
	}
	rows, err := c.DB.Query(`SELECT id,name,email,role,active FROM users`+w.sql()+` ORDER BY name LIMIT 500`, w.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []UserRow{}
	for rows.Next() {
		var u UserRow
		if err = rows.Scan(&u.ID, &u.Name, &u.Email, &u.Role, &u.Active); err != nil {
			return nil, err
		}
		items = append(items, u)
	}
	return map[string]any{"items": items, "total": len(items)}, rows.Err()
}

// ---- projects ------------------------------------------------------------------------------

type ProjectRow struct {
	ID          int64    `json:"id"`
	Key         string   `json:"key"`
	Name        string   `json:"name"`
	Description string   `json:"description"`
	LeadID      *int64   `json:"leadId"`
	LeadName    string   `json:"leadName"`
	Archived    bool     `json:"archived"`
	Issues      int      `json:"issueCount"`
	OpenIssues  int      `json:"openCount"`
	CreatedAt   Moment   `json:"createdAt"`
	Visibility  string   `json:"visibility"`
	Health      string   `json:"health"`
	HealthWhy   string   `json:"healthWhy"`
	People      []string `json:"people"`
}

const projectSelect = `SELECT p.id,p.key,p.name,p.description,p.lead,COALESCE(u.name,''),p.archived,p.created_at,p.visibility,
 (SELECT count(*) FROM issues i WHERE i.project=p.id AND i.deleted_at = ''),
 (SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.project=p.id AND i.deleted_at = '' AND w.category<>'done')
 FROM projects p LEFT JOIN users u ON u.id=p.lead `

func scanProject(sc interface{ Scan(...any) error }) (ProjectRow, error) {
	var p ProjectRow
	var lead sql.NullInt64
	var archived int
	err := sc.Scan(&p.ID, &p.Key, &p.Name, &p.Description, &lead, &p.LeadName, &archived, &p.CreatedAt, &p.Visibility, &p.Issues, &p.OpenIssues)
	if lead.Valid {
		p.LeadID = &lead.Int64
	}
	p.Archived = archived == 1
	p.People = []string{}
	return p, err
}

// withHealth fills the health and the first members of a project row.
func withHealth(db DB, p *ProjectRow, today string) {
	p.Health, p.HealthWhy = projectHealth(db, p.ID, today)
	rows, err := db.Query(`SELECT u.name FROM project_members m JOIN users u ON u.id=m.user WHERE m.project=? ORDER BY m.is_lead DESC,u.name LIMIT 5`, p.ID)
	if err != nil {
		return
	}
	defer rows.Close()
	for rows.Next() {
		var n string
		if rows.Scan(&n) == nil {
			p.People = append(p.People, n)
		}
	}
}

func (s *Server) listProjects(c *Ctx) (any, error) {
	w := &where{}
	w.scopeProjects(c, "p")
	if c.Param("archived") != "1" {
		w.add("p.archived=0")
	}
	if q := c.Param("q"); q != "" {
		w.add(`(p.name LIKE ? ESCAPE '\' OR p.key LIKE ? ESCAPE '\')`, likePattern(q), likePattern(q))
	}
	rows, err := c.DB.Query(projectSelect+w.sql()+` ORDER BY p.name`, w.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []ProjectRow{}
	for rows.Next() {
		p, err := scanProject(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, p)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	rows.Close()
	today := asOf(c)
	for i := range items {
		withHealth(c.DB, &items[i], today)
		if err = narrowProjects(c, &items[i]); err != nil {
			return nil, err
		}
	}
	return map[string]any{"items": items, "total": len(items)}, nil
}

type LabelRow struct {
	ID      int64  `json:"id"`
	Project int64  `json:"projectId"`
	Name    string `json:"name"`
	Color   string `json:"color"`
	Issues  int    `json:"issueCount"`
}

func labelsOf(db DB, project int64) ([]LabelRow, error) {
	rows, err := db.Query(`SELECT l.id,l.project,l.name,l.color,(SELECT count(*) FROM issue_labels il WHERE il.label=l.id) FROM labels l WHERE l.project=? ORDER BY l.name`, project)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []LabelRow{}
	for rows.Next() {
		var l LabelRow
		if err = rows.Scan(&l.ID, &l.Project, &l.Name, &l.Color, &l.Issues); err != nil {
			return nil, err
		}
		out = append(out, l)
	}
	return out, rows.Err()
}

func (s *Server) listLabels(c *Ctx) (any, error) {
	id, ok := projectID(c.DB, c.Param("project"))
	if !ok {
		return nil, c.Invalid("project", "Name the project.", "Oppgi prosjektet.")
	}
	if err := requireProjectVisible(c, id); err != nil {
		return nil, err
	}
	items, err := labelsOf(c.DB, id)
	narrowLabels(c, items)
	return map[string]any{"items": items, "total": len(items)}, err
}

func membersOf(db DB, project int64) ([]UserRow, error) {
	rows, err := db.Query(`SELECT u.id,u.name,u.email,u.role,u.active FROM project_members m JOIN users u ON u.id=m.user WHERE m.project=? ORDER BY u.name`, project)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []UserRow{}
	for rows.Next() {
		var u UserRow
		if err = rows.Scan(&u.ID, &u.Name, &u.Email, &u.Role, &u.Active); err != nil {
			return nil, err
		}
		out = append(out, u)
	}
	return out, rows.Err()
}

type ProjectDetail struct {
	ProjectRow
	Workflow []StatusInfo `json:"workflow"`
	Members  []UserRow    `json:"members"`
	Labels   []LabelRow   `json:"labels"`
}

// dataClock is the data clock without a request.
func dataClock(db DB) string {
	var v sql.NullString
	_ = db.QueryRow(`SELECT MAX(substr(updated_at,1,10)) FROM issues WHERE deleted_at = ''`).Scan(&v)
	if v.Valid {
		return v.String
	}
	return "1970-01-01"
}

func projectDetail(db DB, id int64) (*ProjectDetail, error) {
	p, err := scanProject(db.QueryRow(projectSelect+`WHERE p.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errMissing
	}
	if err != nil {
		return nil, err
	}
	d := &ProjectDetail{ProjectRow: p}
	withHealth(db, &d.ProjectRow, dataClock(db))
	if d.Workflow, err = workflowOf(db, id); err != nil {
		return nil, err
	}
	if d.Members, err = membersOf(db, id); err != nil {
		return nil, err
	}
	d.Labels, err = labelsOf(db, id)
	return d, err
}

func (s *Server) getProject(c *Ctx) (any, error) {
	id, err := pathProject(c)
	if err != nil {
		return nil, err
	}
	if err = requireProjectVisible(c, id); err != nil {
		return nil, err
	}
	d, err := projectDetail(c.DB, id)
	if err != nil {
		return nil, err
	}
	return d, narrowProject(c, d)
}

var projectKeyPattern = regexp.MustCompile(`^[A-Z][A-Z0-9]{1,5}$`)

func (s *Server) createProject(c *Ctx) (any, error) {
	var in struct {
		Key         string  `json:"key"`
		Name        string  `json:"name"`
		Description string  `json:"description"`
		LeadID      *int64  `json:"leadId"`
		Visibility  string  `json:"visibility"`
		Template    string  `json:"template"`
		Members     []int64 `json:"members"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	bad := map[string]string{}
	if in.Template == "" {
		in.Template = "simple"
	}
	if in.Template != "scrum" && in.Template != "kanban" && in.Template != "simple" {
		bad["template"] = c.Say("Choose Scrum, Kanban or Simple.", "Velg Scrum, Kanban eller Enkel.")
	}
	for _, m := range in.Members {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM users WHERE id=? AND active=1 AND password_hash<>''`, m).Scan(&n)
		if n == 0 {
			bad["members"] = c.Say("Choose active people only.", "Velg bare aktive personer.")
		}
	}
	if in.Visibility == "" {
		in.Visibility = "workspace"
	}
	if in.Visibility != "workspace" && in.Visibility != "private" {
		bad["visibility"] = c.Say("Choose workspace or private.", "Velg arbeidsområde eller privat.")
	}
	key := strings.ToUpper(strings.TrimSpace(in.Key))
	if !projectKeyPattern.MatchString(key) {
		bad["key"] = c.Say("Use 2 to 6 capital letters or digits, starting with a letter.", "Bruk 2 til 6 store bokstaver eller sifre, med en bokstav først.")
	} else {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM projects WHERE key=?`, key).Scan(&n)
		if n > 0 {
			bad["key"] = c.Say("That key is already used.", "Den nøkkelen er allerede i bruk.")
		}
	}
	name := strings.TrimSpace(in.Name)
	if name == "" || utf8.RuneCountInString(name) > 80 {
		bad["name"] = c.Say("Enter a name of 1 to 80 characters.", "Skriv inn et navn på 1 til 80 tegn.")
	}
	if utf8.RuneCountInString(in.Description) > 2000 {
		bad["description"] = c.Say("Use at most 2 000 characters.", "Bruk høyst 2 000 tegn.")
	}
	if in.LeadID != nil {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM users WHERE id=? AND active=1`, *in.LeadID).Scan(&n)
		if n == 0 {
			bad["leadId"] = c.Say("That person does not exist.", "Den personen finnes ikke.")
		}
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	res, err := c.DB.Exec(`INSERT INTO projects(workspace,key,name,description,lead,visibility,template,created_at) VALUES(?,?,?,?,?,?,?,?)`, c.User.Workspace, key, name, in.Description, in.LeadID, in.Visibility, in.Template, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = writeWorkflow(c.DB, id, templateFor(c, in.Template)); err != nil {
		return nil, err
	}
	for _, m := range in.Members {
		if _, err = c.DB.Exec(`INSERT OR IGNORE INTO project_members(project,user) VALUES(?,?)`, id, m); err != nil {
			return nil, err
		}
	}
	if err = finishProject(c.DB); err != nil {
		return nil, err
	}
	if err := c.Audit("create", "project", id, "Created project "+key+" "+name, request(c)); err != nil {
		return nil, err
	}
	d, err := projectDetail(c.DB, id)
	c.Status = http.StatusCreated
	return d, err
}

func (s *Server) updateProject(c *Ctx) (any, error) {
	id, err := pathProject(c)
	if err != nil {
		return nil, err
	}
	if err = requireProject(c, "project.manage", id); err != nil {
		return nil, err
	}
	var in projectInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := projectDetail(c.DB, id)
	if err != nil {
		return nil, err
	}
	if cur.Archived && in.Archived.Set && in.Archived.Value && !in.Name.Set && !in.Description.Set && !in.LeadID.Set && !in.Visibility.Set {
		return asItIs(c, cur, nil)
	}
	if cur.Archived && !(in.Archived.Set && !in.Archived.Value) {
		return nil, requireWritable(c, id)
	}
	if err = projectConflict(c, in, cur); err != nil {
		return nil, err
	}
	bad := map[string]string{}
	visibility := cur.Visibility
	if in.Visibility.Set {
		visibility = in.Visibility.Value
		if visibility != "workspace" && visibility != "private" {
			bad["visibility"] = c.Say("Choose workspace or private.", "Velg arbeidsområde eller privat.")
		}
	}
	name, desc, archived := cur.Name, cur.Description, cur.Archived
	lead := sql.NullInt64{}
	if cur.LeadID != nil {
		lead = sql.NullInt64{Int64: *cur.LeadID, Valid: true}
	}
	if in.Name.Set {
		name = strings.TrimSpace(in.Name.Value)
		if name == "" || utf8.RuneCountInString(name) > 80 {
			bad["name"] = c.Say("Enter a name of 1 to 80 characters.", "Skriv inn et navn på 1 til 80 tegn.")
		}
	}
	if in.Description.Set {
		desc = in.Description.Value
		if utf8.RuneCountInString(desc) > 2000 {
			bad["description"] = c.Say("Use at most 2 000 characters.", "Bruk høyst 2 000 tegn.")
		}
	}
	if in.LeadID.Set {
		lead = sql.NullInt64{}
		if !in.LeadID.Null {
			var n int
			_ = c.DB.QueryRow(`SELECT count(*) FROM users WHERE id=? AND active=1`, in.LeadID.Value).Scan(&n)
			if n == 0 {
				bad["leadId"] = c.Say("That person does not exist.", "Den personen finnes ikke.")
			}
			lead = sql.NullInt64{Int64: in.LeadID.Value, Valid: true}
		}
	}
	if in.Archived.Set {
		archived = in.Archived.Value
		var active int
		_ = c.DB.QueryRow(`SELECT count(*) FROM sprints WHERE project=? AND state='active'`, id).Scan(&active)
		if archived && active > 0 {
			return nil, c.Fail(http.StatusConflict, "sprintActive", "Close the active sprint before archiving the project.", "Avslutt den aktive sprinten før prosjektet arkiveres.")
		}
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	sameLead := lead.Valid == (cur.LeadID != nil) && (cur.LeadID == nil || *cur.LeadID == lead.Int64)
	if sameLead && name == cur.Name && desc == cur.Description && archived == cur.Archived && visibility == cur.Visibility {
		return asItIs(c, cur, nil)
	}
	arch := 0
	if archived {
		arch = 1
	}
	if _, err = c.DB.Exec(`UPDATE projects SET name=?,description=?,lead=?,archived=?,visibility=? WHERE id=?`, name, desc, nullInt(lead), arch, visibility, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE project_members SET is_lead=0 WHERE project=?`, id); err != nil {
		return nil, err
	}
	if err = finishProject(c.DB); err != nil {
		return nil, err
	}
	what := "Updated project "
	if archived != cur.Archived {
		what = map[bool]string{true: "Archived project ", false: "Unarchived project "}[archived]
	}
	if err := c.Audit("update", "project", id, what+cur.Key, changeDetail(c, [][3]string{{"name", cur.Name, name}, {"description", cur.Description, desc}, {"archived", fmt.Sprint(cur.Archived), fmt.Sprint(archived)}, {"visibility", cur.Visibility, visibility}})); err != nil {
		return nil, err
	}
	d, err := projectDetail(c.DB, id)
	return d, err
}

func (s *Server) putMembers(c *Ctx) (any, error) {
	id, err := pathProject(c)
	if err != nil {
		return nil, err
	}
	if err = requireProject(c, "project.manage", id); err != nil {
		return nil, err
	}
	var in membersInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := projectDetail(c.DB, id)
	if err != nil {
		return nil, err
	}
	in.UserIDs = in.wanted(cur.Members)
	current := map[int64]bool{}
	for _, m := range cur.Members {
		current[m.ID] = true
	}
	for _, u := range in.UserIDs {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM users WHERE id=? AND active=1`, u).Scan(&n)
		if n == 0 && !current[u] {
			return nil, c.Invalid("userIds", fmt.Sprintf("User %d does not exist.", u), fmt.Sprintf("Bruker %d finnes ikke.", u))
		}
	}
	if err = requireWritable(c, id); err != nil {
		return nil, err
	}
	keep := map[int64]bool{}
	for _, u := range in.UserIDs {
		keep[u] = true
	}
	if cur.LeadID != nil && !keep[*cur.LeadID] {
		return nil, c.Invalid("userIds", "The lead of the project must stay a member.", "Lederen av prosjektet må fortsatt være medlem.")
	}
	same := len(keep) == len(current)
	for u := range keep {
		same = same && current[u]
	}
	if same {
		return asItIs(c, cur, nil)
	}
	stranded := []int64{}
	for _, m := range cur.Members {
		var open int
		_ = c.DB.QueryRow(`SELECT count(*) FROM issues i LEFT JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status
 WHERE i.project=? AND i.assignee=? AND i.deleted_at='' AND COALESCE(w.category,'todo')<>'done'`, id, m.ID).Scan(&open)
		if !keep[m.ID] && open > 0 {
			stranded = append(stranded, m.ID)
		}
	}
	if len(stranded) > 0 && !in.Unassign {
		return nil, c.Fail(http.StatusConflict, "memberHasIssues", "A person you remove still has open issues. Remove them and unassign the issues, or keep them.", "En person du fjerner har fortsatt åpne saker. Fjern og fjern tildelingen, eller behold dem.")
	}
	for _, m := range stranded {
		if _, err = c.DB.Exec(`UPDATE issues SET assignee=NULL, version=version+1 WHERE project=? AND assignee=? AND deleted_at=''`, id, m); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`DELETE FROM project_members WHERE project=?`, id); err != nil {
		return nil, err
	}
	for _, u := range in.UserIDs {
		if _, err = c.DB.Exec(`INSERT OR IGNORE INTO project_members(project,user) VALUES(?,?)`, id, u); err != nil {
			return nil, err
		}
	}
	if err = finishProject(c.DB); err != nil {
		return nil, err
	}
	if err := c.Audit("update", "members", id, fmt.Sprintf("Set %d members on %s", len(in.UserIDs), cur.Key), request(c)); err != nil {
		return nil, err
	}
	d, err := projectDetail(c.DB, id)
	return d, err
}

var colorPattern = regexp.MustCompile(`^#[0-9a-fA-F]{6}$`)

func (s *Server) createLabel(c *Ctx) (any, error) {
	id, err := pathProject(c)
	if err != nil {
		return nil, err
	}
	if err = requireProject(c, "project.manage", id); err != nil {
		return nil, err
	}
	var in struct {
		Name  string `json:"name"`
		Color string `json:"color"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if _, err = projectDetail(c.DB, id); err != nil {
		return nil, err
	}
	if err = requireWritable(c, id); err != nil {
		return nil, err
	}
	bad := map[string]string{}
	name := strings.TrimSpace(in.Name)
	if name == "" || utf8.RuneCountInString(name) > 30 || strings.Contains(name, ",") {
		bad["name"] = c.Say("Enter 1 to 30 characters, without commas.", "Skriv inn 1 til 30 tegn, uten komma.")
	} else {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM labels WHERE project=? AND name=?`, id, name).Scan(&n)
		if n > 0 {
			bad["name"] = c.Say("That label already exists.", "Den etiketten finnes allerede.")
		}
	}
	if !colorPattern.MatchString(in.Color) {
		bad["color"] = c.Say("Use a colour such as #3366cc.", "Bruk en farge som #3366cc.")
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	res, err := c.DB.Exec(`INSERT INTO labels(project,name,color) VALUES(?,?,?)`, id, name, strings.ToLower(in.Color))
	if err != nil {
		return nil, err
	}
	lid, _ := res.LastInsertId()
	if err := c.Audit("create", "label", lid, "Created label "+name, request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return LabelRow{ID: lid, Project: id, Name: name, Color: strings.ToLower(in.Color)}, nil
}

func (s *Server) deleteLabel(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var name string
	var project int64
	if err = c.DB.QueryRow(`SELECT name,project FROM labels WHERE id=?`, id).Scan(&name, &project); err != nil {
		return nil, errMissing
	}
	if err = requireProject(c, "project.manage", project); err != nil {
		return nil, err
	}
	if err = requireWritable(c, project); err != nil {
		return nil, err
	}
	var used int
	_ = c.DB.QueryRow(`SELECT count(*) FROM issue_labels WHERE label=?`, id).Scan(&used)
	if used > 0 && c.Param("force") != "1" {
		return nil, c.Fail(http.StatusConflict, "labelInUse", fmt.Sprintf("The label is on %d issues. Delete it anyway to remove it from them.", used), fmt.Sprintf("Etiketten er på %d saker. Slett likevel for å fjerne den fra dem.", used))
	}
	if _, err = c.DB.Exec(`DELETE FROM issue_labels WHERE label=?`, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM labels WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.Audit("delete", "label", id, "Deleted label "+name, request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusNoContent
	return nil, nil
}
