package main

import (
	"database/sql"
	"fmt"
	"strings"
	"time"
)

// Effective-dated job and pay records (plan 3.2). Per employee the records that
// are not cancelled do not overlap and have no gap; exactly one is open.

const (
	jobTable = "employment_records"
	payTable = "compensation_records"
)

var (
	jobReasons = []string{"promotion", "transfer", "reorganisation", "contract", "correction"}
	payReasons = []string{"merit", "promotion", "market", "correction"}
)

type jobRecord struct {
	ID             int64   `json:"id"`
	EffectiveFrom  string  `json:"effectiveFrom"`
	EffectiveTo    *string `json:"effectiveTo"`
	DepartmentID   int64   `json:"departmentId"`
	DepartmentName string  `json:"departmentName"`
	Title          string  `json:"title"`
	JobFamily      string  `json:"jobFamily"`
	Level          int     `json:"level"`
	ManagerID      int64   `json:"managerId"`
	ManagerName    string  `json:"managerName"`
	LocationID     int64   `json:"locationId"`
	Location       string  `json:"location"`
	EmploymentType string  `json:"employmentType"`
	FtePercent     int     `json:"ftePercent"`
	WorkDays       string  `json:"workDays"`
	Reason         string  `json:"reason"`
	Note           string  `json:"note"`
	CreatedBy      int64   `json:"createdBy"`
	CreatedAt      Moment  `json:"createdAt"`
	CancelledAt    Moment  `json:"cancelledAt"`
	State          string  `json:"state"`
}

type payRecord struct {
	ID            int64   `json:"id"`
	EffectiveFrom string  `json:"effectiveFrom"`
	EffectiveTo   *string `json:"effectiveTo"`
	SalaryMinor   int     `json:"salaryMinor"`
	Currency      string  `json:"currency"`
	BonusPercent  int     `json:"bonusPercent"`
	BandID        int64   `json:"bandId"`
	Reason        string  `json:"reason"`
	Note          string  `json:"note"`
	CreatedBy     int64   `json:"createdBy"`
	CreatedAt     Moment  `json:"createdAt"`
	CancelledAt   Moment  `json:"cancelledAt"`
	State         string  `json:"state"`
}

func recordState(from string, to *string, cancelled Moment, today string) string {
	switch {
	case cancelled != "":
		return "cancelled"
	case from > today:
		return "scheduled"
	case to == nil || *to >= today:
		return "current"
	}
	return "past"
}

const jobSelect = `SELECT r.id,r.effective_from,r.effective_to,r.department_id,COALESCE(d.name,''),r.title,r.job_family,r.level,COALESCE(r.manager_id,0),
	COALESCE(m.first_name||' '||m.last_name,''),COALESCE(r.location_id,0),COALESCE(l.name,''),r.employment_type,r.fte_percent,r.work_days,r.reason,r.note,
	r.created_by,r.created_at,COALESCE(r.cancelled_at,'')
	FROM employment_records r LEFT JOIN departments d ON d.id=r.department_id LEFT JOIN employees m ON m.id=r.manager_id LEFT JOIN locations l ON l.id=r.location_id`

func scanJob(row interface{ Scan(...any) error }, today string) (jobRecord, error) {
	var r jobRecord
	var to sql.NullString
	err := row.Scan(&r.ID, &r.EffectiveFrom, &to, &r.DepartmentID, &r.DepartmentName, &r.Title, &r.JobFamily, &r.Level, &r.ManagerID, &r.ManagerName,
		&r.LocationID, &r.Location, &r.EmploymentType, &r.FtePercent, &r.WorkDays, &r.Reason, &r.Note, &r.CreatedBy, &r.CreatedAt, &r.CancelledAt)
	if to.Valid {
		r.EffectiveTo = &to.String
	}
	r.State = recordState(r.EffectiveFrom, r.EffectiveTo, r.CancelledAt, today)
	return r, err
}

func loadJobs(db DB, emp int64, today string) ([]jobRecord, error) {
	rows, err := db.Query(jobSelect+` WHERE r.employee_id=? ORDER BY r.effective_from,r.id`, emp)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []jobRecord{}
	for rows.Next() {
		r, err := scanJob(rows, today)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

const paySelect = `SELECT id,effective_from,effective_to,salary_minor,currency,bonus_percent,COALESCE(band_id,0),reason,note,created_by,created_at,COALESCE(cancelled_at,'') FROM compensation_records`

func scanPay(row interface{ Scan(...any) error }, today string) (payRecord, error) {
	var r payRecord
	var to sql.NullString
	err := row.Scan(&r.ID, &r.EffectiveFrom, &to, &r.SalaryMinor, &r.Currency, &r.BonusPercent, &r.BandID, &r.Reason, &r.Note, &r.CreatedBy, &r.CreatedAt, &r.CancelledAt)
	if to.Valid {
		r.EffectiveTo = &to.String
	}
	r.State = recordState(r.EffectiveFrom, r.EffectiveTo, r.CancelledAt, today)
	return r, err
}

func loadPays(db DB, emp int64, today string) ([]payRecord, error) {
	rows, err := db.Query(paySelect+` WHERE employee_id=? ORDER BY effective_from,id`, emp)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []payRecord{}
	for rows.Next() {
		r, err := scanPay(rows, today)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

// openJob and openPay are the records with no end that are not cancelled.
func openJob(db DB, emp int64, today string) (jobRecord, error) {
	return scanJob(db.QueryRow(jobSelect+` WHERE r.employee_id=? AND r.effective_to IS NULL AND r.cancelled_at IS NULL`, emp), today)
}

func openPay(db DB, emp int64, today string) (payRecord, error) {
	return scanPay(db.QueryRow(paySelect+` WHERE employee_id=? AND effective_to IS NULL AND cancelled_at IS NULL`, emp), today)
}

// recordAt is the id of the record of a table that covers a day, or 0.
func recordAt(db DB, table string, emp int64, day string) int64 {
	var id int64
	_ = db.QueryRow(`SELECT id FROM `+table+` WHERE employee_id=? AND cancelled_at IS NULL AND effective_from<=? AND (effective_to IS NULL OR effective_to>=?)
		ORDER BY effective_from DESC,id DESC LIMIT 1`, emp, day, day).Scan(&id)
	return id
}

func dayBefore(day string) string {
	t, _ := time.Parse(dateLayout, day)
	return t.AddDate(0, 0, -1).Format(dateLayout)
}

func dayAfter(day string) string {
	t, _ := time.Parse(dateLayout, day)
	return t.AddDate(0, 0, 1).Format(dateLayout)
}

const dateLayout = "2006-01-02"

// cancelChange cancels a record and reopens the one before it.
func cancelChange(db DB, table string, emp, id int64, now string) error {
	res, err := db.Exec(`UPDATE `+table+` SET cancelled_at=? WHERE id=? AND employee_id=? AND cancelled_at IS NULL`, now, id, emp)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return notFound("The record")
	}
	_, err = db.Exec(`UPDATE `+table+` SET effective_to=NULL WHERE id=(SELECT id FROM `+table+` WHERE employee_id=? AND cancelled_at IS NULL ORDER BY effective_from DESC,id DESC LIMIT 1)`, emp)
	return err
}

// snapshotFields are the job and pay facts of an employee row, by the name the history uses.
var snapshotFields = []string{"title", "department", "manager", "location", "employmentType", "jobFamily", "level", "ftePercent", "workDays", "salary", "currency", "bonusPercent"}

func snapshotOf(db DB, emp int64) ([]string, error) {
	out := make([]string, len(snapshotFields))
	into := make([]any, len(out))
	for i := range out {
		into[i] = &out[i]
	}
	err := db.QueryRow(`SELECT e.title,d.name,COALESCE(m.first_name||' '||m.last_name,''),e.location,e.employment_type,e.job_family,e.level,e.fte_percent,e.work_days,e.salary_minor,e.currency,e.bonus_percent
		FROM employees e JOIN departments d ON d.id=e.department_id LEFT JOIN employees m ON m.id=e.manager_id WHERE e.id=?`, emp).Scan(into...)
	return out, err
}

// applySnapshot copies the records that cover today to the employee row, and writes what that
// changed to the history: the history says what happened on the day it took effect, so it
// agrees with the records. actor is who did it; empty (roll-forward) means whoever made the
// record that starts to count.
func applySnapshot(db DB, emp int64, actor, today, now string) error {
	before, err := snapshotOf(db, emp)
	if err != nil {
		return err
	}
	if err := copySnapshot(db, emp, today, now); err != nil {
		return err
	}
	after, err := snapshotOf(db, emp)
	if err != nil {
		return err
	}
	for i, field := range snapshotFields {
		if before[i] == after[i] {
			continue
		}
		by := actor
		if by == "" {
			table := jobTable
			if oneOf(field, []string{"salary", "currency", "bonusPercent"}) {
				table = payTable
			}
			by = lookupName(db, `SELECT u.first_name||' '||u.last_name FROM `+table+` r JOIN employees u ON u.id=r.created_by WHERE r.id=?`, recordAt(db, table, emp, today))
		}
		if _, err := db.Exec(`INSERT INTO history(employee_id,at,actor,field,old_value,new_value) VALUES(?,?,?,?,?,?)`, emp, now, by, field, before[i], after[i]); err != nil {
			return err
		}
	}
	return nil
}

func copySnapshot(db DB, emp int64, today, now string) error {
	if id := recordAt(db, jobTable, emp, today); id != 0 {
		if _, err := db.Exec(`UPDATE employees SET
			department_id=r.department_id,title=r.title,job_family=r.job_family,level=r.level,manager_id=r.manager_id,
			location=COALESCE((SELECT name FROM locations WHERE id=r.location_id),employees.location),
			country=COALESCE((SELECT country FROM locations WHERE id=r.location_id),employees.country),
			location_id=COALESCE(r.location_id,employees.location_id),
			employment_type=r.employment_type,fte_percent=r.fte_percent,work_days=r.work_days
			FROM employment_records r WHERE r.id=? AND employees.id=?`, id, emp); err != nil {
			return err
		}
	}
	if id := recordAt(db, payTable, emp, today); id != 0 {
		if _, err := db.Exec(`UPDATE employees SET salary_minor=r.salary_minor,currency=r.currency,bonus_percent=r.bonus_percent
			FROM compensation_records r WHERE r.id=? AND employees.id=?`, id, emp); err != nil {
			return err
		}
	}
	_, err := db.Exec(`UPDATE employees SET version=version+1,updated_at=? WHERE id=?`, now, emp)
	return err
}

// overlayAsOf replaces the job and pay facts of e by those of a past or future day.
func overlayAsOf(db DB, e *employeeRecord, day, today string) error {
	bad := func(msg string) error { return fieldErrors(map[string]string{"asOf": msg}) }
	if _, ok := parseDate(day); !ok {
		return bad("asOf must be a date as YYYY-MM-DD")
	}
	if day < e.HireDate {
		return bad("asOf cannot be before the hire date")
	}
	last := today
	for _, t := range []string{jobTable, payTable} {
		var from string
		_ = db.QueryRow(`SELECT COALESCE(MAX(effective_from),'') FROM `+t+` WHERE employee_id=? AND cancelled_at IS NULL`, e.ID).Scan(&from)
		if from > last {
			last = from
		}
	}
	if day > last {
		return bad("asOf cannot be after the last record starts")
	}
	if id := recordAt(db, jobTable, e.ID, day); id != 0 {
		r, err := scanJob(db.QueryRow(jobSelect+` WHERE r.id=?`, id), today)
		if err != nil {
			return err
		}
		e.DepartmentID, e.DepartmentName, e.Title, e.JobFamily, e.Level = r.DepartmentID, r.DepartmentName, r.Title, r.JobFamily, r.Level
		e.ManagerID, e.ManagerName, e.EmploymentType, e.FtePercent, e.WorkDays = r.ManagerID, r.ManagerName, r.EmploymentType, r.FtePercent, r.WorkDays
		if r.Location != "" {
			e.Location, e.LocationID = r.Location, r.LocationID
		}
	}
	if id := recordAt(db, payTable, e.ID, day); id != 0 {
		r, err := scanPay(db.QueryRow(paySelect+` WHERE id=?`, id), today)
		if err != nil {
			return err
		}
		e.SalaryMinor, e.Currency, e.BonusPercent = r.SalaryMinor, r.Currency, r.BonusPercent
	}
	return nil
}

// codedErr is a 422 with a stable code on one field.
func codedErr(code, field, msg string) *apiErr {
	e := httpErr(422, code, msg)
	e.Fields = map[string]string{field: msg}
	return e
}

// bandFor finds the salary band of a family and level in a currency, converted when the
// currency has no bands of its own (allBands).
func bandFor(db DB, family string, level int, currency string) (id int64, lo, mid, hi int, ok bool) {
	err := db.QueryRow(`SELECT id,min_minor,mid_minor,max_minor FROM `+allBands+` WHERE job_family=? AND level=? AND currency=?`, family, level, currency).Scan(&id, &lo, &mid, &hi)
	return id, lo, mid, hi, err == nil
}

// amount is a whole amount in the language of the request, as the pages write it:
// "NOK 596,700", "596 700 NOK" (with a no-break space).
func (q *req) amount(minor int, currency string) string {
	return q.say(amountEN(minor, currency), amountNB(minor, currency))
}

func amountEN(minor int, currency string) string { return currency + " " + grouped(minor/100, ",") }

func amountNB(minor int, currency string) string {
	return grouped(minor/100, "\u00a0") + "\u00a0" + currency
}

// grouped writes a whole number with a separator between the thousands.
func grouped(n int, separator string) string {
	if n < 0 {
		return "-" + grouped(-n, separator)
	}
	if n < 1000 {
		return fmt.Sprint(n)
	}
	return grouped(n/1000, separator) + separator + fmt.Sprintf("%03d", n%1000)
}

func workDaysValid(s string) bool {
	if s == "" || len(s) > 7 {
		return false
	}
	prev := byte('0')
	for i := 0; i < len(s); i++ {
		if s[i] < '1' || s[i] > '7' || s[i] <= prev {
			return false
		}
		prev = s[i]
	}
	return true
}

func trimAll(ps ...*string) {
	for _, p := range ps {
		*p = strings.TrimSpace(*p)
	}
}
