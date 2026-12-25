package main

import (
	"database/sql"
	"errors"
	"net/http"
	"strings"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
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
	Committed  int    `json:"committedPoints"`
	CommittedN int    `json:"committedIssues"`
	Completed  int    `json:"completedPoints"`
	Spark      []int  `json:"spark"`
	Version    int    `json:"version"`
	Archived   bool   `json:"archived"` // of the project: the sprint can be read, not changed
}

const sprintColumns = `s.id,s.project,p.key,s.name,s.goal,s.state,s.start_date,s.end_date,s.capacity,s.created_at,s.committed_points,s.committed_issues,s.completed_points,
 (SELECT count(*) FROM issues i WHERE i.sprint=s.id AND i.deleted_at = ''),
 (SELECT COALESCE(sum(i.estimate),0) FROM issues i WHERE i.sprint=s.id AND i.deleted_at = ''),
 (SELECT COALESCE(sum(i.estimate),0) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.sprint=s.id AND i.deleted_at = '' AND w.category='done'),
 (SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.sprint=s.id AND i.deleted_at = '' AND w.category='done'),
 s.version,p.archived
`

const sprintJoins = `JOIN projects p ON p.id=s.project`
const sprintSelect = `SELECT ` + sprintColumns + ` FROM sprints s ` + sprintJoins + ` `

func scanSprint(sc interface{ Scan(...any) error }) (SprintRow, error) {
	var r SprintRow
	err := sc.Scan(&r.ID, &r.ProjectID, &r.ProjectKey, &r.Name, &r.Goal, &r.State, &r.StartDate, &r.EndDate, &r.Capacity, &r.CreatedAt, &r.Committed, &r.CommittedN, &r.Completed, &r.Issues, &r.Points, &r.DonePoints, &r.DoneIssues, &r.Version, &r.Archived)
	r.Overcommit = r.Capacity > 0 && r.Points > r.Capacity
	r.Spark = []int{}
	return r, err
}

func (s *Server) listSprints(c *Ctx) (any, error) {
	w := &where{}
	vis, args := visibleProjects(c, "v")
	w.add("s.project IN (SELECT v.id FROM projects v WHERE "+vis+")", args...)
	if v, ok := projectID(c.DB, c.Param("project")); ok {
		w.add("s.project=?", v)
	}
	w.in("s.state", csv(c, "state"))
	// Active first, then planned, then closed; the newest start first (the negated julian day
	// turns the one ascending direction of a sort key into a descending date), the newest id first.
	l := klar.List{Columns: sprintColumns, From: "sprints s", Joins: sprintJoins, Sort: "state", Key: "-s.id", PageSize: listPageSize,
		Sorts: map[string]string{"state": "CASE s.state WHEN 'active' THEN 0 WHEN 'planned' THEN 1 ELSE 2 END, -julianday(s.start_date)"}}
	w.into(&l)
	page, err := c.Page(&l, func(rows *sql.Rows) (any, error) {
		r, err := scanSprint(rows)
		return &r, err
	})
	if err != nil {
		return nil, err
	}
	// The sparkline of each row: the remaining points of its stored days.
	for _, it := range page.Items.([]any) {
		r := it.(*SprintRow)
		r.Spark = []int{}
		d, e := c.DB.Query(`SELECT remaining FROM sprint_days WHERE sprint=? ORDER BY day`, r.ID)
		if e != nil {
			return nil, e
		}
		for d.Next() {
			var v int
			if e = d.Scan(&v); e == nil {
				r.Spark = append(r.Spark, v)
			}
		}
		d.Close()
		narrowSprint(c, r)
	}
	return page, nil
}

func sprintByID(db DB, id int64) (*SprintRow, error) {
	r, err := scanSprint(db.QueryRow(sprintSelect+`WHERE s.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errMissing
	}
	return &r, err
}

func (s *Server) getSprint(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if err = requireSprintVisible(c, id); err != nil {
		return nil, err
	}
	return sprintByID(c.DB, id)
}

type sprintInput struct {
	ProjectID Opt[int64]  `json:"projectId"`
	Name      Opt[string] `json:"name"`
	Goal      Opt[string] `json:"goal"`
	StartDate Opt[string] `json:"startDate"`
	EndDate   Opt[string] `json:"endDate"`
	Capacity  Opt[int]    `json:"capacity"`
	Version   Opt[int]    `json:"version"`
}

func checkSprint(c *Ctx, in sprintInput, r *SprintRow, creating bool) map[string]string {
	bad := map[string]string{}
	if in.Name.Set || creating {
		n := strings.TrimSpace(in.Name.Value)
		if n == "" || utf8.RuneCountInString(n) > 60 {
			bad["name"] = c.Say("Enter a name of 1 to 60 characters.", "Skriv inn et navn på 1 til 60 tegn.")
		}
		r.Name = n
	}
	if in.Goal.Set {
		if utf8.RuneCountInString(in.Goal.Value) > 500 {
			bad["goal"] = c.Say("Use at most 500 characters.", "Bruk høyst 500 tegn.")
		}
		r.Goal = in.Goal.Value
	}
	if in.StartDate.Set || creating {
		if _, ok := parseDate(in.StartDate.Value); !ok {
			bad["startDate"] = c.Say("Use the form 2026-03-31.", "Bruk formen 2026-03-31.")
		}
		r.StartDate = in.StartDate.Value
	}
	if in.EndDate.Set || creating {
		if _, ok := parseDate(in.EndDate.Value); !ok {
			bad["endDate"] = c.Say("Use the form 2026-03-31.", "Bruk formen 2026-03-31.")
		}
		r.EndDate = in.EndDate.Value
	}
	if _, a := bad["startDate"]; !a {
		if _, b := bad["endDate"]; !b && r.EndDate < r.StartDate {
			bad["endDate"] = c.Say("The sprint cannot end before it starts.", "Sprinten kan ikke slutte før den starter.")
		}
	}
	if in.Capacity.Set {
		if in.Capacity.Null || in.Capacity.Value < 0 || in.Capacity.Value > 1000 {
			bad["capacity"] = c.Say("Enter whole points from 0 to 1000.", "Skriv inn hele poeng fra 0 til 1000.")
		}
		r.Capacity = in.Capacity.Value
	}
	return bad
}

func (s *Server) createSprint(c *Ctx) (any, error) {
	var in sprintInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	r := &SprintRow{State: "planned"}
	bad := checkSprint(c, in, r, true)
	if !in.ProjectID.Set || in.ProjectID.Null {
		bad["projectId"] = c.Say("Choose a project.", "Velg et prosjekt.")
	} else {
		if err := requireProject(c, "sprint.manage", in.ProjectID.Value); err != nil {
			return nil, err
		}
		if err := requireWritable(c, in.ProjectID.Value); err != nil {
			return nil, err
		}
		var key string
		if err := c.DB.QueryRow(`SELECT key FROM projects WHERE id=? AND archived=0`, in.ProjectID.Value).Scan(&key); err != nil {
			bad["projectId"] = c.Say("That project does not exist or is archived.", "Prosjektet finnes ikke eller er arkivert.")
		}
		r.ProjectID = in.ProjectID.Value
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	res, err := c.DB.Exec(`INSERT INTO sprints(project,name,goal,state,start_date,end_date,capacity,created_at) VALUES(?,?,?,'planned',?,?,?,?)`, r.ProjectID, r.Name, r.Goal, r.StartDate, r.EndDate, r.Capacity, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.Audit("create", "sprint", id, "Created sprint "+r.Name, request(c)); err != nil {
		return nil, err
	}
	out, err := sprintByID(c.DB, id)
	c.Status = http.StatusCreated
	return out, err
}

func (s *Server) updateSprint(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in sprintInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := sprintByID(c.DB, id)
	if err != nil {
		return nil, err
	}
	if err = requireProject(c, "sprint.manage", cur.ProjectID); err != nil {
		return nil, err
	}
	if err = requireWritable(c, cur.ProjectID); err != nil {
		return nil, err
	}
	if cur.State == "closed" {
		return nil, c.Fail(409, "sprintClosed", "A closed sprint cannot be changed.", "En avsluttet sprint kan ikke endres.")
	}
	if in.ProjectID.Set {
		return nil, c.Invalid("projectId", "A sprint cannot move to another project.", "En sprint kan ikke flyttes til et annet prosjekt.")
	}
	if !in.Version.Set || in.Version.Null {
		return nil, c.Invalid("version", "Send the version you edited.", "Send versjonen du redigerte.")
	}
	if in.Version.Value != cur.Version {
		p := c.Fail(409, "conflict", "Someone else changed this sprint. Reload it and apply your change again.", "Noen andre har endret denne sprinten. Last den på nytt og gjør endringen på nytt.")
		p.Fields["version"] = c.Say("The sprint changed after you opened it.", "Sprinten ble endret etter at du åpnet den.")
		return nil, p
	}
	r := *cur
	if bad := checkSprint(c, in, &r, false); len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	if _, err = c.DB.Exec(`UPDATE sprints SET name=?,goal=?,start_date=?,end_date=?,capacity=?,version=version+1 WHERE id=? AND version=?`, r.Name, r.Goal, r.StartDate, r.EndDate, r.Capacity, id, cur.Version); err != nil {
		return nil, err
	}
	if err := c.Audit("update", "sprint", id, "Updated sprint "+r.Name, request(c)); err != nil {
		return nil, err
	}
	out, err := sprintByID(c.DB, id)
	return out, err
}

func (s *Server) startSprint(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	cur, err := sprintByID(c.DB, id)
	if err != nil {
		return nil, err
	}
	if err = requireProject(c, "sprint.manage", cur.ProjectID); err != nil {
		return nil, err
	}
	if err = requireWritable(c, cur.ProjectID); err != nil {
		return nil, err
	}
	if cur.State != "planned" {
		return nil, c.Fail(409, "sprintState", "Only a planned sprint can start.", "Bare en planlagt sprint kan startes.")
	}
	var other string
	if err = c.DB.QueryRow(`SELECT name FROM sprints WHERE project=? AND state='active'`, cur.ProjectID).Scan(&other); err == nil {
		p := c.Fail(409, "sprintActive", "\""+other+"\" is still active. Close it first.", "«"+other+"» er fortsatt aktiv. Avslutt den først.")
		p.Fields["state"] = c.Say("Another sprint is active.", "En annen sprint er aktiv.")
		return nil, p
	}
	pts, n, err := freezeCommitment(c.DB, c, id)
	if err != nil {
		return nil, err
	}
	if n == 0 {
		return nil, c.Fail(409, "sprintEmpty", "A sprint needs at least one issue to start.", "En sprint trenger minst én sak for å starte.")
	}
	if _, err = c.DB.Exec(`UPDATE sprints SET state='active',started_at=?,committed_points=?,committed_issues=?,version=version+1 WHERE id=?`, stamp(c.Now()), pts, n, id); err != nil {
		return nil, err
	}
	if err = writeSprintDay(c.DB, id, today(c)); err != nil {
		return nil, err
	}
	if err := c.Audit("start", "sprint", id, "Started sprint "+cur.Name, request(c)); err != nil {
		return nil, err
	}
	out, err := sprintByID(c.DB, id)
	if err != nil {
		return nil, err
	}
	return out, notifySprint(c.DB, c, "sprint", out)
}

// closeSprint closes an active sprint. Issues that are not done move to the sprint named in
// moveOpenTo (a planned sprint of the project) or back to the backlog.
func (s *Server) closeSprint(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		MoveOpenTo *int64 `json:"moveOpenTo"`
	}
	// KLAR-GO GAP: moveOpenTo is optional, and so is the body. Ctx.Decode refuses an empty body and a
	// handler cannot ask whether there was one, so the Content-Length says it.
	if c.R.ContentLength != 0 {
		if err = c.Decode(&in); err != nil {
			return nil, err
		}
	}
	cur, err := sprintByID(c.DB, id)
	if err != nil {
		return nil, err
	}
	if err = requireProject(c, "sprint.manage", cur.ProjectID); err != nil {
		return nil, err
	}
	if err = requireWritable(c, cur.ProjectID); err != nil {
		return nil, err
	}
	if cur.State != "active" {
		return nil, c.Fail(409, "sprintState", "Only an active sprint can close.", "Bare en aktiv sprint kan avsluttes.")
	}
	if in.MoveOpenTo != nil {
		var project int64
		var state string
		if e := c.DB.QueryRow(`SELECT project,state FROM sprints WHERE id=?`, *in.MoveOpenTo).Scan(&project, &state); e != nil || project != cur.ProjectID || state != "planned" {
			return nil, c.Invalid("moveOpenTo", "Choose a planned sprint of the same project.", "Velg en planlagt sprint i samme prosjekt.")
		}
	}
	open, err := openIssueIDs(c.DB, id, cur.ProjectID)
	if err != nil {
		return nil, err
	}
	if err = ensureSprintRows(c.DB, c, id); err != nil {
		return nil, err
	}
	if err = writeSprintDay(c.DB, id, today(c)); err != nil {
		return nil, err
	}
	done, err := freezeOutcome(c.DB, id)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE sprints SET state='closed',closed_at=?,completed_points=?,version=version+1 WHERE id=?`, stamp(c.Now()), done, id); err != nil {
		return nil, err
	}
	for _, issueID := range open {
		before, e := loadIssue(c.DB, issueID)
		if e != nil {
			return nil, e
		}
		rec := *before
		rec.Labels = append([]string{}, before.Labels...)
		rec.Sprint = sql.NullInt64{}
		if in.MoveOpenTo != nil {
			rec.Sprint = sql.NullInt64{Int64: *in.MoveOpenTo, Valid: true}
		}
		if err = writeIssueFields(c.DB, c, before, &rec, "changed"); err != nil {
			return nil, err
		}
	}
	if err := c.Audit("close", "sprint", id, "Closed sprint "+cur.Name, request(c)); err != nil {
		return nil, err
	}
	out, err := sprintByID(c.DB, id)
	if err != nil {
		return nil, err
	}
	return out, notifySprint(c.DB, c, "sprint", out)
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
