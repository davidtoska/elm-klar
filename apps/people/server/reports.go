package main

import (
	"math"
	"sort"
	"strings"
	"time"
)

// The two reports of screens 27 and 28 (permission reports.view): headcount and turnover,
// and absence. Both take `from`, `to` (default: the last 24 months up to today; `to` never
// passes today) and `by` (department or location, workforce only). Every request writes
// one audit row `report.view`, at most one per user, report and day.
//
// Definitions, printed under the charts in both languages:
//   - headcount of a day: hired on or before it, no last day before it (as Home);
//   - turnover of a month: leavers in the 12 months up to its end / the average of the
//     month-end headcounts of those 12 months, in percent;
//   - voluntary: resignation and retirement; involuntary: dismissal, contract end, other;
//   - absence rate: sick days (a part day counts its part) / possible working days, where
//     a person's possible days are the days of the period they are employed that fall on
//     a weekday of their own work pattern (public holidays are not taken off).

const maxReportMonths = 60

type reportEmp struct {
	dept             string
	location         string
	hire, term, why  string
	status, workDays string
}

func (s *Server) loadReportEmps(db DB) ([]reportEmp, error) {
	rows, err := db.Query(`SELECT d.name,e.location,e.hire_date,e.termination_date,e.termination_reason,e.status,e.work_days FROM employees e JOIN departments d ON d.id=e.department_id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []reportEmp{}
	for rows.Next() {
		var e reportEmp
		if err := rows.Scan(&e.dept, &e.location, &e.hire, &e.term, &e.why, &e.status, &e.workDays); err != nil {
			return nil, err
		}
		out = append(out, e)
	}
	return out, rows.Err()
}

// employedOn is the headcount definition of Home, for one person and one day.
func (s *Server) employedOn(e *reportEmp, day string) bool {
	if e.hire > day || (e.term != "" && e.term < day) {
		return false
	}
	return !(e.status == "terminated" && day >= s.today())
}

func isVoluntary(reason string) bool { return reason == "resignation" || reason == "retirement" }

// reportRange reads and checks from, to and the months between them.
func (s *Server) reportRange(q *req) (string, string, []month, error) {
	today := s.today()
	to, err := q.dateParam("to")
	if err != nil {
		return "", "", nil, err
	}
	from, err := q.dateParam("from")
	if err != nil {
		return "", "", nil, err
	}
	if to == "" || to > today {
		to = today
	}
	if from == "" {
		t, _ := time.Parse("2006-01-02", to)
		from = time.Date(t.Year(), t.Month()-23, 1, 0, 0, 0, 0, time.UTC).Format("2006-01-02")
	}
	if from > to {
		return "", "", nil, fieldErrors(map[string]string{"from": q.say("The start must not be after the end.", "Starten kan ikke være etter slutten.")})
	}
	a, _ := time.Parse("2006-01-02", from)
	b, _ := time.Parse("2006-01-02", to)
	months := []month{}
	for f := time.Date(a.Year(), a.Month(), 1, 0, 0, 0, 0, time.UTC); !f.After(b); f = f.AddDate(0, 1, 0) {
		first, last := f.Format("2006-01-02"), f.AddDate(0, 1, -1).Format("2006-01-02")
		if first < from {
			first = from
		}
		if last > to {
			last = to
		}
		months = append(months, month{f.Format("2006-01"), first, last})
		if len(months) > maxReportMonths {
			return "", "", nil, fieldErrors(map[string]string{"from": q.say("The period is at most 60 months.", "Perioden er høyst 60 måneder.")})
		}
	}
	return from, to, months, nil
}

// auditReportView writes the audit row of a report, once per user, report and day.
func (s *Server) auditReportView(q *req, db DB, report string) error {
	summary := "Viewed the " + report + " report"
	day := s.now().UTC().Format("2006-01-02")
	if count(db, `SELECT COUNT(*) FROM klar_audit WHERE action='report.view' AND user_id=? AND summary=? AND at>=?`, q.user.ID, summary, day) > 0 {
		return nil
	}
	return q.audit(db, "report.view", "report", 0, summary)
}

func round1(v float64) float64 { return math.Round(v*10) / 10 }

type workforceMonth struct {
	Month       string  `json:"month"`
	Headcount   int     `json:"headcount"`
	Hires       int     `json:"hires"`
	Leavers     int     `json:"leavers"`
	Voluntary   int     `json:"voluntary"`
	Involuntary int     `json:"involuntary"`
	Turnover    float64 `json:"turnover"`
}

type workforceGroup struct {
	Name      string  `json:"name"`
	Headcount int     `json:"headcount"`
	Hires     int     `json:"hires"`
	Leavers   int     `json:"leavers"`
	Voluntary int     `json:"voluntary"`
	Turnover  float64 `json:"turnover"`
}

type reasonCount struct {
	Reason string `json:"reason"`
	Count  int    `json:"count"`
}

// turnoverOver is the turnover of the 12 months that end with the month of `last`: leavers
// in them over the average month-end headcount, in percent with one decimal.
func (s *Server) turnoverOver(emps []*reportEmp, last string) float64 {
	t, _ := time.Parse("2006-01-02", last)
	start := time.Date(t.Year(), t.Month()-11, 1, 0, 0, 0, 0, time.UTC).Format("2006-01-02")
	leavers, today := 0, s.today()
	for _, e := range emps {
		if e.term != "" && e.term >= start && e.term <= last && e.term <= today {
			leavers++
		}
	}
	sum := 0.0
	for i := 0; i < 12; i++ {
		end := time.Date(t.Year(), t.Month()-time.Month(i), 1, 0, 0, 0, 0, time.UTC).AddDate(0, 1, -1).Format("2006-01-02")
		if i == 0 || end > last {
			end = last
		}
		n := 0
		for _, e := range emps {
			if s.employedOn(e, end) {
				n++
			}
		}
		sum += float64(n)
	}
	avg := sum / 12
	if avg == 0 {
		return 0
	}
	return round1(float64(leavers) / avg * 100)
}

func (s *Server) workforceReport(q *req, db DB) (any, error) {
	from, to, months, err := s.reportRange(q)
	if err != nil {
		return nil, err
	}
	by := q.param("by")
	if by == "" {
		by = "department"
	}
	if by != "department" && by != "location" {
		return nil, fieldErrors(map[string]string{"by": q.say("Choose department or location.", "Velg avdeling eller sted.")})
	}
	all, err := s.loadReportEmps(db)
	if err != nil {
		return nil, err
	}
	emps := make([]*reportEmp, len(all))
	for i := range all {
		emps[i] = &all[i]
	}
	today := s.today()
	outMonths := []workforceMonth{}
	for _, m := range months {
		row := workforceMonth{Month: m.Key}
		for _, e := range emps {
			if s.employedOn(e, m.Last) {
				row.Headcount++
			}
			if e.hire >= m.First && e.hire <= m.Last {
				row.Hires++
			}
			if e.term != "" && e.term >= m.First && e.term <= m.Last && e.term <= today {
				row.Leavers++
				if isVoluntary(e.why) {
					row.Voluntary++
				} else {
					row.Involuntary++
				}
			}
		}
		row.Turnover = s.turnoverOver(emps, m.Last)
		outMonths = append(outMonths, row)
	}
	reasons := map[string]int{}
	firstYear, leavers := 0, 0
	groups := map[string]*workforceGroup{}
	group := func(e *reportEmp) *workforceGroup {
		name := e.dept
		if by == "location" {
			name = e.location
		}
		g := groups[name]
		if g == nil {
			g = &workforceGroup{Name: name}
			groups[name] = g
		}
		return g
	}
	for _, e := range emps {
		g := group(e)
		if s.employedOn(e, to) {
			g.Headcount++
		}
		if e.hire >= from && e.hire <= to {
			g.Hires++
		}
		if e.term != "" && e.term >= from && e.term <= to && e.term <= today {
			g.Leavers++
			leavers++
			if isVoluntary(e.why) {
				g.Voluntary++
			}
			why := e.why
			if why == "" {
				why = "other"
			}
			reasons[why]++
			if h, err := time.Parse("2006-01-02", e.hire); err == nil && e.term <= h.AddDate(1, 0, 0).Format("2006-01-02") {
				firstYear++
			}
		}
	}
	// the turnover of a group: its leavers in the 12 months up to `to` over its average headcount
	groupList := []workforceGroup{}
	for name, g := range groups {
		members := []*reportEmp{}
		for _, e := range emps {
			if (by == "department" && e.dept == name) || (by == "location" && e.location == name) {
				members = append(members, e)
			}
		}
		g.Turnover = s.turnoverOver(members, to)
		groupList = append(groupList, *g)
	}
	sort.Slice(groupList, func(i, j int) bool { return groupList[i].Name < groupList[j].Name })
	reasonList := []reasonCount{}
	for _, r := range append(append([]string{}, terminationReasons...), "") {
		if n := reasons[r]; n > 0 {
			reasonList = append(reasonList, reasonCount{r, n})
		}
	}
	if err := s.auditReportView(q, db, "workforce"); err != nil {
		return nil, err
	}
	return map[string]any{
		"from": from, "to": to, "by": by,
		"months":  outMonths,
		"groups":  groupList,
		"reasons": reasonList,
		"firstYear": map[string]any{
			"leavers": firstYear, "totalLeavers": leavers,
		},
	}, nil
}

type absenceMonth struct {
	Month     string  `json:"month"`
	SickC     int     `json:"sickC"`
	PossibleC int     `json:"possibleC"`
	Rate      float64 `json:"rate"`
}

type heatRow struct {
	Weekday int   `json:"weekday"`
	SickC   []int `json:"sickC"`
}

type absenceRow struct {
	Department string `json:"department"`
	Type       string `json:"type"`
	DaysC      int    `json:"daysC"`
	People     int    `json:"people"`
}

// possibleDays counts the days of [from, to] that a person employed from hire to term (empty:
// still employed) works by their pattern: the digits are ISO weekdays, 1 = Monday.
func possibleDays(workDays, hire, term, from, to string) int {
	if hire > from {
		from = hire
	}
	if term != "" && term < to {
		to = term
	}
	a, err1 := time.Parse("2006-01-02", from)
	b, err2 := time.Parse("2006-01-02", to)
	if err1 != nil || err2 != nil {
		return 0
	}
	n := 0
	for d := a; !d.After(b); d = d.AddDate(0, 0, 1) {
		wd := int(d.Weekday())
		if wd == 0 {
			wd = 7
		}
		if strings.ContainsRune(workDays, rune('0'+wd)) {
			n++
		}
	}
	return n
}

// possibleByMonth is, per month, the sum over people of possibleDays*100. The weekday counts
// of each month are made once; a person employed for the whole month takes them by pattern,
// and only the people hired or leaving inside a month are counted day by day.
func possibleByMonth(emps []reportEmp, months []month) []int {
	out := make([]int, len(months))
	counts := make([][8]int, len(months))
	for i, m := range months {
		a, err1 := time.Parse("2006-01-02", m.First)
		b, err2 := time.Parse("2006-01-02", m.Last)
		if err1 != nil || err2 != nil {
			continue
		}
		for d := a; !d.After(b); d = d.AddDate(0, 0, 1) {
			wd := int(d.Weekday())
			if wd == 0 {
				wd = 7
			}
			counts[i][wd]++
		}
	}
	// patterns repeat a lot: sum the weekday counts once per distinct pattern and month
	byPattern := map[string][]int{}
	for k := range emps {
		e := &emps[k]
		pat, ok := byPattern[e.workDays]
		if !ok {
			pat = make([]int, len(months))
			for i := range months {
				for wd := 1; wd <= 7; wd++ {
					if strings.ContainsRune(e.workDays, rune('0'+wd)) {
						pat[i] += counts[i][wd]
					}
				}
			}
			byPattern[e.workDays] = pat
		}
		for i, m := range months {
			if e.hire <= m.First && (e.term == "" || e.term >= m.Last) {
				out[i] += pat[i] * 100
			} else {
				out[i] += possibleDays(e.workDays, e.hire, e.term, m.First, m.Last) * 100
			}
		}
	}
	return out
}

func (s *Server) absenceReport(q *req, db DB) (any, error) {
	from, to, months, err := s.reportRange(q)
	if err != nil {
		return nil, err
	}
	emps, err := s.loadReportEmps(db)
	if err != nil {
		return nil, err
	}
	index := map[string]int{}
	out := make([]absenceMonth, len(months))
	possible := possibleByMonth(emps, months)
	for i, m := range months {
		index[m.Key] = i
		out[i].Month = m.Key
		out[i].PossibleC = possible[i]
	}
	heat := make([]heatRow, 7)
	for i := range heat {
		heat[i] = heatRow{Weekday: i + 1, SickC: make([]int, len(months))}
	}
	// one row per day, in the order of the index: the database has nothing to sort
	rows, err := db.Query(`SELECT day,SUM(part_c) FROM leave_days WHERE type_code='sick' AND day>=? AND day<=? GROUP BY day`, from, to)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var day string
		var part int
		if err := rows.Scan(&day, &part); err != nil {
			rows.Close()
			return nil, err
		}
		date, valid := parseDate(day)
		i, ok := index[day[:7]]
		if !ok || !valid {
			continue
		}
		out[i].SickC += part
		heat[(int(date.Weekday())+6)%7].SickC[i] += part
	}
	rows.Close()
	sickC, possibleC := 0, 0
	for i := range out {
		if out[i].PossibleC > 0 {
			out[i].Rate = round1(float64(out[i].SickC) / float64(out[i].PossibleC) * 100)
		}
		sickC += out[i].SickC
		possibleC += out[i].PossibleC
	}
	rate := 0.0
	if possibleC > 0 {
		rate = round1(float64(sickC) / float64(possibleC) * 100)
	}
	table, err := absenceByDepartment(db, from, to)
	if err != nil {
		return nil, err
	}
	spells := count(db, `SELECT COUNT(DISTINCT request_id) FROM leave_days WHERE type_code='sick' AND day>=? AND day<=?`, from, to)
	certified := count(db, `SELECT COUNT(*) FROM leave_requests r WHERE r.id IN (SELECT request_id FROM leave_days WHERE type_code='sick' AND day>=? AND day<=?) AND (r.needs_certificate=1 OR EXISTS (SELECT 1 FROM documents x WHERE x.leave_request_id=r.id AND x.deleted_at IS NULL))`, from, to)
	people := 0
	for _, m := range months {
		for k := range emps {
			if s.employedOn(&emps[k], m.Last) {
				people++
			}
		}
	}
	perPerson, share := 0.0, 0.0
	if len(months) > 0 && people > 0 {
		perPerson = math.Round(float64(spells)/(float64(people)/float64(len(months)))*100) / 100
	}
	if spells > 0 {
		share = round1(float64(certified) / float64(spells) * 100)
	}
	if err := s.auditReportView(q, db, "absence"); err != nil {
		return nil, err
	}
	return map[string]any{
		"from": from, "to": to,
		"months": out,
		"heat":   heat,
		"rows":   table,
		"tiles": map[string]any{
			"rate": rate, "sickC": sickC, "possibleC": possibleC,
			"spells": spells, "spellsPerPerson": perPerson,
			"certified": certified, "certificateShare": share,
		},
	}, nil
}

// absenceByDepartment is the table of the absence report. The days are grouped by the ids
// before the department names are looked up: a name on every row makes the sort twice as dear.
func absenceByDepartment(db DB, from, to string) ([]absenceRow, error) {
	rows, err := db.Query(`SELECT dep.name,x.kind,x.days,x.people FROM (
		SELECT department_id AS dept,type_code AS kind,SUM(part_c) AS days,COUNT(DISTINCT employee_id) AS people
		FROM leave_days WHERE type_code<>'vacation' AND day>=? AND day<=? GROUP BY 1,2
	) x JOIN departments dep ON dep.id=x.dept ORDER BY x.kind,dep.name`, from, to)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	table := []absenceRow{}
	for rows.Next() {
		var r absenceRow
		if err := rows.Scan(&r.Department, &r.Type, &r.DaysC, &r.People); err != nil {
			return nil, err
		}
		table = append(table, r)
	}
	return table, rows.Err()
}
