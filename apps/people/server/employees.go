package main

import (
	"database/sql"
	"errors"
	"fmt"
	"regexp"
	"strconv"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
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

const employeeColumns = `e.id,e.number,e.first_name,e.last_name,e.email,e.phone,e.title,e.department_id,d.name,
	COALESCE(e.manager_id,0),COALESCE(m.first_name||' '||m.last_name,''),e.status,e.location,e.employment_type,e.hire_date,
	e.birth_date,e.address,e.salary_minor,e.currency,e.bonus_percent,e.version,e.updated_at,
	e.country,COALESCE(e.location_id,0),e.job_family,e.level,e.fte_percent,e.work_days,e.probation_end,e.notice_months,
	e.termination_date,e.termination_reason,e.gender,e.national_id,e.bank_account,e.private_phone,e.preferred_name`

const employeeFrom = `employees e JOIN departments d ON d.id=e.department_id LEFT JOIN employees m ON m.id=e.manager_id`

const employeeSelect = `SELECT ` + employeeColumns + `
	FROM ` + employeeFrom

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

// byPerson sorts by last name, then first name, in one expression: klar.List gives a sort
// key one expression and one direction. KLAR-GO GAP: a two-column sort key, so a name sort
// cannot use the employees_name index.
const byPerson = `(e.last_name||char(1)||e.first_name) COLLATE NOCASE`

func employeeList() klar.List {
	return klar.List{
		Columns: employeeColumns,
		From:    employeeFrom,
		Sorts: map[string]string{
			"id":         "e.id",
			"name":       byPerson,
			"lastName":   "e.last_name COLLATE NOCASE",
			"firstName":  "e.first_name COLLATE NOCASE",
			"title":      "e.title COLLATE NOCASE",
			"department": "d.name COLLATE NOCASE",
			"hireDate":   "e.hire_date",
			"number":     "e.number",
			"status":     "e.status",
			"location":   "e.location",
		},
		Sort: "name", Key: "e.id",
	}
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
func (f filterSource) listParam(name string) []string {
	var out []string
	for _, v := range strings.Split(f.param(name), ",") {
		if v = strings.TrimSpace(v); v != "" {
			out = append(out, v)
		}
	}
	return out
}

// idList reads a comma-separated parameter of ids; a text that is not an id is 422 on the name.
func (f filterSource) idList(name string) ([]int64, error) {
	var ids []int64
	for _, v := range f.listParam(name) {
		var id int64
		if _, err := fmt.Sscan(v, &id); err != nil || fmt.Sprint(id) != v {
			return nil, fieldErrors(map[string]string{name: f.say(name+" must be ids", name+" må være id-er")})
		}
		ids = append(ids, id)
	}
	return ids, nil
}

// employeeFilter is the list of the directory with every filter of the query applied: the
// list, the CSV and the bulk routes ("everyone the list shows") read it the same way.
func (s *Server) employeeFilter(q *req) (klar.List, error) {
	return employeeFilterOf(filterSource{param: q.param, say: q.say, date: q.dateParam, today: q.today(), me: q.user.EmployeeID})
}

// filterSource is where the filters of an employee list are read from: the query of a
// request, or the stored audience of a review cycle (reviews.go).
type filterSource struct {
	param func(string) string
	say   func(en, nb string) string
	date  func(string) (string, error)
	today string
	me    int64
}

func employeeFilterOf(f filterSource) (klar.List, error) {
	l := employeeList()
	today := f.today
	l.Search(f.param("q"), `e.first_name||' '||e.last_name`, "e.email", "e.number", "e.title")
	if ids, err := f.idList("department"); err != nil {
		return l, err
	} else if len(ids) > 0 {
		marks := strings.TrimSuffix(strings.Repeat("?,", len(ids)), ",")
		args := make([]any, len(ids))
		for i, id := range ids {
			args[i] = id
		}
		if f.param("direct") == "1" || f.param("subtree") == "0" {
			l.Where(`e.department_id IN (`+marks+`)`, args...)
		} else {
			l.Where(`e.department_id IN (WITH RECURSIVE t(id) AS (SELECT id FROM departments WHERE id IN (`+marks+`) UNION ALL SELECT d2.id FROM departments d2 JOIN t ON d2.parent_id=t.id) SELECT id FROM t)`, args...)
		}
	}
	// state is the derived state of plan 3.2; status stays as the stored value.
	if values := f.listParam("state"); len(values) > 0 {
		for _, v := range values {
			if !oneOf(v, directoryStates) {
				return l, fieldErrors(map[string]string{"state": f.say("Unknown state "+v, "Ukjent tilstand "+v)})
			}
		}
		marks := strings.TrimSuffix(strings.Repeat("?,", len(values)), ",")
		args := []any{today, today}
		for _, v := range values {
			args = append(args, v)
		}
		l.Where(`(`+derivedState+`) IN (`+marks+`)`, args...)
	}
	if v := f.param("status"); v != "" {
		if !oneOf(v, statuses) {
			return l, fieldErrors(map[string]string{"status": "Unknown status " + v})
		}
		l.Where(`e.status=?`, v)
	}
	if values := f.listParam("location"); len(values) > 0 {
		for _, v := range values {
			if !oneOf(v, locations) {
				return l, fieldErrors(map[string]string{"location": f.say("Unknown location "+v, "Ukjent sted "+v)})
			}
		}
		klar.In(&l, `e.location`, values)
	}
	if values := f.listParam("employmentType"); len(values) > 0 {
		for _, v := range values {
			if !oneOf(v, employmentTypes) {
				return l, fieldErrors(map[string]string{"employmentType": f.say("Unknown employment type "+v, "Ukjent ansettelsestype "+v)})
			}
		}
		klar.In(&l, `e.employment_type`, values)
	}
	if values := f.listParam("level"); len(values) > 0 {
		for _, v := range values {
			if n, err := strconv.Atoi(v); err != nil || n < 1 || n > 20 {
				return l, fieldErrors(map[string]string{"level": f.say("level must be a number from 1 to 20", "level må være et tall fra 1 til 20")})
			}
		}
		klar.In(&l, `e.level`, values)
	}
	for _, bound := range []struct{ name, op string }{{"from", ">="}, {"to", "<="}} {
		v, err := f.date(bound.name)
		if err != nil {
			return l, err
		}
		if v != "" {
			l.Where(`e.hire_date `+bound.op+` ?`, v)
		}
	}
	if v := f.param("probation"); v == "on" {
		l.Where(`e.probation_end != '' AND e.probation_end >= ? AND e.hire_date <= ?`, today, today)
	} else if v != "" {
		return l, fieldErrors(map[string]string{"probation": f.say("probation must be on", "probation må være on")})
	}
	managerParam := "managerId"
	if f.param(managerParam) == "" {
		managerParam = "manager"
	}
	if v := f.param(managerParam); v != "" {
		id := f.me
		if v != "me" {
			if _, err := fmt.Sscan(v, &id); err != nil {
				return l, fieldErrors(map[string]string{managerParam: f.say("managerId must be an employee id or me", "managerId må være en ansatt-id eller me")})
			}
		}
		l.Where(`e.manager_id=?`, id)
	}
	return l, nil
}

func (s *Server) listEmployees(q *req, db DB) (any, error) {
	l, err := s.employeeFilter(q)
	if err != nil {
		return nil, err
	}
	today := q.today()
	return q.Page(&l, func(rows *sql.Rows) (any, error) {
		var e employeeRecord
		if err := e.scan(rows); err != nil {
			return nil, err
		}
		return directoryRow{e.listed(), e.state(today), e.Level}, nil
	})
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

func lookupName(db DB, query string, id int64) string {
	var s string
	if err := db.QueryRow(query, id).Scan(&s); err != nil {
		return ""
	}
	return s
}
