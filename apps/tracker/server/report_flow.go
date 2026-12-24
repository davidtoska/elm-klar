package main

import (
	"math"
	"sort"
	"time"
)

// The flow report (E4, screen 31): how many issues lie in each part of the workflow day by day, how
// long an issue takes from started to done, and which ones in progress have been there longest.
//
//	flow        project_days; today is counted live, so the last day equals the issue list
//	cycle time  closed_at minus started_at of finished issues (not epics, not duplicates or declined
//	            ones, not those closed without having been in progress)
//	percentile  nearest rank: the smallest time at least p of the issues stayed within

const (
	cycleDays       = 60  // the scatter, the median and the 85th percentile
	maxCyclePoints  = 400 // points of the scatter, the newest
	maxAging        = 100
	maxCatchUpDays  = 60
	cyclePercentile = 85
)

type FlowDay struct {
	Date    string `json:"date"`
	Todo    int    `json:"todo"`
	Doing   int    `json:"doing"`
	Done    int    `json:"done"`
	Created int    `json:"created"`
	Closed  int    `json:"closed"`
}

type CyclePoint struct {
	Key    string  `json:"key"`
	Title  string  `json:"title"`
	Closed string  `json:"closed"`
	Days   float64 `json:"days"`
}

type CycleWeek struct {
	Start  string  `json:"start"`
	Count  int     `json:"count"`
	Median float64 `json:"median"`
	High   float64 `json:"p85"`
}

type AgingIssue struct {
	Key        string  `json:"key"`
	Title      string  `json:"title"`
	StatusName string  `json:"statusName"`
	Assignee   string  `json:"assignee"`
	Days       float64 `json:"days"`       // since it was started
	StatusDays float64 `json:"statusDays"` // since it entered its status
	Over       bool    `json:"over"`       // started longer ago than the 85th percentile
}

// projectNow counts a project's issues by category at this moment, as GET /api/issues does.
func projectNow(db DB, project int64) (projectDay, error) {
	var d projectDay
	err := db.QueryRow(`SELECT COALESCE(SUM(COALESCE(w.category,'todo')='todo'),0),COALESCE(SUM(w.category='doing'),0),COALESCE(SUM(w.category='done'),0)
 FROM issues i LEFT JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.project=? AND i.deleted_at=''`, project).Scan(&d.todo, &d.doing, &d.done)
	return d, err
}

// projectMoves counts what was created and closed on an Oslo day.
func projectMoves(db DB, project int64, day string, d *projectDay) error {
	begin, _ := time.ParseInLocation("2006-01-02", day, oslo)
	from, to := stamp(begin), stamp(begin.AddDate(0, 0, 1))
	return db.QueryRow(`SELECT (SELECT count(*) FROM issues WHERE project=? AND deleted_at='' AND created_at>=? AND created_at<?),
 (SELECT count(*) FROM issues WHERE project=? AND deleted_at='' AND closed_at>=? AND closed_at<?)`, project, from, to, project, from, to).Scan(&d.created, &d.closed)
}

// catchUpProjectDays writes the project_days missing up to yesterday. The state of a missed day is the
// state now: the ticker comes within ten minutes of midnight, and nothing changes while the server is off.
func catchUpProjectDays(db DB, yesterday string) error {
	rows, err := db.Query(`SELECT p.id,COALESCE((SELECT max(day) FROM project_days d WHERE d.project=p.id),'') FROM projects p WHERE p.archived=0`)
	if err != nil {
		return err
	}
	last := map[int64]string{}
	for rows.Next() {
		var id int64
		var day string
		if err = rows.Scan(&id, &day); err != nil {
			rows.Close()
			return err
		}
		last[id] = day
	}
	rows.Close()
	end, _ := parseDate(yesterday)
	for id, day := range last {
		from, ok := parseDate(day)
		from = from.AddDate(0, 0, 1)
		if oldest := end.AddDate(0, 0, 1-maxCatchUpDays); ok && from.Before(oldest) {
			from = oldest
		} else if !ok {
			from = end // a new project starts its history yesterday
		}
		if from.After(end) {
			continue
		}
		d, err := projectNow(db, id)
		if err != nil {
			return err
		}
		for ; !from.After(end); from = from.AddDate(0, 0, 1) {
			if err = projectMoves(db, id, ymd(from), &d); err != nil {
				return err
			}
			if _, err = db.Exec(`INSERT OR IGNORE INTO project_days(project,day,todo,doing,done,created,closed) VALUES(?,?,?,?,?,?,?)`, id, ymd(from), d.todo, d.doing, d.done, d.created, d.closed); err != nil {
				return err
			}
		}
	}
	return rows.Err()
}

// flowReport is GET /api/reports/flow?project=&from=&to=: one row a day. A day without a snapshot
// keeps the counts of the day before it.
func (s *Server) flowReport(c *Ctx) (any, error) {
	id, from, to, err := reportQuestion(c)
	if err != nil {
		return nil, err
	}
	now := today(c)
	if to > now {
		to = now
	}
	rows, err := c.DB.Query(`SELECT day,todo,doing,done,created,closed FROM project_days WHERE project=? AND day<=? AND day<? ORDER BY day`, id, to, now)
	if err != nil {
		return nil, err
	}
	stored := map[string]FlowDay{}
	var before FlowDay // the newest day before the period
	first := ""
	for rows.Next() {
		var d FlowDay
		if err = rows.Scan(&d.Date, &d.Todo, &d.Doing, &d.Done, &d.Created, &d.Closed); err != nil {
			rows.Close()
			return nil, err
		}
		if first == "" {
			first = d.Date
		}
		if d.Date < from {
			before = d
		}
		stored[d.Date] = d
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, err
	}
	days := []FlowDay{}
	if first != "" && first > from {
		from = first // before its history a project has nothing to show
	}
	if first == "" {
		from = now
	}
	day, _ := parseDate(from)
	end, _ := parseDate(to)
	for prev := before; !day.After(end); day = day.AddDate(0, 0, 1) {
		d, ok := stored[ymd(day)]
		if !ok {
			d = FlowDay{Date: ymd(day), Todo: prev.Todo, Doing: prev.Doing, Done: prev.Done}
		}
		if d.Date == now {
			live, err := projectNow(c.DB, id)
			if err == nil {
				err = projectMoves(c.DB, id, now, &live)
			}
			if err != nil {
				return nil, err
			}
			d = FlowDay{now, live.todo, live.doing, live.done, live.created, live.closed}
		}
		days = append(days, d)
		prev = d
	}
	return map[string]any{"from": from, "to": to, "days": days}, nil
}

// percentile is the nearest-rank percentile of times in ascending order (0 when there are none).
func percentile(sorted []float64, p int) float64 {
	if len(sorted) == 0 {
		return 0
	}
	return sorted[max(0, (len(sorted)*p+99)/100-1)]
}

func daysBetween(from, to string) float64 {
	a, _ := time.Parse(time.RFC3339, from)
	b, _ := time.Parse(time.RFC3339, to)
	return math.Round(b.Sub(a).Hours()/24*10) / 10
}

// cycleTimes reads the finished issues of a project closed from one Oslo day through another, oldest first.
func cycleTimes(db DB, project int64, from, to string) ([]CyclePoint, error) {
	begin, _ := time.ParseInLocation("2006-01-02", from, oslo)
	end, _ := time.ParseInLocation("2006-01-02", to, oslo)
	rows, err := db.Query(`SELECT p.key||'-'||i.number,i.title,i.started_at,i.closed_at FROM issues i JOIN projects p ON p.id=i.project
 WHERE i.project=? AND i.deleted_at='' AND i.type<>'epic' AND i.resolution='done' AND i.started_at<>'' AND i.closed_at>=? AND i.closed_at<? ORDER BY i.closed_at,i.id`,
		project, stamp(begin), stamp(end.AddDate(0, 0, 1)))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []CyclePoint{}
	for rows.Next() {
		var p CyclePoint
		var started, closed string
		if err = rows.Scan(&p.Key, &p.Title, &started, &closed); err != nil {
			return nil, err
		}
		at, _ := time.Parse(time.RFC3339, closed)
		p.Closed, p.Days = osloDate(at), max(0, daysBetween(started, closed))
		out = append(out, p)
	}
	return out, rows.Err()
}

func sortedDays(points []CyclePoint) []float64 {
	out := make([]float64, len(points))
	for i, p := range points {
		out[i] = p.Days
	}
	sort.Float64s(out)
	return out
}

// cycleReport is GET /api/reports/cycle-time?project=&from=&to=: the last 60 days up to `to` as points
// with their median and 85th percentile, and both for each week (from Monday) of the period.
func (s *Server) cycleReport(c *Ctx) (any, error) {
	id, from, to, err := reportQuestion(c)
	if err != nil {
		return nil, err
	}
	end, _ := parseDate(to)
	points, err := cycleTimes(c.DB, id, ymd(end.AddDate(0, 0, 1-cycleDays)), to)
	if err != nil {
		return nil, err
	}
	times, count := sortedDays(points), len(points)
	if count > maxCyclePoints {
		points = points[count-maxCyclePoints:]
	}
	period, err := cycleTimes(c.DB, id, from, to)
	if err != nil {
		return nil, err
	}
	weeks := []CycleWeek{}
	for i := 0; i < len(period); {
		start := mondayOf(period[i].Closed)
		k := i
		for k < len(period) && mondayOf(period[k].Closed) == start {
			k++
		}
		t := sortedDays(period[i:k])
		weeks = append(weeks, CycleWeek{start, k - i, percentile(t, 50), percentile(t, cyclePercentile)})
		i = k
	}
	return map[string]any{"points": points, "count": count, "truncated": count > len(points), "days": cycleDays,
		"median": percentile(times, 50), "p85": percentile(times, cyclePercentile), "weeks": weeks}, nil
}

func mondayOf(day string) string {
	d, _ := parseDate(day)
	return ymd(d.AddDate(0, 0, -(int(d.Weekday())+6)%7))
}

// agingReport is GET /api/reports/aging?project=: the issues in progress now, longest first.
func (s *Server) agingReport(c *Ctx) (any, error) {
	id, _, _, err := reportQuestion(c)
	if err != nil {
		return nil, err
	}
	now := today(c)
	end, _ := parseDate(now)
	points, err := cycleTimes(c.DB, id, ymd(end.AddDate(0, 0, 1-cycleDays)), now)
	if err != nil {
		return nil, err
	}
	limit := percentile(sortedDays(points), cyclePercentile)
	rows, err := c.DB.Query(`SELECT p.key||'-'||i.number,i.title,w.name,COALESCE(u.name,''),COALESCE(NULLIF(i.started_at,''),i.created_at),
 COALESCE((SELECT max(a.at) FROM activity a WHERE a.issue=i.id AND a.field='status'),i.created_at)
 FROM issues i JOIN projects p ON p.id=i.project JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status LEFT JOIN users u ON u.id=i.assignee
 WHERE i.project=? AND i.deleted_at='' AND i.type<>'epic' AND w.category='doing' ORDER BY 5,i.id`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	at := stamp(c.Now())
	items, total, over := []AgingIssue{}, 0, 0
	for rows.Next() {
		var a AgingIssue
		var started, entered string
		if err = rows.Scan(&a.Key, &a.Title, &a.StatusName, &a.Assignee, &started, &entered); err != nil {
			return nil, err
		}
		a.Days, a.StatusDays = daysBetween(started, at), daysBetween(entered, at)
		a.Over = len(points) > 0 && a.Days > limit
		total++
		if a.Over {
			over++
		}
		if len(items) < maxAging {
			items = append(items, a)
		}
	}
	return map[string]any{"items": items, "total": total, "over": over, "p85": limit}, rows.Err()
}
