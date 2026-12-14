package main

import (
	"database/sql"
	"errors"
	"fmt"
	"regexp"
	"strconv"
	"strings"
	"time"
)

var (
	statuses        = []string{"active", "on_leave", "terminated"}
	locations       = []string{"Oslo", "Bergen", "Trondheim", "Stavanger", "Stockholm", "Copenhagen", "London", "Remote"}
	employmentTypes = []string{"permanent", "fixed_term", "contractor", "intern"}
	currencies      = []string{"NOK", "EUR", "SEK", "DKK", "USD", "GBP"}
	emailPattern    = regexp.MustCompile(`^[^@\s]+@[^@\s]+\.[^@\s]+$`)
	phonePattern    = regexp.MustCompile(`^[+0-9 ()-]{6,24}$`)
)

func oneOf(v string, list []string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}

// employeeRecord is a row of the employees table (the snapshot of today's records).
type employeeRecord struct {
	ID, DepartmentID, ManagerID, LocationID    int64
	Number, FirstName, LastName, Email, Phone  string
	Title, DepartmentName, ManagerName, Status string
	Location, EmploymentType, HireDate         string
	BirthDate, Address, Currency               string
	Country, JobFamily, WorkDays, ProbationEnd string
	TerminationDate, TerminationReason, Gender string
	NationalID, BankAccount, PrivatePhone      string
	PreferredName, UpdatedAt                   string
	SalaryMinor, BonusPercent, Version         int
	Level, FtePercent, NoticeMonths            int
}

const employeeSelect = `SELECT e.id,e.number,e.first_name,e.last_name,e.email,e.phone,e.title,e.department_id,d.name,
	COALESCE(e.manager_id,0),COALESCE(m.first_name||' '||m.last_name,''),e.status,e.location,e.employment_type,e.hire_date,
	e.birth_date,e.address,e.salary_minor,e.currency,e.bonus_percent,e.version,e.updated_at,
	e.country,COALESCE(e.location_id,0),e.job_family,e.level,e.fte_percent,e.work_days,e.probation_end,e.notice_months,
	e.termination_date,e.termination_reason,e.gender,e.national_id,e.bank_account,e.private_phone,e.preferred_name
	FROM employees e JOIN departments d ON d.id=e.department_id LEFT JOIN employees m ON m.id=e.manager_id`

func (e *employeeRecord) scan(row interface{ Scan(...any) error }) error {
	return row.Scan(&e.ID, &e.Number, &e.FirstName, &e.LastName, &e.Email, &e.Phone, &e.Title, &e.DepartmentID, &e.DepartmentName,
		&e.ManagerID, &e.ManagerName, &e.Status, &e.Location, &e.EmploymentType, &e.HireDate, &e.BirthDate, &e.Address,
		&e.SalaryMinor, &e.Currency, &e.BonusPercent, &e.Version, &e.UpdatedAt,
		&e.Country, &e.LocationID, &e.JobFamily, &e.Level, &e.FtePercent, &e.WorkDays, &e.ProbationEnd, &e.NoticeMonths,
		&e.TerminationDate, &e.TerminationReason, &e.Gender, &e.NationalID, &e.BankAccount, &e.PrivatePhone, &e.PreferredName)
}

func loadEmployee(db DB, id int64) (*employeeRecord, error) {
	var e employeeRecord
	if err := e.scan(db.QueryRow(employeeSelect+` WHERE e.id=?`, id)); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, notFound("The employee")
		}
		return nil, err
	}
	return &e, nil
}

// listedEmployee is the directory view: public inside the company.
type listedEmployee struct {
	ID             int64  `json:"id"`
	Number         string `json:"number"`
	FirstName      string `json:"firstName"`
	LastName       string `json:"lastName"`
	Email          string `json:"email"`
	Phone          string `json:"phone"`
	Title          string `json:"title"`
	DepartmentID   int64  `json:"departmentId"`
	DepartmentName string `json:"departmentName"`
	ManagerID      int64  `json:"managerId"`
	ManagerName    string `json:"managerName"`
	Status         string `json:"status"`
	Location       string `json:"location"`
	EmploymentType string `json:"employmentType"`
	HireDate       string `json:"hireDate"`
}

func (e *employeeRecord) listed() listedEmployee {
	return listedEmployee{e.ID, e.Number, e.FirstName, e.LastName, e.Email, e.Phone, e.Title, e.DepartmentID, e.DepartmentName,
		e.ManagerID, e.ManagerName, e.Status, e.Location, e.EmploymentType, e.HireDate}
}

// state is derived from stored facts and the day (plan 3.2).
func (e *employeeRecord) state(today string) string {
	switch {
	case e.HireDate > today:
		return "starting"
	case e.Status != "terminated" && e.TerminationDate != "" && e.TerminationDate >= today:
		return "leaving"
	case e.Status == "terminated":
		return "terminated"
	case e.Status == "on_leave":
		return "on_leave"
	}
	return "active"
}

var employeeSorts = listSpec{
	sorts: map[string]string{
		"id":         "e.id",
		"name":       "e.last_name COLLATE NOCASE, e.first_name COLLATE NOCASE",
		"lastName":   "e.last_name COLLATE NOCASE",
		"firstName":  "e.first_name COLLATE NOCASE",
		"title":      "e.title COLLATE NOCASE",
		"department": "d.name COLLATE NOCASE",
		"hireDate":   "e.hire_date",
		"number":     "e.number",
		"status":     "e.status",
		"location":   "e.location",
	},
	defaultSort: "name", defaultDir: "asc",
}

// directoryRow is a row of the Directory: the public fields and the derived state.
type directoryRow struct {
	listedEmployee
	State string `json:"state"`
	Level int    `json:"level"`
}

// derivedState is the SQL form of employeeRecord.state; both placeholders are today.
const derivedState = `CASE WHEN e.hire_date > ? THEN 'starting'
	WHEN e.status != 'terminated' AND e.termination_date != '' AND e.termination_date >= ? THEN 'leaving'
	WHEN e.status = 'terminated' THEN 'terminated'
	WHEN e.status = 'on_leave' THEN 'on_leave' ELSE 'active' END`

var directoryStates = []string{"starting", "active", "on_leave", "leaving", "terminated"}

// listParam reads a comma-separated parameter into its values.
func (q *req) listParam(name string) []string {
	var out []string
	for _, v := range strings.Split(q.param(name), ",") {
		if v = strings.TrimSpace(v); v != "" {
			out = append(out, v)
		}
	}
	return out
}

// idList reads a comma-separated parameter of ids; a text that is not an id is 422 on the name.
func (q *req) idList(name string) ([]int64, error) {
	var ids []int64
	for _, v := range q.listParam(name) {
		var id int64
		if _, err := fmt.Sscan(v, &id); err != nil || fmt.Sprint(id) != v {
			return nil, fieldErrors(map[string]string{name: q.say(name+" must be ids", name+" må være id-er")})
		}
		ids = append(ids, id)
	}
	return ids, nil
}

func (s *Server) listEmployees(q *req, db DB) (any, error) {
	var f filter
	today := q.today()
	if t := q.param("q"); t != "" {
		p := likePattern(t)
		f.add(`(lower(e.first_name||' '||e.last_name) LIKE ? ESCAPE '\' OR lower(e.email) LIKE ? ESCAPE '\' OR lower(e.number) LIKE ? ESCAPE '\' OR lower(e.title) LIKE ? ESCAPE '\')`, p, p, p, p)
	}
	if ids, err := q.idList("department"); err != nil {
		return nil, err
	} else if len(ids) > 0 {
		marks := strings.TrimSuffix(strings.Repeat("?,", len(ids)), ",")
		args := make([]any, len(ids))
		for i, id := range ids {
			args[i] = id
		}
		if q.param("direct") == "1" || q.param("subtree") == "0" {
			f.add(`e.department_id IN (`+marks+`)`, args...)
		} else {
			f.add(`e.department_id IN (WITH RECURSIVE t(id) AS (SELECT id FROM departments WHERE id IN (`+marks+`) UNION ALL SELECT d2.id FROM departments d2 JOIN t ON d2.parent_id=t.id) SELECT id FROM t)`, args...)
		}
	}
	// state is the derived state of plan 3.2; status stays as the stored value.
	if values := q.listParam("state"); len(values) > 0 {
		for _, v := range values {
			if !oneOf(v, directoryStates) {
				return nil, fieldErrors(map[string]string{"state": q.say("Unknown state "+v, "Ukjent tilstand "+v)})
			}
		}
		marks := strings.TrimSuffix(strings.Repeat("?,", len(values)), ",")
		args := []any{today, today}
		for _, v := range values {
			args = append(args, v)
		}
		f.add(`(`+derivedState+`) IN (`+marks+`)`, args...)
	}
	if v := q.param("status"); v != "" {
		if !oneOf(v, statuses) {
			return nil, fieldErrors(map[string]string{"status": "Unknown status " + v})
		}
		f.add(`e.status=?`, v)
	}
	if values := q.listParam("location"); len(values) > 0 {
		for _, v := range values {
			if !oneOf(v, locations) {
				return nil, fieldErrors(map[string]string{"location": q.say("Unknown location "+v, "Ukjent sted "+v)})
			}
		}
		f.in(`e.location`, values)
	}
	if values := q.listParam("employmentType"); len(values) > 0 {
		for _, v := range values {
			if !oneOf(v, employmentTypes) {
				return nil, fieldErrors(map[string]string{"employmentType": q.say("Unknown employment type "+v, "Ukjent ansettelsestype "+v)})
			}
		}
		f.in(`e.employment_type`, values)
	}
	if values := q.listParam("level"); len(values) > 0 {
		for _, v := range values {
			if n, err := strconv.Atoi(v); err != nil || n < 1 || n > 20 {
				return nil, fieldErrors(map[string]string{"level": q.say("level must be a number from 1 to 20", "level må være et tall fra 1 til 20")})
			}
		}
		f.in(`e.level`, values)
	}
	for _, bound := range []struct{ name, op string }{{"from", ">="}, {"to", "<="}} {
		v, err := q.dateParam(bound.name)
		if err != nil {
			return nil, err
		}
		if v != "" {
			f.add(`e.hire_date `+bound.op+` ?`, v)
		}
	}
	managerParam := "managerId"
	if q.param(managerParam) == "" {
		managerParam = "manager"
	}
	if v := q.param(managerParam); v != "" {
		id := q.user.EmployeeID
		if v != "me" {
			if _, err := fmt.Sscan(v, &id); err != nil {
				return nil, fieldErrors(map[string]string{managerParam: q.say("managerId must be an employee id or me", "managerId må være en ansatt-id eller me")})
			}
		}
		f.add(`e.manager_id=?`, id)
	}
	order, pageNo, size, offset, err := q.paging(employeeSorts)
	if err != nil {
		return nil, err
	}
	from := ` FROM employees e JOIN departments d ON d.id=e.department_id LEFT JOIN employees m ON m.id=e.manager_id` + f.where()
	total := count(db, `SELECT COUNT(*)`+from, f.args...)
	rows, err := db.Query(employeeSelect[:strings.Index(employeeSelect, "\n\tFROM")]+from+` ORDER BY `+order+` LIMIT ? OFFSET ?`, append(append([]any{}, f.args...), size, offset)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []directoryRow{}
	for rows.Next() {
		var e employeeRecord
		if err := e.scan(rows); err != nil {
			return nil, err
		}
		items = append(items, directoryRow{e.listed(), e.state(today), e.Level})
	}
	return page{items, total, pageNo, size}, rows.Err()
}

func parseDate(s string) (time.Time, bool) {
	t, err := time.Parse("2006-01-02", s)
	return t, err == nil
}

// reportsTo reports whether person (transitively) reports to boss.
func reportsTo(db DB, person, boss int64) bool {
	for i := 0; i < 50 && person != 0; i++ {
		var m sql.NullInt64
		if err := db.QueryRow(`SELECT manager_id FROM employees WHERE id=?`, person).Scan(&m); err != nil || !m.Valid {
			return false
		}
		if m.Int64 == boss {
			return true
		}
		person = m.Int64
	}
	return false
}

func nullable(id int64) any {
	if id == 0 {
		return nil
	}
	return id
}

var defaultOnboarding = []struct {
	title string
	days  int
}{
	{"Sign the employment contract", 0},
	{"Receive laptop and accounts", 1},
	{"Meet the team and your manager", 2},
	{"Complete security training", 7},
	{"Set goals for the first 90 days", 14},
	{"Review benefits and pension", 30},
}

func lookupName(db DB, query string, id int64) string {
	var s string
	if err := db.QueryRow(query, id).Scan(&s); err != nil {
		return ""
	}
	return s
}
