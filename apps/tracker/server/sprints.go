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
		if err := c.requireProject("sprint.manage", in.ProjectID.Value); err != nil {
			return 0, nil, err
		}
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
	if err = c.requireProject("sprint.manage", cur.ProjectID); err != nil {
		return 0, nil, err
	}
	if cur.State == "closed" {
		return 0, nil, fail(409, "sprintClosed", "A closed sprint cannot be changed.")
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
	if err = c.requireProject("sprint.manage", cur.ProjectID); err != nil {
		return 0, nil, err
	}
	if cur.State != "planned" {
		return 0, nil, fail(409, "sprintState", "Only a planned sprint can start.")
	}
	var other string
	if err = c.db.QueryRow(`SELECT name FROM sprints WHERE project=? AND state='active'`, cur.ProjectID).Scan(&other); err == nil {
		return 0, nil, &Problem{Status: 409, Code: "sprintActive", Message: "\"" + other + "\" is still active. Close it first.", Fields: map[string]string{"state": "Another sprint is active."}}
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
		return 0, nil, fail(409, "sprintState", "Only an active sprint can close.")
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
