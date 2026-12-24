package main

import (
	"bytes"
	csvfile "encoding/csv"
	"fmt"
	"strconv"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The velocity report (screen 19): committed against completed points of the closed sprints of one
// project in a period, with the rolling mean of the last three. The chart, the table and the CSV
// all come from the same rows.

// maxReportMonths is the longest period a report takes (plan section 6).
const maxReportMonths = 24

type VelocityRow struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	StartDate string `json:"startDate"`
	EndDate   string `json:"endDate"`
	Committed int    `json:"committedPoints"`
	Completed int    `json:"completedPoints"`
	Rolling   int    `json:"rolling"`
}

type VelocityReport struct {
	ProjectID int64         `json:"projectId"`
	Project   string        `json:"project"`
	Name      string        `json:"projectName"`
	From      string        `json:"from"`
	To        string        `json:"to"`
	Items     []VelocityRow `json:"items"`
	Average   int           `json:"average"`
}

// reportQuestion reads what a report of one project is asked: the project (visible to the caller)
// and the period, from a year back to today when nothing is named.
func reportQuestion(c *Ctx) (id int64, from, to string, err error) {
	v := c.Param("project")
	if v == "" {
		return 0, "", "", c.Invalid("project", "Name a project.", "Oppgi et prosjekt.")
	}
	id, ok := projectID(c.DB, v)
	if !ok || id < 0 {
		return 0, "", "", c.NotFound()
	}
	if err = requireProjectVisible(c, id); err != nil {
		return 0, "", "", err
	}
	to, from = c.Param("to"), c.Param("from")
	if to == "" {
		to = today(c)
	}
	end, ok := parseDate(to)
	if !ok {
		return 0, "", "", c.Invalid("to", "Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
	}
	if from == "" {
		from = end.AddDate(-1, 0, 0).Format("2006-01-02")
	}
	begin, ok := parseDate(from)
	if !ok {
		return 0, "", "", c.Invalid("from", "Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
	}
	if begin.After(end) {
		return 0, "", "", c.Invalid("from", "The period starts after it ends.", "Perioden starter etter at den slutter.")
	}
	if begin.AddDate(0, maxReportMonths, 0).Before(end) {
		return 0, "", "", c.Invalid("from", "The period is at most 24 months.", "Perioden er høyst 24 måneder.")
	}
	return id, from, to, nil
}

func buildVelocity(c *Ctx) (*VelocityReport, error) {
	id, from, to, err := reportQuestion(c)
	if err != nil {
		return nil, err
	}
	rep := &VelocityReport{ProjectID: id, From: from, To: to, Items: []VelocityRow{}}
	if err := c.DB.QueryRow(`SELECT key,name FROM projects WHERE id=?`, id).Scan(&rep.Project, &rep.Name); err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT id,name,start_date,end_date,committed_points,completed_points FROM sprints WHERE project=? AND state='closed' ORDER BY end_date, id`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var all []VelocityRow
	for rows.Next() {
		var r VelocityRow
		if err = rows.Scan(&r.ID, &r.Name, &r.StartDate, &r.EndDate, &r.Committed, &r.Completed); err != nil {
			return nil, err
		}
		sum, n := 0, 0
		for k := len(all); k >= 0 && n < 3; k-- {
			if k == len(all) {
				sum += r.Completed
			} else {
				sum += all[k].Completed
			}
			n++
		}
		r.Rolling = (sum*2 + n) / (2 * n)
		all = append(all, r)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	total := 0
	for _, r := range all {
		if r.EndDate >= from && r.EndDate <= to {
			rep.Items = append(rep.Items, r)
			total += r.Completed
		}
	}
	if len(rep.Items) > 0 {
		rep.Average = (total*2 + len(rep.Items)) / (2 * len(rep.Items))
	}
	return rep, nil
}

func (s *Server) velocityReport(c *Ctx) (any, error) { return buildVelocity(c) }

func (s *Server) velocityCSV(c *Ctx) (any, error) {
	rep, err := buildVelocity(c)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "report", rep.ProjectID, fmt.Sprintf("Exported the velocity of %s as CSV", rep.Project), request(c)); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	out := csvfile.NewWriter(&buf)
	_ = out.Write([]string{c.Say("Sprint", "Sprint"), c.Say("Start", "Start"), c.Say("End", "Slutt"), c.Say("Committed", "Forpliktet"), c.Say("Completed", "Fullført"), c.Say("Rolling velocity", "Glidende fart")})
	for _, r := range rep.Items {
		_ = out.Write([]string{formulaGuard(r.Name), r.StartDate, r.EndDate, strconv.Itoa(r.Committed), strconv.Itoa(r.Completed), strconv.Itoa(r.Rolling)})
	}
	out.Flush()
	return klar.File{Name: "tracker-velocity-" + rep.Project + "-" + today(c) + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}
