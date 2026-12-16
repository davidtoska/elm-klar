package main

import (
	"database/sql"
	"errors"
	"strings"
	"unicode/utf8"
)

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
	CreatedAt  Moment `json:"createdAt"`
	Overcommit bool   `json:"overcommitted"`
}

const sprintSelect = `SELECT s.id,s.project,p.key,s.name,s.goal,s.state,s.start_date,s.end_date,s.capacity,s.created_at,
 (SELECT count(*) FROM issues i WHERE i.sprint=s.id AND i.deleted_at = ''),
 (SELECT COALESCE(sum(i.estimate),0) FROM issues i WHERE i.sprint=s.id AND i.deleted_at = ''),
 (SELECT COALESCE(sum(i.estimate),0) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.sprint=s.id AND i.deleted_at = '' AND w.category='done'),
 (SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.sprint=s.id AND i.deleted_at = '' AND w.category='done')
 FROM sprints s JOIN projects p ON p.id=s.project `

func scanSprint(sc interface{ Scan(...any) error }) (SprintRow, error) {
	var r SprintRow
	err := sc.Scan(&r.ID, &r.ProjectID, &r.ProjectKey, &r.Name, &r.Goal, &r.State, &r.StartDate, &r.EndDate, &r.Capacity, &r.CreatedAt, &r.Issues, &r.Points, &r.DonePoints, &r.DoneIssues)
	r.Overcommit = r.Capacity > 0 && r.Points > r.Capacity
	return r, err
}

func (s *Server) listSprints(c *Ctx) (any, error) {
	w := &where{}
	w.scopeProjects(c, "p")
	if v, ok := projectID(c.db, c.q("project")); ok {
		w.add("s.project=?", v)
	}
	w.in("s.state", c.csv("state"))
	pg := c.paging(50)
	var total int
	if err := c.db.QueryRow(`SELECT count(*) FROM sprints s JOIN projects p ON p.id=s.project`+w.sql(), w.args...).Scan(&total); err != nil {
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
	if err = c.requireSprintVisible(id); err != nil {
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

func checkSprint(c *Ctx, in sprintInput, r *SprintRow, creating bool) map[string]string {
	bad := map[string]string{}
	if in.Name.Set || creating {
		n := strings.TrimSpace(in.Name.Value)
		if n == "" || utf8.RuneCountInString(n) > 60 {
			bad["name"] = c.say("Enter a name of 1 to 60 characters.", "Skriv inn et navn på 1 til 60 tegn.")
		}
		r.Name = n
	}
	if in.Goal.Set {
		if utf8.RuneCountInString(in.Goal.Value) > 500 {
			bad["goal"] = c.say("Use at most 500 characters.", "Bruk høyst 500 tegn.")
		}
		r.Goal = in.Goal.Value
	}
	if in.StartDate.Set || creating {
		if _, ok := parseDate(in.StartDate.Value); !ok {
			bad["startDate"] = c.say("Use the form 2026-03-31.", "Bruk formen 2026-03-31.")
		}
		r.StartDate = in.StartDate.Value
	}
	if in.EndDate.Set || creating {
		if _, ok := parseDate(in.EndDate.Value); !ok {
			bad["endDate"] = c.say("Use the form 2026-03-31.", "Bruk formen 2026-03-31.")
		}
		r.EndDate = in.EndDate.Value
	}
	if _, a := bad["startDate"]; !a {
		if _, b := bad["endDate"]; !b && r.EndDate < r.StartDate {
			bad["endDate"] = c.say("The sprint cannot end before it starts.", "Sprinten kan ikke slutte før den starter.")
		}
	}
	if in.Capacity.Set {
		if in.Capacity.Null || in.Capacity.Value < 0 || in.Capacity.Value > 1000 {
			bad["capacity"] = c.say("Enter whole points from 0 to 1000.", "Skriv inn hele poeng fra 0 til 1000.")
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
	bad := checkSprint(c, in, r, true)
	if !in.ProjectID.Set || in.ProjectID.Null {
		bad["projectId"] = c.say("Choose a project.", "Velg et prosjekt.")
	} else {
		if err := c.requireProject("sprint.manage", in.ProjectID.Value); err != nil {
			return 0, nil, err
		}
		var key string
		if err := c.db.QueryRow(`SELECT key FROM projects WHERE id=? AND archived=0`, in.ProjectID.Value).Scan(&key); err != nil {
			bad["projectId"] = c.say("That project does not exist or is archived.", "Prosjektet finnes ikke eller er arkivert.")
		}
		r.ProjectID = in.ProjectID.Value
	}
	if len(bad) > 0 {
		return 0, nil, c.invalid(bad)
	}
	res, err := c.db.Exec(`INSERT INTO sprints(project,name,goal,state,start_date,end_date,capacity,created_at) VALUES(?,?,?,'planned',?,?,?,?)`, r.ProjectID, r.Name, r.Goal, r.StartDate, r.EndDate, r.Capacity, c.nowText())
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
	if err = c.requireProject("sprint.manage", cur.ProjectID); err != nil {
		return 0, nil, err
	}
	if cur.State == "closed" {
		return 0, nil, fail(409, "sprintClosed", c.say("A closed sprint cannot be changed.", "En avsluttet sprint kan ikke endres."))
	}
	if in.ProjectID.Set {
		return 0, nil, c.fieldError("projectId", c.say("A sprint cannot move to another project.", "En sprint kan ikke flyttes til et annet prosjekt."))
	}
	r := *cur
	if bad := checkSprint(c, in, &r, false); len(bad) > 0 {
		return 0, nil, c.invalid(bad)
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
	if err = c.requireProject("sprint.manage", cur.ProjectID); err != nil {
		return 0, nil, err
	}
	if cur.State != "planned" {
		return 0, nil, fail(409, "sprintState", c.say("Only a planned sprint can start.", "Bare en planlagt sprint kan startes."))
	}
	var other string
	if err = c.db.QueryRow(`SELECT name FROM sprints WHERE project=? AND state='active'`, cur.ProjectID).Scan(&other); err == nil {
		return 0, nil, &Problem{Status: 409, Code: "sprintActive", Message: c.say("\""+other+"\" is still active. Close it first.", "«"+other+"» er fortsatt aktiv. Avslutt den først."), Fields: map[string]string{"state": c.say("Another sprint is active.", "En annen sprint er aktiv.")}}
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
	if err = c.requireProject("sprint.manage", cur.ProjectID); err != nil {
		return 0, nil, err
	}
	if cur.State != "active" {
		return 0, nil, fail(409, "sprintState", c.say("Only an active sprint can close.", "Bare en aktiv sprint kan avsluttes."))
	}
	if in.MoveOpenTo != nil {
		var project int64
		var state string
		if e := c.db.QueryRow(`SELECT project,state FROM sprints WHERE id=?`, *in.MoveOpenTo).Scan(&project, &state); e != nil || project != cur.ProjectID || state != "planned" {
			return 0, nil, c.fieldError("moveOpenTo", c.say("Choose a planned sprint of the same project.", "Velg en planlagt sprint i samme prosjekt."))
		}
	}
	open, err := openIssueIDs(c.db, id, cur.ProjectID)
	if err != nil {
		return 0, nil, err
	}
	for _, issueID := range open {
		before, e := loadIssue(c.db, issueID)
		if e != nil {
			return 0, nil, e
		}
		rec := *before
		rec.Labels = append([]string{}, before.Labels...)
		rec.Sprint = sql.NullInt64{}
		if in.MoveOpenTo != nil {
			rec.Sprint = sql.NullInt64{Int64: *in.MoveOpenTo, Valid: true}
		}
		if err = writeIssueFields(c.db, c, before, &rec, "changed"); err != nil {
			return 0, nil, err
		}
	}
	if _, err = c.db.Exec(`UPDATE sprints SET state='closed' WHERE id=?`, id); err != nil {
		return 0, nil, err
	}
	c.note("close", "sprint", id, "Closed sprint "+cur.Name)
	out, err := sprintByID(c.db, id)
	return 200, out, err
}

// openIssueIDs lists the issues of a sprint that are not in a done status.
func openIssueIDs(db DB, sprint, project int64) ([]int64, error) {
	rows, err := db.Query(`SELECT id FROM issues WHERE sprint=? AND deleted_at = '' AND status NOT IN (SELECT key FROM workflow_statuses WHERE project=? AND category='done')`, sprint, project)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}
