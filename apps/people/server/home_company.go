package main

import (
	"math"
	"sort"
	"time"
)

// The company blocks of Home (permission reports.view): tiles, three charts, and the
// latest activity (audit.view). The headcount of a day is one definition for the tile, the
// trend and the line chart: hired on or before the day, and no last day before it. For
// today the stored status agrees, so the tile equals the Directory's total of the states
// active, on leave and leaving (J16).

// headcountAt counts the people employed on a day.
func (s *Server) headcountAt(db DB, day string) int {
	query := `SELECT COUNT(*) FROM employees WHERE hire_date<=? AND (termination_date='' OR termination_date>=?)`
	if day >= s.today() {
		query += ` AND status<>'terminated'`
	}
	return count(db, query, day, day)
}

// weekdaysBetween counts Monday to Friday from a day to another, both included.
func weekdaysBetween(from, to string) int {
	a, err1 := time.Parse("2006-01-02", from)
	b, err2 := time.Parse("2006-01-02", to)
	if err1 != nil || err2 != nil {
		return 0
	}
	n := 0
	for d := a; !d.After(b); d = d.AddDate(0, 0, 1) {
		if d.Weekday() != time.Saturday && d.Weekday() != time.Sunday {
			n++
		}
	}
	return n
}

// sickRate is the share of working time lost to sick leave in a period, in percent with
// one decimal: sick days (a part day counts its part) over people times working days.
func (s *Server) sickRate(db DB, from, to string) float64 {
	days := weekdaysBetween(from, to)
	people := s.headcountAt(db, to)
	if days == 0 || people == 0 {
		return 0
	}
	sick := count(db, `SELECT COALESCE(SUM(part_c),0) FROM leave_days WHERE type_code='sick' AND day>=? AND day<=?`, from, to)
	return math.Round(float64(sick)/100/float64(people*days)*1000) / 10
}

// month is one of the twelve months of a chart: its key, its first day and the last day
// that counts (today in the current month).
type month struct{ Key, First, Last string }

func (s *Server) lastMonths(n int) []month {
	today := s.today()
	t, _ := time.Parse("2006-01-02", today)
	first := time.Date(t.Year(), t.Month(), 1, 0, 0, 0, 0, time.UTC)
	out := []month{}
	for i := n - 1; i >= 0; i-- {
		f := first.AddDate(0, -i, 0)
		last := f.AddDate(0, 1, -1).Format("2006-01-02")
		if last > today {
			last = today
		}
		out = append(out, month{f.Format("2006-01"), f.Format("2006-01-02"), last})
	}
	return out
}

func (s *Server) homeCompany(q *req, db DB) (any, error) {
	today := s.today()
	t, _ := time.Parse("2006-01-02", today)
	first := today[:8] + "01"
	prevMonthEnd := time.Date(t.Year(), t.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, 0, -1).Format("2006-01-02")
	lastYear := t.AddDate(-1, 0, 0)
	firstLastYear := time.Date(lastYear.Year(), lastYear.Month(), 1, 0, 0, 0, 0, time.UTC).Format("2006-01-02")
	return map[string]any{
		"today":            today,
		"headcount":        s.headcountAt(db, today),
		"headcountPrev":    s.headcountAt(db, prevMonthEnd),
		"hiresThisMonth":   count(db, `SELECT COUNT(*) FROM employees WHERE hire_date>=? AND hire_date<=?`, first, today),
		"leaversThisMonth": count(db, `SELECT COUNT(*) FROM employees WHERE termination_date>=? AND termination_date<=?`, first, today),
		"sickRate":         s.sickRate(db, first, today),
		"sickRatePrevYear": s.sickRate(db, firstLastYear, lastYear.Format("2006-01-02")),
		"awayToday":        count(db, `SELECT COUNT(DISTINCT employee_id) FROM leave_days WHERE day=?`, today),
		"requestsWaiting":  count(db, `SELECT COUNT(*) FROM leave_requests WHERE status='pending'`),
	}, nil
}

type monthPoint struct {
	Month string `json:"month"`
	Value int    `json:"value"`
}

func (s *Server) homeHeadcountByMonth(q *req, db DB) (any, error) {
	out := []monthPoint{}
	for _, m := range s.lastMonths(12) {
		out = append(out, monthPoint{m.Key, s.headcountAt(db, m.Last)})
	}
	return map[string]any{"items": out}, nil
}

type flowPoint struct {
	Month   string `json:"month"`
	Hires   int    `json:"hires"`
	Leavers int    `json:"leavers"`
}

func (s *Server) homeHiresAndLeavers(q *req, db DB) (any, error) {
	out := []flowPoint{}
	for _, m := range s.lastMonths(12) {
		out = append(out, flowPoint{
			m.Key,
			count(db, `SELECT COUNT(*) FROM employees WHERE hire_date>=? AND hire_date<=?`, m.First, m.Last),
			count(db, `SELECT COUNT(*) FROM employees WHERE termination_date>=? AND termination_date<=?`, m.First, m.Last),
		})
	}
	return map[string]any{"items": out}, nil
}

type slice struct {
	ID    int64  `json:"id"`
	Name  string `json:"name"`
	Value int    `json:"value"`
}

// homeByDepartment is the headcount of today by department of the first level (the
// children of the root): at most seven, the rest and the people of the root itself as
// "Other" (id 0).
func (s *Server) homeByDepartment(q *req, db DB) (any, error) {
	rows, err := db.Query(`SELECT id,name,COALESCE(parent_id,0) FROM departments`)
	if err != nil {
		return nil, err
	}
	names, parent := map[int64]string{}, map[int64]int64{}
	roots := 0
	for rows.Next() {
		var id, p int64
		var name string
		if err := rows.Scan(&id, &name, &p); err != nil {
			rows.Close()
			return nil, err
		}
		names[id], parent[id] = name, p
		if p == 0 {
			roots++
		}
	}
	rows.Close()
	// the first level: the child of the single root; with several roots, the root itself
	level1 := func(id int64) int64 {
		for i := 0; i < 20; i++ {
			p := parent[id]
			if roots == 1 && p == 0 {
				return 0 // the root's own people
			}
			if roots == 1 && parent[p] == 0 || roots != 1 && p == 0 {
				return id
			}
			id = p
		}
		return 0
	}
	counts := map[int64]int{}
	crows, err := db.Query(`SELECT department_id,COUNT(*) FROM employees WHERE hire_date<=? AND status<>'terminated' GROUP BY department_id`, s.today())
	if err != nil {
		return nil, err
	}
	for crows.Next() {
		var id int64
		var n int
		if err := crows.Scan(&id, &n); err != nil {
			crows.Close()
			return nil, err
		}
		counts[id] = n
	}
	crows.Close()
	total := map[int64]int{}
	for id, n := range counts {
		total[level1(id)] += n
	}
	other := total[0]
	delete(total, 0)
	list := []slice{}
	for id, n := range total {
		list = append(list, slice{id, names[id], n})
	}
	sort.Slice(list, func(i, j int) bool {
		if list[i].Value != list[j].Value {
			return list[i].Value > list[j].Value
		}
		return list[i].ID < list[j].ID
	})
	if len(list) > 7 {
		for _, rest := range list[7:] {
			other += rest.Value
		}
		list = list[:7]
	}
	if other > 0 {
		list = append(list, slice{0, "Other", other})
	}
	return map[string]any{"items": list, "total": s.headcountAt(db, s.today())}, nil
}

type activityRow struct {
	ID       int64  `json:"id"`
	At       Moment `json:"at"`
	Actor    string `json:"actor"`
	Action   string `json:"action"`
	Entity   string `json:"entity"`
	EntityID int64  `json:"entityId"`
	Summary  string `json:"summary"`
}

// homeActivity is the last 15 rows of the audit trail; audit.view is what lets a person see them.
func (s *Server) homeActivity(q *req, db DB) (any, error) {
	rows, err := db.Query(`SELECT id,at,user_name,action,entity,entity_id,summary FROM klar_audit ORDER BY id DESC LIMIT 15`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []activityRow{}
	for rows.Next() {
		var a activityRow
		if err := rows.Scan(&a.ID, &a.At, &a.Actor, &a.Action, &a.Entity, &a.EntityID, &a.Summary); err != nil {
			return nil, err
		}
		a.Summary = q.trailText(a.Summary)
		out = append(out, a)
	}
	return map[string]any{"items": out}, rows.Err()
}
