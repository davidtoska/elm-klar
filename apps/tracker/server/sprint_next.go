package main

import (
	"regexp"
	"strconv"
	"time"
)

// NextSprint is what "New sprint" suggests (screen 14): the next number, the period after the
// last sprint with the same length, and the same capacity. Nothing is stored.
type NextSprint struct {
	ProjectID int64  `json:"projectId"`
	Name      string `json:"name"`
	StartDate string `json:"startDate"`
	EndDate   string `json:"endDate"`
	Capacity  int    `json:"capacity"`
}

var lastNumber = regexp.MustCompile(`^(.*?)(\d{1,6})$`)

// nextSprintName counts the last sprint's number up; a name without a number gives "<KEY> Sprint 1".
func nextSprintName(key, last string) string {
	if m := lastNumber.FindStringSubmatch(last); m != nil {
		n, _ := strconv.Atoi(m[2])
		return m[1] + strconv.Itoa(n+1)
	}
	return key + " Sprint 1"
}

// nextSprintPeriod starts on the first working day after the last sprint, never before today, and
// keeps its length; without an earlier sprint it is two weeks, Monday to Friday, from the next Monday.
func nextSprintPeriod(lastStart, lastEnd, today string) (string, string) {
	now, ok := parseDate(today)
	if !ok {
		return "", ""
	}
	from, okFrom := parseDate(lastStart)
	to, okTo := parseDate(lastEnd)
	if !okFrom || !okTo {
		start := now
		for start.Weekday() != time.Monday {
			start = start.AddDate(0, 0, 1)
		}
		return ymd(start), ymd(start.AddDate(0, 0, 11))
	}
	days := int(to.Sub(from).Hours()/24 + 0.5)
	start := to.AddDate(0, 0, 1)
	if start.Before(now) {
		start = now
	}
	for start.Weekday() == time.Saturday || start.Weekday() == time.Sunday {
		start = start.AddDate(0, 0, 1)
	}
	return ymd(start), ymd(start.AddDate(0, 0, days))
}

// nextSprint is GET /api/projects/{key}/next-sprint.
func (s *Server) nextSprint(c *Ctx) (any, error) {
	id, err := pathProject(c)
	if err != nil {
		return nil, err
	}
	if err = requireProjectVisible(c, id); err != nil {
		return nil, err
	}
	if err = requireProject(c, "sprint.manage", id); err != nil {
		return nil, err
	}
	out := &NextSprint{ProjectID: id}
	var key, name, start, end string
	if err = c.DB.QueryRow(`SELECT key FROM projects WHERE id=?`, id).Scan(&key); err != nil {
		return nil, err
	}
	// No earlier sprint leaves the four values empty, which is the first-sprint suggestion.
	_ = c.DB.QueryRow(`SELECT name,start_date,end_date,capacity FROM sprints WHERE project=? ORDER BY end_date DESC, id DESC LIMIT 1`, id).Scan(&name, &start, &end, &out.Capacity)
	out.Name = nextSprintName(key, name)
	out.StartDate, out.EndDate = nextSprintPeriod(start, end, today(c))
	return out, nil
}
