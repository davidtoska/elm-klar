package main

import (
	"fmt"
	"strings"
	"time"
)

// hireInput is the body of POST /employees: the whole wizard in one request (plan
// screen 5). Money is in minor units; the currency is the one of the location.
type hireInput struct {
	FirstName      string `json:"firstName"`
	LastName       string `json:"lastName"`
	Email          string `json:"email"`
	Phone          string `json:"phone"`
	BirthDate      string `json:"birthDate"`
	StartDate      string `json:"startDate"`
	DepartmentID   int64  `json:"departmentId"`
	Title          string `json:"title"`
	JobFamily      string `json:"jobFamily"`
	Level          int    `json:"level"`
	ManagerID      int64  `json:"managerId"`
	LocationID     int64  `json:"locationId"`
	EmploymentType string `json:"employmentType"`
	FtePercent     int    `json:"ftePercent"`
	WorkDays       string `json:"workDays"`
	SalaryMinor    int    `json:"salaryMinor"`
	BonusPercent   int    `json:"bonusPercent"`
	OutsideBand    bool   `json:"outsideBand"`
}

// validate checks every field and answers all the problems at once.
func (s *Server) validateHire(q *req, db DB, in *hireInput, today string) (map[string]string, string, string) {
	f := s.validatePersonal(db, 0, map[string]string{
		"firstName": in.FirstName, "lastName": in.LastName, "email": in.Email,
		"phone": in.Phone, "birthDate": in.BirthDate,
	})
	currency := ""
	start, ok := parseDate(in.StartDate)
	switch {
	case !ok:
		f["startDate"] = q.say("Enter the start date as YYYY-MM-DD.", "Skriv startdatoen som ÅÅÅÅ-MM-DD.")
	case in.StartDate < dayShift(today, -90):
		f["startDate"] = q.say("The start date cannot be more than 90 days back.", "Startdatoen kan ikke ligge mer enn 90 dager tilbake.")
	case start.After(s.now().In(osloZone).AddDate(1, 0, 0)):
		f["startDate"] = q.say("The start date cannot be more than a year ahead.", "Startdatoen kan ikke ligge mer enn ett år fram.")
	}
	if lookupName(db, `SELECT name FROM departments WHERE id=? AND active=1`, in.DepartmentID) == "" {
		f["departmentId"] = q.say("Choose a department.", "Velg en avdeling.")
	}
	if t := strings.TrimSpace(in.Title); t == "" || len([]rune(t)) > 80 {
		f["title"] = q.say("Job title is required and can be at most 80 characters.", "Stillingstittel må fylles ut og kan ha høyst 80 tegn.")
	}
	if !oneOf(in.JobFamily, bandFamilies) {
		f["jobFamily"] = q.say("Choose a job family.", "Velg en stillingsfamilie.")
	}
	if in.Level < 1 || in.Level > 7 {
		f["level"] = q.say("Level is 1 to 7.", "Nivå er 1 til 7.")
	}
	if !oneOf(in.EmploymentType, employmentTypes) {
		f["employmentType"] = q.say("Choose an employment type.", "Velg ansettelsesform.")
	}
	if in.FtePercent < 1 || in.FtePercent > 100 {
		f["ftePercent"] = q.say("Employment share is 1 to 100 percent.", "Stillingsprosent er 1 til 100.")
	}
	if !workDaysValid(in.WorkDays) {
		f["workDays"] = q.say("Work days are ISO weekdays in order, like 12345.", "Arbeidsdager er ukedagsnumre i rekkefølge, som 12345.")
	}
	if err := db.QueryRow(`SELECT currency FROM locations WHERE id=?`, in.LocationID).Scan(&currency); err != nil {
		f["locationId"] = q.say("Choose a location.", "Velg et arbeidssted.")
	}
	if in.ManagerID != 0 {
		var status, term, hire string
		switch {
		case db.QueryRow(`SELECT status,termination_date,hire_date FROM employees WHERE id=?`, in.ManagerID).Scan(&status, &term, &hire) != nil:
			f["managerId"] = q.say("This manager does not exist.", "Denne lederen finnes ikke.")
		case status == "terminated" || hire > in.StartDate || (term != "" && term < in.StartDate):
			f["managerId"] = q.say("The manager must be active on the start date.", "Lederen må være i jobb på startdatoen.")
		}
	}
	if in.SalaryMinor < 0 || in.SalaryMinor > 1_000_000_000_00 {
		f["salaryMinor"] = q.say("Annual salary must be 0 or more.", "Årslønn må være 0 eller mer.")
	} else if _, ok := f["jobFamily"]; !ok && currency != "" {
		if _, lo, _, hi, found := bandFor(db, in.JobFamily, in.Level, currency); found && in.SalaryMinor > 0 && (in.SalaryMinor < lo || in.SalaryMinor > hi) && !in.OutsideBand {
			f["salaryMinor"] = q.say(
				fmt.Sprintf("Salary must be between %s and %s for this band, or confirm that it is outside the band.", amountEN(lo, currency), amountEN(hi, currency)),
				fmt.Sprintf("Lønnen må ligge mellom %s og %s for dette båndet, eller du må bekrefte at den er utenfor båndet.", amountNB(lo, currency), amountNB(hi, currency)))
		}
	}
	if in.BonusPercent < 0 || in.BonusPercent > 100 {
		f["bonusPercent"] = q.say("Bonus must be between 0 and 100 percent.", "Bonus må være mellom 0 og 100 prosent.")
	}
	return f, currency, today
}

func dayShift(day string, days int) string {
	t, ok := parseDate(day)
	if !ok {
		return day
	}
	return t.AddDate(0, 0, days).Format(dateLayout)
}

// hire creates the employee, the first job and pay records and the vacation grant in
// one transaction (plan 3.2, screen 5). A person who starts later is "Starting" and
// already belongs to the organisation as of the start date, through the records.
func (s *Server) hire(q *req, db DB) (any, error) {
	var in hireInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	trimAll(&in.FirstName, &in.LastName, &in.Email, &in.Phone, &in.Title, &in.BirthDate, &in.StartDate)
	if in.WorkDays == "" {
		in.WorkDays = "12345"
	}
	today := q.today()
	f, currency, _ := s.validateHire(q, db, &in, today)
	if len(f) > 0 {
		return nil, fieldErrors(f)
	}
	now := s.stamp()
	number := count(db, `SELECT COALESCE(MAX(CAST(number AS INTEGER)),10000)+1 FROM employees`)
	var locName, country string
	if err := db.QueryRow(`SELECT name,country FROM locations WHERE id=?`, in.LocationID).Scan(&locName, &country); err != nil {
		return nil, err
	}
	deptName := lookupName(db, `SELECT name FROM departments WHERE id=?`, in.DepartmentID)
	probation := ""
	if start, ok := parseDate(in.StartDate); ok {
		probation = start.AddDate(0, 6, -1).Format(dateLayout)
	}
	res, err := db.Exec(`INSERT INTO employees(number,first_name,last_name,email,phone,title,department_id,manager_id,status,location,employment_type,hire_date,birth_date,
		salary,currency,bonus_percent,version,updated_at,country,location_id,job_family,level,fte_percent,work_days,probation_end,salary_minor)
		VALUES(?,?,?,?,?,?,?,?,'active',?,?,?,?,?,?,?,1,?,?,?,?,?,?,?,?,?)`,
		fmt.Sprint(number), in.FirstName, in.LastName, in.Email, in.Phone, in.Title, in.DepartmentID, nullable(in.ManagerID), locName, in.EmploymentType,
		in.StartDate, in.BirthDate, in.SalaryMinor/100, currency, in.BonusPercent, now, country, in.LocationID, in.JobFamily, in.Level,
		in.FtePercent, in.WorkDays, probation, in.SalaryMinor)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if _, err = db.Exec(`INSERT INTO employment_records(employee_id,effective_from,effective_to,department_id,title,job_family,level,manager_id,location_id,employment_type,fte_percent,work_days,reason,note,created_by,created_at)
		VALUES(?,?,NULL,?,?,?,?,?,?,?,?,?,'hire','',?,?)`, id, in.StartDate, in.DepartmentID, in.Title, in.JobFamily, in.Level, nullable(in.ManagerID), in.LocationID,
		in.EmploymentType, in.FtePercent, in.WorkDays, q.user.EmployeeID, now); err != nil {
		return nil, err
	}
	bandID, _, _, _, _ := bandFor(db, in.JobFamily, in.Level, currency)
	if _, err = db.Exec(`INSERT INTO compensation_records(employee_id,effective_from,effective_to,salary_minor,currency,bonus_percent,band_id,reason,note,created_by,created_at)
		VALUES(?,?,NULL,?,?,?,?,'hire','',?,?)`, id, in.StartDate, in.SalaryMinor, currency, in.BonusPercent, nullable(bandID), q.user.EmployeeID, now); err != nil {
		return nil, err
	}
	if err = historyRow(db, q, id, now, "hire", "", in.StartDate); err != nil {
		return nil, err
	}
	if err = postHireGrants(db, id, in.StartDate, now); err != nil {
		return nil, err
	}
	if _, err = startRun(db, "onboarding", id, in.StartDate, today, now, q.user.EmployeeID); err != nil {
		return nil, err
	}
	if err = q.audit(db, "create", "employee", id, fmt.Sprintf("Hired %s %s in %s from %s", in.FirstName, in.LastName, deptName, in.StartDate)); err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	return created{map[string]any{"id": id, "number": e.Number, "state": e.state(today), "startDate": in.StartDate}}, nil
}

// postHireGrants posts the vacation grant (or first accrual) of the hire date now, so
// a person who starts later already has it; roll-forward does not post it a second time.
func postHireGrants(db DB, emp int64, start, now string) error {
	e, err := loadLeaveEmployee(db, emp)
	if err != nil {
		return err
	}
	pc, err := newPolicyCache(db)
	if err != nil {
		return err
	}
	t, _ := time.Parse(dateLayout, start)
	batch := &ledgerBatch{db: db, now: now}
	if err := postGrantsFor(db, pc, batch, e, start, t.Year(), int(t.Month()), false, false); err != nil {
		return err
	}
	return batch.flush()
}

// listLocations answers the pick list of the hire wizard.
func (s *Server) listLocations(q *req, db DB) (any, error) {
	rows, err := db.Query(`SELECT id,name,country,currency FROM locations ORDER BY name`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type loc struct {
		ID       int64  `json:"id"`
		Name     string `json:"name"`
		Country  string `json:"country"`
		Currency string `json:"currency"`
	}
	items := []loc{}
	for rows.Next() {
		var l loc
		if err := rows.Scan(&l.ID, &l.Name, &l.Country, &l.Currency); err != nil {
			return nil, err
		}
		items = append(items, l)
	}
	return map[string]any{"items": items, "total": len(items)}, rows.Err()
}
