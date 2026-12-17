package main

import (
	"time"
)

// BurnDay is one day of a sprint burn-down. Remaining is null after the data clock.
type BurnDay struct {
	Date      string `json:"date"`
	Ideal     int    `json:"ideal"`
	Remaining *int   `json:"remaining"`
}

// burndown returns the points still open at the end of each day of a sprint, against the
// straight line from the planned points to zero. An issue counts as done from the day of its
// last status change when its status is now in a done category.
func (s *Server) burndown(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	return burndownOf(c, id)
}

// burndownOf is the burn-down of one sprint; the Home tile uses it for the current project's sprint.
func burndownOf(c *Ctx, id int64) (map[string]any, error) {
	if err := requireSprintVisible(c, id); err != nil {
		return nil, err
	}
	sp, err := sprintByID(c.DB, id)
	if err != nil {
		return nil, err
	}
	start, ok1 := parseDate(sp.StartDate)
	end, ok2 := parseDate(sp.EndDate)
	if !ok1 || !ok2 || end.Before(start) {
		return nil, c.Fail(422, "validation", "The sprint has no valid dates.", "Sprinten har ingen gyldige datoer.")
	}
	if end.Sub(start) > 90*24*time.Hour {
		end = start.AddDate(0, 0, 90)
	}
	rows, err := c.DB.Query(`SELECT i.estimate,COALESCE(ws.category,'todo'),substr(i.created_at,1,10),
 COALESCE((SELECT MAX(substr(a.at,1,10)) FROM activity a WHERE a.issue=i.id AND a.field='status'),'')
 FROM issues i LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status WHERE i.sprint=? AND i.deleted_at = ''`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type item struct {
		points int
		done   string
	}
	var items []item
	total := 0
	for rows.Next() {
		var points int
		var category, created, last string
		if err = rows.Scan(&points, &category, &created, &last); err != nil {
			return nil, err
		}
		total += points
		it := item{points: points}
		if category == "done" {
			it.done = last
			if it.done == "" {
				it.done = created
			}
		}
		items = append(items, it)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	clock := asOf(c)
	count := int(end.Sub(start).Hours()/24) + 1
	days := make([]BurnDay, 0, count)
	for i := 0; i < count; i++ {
		date := start.AddDate(0, 0, i).Format("2006-01-02")
		day := BurnDay{Date: date}
		if count > 1 {
			day.Ideal = int(float64(total)*float64(count-1-i)/float64(count-1) + 0.5)
		}
		if date <= clock {
			left := 0
			for _, it := range items {
				if it.done == "" || it.done > date {
					left += it.points
				}
			}
			day.Remaining = &left
		}
		days = append(days, day)
	}
	return map[string]any{"sprintId": id, "startDate": sp.StartDate, "endDate": sp.EndDate, "total": total, "days": days}, nil
}
