package main

import (
	"math"
	"sort"
	"strconv"
	"time"
)

// The roadmap of a project (plan 5.6, screen 28). Every number is computed here; the client draws.
//
//	throughput   points of the epic's own children closed in the last 42 days, over 30 working days
//	remaining    points of the open children; a child without an estimate counts as the project's median
//	projected    today plus remaining over throughput, in working days
//	atRisk       the projection is after the due date
//	stalled      open work and nothing closed in the 42 days: no projection
//
// A closed child without an estimate counts as the median too, so that an epic whose children were
// never estimated still has a pace.

const (
	maxRoadmapEpics   = 60
	maxScheduleEvents = 300
	maxScheduleDays   = 62
	throughputDays    = 42
	throughputWorking = 30
)

// RoadmapEpic is one row of the roadmap.
type RoadmapEpic struct {
	ID           int64  `json:"id"`
	Key          string `json:"key"`
	Title        string `json:"title"`
	Status       string `json:"status"`
	StatusName   string `json:"statusName"`
	Category     string `json:"category"`
	Assignee     string `json:"assignee"`
	StartDate    string `json:"startDate"`
	DueDate      string `json:"dueDate"`
	ClosedDate   string `json:"closedDate"`
	Version      int    `json:"version"`
	Children     int    `json:"childCount"`
	DoneChildren int    `json:"doneChildren"`
	Points       int    `json:"points"`
	DonePoints   int    `json:"donePoints"`
	NotEstimated int    `json:"notEstimated"`
	Projected    string `json:"projected"`
	Slip         *int   `json:"slip"` // days from the due date to the projection (or the close); negative is early
	Risk         string `json:"risk"` // "", atRisk, stalled

	closedPoints, openUnestimated, closedUnestimated int
}

// addWorkingDays moves n working days (Monday to Friday) on from a day.
func addWorkingDays(d time.Time, n int) time.Time {
	for n > 0 {
		d = d.AddDate(0, 0, 1)
		if wd := d.Weekday(); wd != time.Saturday && wd != time.Sunday {
			n--
		}
	}
	return d
}

// project fills the projection, the slip and the risk of an epic from its sums.
func (e *RoadmapEpic) project(today time.Time, median int) {
	due, hasDue := parseDate(e.DueDate)
	slip := func(end time.Time) {
		if hasDue {
			n := int(math.Round(end.Sub(due).Hours() / 24))
			e.Slip = &n
		}
	}
	if e.Category == "done" {
		if closed, ok := parseDate(e.ClosedDate); ok {
			slip(closed)
		}
		return
	}
	if e.Children == e.DoneChildren {
		return // no open work: nothing to project
	}
	remaining := e.Points - e.DonePoints + e.openUnestimated*median
	pace := float64(e.closedPoints+e.closedUnestimated*median) / throughputWorking
	if pace <= 0 {
		e.Risk = "stalled"
		return
	}
	end := addWorkingDays(today, min(int(math.Ceil(float64(remaining)/pace)), 2600)) // at most ten years
	e.Projected = ymd(end)
	slip(end)
	if hasDue && end.After(due) {
		e.Risk = "atRisk"
	}
}

// medianEstimate is the middle estimate of a project's issues (1 when nothing is estimated).
func medianEstimate(db DB, project int64) int {
	var n int
	if db.QueryRow(`SELECT estimate FROM issues WHERE project=? AND deleted_at='' AND has_estimate=1 AND type<>'epic' ORDER BY estimate
 LIMIT 1 OFFSET (SELECT count(*)/2 FROM issues WHERE project=? AND deleted_at='' AND has_estimate=1 AND type<>'epic')`, project, project).Scan(&n) != nil || n < 1 {
		return 1
	}
	return n
}

// roadmapEpics reads the open epics of a project and those closed in the last 90 days, by due date
// (none last), with their sums and projections. more says that the cap cut the list.
func roadmapEpics(db DB, project int64, todayText string, onlyOpen bool) (out []*RoadmapEpic, more bool, err error) {
	today, ok := parseDate(todayText)
	if !ok {
		return nil, false, nil
	}
	since := ymd(today.AddDate(0, 0, -throughputDays))
	closedSince := ymd(today.AddDate(0, 0, -90))
	if onlyOpen {
		closedSince = "9999"
	}
	rows, err := db.Query(`SELECT e.id,p.key||'-'||e.number,e.title,e.status,COALESCE(es.name,e.status),COALESCE(es.category,'todo'),COALESCE(u.name,''),
 COALESCE(NULLIF(e.start_date,''),substr(e.created_at,1,10)),e.due_date,substr(e.closed_at,1,10),e.version,
 count(ch.id),
 COALESCE(SUM(CASE WHEN cs.category='done' THEN 1 ELSE 0 END),0),
 COALESCE(SUM(ch.estimate),0),
 COALESCE(SUM(CASE WHEN cs.category='done' THEN ch.estimate ELSE 0 END),0),
 COALESCE(SUM(CASE WHEN ch.id IS NOT NULL AND ch.has_estimate=0 THEN 1 ELSE 0 END),0),
 COALESCE(SUM(CASE WHEN cs.category='done' AND substr(ch.closed_at,1,10)>? THEN ch.estimate ELSE 0 END),0),
 COALESCE(SUM(CASE WHEN ch.id IS NOT NULL AND COALESCE(cs.category,'todo')<>'done' AND ch.has_estimate=0 THEN 1 ELSE 0 END),0),
 COALESCE(SUM(CASE WHEN cs.category='done' AND substr(ch.closed_at,1,10)>? AND ch.has_estimate=0 THEN 1 ELSE 0 END),0)
 FROM issues e JOIN projects p ON p.id=e.project
 LEFT JOIN workflow_statuses es ON es.project=e.project AND es.key=e.status
 LEFT JOIN users u ON u.id=e.assignee
 LEFT JOIN issues ch ON ch.parent=e.id AND ch.deleted_at=''
 LEFT JOIN workflow_statuses cs ON cs.project=ch.project AND cs.key=ch.status
 WHERE e.project=? AND e.type='epic' AND e.deleted_at='' AND (COALESCE(es.category,'todo')<>'done' OR substr(e.closed_at,1,10)>=?)
 GROUP BY e.id ORDER BY e.due_date='', e.due_date, e.id LIMIT ?`, since, since, project, closedSince, maxRoadmapEpics+1)
	if err != nil {
		return nil, false, err
	}
	defer rows.Close()
	for rows.Next() {
		e := &RoadmapEpic{}
		if err = rows.Scan(&e.ID, &e.Key, &e.Title, &e.Status, &e.StatusName, &e.Category, &e.Assignee, &e.StartDate, &e.DueDate, &e.ClosedDate, &e.Version,
			&e.Children, &e.DoneChildren, &e.Points, &e.DonePoints, &e.NotEstimated, &e.closedPoints, &e.openUnestimated, &e.closedUnestimated); err != nil {
			return nil, false, err
		}
		out = append(out, e)
	}
	if err = rows.Err(); err != nil {
		return nil, false, err
	}
	rows.Close()
	if len(out) > maxRoadmapEpics {
		out, more = out[:maxRoadmapEpics], true
	}
	median := medianEstimate(db, project)
	for _, e := range out {
		e.project(today, median)
	}
	return out, more, nil
}

// anyEpicAtRisk is the roadmap's part of project health.
func anyEpicAtRisk(db DB, project int64, today string) bool {
	epics, _, err := roadmapEpics(db, project, today, true)
	if err != nil {
		return false
	}
	for _, e := range epics {
		if e.Risk == "atRisk" {
			return true
		}
	}
	return false
}

// reportProject reads the project of a report route that the caller may see.
func reportProject(c *Ctx) (int64, error) {
	id, err := pathProject(c)
	if err != nil {
		return 0, err
	}
	return id, requireProjectVisible(c, id)
}

// projectRoadmap is GET /api/projects/{key}/roadmap.
func (s *Server) projectRoadmap(c *Ctx) (any, error) {
	id, err := reportProject(c)
	if err != nil {
		return nil, err
	}
	epics, more, err := roadmapEpics(c.DB, id, today(c), false)
	if err != nil {
		return nil, err
	}
	if epics == nil {
		epics = []*RoadmapEpic{}
	}
	return map[string]any{"items": epics, "truncated": more, "today": today(c), "median": medianEstimate(c.DB, id)}, nil
}

// ScheduleEvent is one span of the schedule: an epic from its start to its due date (or its
// projection), or the period of a sprint.
type ScheduleEvent struct {
	Kind      string `json:"kind"` // epic, sprint, release, issue
	ID        int64  `json:"id"`
	Key       string `json:"key"`
	Project   string `json:"project"`
	Title     string `json:"title"`
	StartDate string `json:"startDate"`
	EndDate   string `json:"endDate"`
	State     string `json:"state"` // an epic: "", atRisk, stalled, done; a sprint: planned, active, closed
}

// period reads from and to: both dates, in order, at most maxScheduleDays apart.
func period(c *Ctx) (string, string, error) {
	from, okFrom := parseDate(c.Param("from"))
	to, okTo := parseDate(c.Param("to"))
	if !okFrom {
		return "", "", c.Invalid("from", "Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
	}
	if !okTo {
		return "", "", c.Invalid("to", "Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
	}
	if to.Before(from) || from.AddDate(0, 0, maxScheduleDays).Before(to) {
		return "", "", c.Invalid("to", "The period is 1 to "+strconv.Itoa(maxScheduleDays)+" days.", "Perioden er 1 til "+strconv.Itoa(maxScheduleDays)+" dager.")
	}
	return ymd(from), ymd(to), nil
}

// scheduleOf collects the epics and sprints of one project that touch the period.
func scheduleOf(db DB, project int64, from, to, today string) ([]ScheduleEvent, error) {
	var key string
	if err := db.QueryRow(`SELECT key FROM projects WHERE id=?`, project).Scan(&key); err != nil {
		return nil, err
	}
	out := []ScheduleEvent{}
	add := func(e ScheduleEvent) {
		if e.EndDate < e.StartDate {
			e.EndDate = e.StartDate
		}
		if e.StartDate <= to && e.EndDate >= from {
			e.Project = key
			out = append(out, e)
		}
	}
	epics, _, err := roadmapEpics(db, project, today, false)
	if err != nil {
		return nil, err
	}
	for _, e := range epics {
		end, state := e.DueDate, e.Risk
		if e.Category == "done" {
			state = "done"
		}
		if end == "" {
			end = e.Projected
		}
		if end == "" {
			end = e.ClosedDate
		}
		if end != "" { // an epic with no end of any kind has no span
			add(ScheduleEvent{Kind: "epic", ID: e.ID, Key: e.Key, Title: e.Title, StartDate: e.StartDate, EndDate: end, State: state})
		}
	}
	rows, err := db.Query(`SELECT id,name,start_date,end_date,state FROM sprints WHERE project=? AND start_date<=? AND end_date>=? ORDER BY start_date,id`, project, to, from)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		e := ScheduleEvent{Kind: "sprint"}
		if err = rows.Scan(&e.ID, &e.Title, &e.StartDate, &e.EndDate, &e.State); err != nil {
			return nil, err
		}
		add(e)
	}
	return out, rows.Err()
}

// capEvents sorts by start and cuts at the cap; the second answer says that something was cut.
func capEvents(events []ScheduleEvent) ([]ScheduleEvent, bool) {
	sort.SliceStable(events, func(i, j int) bool { return events[i].StartDate < events[j].StartDate })
	if len(events) > maxScheduleEvents {
		return events[:maxScheduleEvents], true
	}
	return events, false
}

// projectSchedule is GET /api/projects/{key}/schedule?from=&to=.
func (s *Server) projectSchedule(c *Ctx) (any, error) {
	id, err := reportProject(c)
	if err != nil {
		return nil, err
	}
	from, to, err := period(c)
	if err != nil {
		return nil, err
	}
	events, err := scheduleOf(c.DB, id, from, to, today(c))
	if err != nil {
		return nil, err
	}
	events, cut := capEvents(events)
	return map[string]any{"items": events, "truncated": cut}, nil
}
