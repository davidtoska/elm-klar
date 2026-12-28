package main

import (
	"database/sql"
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

// pathProject reads the project of a route: its key (WEB) or its number. Anything else is a 404.
func pathProject(c *Ctx) (int64, error) {
	v := c.R.PathValue("id")
	if n, err := strconv.ParseInt(v, 10, 64); err == nil {
		if n <= 0 {
			return 0, c.NotFound()
		}
		return n, nil
	}
	var id int64
	if projectKeyPattern.MatchString(strings.ToUpper(v)) && c.DB.QueryRow(`SELECT id FROM projects WHERE key=?`, strings.ToUpper(v)).Scan(&id) == nil {
		return id, nil
	}
	return 0, c.NotFound()
}

// requireIssueWritable is requireWritable for the project of an issue.
func requireIssueWritable(c *Ctx, issue int64) error {
	var project int64
	if err := c.DB.QueryRow(`SELECT project FROM issues WHERE id=?`, issue).Scan(&project); err != nil {
		return errMissing
	}
	return requireWritable(c, project)
}

// requireWritable is the projectArchived rule: nothing in an archived project changes. Every handler
// that writes to an issue, a sprint, a release or a project asks it (TestArchivedProjectIsReadOnly calls
// them all). What a person keeps for themselves, such as watching an issue, is not part of the project.
func requireWritable(c *Ctx, project int64) error {
	var archived int
	if c.DB.QueryRow(`SELECT archived FROM projects WHERE id=?`, project).Scan(&archived) == nil && archived == 1 {
		return c.Fail(http.StatusConflict, "projectArchived", "The project is archived. Nothing in it can change.", "Prosjektet er arkivert. Ingenting i det kan endres.")
	}
	return nil
}

// workingDays counts Monday to Friday from a to b, both included.
func workingDays(a, b time.Time) int {
	n := 0
	for d := a; !d.After(b); d = d.AddDate(0, 0, 1) {
		if wd := d.Weekday(); wd != time.Saturday && wd != time.Sunday {
			n++
		}
	}
	return n
}

// projectHealth is the rule of plan 5.6: off track when the active sprint's remaining points are more
// than 25 % above the ideal line with under 3 working days left, or an open epic is overdue; at risk when
// they are 10 to 25 % above; else on track. The second answer says why, in a code the client translates.
// An epic that is projected to finish after its due date makes a project that is on track at risk (E1).
func projectHealth(db DB, project int64, today string) (string, string) {
	health, why := sprintHealth(db, project, today)
	if health == "onTrack" && anyEpicAtRisk(db, project, today) {
		return "atRisk", "epicLate"
	}
	return health, why
}

func sprintHealth(db DB, project int64, today string) (string, string) {
	var overdue int
	_ = db.QueryRow(`SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status
 WHERE i.project=? AND i.type='epic' AND i.deleted_at='' AND w.category<>'done' AND i.due_date<>'' AND i.due_date<?`, project, today).Scan(&overdue)
	if overdue > 0 {
		return "offTrack", "epicOverdue"
	}
	var start, end string
	var sprint int64
	if db.QueryRow(`SELECT id,start_date,end_date FROM sprints WHERE project=? AND state='active'`, project).Scan(&sprint, &start, &end) != nil {
		return "onTrack", ""
	}
	from, ok1 := parseDate(start)
	to, ok2 := parseDate(end)
	now, ok3 := parseDate(today)
	if !ok1 || !ok2 || !ok3 {
		return "onTrack", ""
	}
	var total, remaining int
	_ = db.QueryRow(`SELECT COALESCE(SUM(i.estimate),0),COALESCE(SUM(CASE WHEN COALESCE(w.category,'todo')<>'done' THEN i.estimate ELSE 0 END),0)
 FROM issues i LEFT JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.sprint=? AND i.deleted_at=''`, sprint).Scan(&total, &remaining)
	if total == 0 || now.Before(from) {
		return "onTrack", ""
	}
	days := workingDays(from, to)
	left := 0
	if !now.After(to) {
		left = workingDays(now, to)
	}
	ideal := float64(total) * float64(left) / float64(maxInt(days, 1))
	rem := float64(remaining)
	switch {
	case rem > ideal*1.25 && left < 3 && rem > 0:
		return "offTrack", "sprintBehind"
	case rem > ideal*1.10 && rem > 0:
		return "atRisk", "sprintBehind"
	}
	return "onTrack", ""
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}

// OverviewDay is one day of the created-versus-closed series.
type OverviewDay struct {
	Date    string `json:"date"`
	Created int    `json:"created"`
	Closed  int    `json:"closed"`
}

// projectOverview is GET /api/projects/{key}/overview: the numbers and the series of screen 11.
func (s *Server) projectOverview(c *Ctx) (any, error) {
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
	today := asOf(c)
	live := ` FROM issues i LEFT JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.project=? AND i.deleted_at=''`
	var open, done, overdue, unassigned, points int
	_ = c.DB.QueryRow(`SELECT COALESCE(SUM(CASE WHEN COALESCE(w.category,'todo')<>'done' THEN 1 ELSE 0 END),0),
 COALESCE(SUM(CASE WHEN w.category='done' THEN 1 ELSE 0 END),0),
 COALESCE(SUM(CASE WHEN COALESCE(w.category,'todo')<>'done' AND i.due_date<>'' AND i.due_date<? THEN 1 ELSE 0 END),0),
 COALESCE(SUM(CASE WHEN COALESCE(w.category,'todo')<>'done' AND i.assignee IS NULL THEN 1 ELSE 0 END),0),
 COALESCE(SUM(CASE WHEN COALESCE(w.category,'todo')<>'done' THEN i.estimate ELSE 0 END),0)`+live, today, id).Scan(&open, &done, &overdue, &unassigned, &points)
	var sprint any
	var sid int64
	var sname, send string
	if c.DB.QueryRow(`SELECT id,name,end_date FROM sprints WHERE project=? AND state='active'`, id).Scan(&sid, &sname, &send) == nil {
		sprint = map[string]any{"id": sid, "name": sname, "endDate": send}
	}
	series := []OverviewDay{}
	if end, ok := parseDate(today); ok {
		index := map[string]int{}
		for i := 29; i >= 0; i-- {
			day := end.AddDate(0, 0, -i).Format("2006-01-02")
			index[day] = len(series)
			series = append(series, OverviewDay{Date: day})
		}
		fill := func(query string, set func(*OverviewDay, int)) error {
			rows, err := c.DB.Query(query, id, series[0].Date)
			if err != nil {
				return err
			}
			defer rows.Close()
			for rows.Next() {
				var day string
				var n int
				if err = rows.Scan(&day, &n); err != nil {
					return err
				}
				if at, ok := index[day]; ok {
					set(&series[at], n)
				}
			}
			return rows.Err()
		}
		if err = fill(`SELECT substr(created_at,1,10),count(*) FROM issues WHERE project=? AND deleted_at='' AND substr(created_at,1,10)>=? GROUP BY 1`, func(d *OverviewDay, n int) { d.Created = n }); err != nil {
			return nil, err
		}
		if err = fill(`SELECT substr(i.closed_at,1,10),count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status
 WHERE i.project=? AND i.deleted_at='' AND w.category='done' AND substr(i.closed_at,1,10)>=? GROUP BY 1`, func(d *OverviewDay, n int) { d.Closed = n }); err != nil {
			return nil, err
		}
	}
	return map[string]any{
		"project": d,
		"numbers": map[string]int{"open": open, "done": done, "overdue": overdue, "unassigned": unassigned, "openPoints": points},
		"sprint":  sprint,
		"series":  series,
	}, nil
}

// projectActivity is GET /api/projects/{key}/activity: the workspace feed of one project.
func (s *Server) projectActivity(c *Ctx) (any, error) {
	id, err := pathProject(c)
	if err != nil {
		return nil, err
	}
	if err = requireProjectVisible(c, id); err != nil {
		return nil, err
	}
	q := c.R.URL.Query()
	q.Set("project", strconv.FormatInt(id, 10))
	c.R.URL.RawQuery = q.Encode()
	return s.workspaceActivity(c)
}

// patchLabel is PATCH /api/labels/{id}: rename or recolour a label.
func (s *Server) patchLabel(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var old LabelRow
	if err = c.DB.QueryRow(`SELECT id,project,name,color FROM labels WHERE id=?`, id).Scan(&old.ID, &old.Project, &old.Name, &old.Color); err != nil {
		return nil, errMissing
	}
	if err = requireProject(c, "project.manage", old.Project); err != nil {
		return nil, err
	}
	if err = requireWritable(c, old.Project); err != nil {
		return nil, err
	}
	var in struct {
		Name  Opt[string] `json:"name"`
		Color Opt[string] `json:"color"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	bad := map[string]string{}
	name, color := old.Name, old.Color
	if in.Name.Set {
		name = strings.TrimSpace(in.Name.Value)
		var n int
		if name == "" || utf8.RuneCountInString(name) > 30 || strings.Contains(name, ",") {
			bad["name"] = c.Say("Enter 1 to 30 characters, without commas.", "Skriv inn 1 til 30 tegn, uten komma.")
		} else if _ = c.DB.QueryRow(`SELECT count(*) FROM labels WHERE project=? AND name=? AND id<>?`, old.Project, name, id).Scan(&n); n > 0 {
			bad["name"] = c.Say("That label already exists.", "Den etiketten finnes allerede.")
		}
	}
	if in.Color.Set {
		color = strings.ToLower(in.Color.Value)
		if !colorPattern.MatchString(color) {
			bad["color"] = c.Say("Use a colour such as #3366cc.", "Bruk en farge som #3366cc.")
		}
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	if name == old.Name && color == old.Color {
		c.NoAudit() // as it is already: pressed again after its answer was lost
	} else {
		if _, err = c.DB.Exec(`UPDATE labels SET name=?,color=? WHERE id=?`, name, color, id); err != nil {
			return nil, err
		}
		if err = c.Audit("update", "label", id, "Renamed label "+old.Name+" to "+name, request(c)); err != nil {
			return nil, err
		}
	}
	labels, err := labelsOf(c.DB, old.Project)
	if err != nil {
		return nil, err
	}
	for _, l := range labels {
		if l.ID == id {
			return l, nil
		}
	}
	return nil, sql.ErrNoRows
}
