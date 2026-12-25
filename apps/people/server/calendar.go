package main

import (
	"fmt"
	"sort"
	"strings"
)

// The absence calendar (plan screen 15): who is away in a period, for a team, a
// department or everyone. At most 62 days and 60 people; a type that is private shows
// only to those who may see that person's leave, others see "away".

const calendarMaxDays, calendarMaxPeople = 62, 60

type calPerson struct {
	ID             int64  `json:"id"`
	Name           string `json:"name"`
	DepartmentID   int64  `json:"departmentId"`
	DepartmentName string `json:"departmentName"`
	Country        string `json:"country"`
}

type calAbsence struct {
	RequestID  int64  `json:"requestId"`
	EmployeeID int64  `json:"employeeId"`
	Type       string `json:"type"`
	Private    bool   `json:"private"`
	StartDate  string `json:"startDate"`
	EndDate    string `json:"endDate"`
	Status     string `json:"status"`
	// Open is a sick leave without a last day: endDate is today, and the person is away until further notice.
	Open bool `json:"open"`
}

type calHoliday struct {
	Country string `json:"country"`
	Day     string `json:"day"`
	Name    string `json:"name"`
}

type calCoverage struct {
	DepartmentID int64    `json:"departmentId"`
	Name         string   `json:"name"`
	Days         []string `json:"days"`
}

func inList(column string, ids []int64) (string, []any) {
	marks := make([]string, len(ids))
	args := make([]any, len(ids))
	for i, id := range ids {
		marks[i], args[i] = "?", id
	}
	return column + " IN (" + strings.Join(marks, ",") + ")", args
}

func (s *Server) leaveCalendar(q *req, db DB) (any, error) {
	today := s.today()
	from, err := q.dateParam("from")
	if err != nil {
		return nil, err
	}
	to, err := q.dateParam("to")
	if err != nil {
		return nil, err
	}
	if from == "" {
		from = today[:8] + "01"
	}
	if to == "" {
		t, _ := parseDate(from)
		to = t.AddDate(0, 1, -1).Format(dateLayout)
	}
	ft, _ := parseDate(from)
	tt, _ := parseDate(to)
	switch {
	case tt.Before(ft):
		return nil, fieldErrors(map[string]string{"to": q.say("The last day cannot be before the first day.", "Siste dag kan ikke være før første dag.")})
	case int(tt.Sub(ft).Hours()/24)+1 > calendarMaxDays:
		return nil, fieldErrors(map[string]string{"to": q.say("Show at most 62 days at a time.", "Vis høyst 62 dager om gangen.")})
	}
	me, err := loadLeaveEmployee(db, q.user.EmployeeID)
	if err != nil {
		return nil, err
	}
	scope := q.param("scope")
	if scope == "" {
		scope = "team"
	}
	dept := int64(q.intParam("department", 0))
	var where string
	var args []any
	switch {
	case dept != 0:
		if !q.user.can("leave.viewAll") {
			return nil, forbidden()
		}
		where, args = `e.department_id=?`, []any{dept}
		scope = "department"
	case scope == "team":
		if count(db, `SELECT COUNT(*) FROM employees WHERE manager_id=?`, me.ID) > 0 {
			where, args = `(e.manager_id=? OR e.id=?)`, []any{me.ID, me.ID}
		} else if me.ManagerID != 0 {
			where, args = `(e.manager_id=? OR e.id=?)`, []any{me.ManagerID, me.ID}
		} else {
			where, args = `e.id=?`, []any{me.ID}
		}
	case scope == "department":
		where, args = `e.department_id=?`, []any{me.DepartmentID}
	case scope == "all":
		if !q.user.can("leave.viewAll") {
			return nil, forbidden()
		}
		where = `1=1`
	default:
		return nil, fieldErrors(map[string]string{"scope": q.say("scope must be team, department or all", "scope må være team, department eller all")})
	}
	rows, err := db.Query(`SELECT e.id,e.first_name||' '||e.last_name,e.department_id,d.name,e.country FROM employees e JOIN departments d ON d.id=e.department_id
		WHERE e.status<>'terminated' AND `+where+` ORDER BY `+byPerson+` LIMIT ?`, append(args, calendarMaxPeople+1)...)
	if err != nil {
		return nil, err
	}
	people := []calPerson{}
	for rows.Next() {
		var p calPerson
		if err := rows.Scan(&p.ID, &p.Name, &p.DepartmentID, &p.DepartmentName, &p.Country); err != nil {
			rows.Close()
			return nil, err
		}
		people = append(people, p)
	}
	rows.Close()
	if len(people) > calendarMaxPeople {
		n := count(db, `SELECT COUNT(*) FROM employees e WHERE e.status<>'terminated' AND `+where, args...)
		e := httpErr(422, "groupTooLarge", q.say(
			fmt.Sprintf("This group has %d people, and the calendar shows at most %d. Choose a smaller group.", n, calendarMaxPeople),
			fmt.Sprintf("Denne gruppen har %d personer, og kalenderen viser høyst %d. Velg en mindre gruppe.", n, calendarMaxPeople)))
		e.Fields["scope"] = e.Message
		return nil, e
	}
	out := map[string]any{"from": from, "to": to, "scope": scope, "total": len(people), "people": people,
		"absences": []calAbsence{}, "holidays": []calHoliday{}, "coverage": []calCoverage{}}
	if len(people) == 0 {
		return out, nil
	}
	ids := make([]int64, len(people))
	countries, depts := map[string]bool{}, map[int64]string{}
	for i, p := range people {
		ids[i], countries[p.Country], depts[p.DepartmentID] = p.ID, true, p.DepartmentName
	}
	cond, cargs := inList("r.employee_id", ids)
	arows, err := db.Query(`SELECT r.id,r.employee_id,r.kind,r.start_date,r.end_date,r.status,COALESCE(t.private,0),r.is_open FROM leave_requests r LEFT JOIN leave_types t ON t.code=r.kind
		WHERE `+cond+` AND r.status IN ('pending','approved') AND r.start_date<=? AND (r.end_date>=? OR r.is_open=1) ORDER BY r.employee_id,r.start_date,r.id`, append(cargs, to, from)...)
	if err != nil {
		return nil, err
	}
	var absences []calAbsence
	for arows.Next() {
		var a calAbsence
		var private int
		if err := arows.Scan(&a.RequestID, &a.EmployeeID, &a.Type, &a.StartDate, &a.EndDate, &a.Status, &private, &a.Open); err != nil {
			arows.Close()
			return nil, err
		}
		a.Private = private == 1
		absences = append(absences, a)
	}
	arows.Close()
	seen := map[int64]bool{}
	for i := range absences {
		a := &absences[i]
		ok, known := seen[a.EmployeeID]
		if !known {
			ok = canSeeLeaveOf(db, q.user, a.EmployeeID)
			seen[a.EmployeeID] = ok
		}
		if !ok {
			a.RequestID = 0
			if a.Private {
				a.Type = ""
			}
		}
	}
	if absences != nil {
		out["absences"] = absences
	}
	var cs []any
	for c := range countries {
		cs = append(cs, c)
	}
	hols := []calHoliday{}
	hrows, err := db.Query(`SELECT country,day,name_en,name_nb FROM holidays WHERE country IN (`+strings.TrimSuffix(strings.Repeat("?,", len(cs)), ",")+`) AND day>=? AND day<=? ORDER BY day,country`, append(cs, from, to)...)
	if err != nil {
		return nil, err
	}
	for hrows.Next() {
		var h calHoliday
		var en, nb string
		if err := hrows.Scan(&h.Country, &h.Day, &en, &nb); err != nil {
			hrows.Close()
			return nil, err
		}
		h.Name = q.say(en, nb)
		hols = append(hols, h)
	}
	hrows.Close()
	out["holidays"] = hols
	coverage := []calCoverage{}
	for id, name := range depts {
		var minCoverage int
		_ = db.QueryRow(`SELECT min_coverage_percent FROM departments WHERE id=?`, id).Scan(&minCoverage)
		heads := count(db, `SELECT COUNT(*) FROM employees WHERE department_id=? AND status<>'terminated'`, id)
		drows, err := db.Query(`SELECT day,COUNT(DISTINCT employee_id) FROM leave_days WHERE department_id=? AND day>=? AND day<=? GROUP BY day ORDER BY day`, id, from, to)
		if err != nil {
			return nil, err
		}
		c := calCoverage{DepartmentID: id, Name: name, Days: []string{}}
		for drows.Next() {
			var day string
			var away int
			if err := drows.Scan(&day, &away); err != nil {
				drows.Close()
				return nil, err
			}
			if heads > 0 && (heads-away)*100 < heads*minCoverage {
				c.Days = append(c.Days, day)
			}
		}
		drows.Close()
		if len(c.Days) > 0 {
			coverage = append(coverage, c)
		}
	}
	sort.Slice(coverage, func(i, j int) bool { return coverage[i].DepartmentID < coverage[j].DepartmentID })
	out["coverage"] = coverage
	return out, nil
}
