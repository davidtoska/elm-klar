package main

import (
	"database/sql"
	"time"
)

// The sprint report (screen 15) and its print page (screen 26). Both read sprint_issues; for a closed
// sprint the points are the frozen ones, never the live issue.

type ReportItem struct {
	ID       int64  `json:"id"`
	Key      string `json:"key"`
	Title    string `json:"title"`
	Status   string `json:"status"`
	Done     bool   `json:"done"`
	Assignee string `json:"assignee"`
	Outcome  string `json:"outcome"`
	Group    int    `json:"group"` // 1 completed, 2 not completed, 3 added after start, 4 removed
	Points   int    `json:"points"`
	AtStart  int    `json:"pointsAtStart"`
}

type ReportDay struct {
	Day       string `json:"day"`
	Weekend   bool   `json:"weekend"`
	Remaining *int   `json:"remaining"`
}

type ReportCapacity struct {
	User   int64  `json:"user"`
	Name   string `json:"name"`
	Points int    `json:"points"`
}

type SprintReport struct {
	Sprint     *SprintRow       `json:"sprint"`
	Project    string           `json:"projectName"`
	Today      string           `json:"today"`
	Committed  int              `json:"committedPoints"`
	CommittedN int              `json:"committedIssues"`
	Completed  int              `json:"completedPoints"`
	CompletedN int              `json:"completedIssues"`
	Added      int              `json:"addedPoints"`
	AddedN     int              `json:"addedIssues"`
	Removed    int              `json:"removedPoints"`
	RemovedN   int              `json:"removedIssues"`
	Remaining  int              `json:"remainingPoints"`
	DaysLeft   int              `json:"daysLeft"` // of the sprint that runs; 0 for a planned or a closed one
	Days       []ReportDay      `json:"days"`
	Items      []ReportItem     `json:"items"`
	Capacity   []ReportCapacity `json:"capacity"`
	CapacityTo int              `json:"capacityTotal"`
	Velocity   int              `json:"velocity"`
	CanManage  bool             `json:"canManage"`
}

func buildReport(c *Ctx, id int64) (*SprintReport, error) {
	if err := requireSprintVisible(c, id); err != nil {
		return nil, err
	}
	sp, err := sprintByID(c.DB, id)
	if err != nil {
		return nil, err
	}
	r := &SprintReport{Sprint: sp, Today: today(c), Days: []ReportDay{}, Items: []ReportItem{}, Capacity: []ReportCapacity{}}
	_ = c.DB.QueryRow(`SELECT name FROM projects WHERE id=?`, sp.ProjectID).Scan(&r.Project)
	r.CanManage = sp.State != "closed" && !sp.Archived && requireProject(c, "sprint.manage", sp.ProjectID) == nil
	closed := sp.State == "closed"
	// planned sprints have no frozen rows yet: their issues are read live. A row removed without an
	// outcome was taken out before the start (older data keeps some): it was never in the sprint.
	source := `FROM sprint_issues r`
	arg := `r.sprint=?`
	if sp.State == "planned" {
		source = `FROM (SELECT id AS issue, 0 AS committed, '' AS removed_at, '' AS outcome, 0 AS points_at_start, 0 AS points_at_end, sprint FROM issues WHERE deleted_at='') r`
		arg = `r.sprint=?`
	}
	rows, err := c.DB.Query(`SELECT i.id,p.key||'-'||i.number,i.title,i.status,COALESCE(ws.category,'todo')='done',COALESCE(u.name,''),
 r.committed,r.removed_at,r.outcome,r.points_at_start,r.points_at_end,i.estimate `+source+` JOIN issues i ON i.id=r.issue JOIN projects p ON p.id=i.project
 LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status LEFT JOIN users u ON u.id=i.assignee WHERE `+arg+` AND NOT (r.committed=0 AND r.removed_at<>'' AND r.outcome='')
 ORDER BY i.rank, i.id`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	_ = sql.ErrNoRows
	// the projects table is joined by a second query below; the join here is on the issue
	for rows.Next() {
		var it ReportItem
		var committed int
		var removedAt, outcome string
		var atEnd, live int
		if err = rows.Scan(&it.ID, &it.Key, &it.Title, &it.Status, &it.Done, &it.Assignee, &committed, &removedAt, &outcome, &it.AtStart, &atEnd, &live); err != nil {
			return nil, err
		}
		it.Points = live
		it.Outcome = outcome
		if closed && outcome != "" {
			it.Points = atEnd
			it.Done = outcome == "completed"
		}
		removed := removedAt != "" || outcome == "removed"
		switch {
		case removed:
			it.Group = 4
			it.Points = it.AtStart // what left the commitment: the tile, the group and the total agree
		case committed == 0 && sp.State != "planned":
			it.Group = 3
		case it.Done:
			it.Group = 1
		default:
			it.Group = 2
		}
		r.Items = append(r.Items, it)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	for _, it := range r.Items {
		switch it.Group {
		case 1:
			r.Completed += it.Points
			r.CompletedN++
		case 3:
			r.Added += it.Points
			r.AddedN++
			if it.Done {
				r.Completed += it.Points
				r.CompletedN++
			}
		case 4:
			r.Removed += it.Points
			r.RemovedN++
		}
		if it.Group != 4 && !it.Done {
			r.Remaining += it.Points
		}
	}
	r.Committed, r.CommittedN = sp.Committed, sp.CommittedN
	if sp.State == "planned" {
		r.Committed, r.CommittedN = sp.Points, sp.Issues
	}
	if closed {
		r.Completed = sp.Completed
	}
	// the burndown: every day of the sprint, the stored points, today's point live while it runs
	stored := map[string]int{}
	days, err := c.DB.Query(`SELECT day,remaining FROM sprint_days WHERE sprint=?`, id)
	if err != nil {
		return nil, err
	}
	for days.Next() {
		var day string
		var v int
		if err = days.Scan(&day, &v); err != nil {
			days.Close()
			return nil, err
		}
		stored[day] = v
	}
	days.Close()
	if sp.State == "active" {
		stored[r.Today] = sprintDayValue(c.DB, id)
	}
	if from, ok := parseDate(sp.StartDate); ok {
		if to, ok2 := parseDate(sp.EndDate); ok2 {
			lastValue := -1
			for d, n := from, 0; !d.After(to) && n < 70; d, n = d.AddDate(0, 0, 1), n+1 {
				day := d.Format("2006-01-02")
				rd := ReportDay{Day: day, Weekend: d.Weekday() == time.Saturday || d.Weekday() == time.Sunday}
				if v, has := stored[day]; has && (closed || day <= r.Today) {
					v := v
					rd.Remaining = &v
					lastValue = n
				}
				r.Days = append(r.Days, rd)
			}
			if lastValue >= 0 && (closed || sp.State == "active") {
				v := r.Remaining
				r.Days[lastValue].Remaining = &v
			}
		}
	}
	if sp.State == "active" {
		if t, ok := parseDate(r.Today); ok {
			if e, ok2 := parseDate(sp.EndDate); ok2 {
				if n := int(e.Sub(t).Hours() / 24); n > 0 {
					r.DaysLeft = n
				}
			}
		}
	}
	cap, err := c.DB.Query(`SELECT c.user,u.name,c.points FROM sprint_capacity c JOIN users u ON u.id=c.user WHERE c.sprint=? ORDER BY u.name`, id)
	if err != nil {
		return nil, err
	}
	for cap.Next() {
		var x ReportCapacity
		if err = cap.Scan(&x.User, &x.Name, &x.Points); err != nil {
			cap.Close()
			return nil, err
		}
		r.CapacityTo += x.Points
		r.Capacity = append(r.Capacity, x)
	}
	cap.Close()
	if r.CapacityTo == 0 {
		r.CapacityTo = sp.Capacity
	}
	r.Velocity = velocityOf(c.DB, sp.ProjectID, id)
	return r, nil
}

func sprintDayValue(db DB, id int64) int {
	d, _ := sprintCounters(db, id)
	return d.remaining
}

// velocityOf is the mean completed points of the last three closed sprints of a project, other than this one.
func velocityOf(db DB, project, except int64) int {
	var v sql.NullFloat64
	_ = db.QueryRow(`SELECT avg(completed_points) FROM (SELECT completed_points FROM sprints WHERE project=? AND state='closed' AND id<>? ORDER BY end_date DESC, id DESC LIMIT 3)`, project, except).Scan(&v)
	if !v.Valid {
		return 0
	}
	return int(v.Float64 + 0.5)
}

func (s *Server) sprintReport(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	return buildReport(c, id)
}
