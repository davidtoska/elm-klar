package main

import (
	"database/sql"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strings"
	"time"
)

var (
	statuses        = []string{"active", "on_leave", "terminated"}
	locations       = []string{"Oslo", "Bergen", "Trondheim", "Stavanger", "Stockholm", "Copenhagen", "Remote"}
	employmentTypes = []string{"permanent", "fixed_term", "contractor", "intern"}
	currencies      = []string{"NOK", "EUR", "SEK", "DKK", "USD"}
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

// employeeRecord is a row of the employees table.
type employeeRecord struct {
	ID, DepartmentID, ManagerID                 int64
	Number, FirstName, LastName, Email, Phone   string
	Title, DepartmentName, ManagerName, Status  string
	Location, EmploymentType, HireDate          string
	BirthDate, Address, Currency                string
	EmergencyName, EmergencyPhone, EmergencyRel string
	UpdatedAt                                   string
	Salary, BonusPercent, Version               int
}

const employeeSelect = `SELECT e.id,e.number,e.first_name,e.last_name,e.email,e.phone,e.title,e.department_id,d.name,
	COALESCE(e.manager_id,0),COALESCE(m.first_name||' '||m.last_name,''),e.status,e.location,e.employment_type,e.hire_date,
	e.birth_date,e.address,e.salary,e.currency,e.bonus_percent,e.emergency_name,e.emergency_phone,e.emergency_relation,e.version,e.updated_at
	FROM employees e JOIN departments d ON d.id=e.department_id LEFT JOIN employees m ON m.id=e.manager_id`

func (e *employeeRecord) scan(row interface{ Scan(...any) error }) error {
	return row.Scan(&e.ID, &e.Number, &e.FirstName, &e.LastName, &e.Email, &e.Phone, &e.Title, &e.DepartmentID, &e.DepartmentName,
		&e.ManagerID, &e.ManagerName, &e.Status, &e.Location, &e.EmploymentType, &e.HireDate, &e.BirthDate, &e.Address,
		&e.Salary, &e.Currency, &e.BonusPercent, &e.EmergencyName, &e.EmergencyPhone, &e.EmergencyRel, &e.Version, &e.UpdatedAt)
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

type employeeAccess struct {
	CanEdit          bool `json:"canEdit"`      // some field may be edited
	CanEditAll       bool `json:"canEditAll"`   // every field (HR)
	SeesPersonal     bool `json:"seesPersonal"` // birth date, address, emergency contact
	SeesCompensation bool `json:"seesCompensation"`
}

// employeeDetail adds the sections that depend on who asks. Pointers that are nil
// are omitted from the JSON, so the client cannot show what it was not sent.
type employeeDetail struct {
	listedEmployee
	BirthDate         *string        `json:"birthDate,omitempty"`
	Address           *string        `json:"address,omitempty"`
	EmergencyName     *string        `json:"emergencyName,omitempty"`
	EmergencyPhone    *string        `json:"emergencyPhone,omitempty"`
	EmergencyRelation *string        `json:"emergencyRelation,omitempty"`
	Salary            *int           `json:"salary,omitempty"`
	Currency          *string        `json:"currency,omitempty"`
	BonusPercent      *int           `json:"bonusPercent,omitempty"`
	Version           int            `json:"version"`
	UpdatedAt         Moment         `json:"updatedAt"`
	Access            employeeAccess `json:"access"`
}

func accessFor(u *User, e *employeeRecord) employeeAccess {
	self := u.EmployeeID == e.ID
	team := e.ManagerID == u.EmployeeID
	return employeeAccess{
		CanEdit:          u.can("personal.editAll") || (self && u.can("profile.editOwn")),
		CanEditAll:       u.can("personal.editAll"),
		SeesPersonal:     u.can("personal.viewAll") || self || (team && u.can("personal.viewTeam")),
		SeesCompensation: u.can("compensation.viewAll") || self || (team && u.can("compensation.viewTeam")),
	}
}

func (e *employeeRecord) detailFor(u *User) employeeDetail {
	a := accessFor(u, e)
	d := employeeDetail{listedEmployee: e.listed(), Version: e.Version, UpdatedAt: Moment(e.UpdatedAt), Access: a}
	if a.SeesPersonal {
		d.BirthDate, d.Address = &e.BirthDate, &e.Address
		d.EmergencyName, d.EmergencyPhone, d.EmergencyRelation = &e.EmergencyName, &e.EmergencyPhone, &e.EmergencyRel
	}
	if a.SeesCompensation {
		d.Salary, d.Currency, d.BonusPercent = &e.Salary, &e.Currency, &e.BonusPercent
	}
	return d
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
		"status":     "e.status",
		"location":   "e.location",
	},
	defaultSort: "name", defaultDir: "asc",
}

func (s *Server) listEmployees(q *req, db DB) (any, error) {
	var f filter
	if t := q.param("q"); t != "" {
		p := likePattern(t)
		f.add(`(lower(e.first_name||' '||e.last_name) LIKE ? ESCAPE '\' OR lower(e.email) LIKE ? ESCAPE '\' OR lower(e.number) LIKE ? ESCAPE '\' OR lower(e.title) LIKE ? ESCAPE '\')`, p, p, p, p)
	}
	if v := q.param("department"); v != "" {
		var id int64
		if _, err := fmt.Sscan(v, &id); err != nil {
			return nil, fieldErrors(map[string]string{"department": "department must be a department id"})
		}
		if q.param("direct") == "1" {
			// Only the people placed in this very department.
			f.add(`e.department_id=?`, id)
		} else {
			// A department includes its sub-departments.
			f.add(`e.department_id IN (WITH RECURSIVE t(id) AS (SELECT ? UNION ALL SELECT d2.id FROM departments d2 JOIN t ON d2.parent_id=t.id) SELECT id FROM t)`, id)
		}
	}
	if v := q.param("status"); v != "" {
		if !oneOf(v, statuses) {
			return nil, fieldErrors(map[string]string{"status": "Unknown status " + v})
		}
		f.add(`e.status=?`, v)
	}
	if v := q.param("location"); v != "" {
		if count(db, `SELECT COUNT(*) FROM employees WHERE location=?`, v) == 0 {
			return nil, fieldErrors(map[string]string{"location": q.say("Unknown location "+v, "Ukjent sted "+v)})
		}
		f.add(`e.location=?`, v)
	}
	if v := q.param("manager"); v != "" {
		var id int64
		if _, err := fmt.Sscan(v, &id); err != nil {
			return nil, fieldErrors(map[string]string{"manager": "manager must be an employee id"})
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
	items := []listedEmployee{}
	for rows.Next() {
		var e employeeRecord
		if err := e.scan(rows); err != nil {
			return nil, err
		}
		items = append(items, e.listed())
	}
	return page{items, total, pageNo, size}, rows.Err()
}

func (s *Server) getEmployee(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	return e.detailFor(q.user), nil
}

type historyEntry struct {
	ID    int64  `json:"id"`
	At    Moment `json:"at"`
	Actor string `json:"actor"`
	Field string `json:"field"`
	Old   string `json:"old"`
	New   string `json:"new"`
}

func (s *Server) employeeHistory(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	a := accessFor(q.user, e)
	if !a.SeesPersonal {
		return nil, forbidden()
	}
	pageNo, size := q.intParam("page", 1), q.intParam("pageSize", 25)
	if pageNo < 1 || size < 1 || size > 200 {
		return nil, fieldErrors(map[string]string{"page": "page must be 1 or more and pageSize between 1 and 200"})
	}
	// Compensation changes are only visible to those who see compensation.
	where := `employee_id=?`
	if !a.SeesCompensation {
		where += ` AND field NOT IN ('salary','currency','bonusPercent')`
	}
	total := count(db, `SELECT COUNT(*) FROM history WHERE `+where, id)
	rows, err := db.Query(`SELECT id,at,actor,field,old_value,new_value FROM history WHERE `+where+` ORDER BY id DESC LIMIT ? OFFSET ?`, id, size, (pageNo-1)*size)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []historyEntry{}
	for rows.Next() {
		var h historyEntry
		if err := rows.Scan(&h.ID, &h.At, &h.Actor, &h.Field, &h.Old, &h.New); err != nil {
			return nil, err
		}
		items = append(items, h)
	}
	return page{items, total, pageNo, size}, rows.Err()
}

// employeeInput is the full editable record. A PUT replaces all fields it names.
type employeeInput struct {
	FirstName         string `json:"firstName"`
	LastName          string `json:"lastName"`
	Email             string `json:"email"`
	Phone             string `json:"phone"`
	Title             string `json:"title"`
	DepartmentID      int64  `json:"departmentId"`
	ManagerID         int64  `json:"managerId"`
	Status            string `json:"status"`
	Location          string `json:"location"`
	EmploymentType    string `json:"employmentType"`
	HireDate          string `json:"hireDate"`
	BirthDate         string `json:"birthDate"`
	Address           string `json:"address"`
	Salary            int    `json:"salary"`
	Currency          string `json:"currency"`
	BonusPercent      int    `json:"bonusPercent"`
	EmergencyName     string `json:"emergencyName"`
	EmergencyPhone    string `json:"emergencyPhone"`
	EmergencyRelation string `json:"emergencyRelation"`
	Version           int    `json:"version"`
}

func (in *employeeInput) clean() {
	for _, p := range []*string{&in.FirstName, &in.LastName, &in.Email, &in.Phone, &in.Title, &in.Location, &in.Address, &in.EmergencyName, &in.EmergencyPhone, &in.EmergencyRelation, &in.HireDate, &in.BirthDate} {
		*p = strings.TrimSpace(*p)
	}
}

func parseDate(s string) (time.Time, bool) {
	t, err := time.Parse("2006-01-02", s)
	return t, err == nil
}

func (s *Server) validateEmployee(db DB, in *employeeInput, id int64) map[string]string {
	f := map[string]string{}
	require := func(field, value, label string, max int) {
		if value == "" {
			f[field] = label + " is required."
		} else if len([]rune(value)) > max {
			f[field] = fmt.Sprintf("%s can be at most %d characters.", label, max)
		}
	}
	require("firstName", in.FirstName, "First name", 60)
	require("lastName", in.LastName, "Last name", 60)
	require("title", in.Title, "Job title", 80)
	if in.Email == "" {
		f["email"] = "Email is required."
	} else if !emailPattern.MatchString(in.Email) {
		f["email"] = "Enter an email address like name@company.example."
	} else if count(db, `SELECT COUNT(*) FROM employees WHERE email=? AND id<>?`, in.Email, id) > 0 {
		f["email"] = "Another employee already uses this email address."
	}
	if in.Phone != "" && !phonePattern.MatchString(in.Phone) {
		f["phone"] = "Use digits, spaces, + ( ) and - (6 to 24 characters)."
	}
	if count(db, `SELECT COUNT(*) FROM departments WHERE id=?`, in.DepartmentID) == 0 {
		f["departmentId"] = "Choose a department."
	}
	if in.ManagerID != 0 {
		switch {
		case in.ManagerID == id:
			f["managerId"] = "Nobody can be their own manager."
		case count(db, `SELECT COUNT(*) FROM employees WHERE id=?`, in.ManagerID) == 0:
			f["managerId"] = "This manager does not exist."
		case id != 0 && reportsTo(db, in.ManagerID, id):
			f["managerId"] = "This would make a reporting loop: the person already reports to this employee."
		}
	}
	if !oneOf(in.Status, statuses) {
		f["status"] = "Choose active, on leave or terminated."
	}
	if !oneOf(in.Location, locations) {
		f["location"] = "Choose a location."
	}
	if !oneOf(in.EmploymentType, employmentTypes) {
		f["employmentType"] = "Choose an employment type."
	}
	if hire, ok := parseDate(in.HireDate); !ok {
		f["hireDate"] = "Enter the hire date as YYYY-MM-DD."
	} else if hire.After(s.now().AddDate(1, 0, 0)) {
		f["hireDate"] = "The hire date cannot be more than a year ahead."
	}
	if in.BirthDate != "" {
		if b, ok := parseDate(in.BirthDate); !ok {
			f["birthDate"] = "Enter the birth date as YYYY-MM-DD."
		} else if b.AddDate(16, 0, 0).After(s.now()) {
			f["birthDate"] = "An employee must be at least 16 years old."
		}
	}
	if len([]rune(in.Address)) > 200 {
		f["address"] = "Address can be at most 200 characters."
	}
	if in.Salary < 0 || in.Salary > 10000000 {
		f["salary"] = "Annual salary must be between 0 and 10,000,000."
	}
	if !oneOf(in.Currency, currencies) {
		f["currency"] = "Choose a currency."
	}
	if in.BonusPercent < 0 || in.BonusPercent > 100 {
		f["bonusPercent"] = "Bonus must be between 0 and 100 percent."
	}
	if in.EmergencyName != "" || in.EmergencyPhone != "" {
		if in.EmergencyName == "" {
			f["emergencyName"] = "Name the emergency contact."
		}
		if in.EmergencyPhone == "" {
			f["emergencyPhone"] = "Give the emergency contact a phone number."
		} else if !phonePattern.MatchString(in.EmergencyPhone) {
			f["emergencyPhone"] = "Use digits, spaces, + ( ) and - (6 to 24 characters)."
		}
	}
	if len([]rune(in.EmergencyRelation)) > 40 {
		f["emergencyRelation"] = "Relation can be at most 40 characters."
	}
	return f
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

func addOnboarding(db DB, employeeID int64, hire time.Time) error {
	for _, t := range defaultOnboarding {
		if _, err := db.Exec(`INSERT INTO onboarding_tasks(employee_id,title,due_date) VALUES(?,?,?)`,
			employeeID, t.title, hire.AddDate(0, 0, t.days).Format("2006-01-02")); err != nil {
			return err
		}
	}
	return nil
}

func (s *Server) createEmployee(q *req, db DB) (any, error) {
	var in employeeInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	in.clean()
	if f := s.validateEmployee(db, &in, 0); len(f) > 0 {
		return nil, fieldErrors(f)
	}
	var id int64
	if err := db.QueryRow(`SELECT COALESCE(MAX(id),0)+1 FROM employees`).Scan(&id); err != nil {
		return nil, err
	}
	stamp := s.stamp()
	_, err := db.Exec(`INSERT INTO employees(id,number,first_name,last_name,email,phone,title,department_id,manager_id,status,location,employment_type,hire_date,birth_date,address,salary,currency,bonus_percent,emergency_name,emergency_phone,emergency_relation,version,updated_at)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,1,?)`,
		id, fmt.Sprintf("E%05d", id), in.FirstName, in.LastName, in.Email, in.Phone, in.Title, in.DepartmentID, nullable(in.ManagerID), in.Status, in.Location,
		in.EmploymentType, in.HireDate, in.BirthDate, in.Address, in.Salary, in.Currency, in.BonusPercent, in.EmergencyName, in.EmergencyPhone, in.EmergencyRelation, stamp)
	if err != nil {
		return nil, err
	}
	if _, err = db.Exec(`INSERT INTO history(employee_id,at,actor,field,old_value,new_value) VALUES(?,?,?,?,?,?)`, id, stamp, q.user.Name, "created", "", in.Title); err != nil {
		return nil, err
	}
	hire, _ := parseDate(in.HireDate)
	if err = addOnboarding(db, id, hire); err != nil {
		return nil, err
	}
	if err = q.audit(db, "create", "employee", id, fmt.Sprintf("Created employee %s %s", in.FirstName, in.LastName)); err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	return created{e.detailFor(q.user)}, nil
}

// selfEditable are the fields a person may change on their own record.
var selfEditable = map[string]bool{"phone": true, "address": true, "emergencyName": true, "emergencyPhone": true, "emergencyRelation": true}

type fieldChange struct{ field, old, new string }

func changesOf(old *employeeRecord, in *employeeInput) []fieldChange {
	var out []fieldChange
	str := func(field, a, b string) {
		if a != b {
			out = append(out, fieldChange{field, a, b})
		}
	}
	num := func(field string, a, b int) {
		if a != b {
			out = append(out, fieldChange{field, fmt.Sprint(a), fmt.Sprint(b)})
		}
	}
	str("firstName", old.FirstName, in.FirstName)
	str("lastName", old.LastName, in.LastName)
	str("email", old.Email, in.Email)
	str("phone", old.Phone, in.Phone)
	str("title", old.Title, in.Title)
	if old.DepartmentID != in.DepartmentID {
		out = append(out, fieldChange{"department", old.DepartmentName, fmt.Sprint("#", in.DepartmentID)})
	}
	if old.ManagerID != in.ManagerID {
		out = append(out, fieldChange{"manager", old.ManagerName, fmt.Sprint("#", in.ManagerID)})
	}
	str("status", old.Status, in.Status)
	str("location", old.Location, in.Location)
	str("employmentType", old.EmploymentType, in.EmploymentType)
	str("hireDate", old.HireDate, in.HireDate)
	str("birthDate", old.BirthDate, in.BirthDate)
	str("address", old.Address, in.Address)
	num("salary", old.Salary, in.Salary)
	str("currency", old.Currency, in.Currency)
	num("bonusPercent", old.BonusPercent, in.BonusPercent)
	str("emergencyName", old.EmergencyName, in.EmergencyName)
	str("emergencyPhone", old.EmergencyPhone, in.EmergencyPhone)
	str("emergencyRelation", old.EmergencyRel, in.EmergencyRelation)
	return out
}

func (s *Server) updateEmployee(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in employeeInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	in.clean()
	old, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	a := accessFor(q.user, old)
	if !a.CanEdit {
		return nil, forbidden()
	}
	if in.Version != old.Version {
		cur := old.detailFor(q.user)
		e := httpErr(409, "conflict", "Someone else changed this employee. Review the current values and save again.")
		e.Current = cur
		return nil, e
	}
	f := s.validateEmployee(db, &in, id)
	changes := changesOf(old, &in)
	if !a.CanEditAll {
		for _, c := range changes {
			if !selfEditable[c.field] {
				f[c.field] = "Only HR can change this."
			}
		}
	}
	if len(f) > 0 {
		return nil, fieldErrors(f)
	}
	if len(changes) == 0 {
		return old.detailFor(q.user), nil
	}
	stamp := s.stamp()
	_, err = db.Exec(`UPDATE employees SET first_name=?,last_name=?,email=?,phone=?,title=?,department_id=?,manager_id=?,status=?,location=?,employment_type=?,hire_date=?,birth_date=?,address=?,salary=?,currency=?,bonus_percent=?,emergency_name=?,emergency_phone=?,emergency_relation=?,version=version+1,updated_at=? WHERE id=?`,
		in.FirstName, in.LastName, in.Email, in.Phone, in.Title, in.DepartmentID, nullable(in.ManagerID), in.Status, in.Location, in.EmploymentType, in.HireDate, in.BirthDate,
		in.Address, in.Salary, in.Currency, in.BonusPercent, in.EmergencyName, in.EmergencyPhone, in.EmergencyRelation, stamp, id)
	if err != nil {
		return nil, err
	}
	names := []string{}
	for _, c := range changes {
		oldV, newV := c.old, c.new
		if c.field == "department" {
			newV = lookupName(db, `SELECT name FROM departments WHERE id=?`, in.DepartmentID)
		}
		if c.field == "manager" {
			newV = lookupName(db, `SELECT first_name||' '||last_name FROM employees WHERE id=?`, in.ManagerID)
		}
		if _, err = db.Exec(`INSERT INTO history(employee_id,at,actor,field,old_value,new_value) VALUES(?,?,?,?,?,?)`, id, stamp, q.user.Name, c.field, oldV, newV); err != nil {
			return nil, err
		}
		names = append(names, c.field)
	}
	sort.Strings(names)
	if err = q.audit(db, "update", "employee", id, fmt.Sprintf("Changed %s %s: %s", in.FirstName, in.LastName, strings.Join(names, ", "))); err != nil {
		return nil, err
	}
	updated, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	return updated.detailFor(q.user), nil
}

func lookupName(db DB, query string, id int64) string {
	var s string
	if err := db.QueryRow(query, id).Scan(&s); err != nil {
		return ""
	}
	return s
}
