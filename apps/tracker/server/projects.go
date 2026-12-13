package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"unicode/utf8"
)

// ---- users ---------------------------------------------------------------------------------

type UserRow struct {
	ID    int64  `json:"id"`
	Name  string `json:"name"`
	Email string `json:"email"`
	Role  string `json:"role"`
}

func (s *Server) listUsers(c *Ctx) (any, error) {
	w := &where{}
	w.add("active=1")
	if q := c.q("q"); q != "" {
		w.add(`(name LIKE ? ESCAPE '\' OR email LIKE ? ESCAPE '\')`, likePattern(q), likePattern(q))
	}
	if v, ok := projectID(c.db, c.q("project")); ok {
		w.add("id IN (SELECT user FROM project_members WHERE project=?)", v)
	}
	rows, err := c.db.Query(`SELECT id,name,email,role FROM users`+w.sql()+` ORDER BY name LIMIT 500`, w.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []UserRow{}
	for rows.Next() {
		var u UserRow
		if err = rows.Scan(&u.ID, &u.Name, &u.Email, &u.Role); err != nil {
			return nil, err
		}
		items = append(items, u)
	}
	return map[string]any{"items": items, "total": len(items)}, rows.Err()
}

// ---- projects ------------------------------------------------------------------------------

type ProjectRow struct {
	ID          int64  `json:"id"`
	Key         string `json:"key"`
	Name        string `json:"name"`
	Description string `json:"description"`
	LeadID      *int64 `json:"leadId"`
	LeadName    string `json:"leadName"`
	Archived    bool   `json:"archived"`
	Issues      int    `json:"issueCount"`
	OpenIssues  int    `json:"openCount"`
	CreatedAt   string `json:"createdAt"`
}

const projectSelect = `SELECT p.id,p.key,p.name,p.description,p.lead,COALESCE(u.name,''),p.archived,p.created_at,
 (SELECT count(*) FROM issues i WHERE i.project=p.id),
 (SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.project=p.id AND w.category<>'done')
 FROM projects p LEFT JOIN users u ON u.id=p.lead `

func scanProject(sc interface{ Scan(...any) error }) (ProjectRow, error) {
	var p ProjectRow
	var lead sql.NullInt64
	var archived int
	err := sc.Scan(&p.ID, &p.Key, &p.Name, &p.Description, &lead, &p.LeadName, &archived, &p.CreatedAt, &p.Issues, &p.OpenIssues)
	if lead.Valid {
		p.LeadID = &lead.Int64
	}
	p.Archived = archived == 1
	return p, err
}

func (s *Server) listProjects(c *Ctx) (any, error) {
	w := &where{}
	if c.q("archived") != "1" {
		w.add("p.archived=0")
	}
	if q := c.q("q"); q != "" {
		w.add(`(p.name LIKE ? ESCAPE '\' OR p.key LIKE ? ESCAPE '\')`, likePattern(q), likePattern(q))
	}
	rows, err := c.db.Query(projectSelect+w.sql()+` ORDER BY p.name`, w.args...)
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
	return map[string]any{"items": items, "total": len(items)}, rows.Err()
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
	id, ok := projectID(c.db, c.q("project"))
	if !ok {
		return nil, fieldError("project", "Name the project.")
	}
	items, err := labelsOf(c.db, id)
	return map[string]any{"items": items, "total": len(items)}, err
}

func membersOf(db DB, project int64) ([]UserRow, error) {
	rows, err := db.Query(`SELECT u.id,u.name,u.email,u.role FROM project_members m JOIN users u ON u.id=m.user WHERE m.project=? ORDER BY u.name`, project)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []UserRow{}
	for rows.Next() {
		var u UserRow
		if err = rows.Scan(&u.ID, &u.Name, &u.Email, &u.Role); err != nil {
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

func projectDetail(db DB, id int64) (*ProjectDetail, error) {
	p, err := scanProject(db.QueryRow(projectSelect+`WHERE p.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	d := &ProjectDetail{ProjectRow: p}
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
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return projectDetail(c.db, id)
}

var projectKeyPattern = regexp.MustCompile(`^[A-Z][A-Z0-9]{1,5}$`)

var defaultWorkflow = []StatusInfo{
	{"backlog", "Backlog", "todo", 0}, {"todo", "To do", "todo", 1}, {"in_progress", "In progress", "doing", 2},
	{"review", "In review", "doing", 3}, {"done", "Done", "done", 4},
}

func (s *Server) createProject(c *Ctx) (int, any, error) {
	var in struct {
		Key         string `json:"key"`
		Name        string `json:"name"`
		Description string `json:"description"`
		LeadID      *int64 `json:"leadId"`
	}
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	bad := map[string]string{}
	key := strings.ToUpper(strings.TrimSpace(in.Key))
	if !projectKeyPattern.MatchString(key) {
		bad["key"] = "Use 2 to 6 capital letters or digits, starting with a letter."
	} else {
		var n int
		_ = c.db.QueryRow(`SELECT count(*) FROM projects WHERE key=?`, key).Scan(&n)
		if n > 0 {
			bad["key"] = "That key is already used."
		}
	}
	name := strings.TrimSpace(in.Name)
	if name == "" || utf8.RuneCountInString(name) > 80 {
		bad["name"] = "Enter a name of 1 to 80 characters."
	}
	if utf8.RuneCountInString(in.Description) > 2000 {
		bad["description"] = "Use at most 2 000 characters."
	}
	if in.LeadID != nil {
		var n int
		_ = c.db.QueryRow(`SELECT count(*) FROM users WHERE id=? AND active=1`, *in.LeadID).Scan(&n)
		if n == 0 {
			bad["leadId"] = "That person does not exist."
		}
	}
	if len(bad) > 0 {
		return 0, nil, invalid(bad)
	}
	res, err := c.db.Exec(`INSERT INTO projects(workspace,key,name,description,lead,created_at) VALUES(?,?,?,?,?,?)`, c.actor.Workspace, key, name, in.Description, in.LeadID, now())
	if err != nil {
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	for _, st := range defaultWorkflow {
		if _, err = c.db.Exec(`INSERT INTO workflow_statuses VALUES(?,?,?,?,?)`, id, st.Key, st.Name, st.Category, st.Position); err != nil {
			return 0, nil, err
		}
	}
	c.note("create", "project", id, "Created project "+key+" "+name)
	d, err := projectDetail(c.db, id)
	return 201, d, err
}

func (s *Server) updateProject(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in struct {
		Name        Opt[string] `json:"name"`
		Description Opt[string] `json:"description"`
		LeadID      Opt[int64]  `json:"leadId"`
		Archived    Opt[bool]   `json:"archived"`
	}
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	cur, err := projectDetail(c.db, id)
	if err != nil {
		return 0, nil, err
	}
	bad := map[string]string{}
	name, desc, archived := cur.Name, cur.Description, cur.Archived
	lead := sql.NullInt64{}
	if cur.LeadID != nil {
		lead = sql.NullInt64{Int64: *cur.LeadID, Valid: true}
	}
	if in.Name.Set {
		name = strings.TrimSpace(in.Name.Value)
		if name == "" || utf8.RuneCountInString(name) > 80 {
			bad["name"] = "Enter a name of 1 to 80 characters."
		}
	}
	if in.Description.Set {
		desc = in.Description.Value
		if utf8.RuneCountInString(desc) > 2000 {
			bad["description"] = "Use at most 2 000 characters."
		}
	}
	if in.LeadID.Set {
		lead = sql.NullInt64{}
		if !in.LeadID.Null {
			var n int
			_ = c.db.QueryRow(`SELECT count(*) FROM users WHERE id=? AND active=1`, in.LeadID.Value).Scan(&n)
			if n == 0 {
				bad["leadId"] = "That person does not exist."
			}
			lead = sql.NullInt64{Int64: in.LeadID.Value, Valid: true}
		}
	}
	if in.Archived.Set {
		archived = in.Archived.Value
	}
	if len(bad) > 0 {
		return 0, nil, invalid(bad)
	}
	arch := 0
	if archived {
		arch = 1
	}
	if _, err = c.db.Exec(`UPDATE projects SET name=?,description=?,lead=?,archived=? WHERE id=?`, name, desc, nullInt(lead), arch, id); err != nil {
		return 0, nil, err
	}
	c.note("update", "project", id, "Updated project "+cur.Key)
	d, err := projectDetail(c.db, id)
	return 200, d, err
}

var statusKeyPattern = regexp.MustCompile(`^[a-z][a-z0-9_]{0,23}$`)

// putWorkflow replaces the statuses of a project. A status that issues use cannot be removed.
func (s *Server) putWorkflow(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in struct {
		Statuses []struct {
			Key      string `json:"key"`
			Name     string `json:"name"`
			Category string `json:"category"`
		} `json:"statuses"`
	}
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	cur, err := projectDetail(c.db, id)
	if err != nil {
		return 0, nil, err
	}
	bad := map[string]string{}
	keys := map[string]bool{}
	cats := map[string]bool{}
	for i, st := range in.Statuses {
		field := fmt.Sprintf("statuses.%d", i)
		switch {
		case !statusKeyPattern.MatchString(st.Key):
			bad[field+".key"] = "Use lower-case letters, digits and underscores."
		case keys[st.Key]:
			bad[field+".key"] = "Each key can appear once."
		}
		if strings.TrimSpace(st.Name) == "" || utf8.RuneCountInString(st.Name) > 40 {
			bad[field+".name"] = "Enter a name of 1 to 40 characters."
		}
		if st.Category != "todo" && st.Category != "doing" && st.Category != "done" {
			bad[field+".category"] = "Choose todo, doing or done."
		}
		keys[st.Key] = true
		cats[st.Category] = true
	}
	if len(in.Statuses) < 2 || len(in.Statuses) > 12 {
		bad["statuses"] = "A workflow has 2 to 12 statuses."
	} else if !cats["todo"] || !cats["done"] {
		bad["statuses"] = "A workflow needs at least one todo and one done status."
	}
	for _, old := range cur.Workflow {
		if keys[old.Key] {
			continue
		}
		var n int
		_ = c.db.QueryRow(`SELECT count(*) FROM issues WHERE project=? AND status=?`, id, old.Key).Scan(&n)
		if n > 0 {
			bad["statuses"] = fmt.Sprintf("\"%s\" cannot be removed: %d issue(s) use it.", old.Name, n)
		}
	}
	if len(bad) > 0 {
		return 0, nil, invalid(bad)
	}
	if _, err = c.db.Exec(`DELETE FROM workflow_statuses WHERE project=?`, id); err != nil {
		return 0, nil, err
	}
	for i, st := range in.Statuses {
		if _, err = c.db.Exec(`INSERT INTO workflow_statuses VALUES(?,?,?,?,?)`, id, st.Key, strings.TrimSpace(st.Name), st.Category, i); err != nil {
			return 0, nil, err
		}
	}
	c.note("update", "workflow", id, fmt.Sprintf("Changed the workflow of %s to %d statuses", cur.Key, len(in.Statuses)))
	d, err := projectDetail(c.db, id)
	return 200, d, err
}

func (s *Server) putMembers(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in struct {
		UserIDs []int64 `json:"userIds"`
	}
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	cur, err := projectDetail(c.db, id)
	if err != nil {
		return 0, nil, err
	}
	for _, u := range in.UserIDs {
		var n int
		_ = c.db.QueryRow(`SELECT count(*) FROM users WHERE id=? AND active=1`, u).Scan(&n)
		if n == 0 {
			return 0, nil, fieldError("userIds", fmt.Sprintf("User %d does not exist.", u))
		}
	}
	if _, err = c.db.Exec(`DELETE FROM project_members WHERE project=?`, id); err != nil {
		return 0, nil, err
	}
	for _, u := range in.UserIDs {
		if _, err = c.db.Exec(`INSERT OR IGNORE INTO project_members VALUES(?,?)`, id, u); err != nil {
			return 0, nil, err
		}
	}
	c.note("update", "members", id, fmt.Sprintf("Set %d members on %s", len(in.UserIDs), cur.Key))
	d, err := projectDetail(c.db, id)
	return 200, d, err
}

var colorPattern = regexp.MustCompile(`^#[0-9a-fA-F]{6}$`)

func (s *Server) createLabel(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in struct {
		Name  string `json:"name"`
		Color string `json:"color"`
	}
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	if _, err = projectDetail(c.db, id); err != nil {
		return 0, nil, err
	}
	bad := map[string]string{}
	name := strings.TrimSpace(in.Name)
	if name == "" || utf8.RuneCountInString(name) > 30 || strings.Contains(name, ",") {
		bad["name"] = "Enter 1 to 30 characters, without commas."
	} else {
		var n int
		_ = c.db.QueryRow(`SELECT count(*) FROM labels WHERE project=? AND name=?`, id, name).Scan(&n)
		if n > 0 {
			bad["name"] = "That label already exists."
		}
	}
	if !colorPattern.MatchString(in.Color) {
		bad["color"] = "Use a colour such as #3366cc."
	}
	if len(bad) > 0 {
		return 0, nil, invalid(bad)
	}
	res, err := c.db.Exec(`INSERT INTO labels(project,name,color) VALUES(?,?,?)`, id, name, strings.ToLower(in.Color))
	if err != nil {
		return 0, nil, err
	}
	lid, _ := res.LastInsertId()
	c.note("create", "label", lid, "Created label "+name)
	return 201, LabelRow{ID: lid, Project: id, Name: name, Color: strings.ToLower(in.Color)}, nil
}

func (s *Server) deleteLabel(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var name string
	if err = c.db.QueryRow(`SELECT name FROM labels WHERE id=?`, id).Scan(&name); err != nil {
		return 0, nil, errNotFound
	}
	if _, err = c.db.Exec(`DELETE FROM issue_labels WHERE label=?`, id); err != nil {
		return 0, nil, err
	}
	if _, err = c.db.Exec(`DELETE FROM labels WHERE id=?`, id); err != nil {
		return 0, nil, err
	}
	c.note("delete", "label", id, "Deleted label "+name)
	return 204, nil, nil
}

// ---- sprints -------------------------------------------------------------------------------

type SprintRow struct {
	ID         int64  `json:"id"`
	ProjectID  int64  `json:"projectId"`
	ProjectKey string `json:"projectKey"`
	Name       string `json:"name"`
	Goal       string `json:"goal"`
	State      string `json:"state"`
	StartDate  string `json:"startDate"`
	EndDate    string `json:"endDate"`
	Capacity   int    `json:"capacity"`
	Issues     int    `json:"issueCount"`
	Points     int    `json:"points"`
	DonePoints int    `json:"donePoints"`
	DoneIssues int    `json:"doneCount"`
	CreatedAt  string `json:"createdAt"`
	Overcommit bool   `json:"overcommitted"`
}

const sprintSelect = `SELECT s.id,s.project,p.key,s.name,s.goal,s.state,s.start_date,s.end_date,s.capacity,s.created_at,
 (SELECT count(*) FROM issues i WHERE i.sprint=s.id),
 (SELECT COALESCE(sum(i.estimate),0) FROM issues i WHERE i.sprint=s.id),
 (SELECT COALESCE(sum(i.estimate),0) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.sprint=s.id AND w.category='done'),
 (SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.sprint=s.id AND w.category='done')
 FROM sprints s JOIN projects p ON p.id=s.project `

func scanSprint(sc interface{ Scan(...any) error }) (SprintRow, error) {
	var r SprintRow
	err := sc.Scan(&r.ID, &r.ProjectID, &r.ProjectKey, &r.Name, &r.Goal, &r.State, &r.StartDate, &r.EndDate, &r.Capacity, &r.CreatedAt, &r.Issues, &r.Points, &r.DonePoints, &r.DoneIssues)
	r.Overcommit = r.Capacity > 0 && r.Points > r.Capacity
	return r, err
}

func (s *Server) listSprints(c *Ctx) (any, error) {
	w := &where{}
	if v, ok := projectID(c.db, c.q("project")); ok {
		w.add("s.project=?", v)
	}
	w.in("s.state", c.csv("state"))
	pg := c.paging(50)
	var total int
	if err := c.db.QueryRow(`SELECT count(*) FROM sprints s`+w.sql(), w.args...).Scan(&total); err != nil {
		return nil, err
	}
	args := append(append([]any{}, w.args...), pg.Size, pg.Offset)
	rows, err := c.db.Query(sprintSelect+w.sql()+` ORDER BY CASE s.state WHEN 'active' THEN 0 WHEN 'planned' THEN 1 ELSE 2 END, s.start_date DESC, s.id DESC LIMIT ? OFFSET ?`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []SprintRow{}
	for rows.Next() {
		r, err := scanSprint(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, r)
	}
	return Page{Items: items, Total: total, Page: pg.Page, PageSize: pg.Size}, rows.Err()
}

func sprintByID(db DB, id int64) (*SprintRow, error) {
	r, err := scanSprint(db.QueryRow(sprintSelect+`WHERE s.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	return &r, err
}

func (s *Server) getSprint(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return sprintByID(c.db, id)
}

type sprintInput struct {
	ProjectID Opt[int64]  `json:"projectId"`
	Name      Opt[string] `json:"name"`
	Goal      Opt[string] `json:"goal"`
	StartDate Opt[string] `json:"startDate"`
	EndDate   Opt[string] `json:"endDate"`
	Capacity  Opt[int]    `json:"capacity"`
}

func checkSprint(in sprintInput, r *SprintRow, creating bool) map[string]string {
	bad := map[string]string{}
	if in.Name.Set || creating {
		n := strings.TrimSpace(in.Name.Value)
		if n == "" || utf8.RuneCountInString(n) > 60 {
			bad["name"] = "Enter a name of 1 to 60 characters."
		}
		r.Name = n
	}
	if in.Goal.Set {
		if utf8.RuneCountInString(in.Goal.Value) > 500 {
			bad["goal"] = "Use at most 500 characters."
		}
		r.Goal = in.Goal.Value
	}
	if in.StartDate.Set || creating {
		if _, ok := parseDate(in.StartDate.Value); !ok {
			bad["startDate"] = "Use the form 2026-03-31."
		}
		r.StartDate = in.StartDate.Value
	}
	if in.EndDate.Set || creating {
		if _, ok := parseDate(in.EndDate.Value); !ok {
			bad["endDate"] = "Use the form 2026-03-31."
		}
		r.EndDate = in.EndDate.Value
	}
	if _, a := bad["startDate"]; !a {
		if _, b := bad["endDate"]; !b && r.EndDate < r.StartDate {
			bad["endDate"] = "The sprint cannot end before it starts."
		}
	}
	if in.Capacity.Set {
		if in.Capacity.Null || in.Capacity.Value < 0 || in.Capacity.Value > 1000 {
			bad["capacity"] = "Enter whole points from 0 to 1000."
		}
		r.Capacity = in.Capacity.Value
	}
	return bad
}

func (s *Server) createSprint(c *Ctx) (int, any, error) {
	var in sprintInput
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	r := &SprintRow{State: "planned"}
	bad := checkSprint(in, r, true)
	if !in.ProjectID.Set || in.ProjectID.Null {
		bad["projectId"] = "Choose a project."
	} else {
		var key string
		if err := c.db.QueryRow(`SELECT key FROM projects WHERE id=? AND archived=0`, in.ProjectID.Value).Scan(&key); err != nil {
			bad["projectId"] = "That project does not exist or is archived."
		}
		r.ProjectID = in.ProjectID.Value
	}
	if len(bad) > 0 {
		return 0, nil, invalid(bad)
	}
	res, err := c.db.Exec(`INSERT INTO sprints(project,name,goal,state,start_date,end_date,capacity,created_at) VALUES(?,?,?,'planned',?,?,?,?)`, r.ProjectID, r.Name, r.Goal, r.StartDate, r.EndDate, r.Capacity, now())
	if err != nil {
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	c.note("create", "sprint", id, "Created sprint "+r.Name)
	out, err := sprintByID(c.db, id)
	return 201, out, err
}

func (s *Server) updateSprint(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in sprintInput
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	cur, err := sprintByID(c.db, id)
	if err != nil {
		return 0, nil, err
	}
	if cur.State == "closed" {
		return 0, nil, fail(409, "sprint_closed", "A closed sprint cannot be changed.")
	}
	if in.ProjectID.Set {
		return 0, nil, fieldError("projectId", "A sprint cannot move to another project.")
	}
	r := *cur
	if bad := checkSprint(in, &r, false); len(bad) > 0 {
		return 0, nil, invalid(bad)
	}
	if _, err = c.db.Exec(`UPDATE sprints SET name=?,goal=?,start_date=?,end_date=?,capacity=? WHERE id=?`, r.Name, r.Goal, r.StartDate, r.EndDate, r.Capacity, id); err != nil {
		return 0, nil, err
	}
	c.note("update", "sprint", id, "Updated sprint "+r.Name)
	out, err := sprintByID(c.db, id)
	return 200, out, err
}

func (s *Server) startSprint(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	cur, err := sprintByID(c.db, id)
	if err != nil {
		return 0, nil, err
	}
	if cur.State != "planned" {
		return 0, nil, fail(409, "sprint_state", "Only a planned sprint can start.")
	}
	var other string
	if err = c.db.QueryRow(`SELECT name FROM sprints WHERE project=? AND state='active'`, cur.ProjectID).Scan(&other); err == nil {
		return 0, nil, &Problem{Status: 409, Code: "sprint_active", Message: "\"" + other + "\" is still active. Close it first.", Fields: map[string]string{"state": "Another sprint is active."}}
	}
	if _, err = c.db.Exec(`UPDATE sprints SET state='active' WHERE id=?`, id); err != nil {
		return 0, nil, err
	}
	c.note("start", "sprint", id, "Started sprint "+cur.Name)
	out, err := sprintByID(c.db, id)
	return 200, out, err
}

// closeSprint closes an active sprint. Issues that are not done move to the sprint named in
// moveOpenTo (a planned sprint of the project) or back to the backlog.
func (s *Server) closeSprint(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in struct {
		MoveOpenTo *int64 `json:"moveOpenTo"`
	}
	if len(c.body) > 0 {
		if err = c.decode(&in); err != nil {
			return 0, nil, err
		}
	}
	cur, err := sprintByID(c.db, id)
	if err != nil {
		return 0, nil, err
	}
	if cur.State != "active" {
		return 0, nil, fail(409, "sprint_state", "Only an active sprint can close.")
	}
	var target any
	if in.MoveOpenTo != nil {
		var project int64
		var state string
		if e := c.db.QueryRow(`SELECT project,state FROM sprints WHERE id=?`, *in.MoveOpenTo).Scan(&project, &state); e != nil || project != cur.ProjectID || state != "planned" {
			return 0, nil, fieldError("moveOpenTo", "Choose a planned sprint of the same project.")
		}
		target = *in.MoveOpenTo
	}
	if _, err = c.db.Exec(`UPDATE issues SET sprint=?,version=version+1,updated_at=? WHERE sprint=? AND status NOT IN (SELECT key FROM workflow_statuses WHERE project=? AND category='done')`, target, now(), id, cur.ProjectID); err != nil {
		return 0, nil, err
	}
	if _, err = c.db.Exec(`UPDATE sprints SET state='closed' WHERE id=?`, id); err != nil {
		return 0, nil, err
	}
	c.note("close", "sprint", id, "Closed sprint "+cur.Name)
	out, err := sprintByID(c.db, id)
	return 200, out, err
}

// ---- saved views -----------------------------------------------------------------------------

type SavedView struct {
	ID        int64           `json:"id"`
	UserID    int64           `json:"userId"`
	OwnerName string          `json:"ownerName"`
	ProjectID *int64          `json:"projectId"`
	Name      string          `json:"name"`
	Filters   json.RawMessage `json:"filters"`
	Shared    bool            `json:"shared"`
	CreatedAt string          `json:"createdAt"`
}

func (s *Server) listViews(c *Ctx) (any, error) {
	w := &where{}
	w.add("(v.user=? OR v.shared=1)", c.actor.ID)
	if v, ok := projectID(c.db, c.q("project")); ok {
		w.add("(v.project=? OR v.project IS NULL)", v)
	}
	rows, err := c.db.Query(`SELECT v.id,v.user,u.name,v.project,v.name,v.filters,v.shared,v.created_at FROM saved_views v JOIN users u ON u.id=v.user`+w.sql()+` ORDER BY v.name`, w.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []SavedView{}
	for rows.Next() {
		var v SavedView
		var project sql.NullInt64
		var filters string
		var shared int
		if err = rows.Scan(&v.ID, &v.UserID, &v.OwnerName, &project, &v.Name, &filters, &shared, &v.CreatedAt); err != nil {
			return nil, err
		}
		v.Filters = json.RawMessage(filters)
		v.Shared = shared == 1
		if project.Valid {
			v.ProjectID = &project.Int64
		}
		items = append(items, v)
	}
	return map[string]any{"items": items, "total": len(items)}, rows.Err()
}

func (s *Server) createView(c *Ctx) (int, any, error) {
	var in struct {
		Name      string         `json:"name"`
		ProjectID *int64         `json:"projectId"`
		Filters   map[string]any `json:"filters"`
		Shared    bool           `json:"shared"`
	}
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	bad := map[string]string{}
	name := strings.TrimSpace(in.Name)
	if name == "" || utf8.RuneCountInString(name) > 60 {
		bad["name"] = "Enter a name of 1 to 60 characters."
	}
	if in.Filters == nil {
		bad["filters"] = "Send the filters to store."
	}
	if in.Shared && roleRank[c.actor.Role] < roleRank[roleMember] {
		bad["shared"] = "Only members can share a view."
	}
	var dup int
	_ = c.db.QueryRow(`SELECT count(*) FROM saved_views WHERE user=? AND name=?`, c.actor.ID, name).Scan(&dup)
	if dup > 0 {
		bad["name"] = "You already have a view with that name."
	}
	if len(bad) > 0 {
		return 0, nil, invalid(bad)
	}
	raw, _ := json.Marshal(in.Filters)
	shared := 0
	if in.Shared {
		shared = 1
	}
	stamp := now()
	res, err := c.db.Exec(`INSERT INTO saved_views(user,project,name,filters,shared,created_at) VALUES(?,?,?,?,?,?)`, c.actor.ID, in.ProjectID, name, string(raw), shared, stamp)
	if err != nil {
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	c.note("create", "saved_view", id, "Saved view "+name)
	return 201, SavedView{ID: id, UserID: c.actor.ID, OwnerName: c.actor.Name, ProjectID: in.ProjectID, Name: name, Filters: raw, Shared: in.Shared, CreatedAt: stamp}, nil
}

func (s *Server) deleteView(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var owner int64
	var name string
	if err = c.db.QueryRow(`SELECT user,name FROM saved_views WHERE id=?`, id).Scan(&owner, &name); err != nil {
		return 0, nil, errNotFound
	}
	if owner != c.actor.ID && c.actor.Role != roleAdmin {
		return 0, nil, fail(403, "forbidden", "Only the owner or an admin can delete this view.")
	}
	if _, err = c.db.Exec(`DELETE FROM saved_views WHERE id=?`, id); err != nil {
		return 0, nil, err
	}
	c.note("delete", "saved_view", id, "Deleted view "+name)
	return 204, nil, nil
}
