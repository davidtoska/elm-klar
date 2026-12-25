package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strconv"
	"strings"
)

// changeInput is the body of POST /changes and the query of GET /change-preview.
// A job field that is present changes the job record; salaryMinor or bonusPercent
// change the pay record.
type changeInput struct {
	EffectiveFrom  string  `json:"effectiveFrom"`
	Reason         string  `json:"reason"`
	PayReason      string  `json:"payReason"`
	Note           string  `json:"note"`
	DepartmentID   *int64  `json:"departmentId"`
	Title          *string `json:"title"`
	JobFamily      *string `json:"jobFamily"`
	Level          *int    `json:"level"`
	ManagerID      *int64  `json:"managerId"`
	LocationID     *int64  `json:"locationId"`
	EmploymentType *string `json:"employmentType"`
	FtePercent     *int    `json:"ftePercent"`
	WorkDays       *string `json:"workDays"`
	SalaryMinor    *int    `json:"salaryMinor"`
	BonusPercent   *int    `json:"bonusPercent"`
	OutsideBand    bool    `json:"outsideBand"`
}

func (in *changeInput) hasJob() bool {
	return in.DepartmentID != nil || in.Title != nil || in.JobFamily != nil || in.Level != nil || in.ManagerID != nil ||
		in.LocationID != nil || in.EmploymentType != nil || in.FtePercent != nil || in.WorkDays != nil
}

func (in *changeInput) hasPay() bool { return in.SalaryMinor != nil || in.BonusPercent != nil }

type diffRow struct {
	Kind  string `json:"kind"`
	Field string `json:"field"`
	Old   string `json:"old"`
	New   string `json:"new"`
}

type changeResult struct {
	Diff      []diffRow  `json:"diff"`
	Warnings  []string   `json:"warnings"`
	Scheduled bool       `json:"scheduled"`
	Band      string     `json:"band,omitempty"`     // of a proposal: inside or outside
	Currency  string     `json:"currency,omitempty"` // of a proposed salary, for a reader who does not see the pay in force
	Job       *jobRecord `json:"job,omitempty"`
	Pay       *payRecord `json:"pay,omitempty"`
}

// chainRule decides what a change at day d does to the open record that starts
// at from: "insert" (close it and add one), "correct" (update in place) or an error.
func chainRule(d, from, today, reason string) (string, error) {
	switch {
	case d < from && from > today:
		return "", codedErr("changeAlreadyScheduled", "effectiveFrom", "Another change is already scheduled from "+from+". Cancel it first.")
	case d < from:
		return "", codedErr("effectiveBeforeLatest", "effectiveFrom", "The latest record starts on "+from+"; choose that day or a later one.")
	case d == from:
		if reason != "correction" {
			return "", codedErr("correctionNeeded", "reason", "A change on the day the current record starts is a correction.")
		}
		return "correct", nil
	case from > today:
		return "", codedErr("changeAlreadyScheduled", "effectiveFrom", "Another change is already scheduled from "+from+". Cancel it first.")
	}
	return "insert", nil
}

func (s *Server) planJob(db DB, e *employeeRecord, in *changeInput, d, today string) (*jobRecord, jobRecord, string, []diffRow, error) {
	cur, err := openJob(db, e.ID, today)
	if err != nil {
		return nil, cur, "", nil, httpErr(409, "noOpenRecord", "The employee has no open job record.")
	}
	n := cur
	var diff []diffRow
	f := map[string]string{}
	set := func(field, old, nw string) { diff = append(diff, diffRow{"job", field, old, nw}) }
	if in.Title != nil {
		t := strings.TrimSpace(*in.Title)
		if t == "" || len([]rune(t)) > 80 {
			f["title"] = "Job title is required and can be at most 80 characters."
		} else if t != cur.Title {
			set("title", cur.Title, t)
			n.Title = t
		}
	}
	if in.JobFamily != nil && *in.JobFamily != cur.JobFamily {
		if len(*in.JobFamily) > 40 {
			f["jobFamily"] = "Job family can be at most 40 characters."
		}
		set("jobFamily", cur.JobFamily, *in.JobFamily)
		n.JobFamily = *in.JobFamily
	}
	if in.Level != nil && *in.Level != cur.Level {
		if *in.Level < 1 || *in.Level > 7 {
			f["level"] = "Level is 1 to 7."
		}
		set("level", fmt.Sprint(cur.Level), fmt.Sprint(*in.Level))
		n.Level = *in.Level
	}
	if in.DepartmentID != nil && *in.DepartmentID != cur.DepartmentID {
		name := lookupName(db, `SELECT name FROM departments WHERE id=? AND active=1`, *in.DepartmentID)
		if name == "" {
			f["departmentId"] = "Choose a department."
		}
		set("department", cur.DepartmentName, name)
		n.DepartmentID = *in.DepartmentID
	}
	if in.ManagerID != nil && *in.ManagerID != cur.ManagerID {
		m := *in.ManagerID
		var status, term, hire string
		switch {
		case m == e.ID:
			f["managerId"] = "Nobody can be their own manager."
		case m != 0 && db.QueryRow(`SELECT status,termination_date,hire_date FROM employees WHERE id=?`, m).Scan(&status, &term, &hire) != nil:
			f["managerId"] = "This manager does not exist."
		case m != 0 && (status == "terminated" || hire > d || (term != "" && term < d)):
			f["managerId"] = "The manager must be active on the day the change starts."
		case m != 0 && reportsTo(db, m, e.ID):
			f["managerId"] = "This would make a reporting loop: the person already reports to this employee."
		}
		set("manager", cur.ManagerName, lookupName(db, `SELECT first_name||' '||last_name FROM employees WHERE id=?`, m))
		n.ManagerID = m
	}
	if in.LocationID != nil && *in.LocationID != cur.LocationID {
		name := lookupName(db, `SELECT name FROM locations WHERE id=?`, *in.LocationID)
		if name == "" {
			f["locationId"] = "Choose a location."
		}
		set("location", cur.Location, name)
		n.LocationID = *in.LocationID
	}
	if in.EmploymentType != nil && *in.EmploymentType != cur.EmploymentType {
		if !oneOf(*in.EmploymentType, employmentTypes) {
			f["employmentType"] = "Choose an employment type."
		}
		set("employmentType", cur.EmploymentType, *in.EmploymentType)
		n.EmploymentType = *in.EmploymentType
	}
	if in.FtePercent != nil && *in.FtePercent != cur.FtePercent {
		if *in.FtePercent < 1 || *in.FtePercent > 100 {
			f["ftePercent"] = "Employment share is 1 to 100 percent."
		}
		set("ftePercent", fmt.Sprint(cur.FtePercent), fmt.Sprint(*in.FtePercent))
		n.FtePercent = *in.FtePercent
	}
	if in.WorkDays != nil && *in.WorkDays != cur.WorkDays {
		if !workDaysValid(*in.WorkDays) {
			f["workDays"] = "Work days are ISO weekdays in order, like 12345."
		}
		set("workDays", cur.WorkDays, *in.WorkDays)
		n.WorkDays = *in.WorkDays
	}
	if len(f) > 0 {
		return nil, cur, "", nil, fieldErrors(f)
	}
	if len(diff) == 0 {
		return nil, cur, "", nil, nil
	}
	mode, err := chainRule(d, cur.EffectiveFrom, today, in.Reason)
	if err != nil {
		return nil, cur, "", nil, err
	}
	n.Reason, n.Note, n.EffectiveFrom = in.Reason, in.Note, d
	return &n, cur, mode, diff, nil
}

func (s *Server) planPay(db DB, e *employeeRecord, in *changeInput, newJob *jobRecord, curJob jobRecord, d, today string) (*payRecord, string, []diffRow, []string, error) {
	cur, err := openPay(db, e.ID, today)
	if err != nil {
		return nil, "", nil, nil, httpErr(409, "noOpenRecord", "The employee has no open pay record.")
	}
	n := cur
	var diff []diffRow
	var warnings []string
	f := map[string]string{}
	jobNow := curJob
	if newJob != nil {
		jobNow = *newJob
	}
	if in.SalaryMinor != nil {
		sal := *in.SalaryMinor
		if sal < 0 || sal > 1_000_000_000_00 {
			f["salaryMinor"] = "Annual salary must be 0 or more."
		}
		currency := lookupName(db, `SELECT currency FROM locations WHERE id=?`, jobNow.LocationID)
		if currency == "" {
			currency = cur.Currency
		}
		if sal != cur.SalaryMinor || currency != cur.Currency {
			if currency != cur.Currency {
				diff = append(diff, diffRow{"pay", "currency", cur.Currency, currency})
			}
			diff = append(diff, diffRow{"pay", "salaryMinor", fmt.Sprint(cur.SalaryMinor), fmt.Sprint(sal)})
			n.SalaryMinor, n.Currency = sal, currency
			if id, lo, _, hi, ok := bandFor(db, jobNow.JobFamily, jobNow.Level, currency); ok {
				n.BandID = id
				if sal > 0 && (sal < lo || sal > hi) {
					if !in.OutsideBand {
						f["salaryMinor"] = fmt.Sprintf("Salary must be between %s and %s for this band, or confirm that it is outside the band.", amountEN(lo, currency), amountEN(hi, currency))
					} else {
						warnings = append(warnings, "outsideBand")
					}
				}
			}
			if sal < cur.SalaryMinor {
				warnings = append(warnings, "decrease")
				if strings.TrimSpace(in.Note) == "" {
					f["note"] = "A decrease needs a note."
				}
			}
		}
	}
	if in.BonusPercent != nil && *in.BonusPercent != cur.BonusPercent {
		if *in.BonusPercent < 0 || *in.BonusPercent > 100 {
			f["bonusPercent"] = "Bonus must be between 0 and 100 percent."
		}
		diff = append(diff, diffRow{"pay", "bonusPercent", fmt.Sprint(cur.BonusPercent), fmt.Sprint(*in.BonusPercent)})
		n.BonusPercent = *in.BonusPercent
	}
	reason := in.PayReason
	if reason == "" && oneOf(in.Reason, payReasons) {
		reason = in.Reason
	}
	if len(diff) > 0 && !oneOf(reason, payReasons) {
		f["payReason"] = "Choose merit, promotion, market or correction."
	}
	if len(f) > 0 {
		return nil, "", nil, nil, fieldErrors(f)
	}
	if len(diff) == 0 {
		return nil, "", nil, nil, nil
	}
	mode, err := chainRule(d, cur.EffectiveFrom, today, reason)
	if err != nil {
		return nil, "", nil, nil, err
	}
	n.Reason, n.Note, n.EffectiveFrom = reason, in.Note, d
	return &n, mode, diff, warnings, nil
}

// scheduleChange applies (or, when dry, only checks) a job and/or pay change at a
// day (plan 3.2). If the day is not after today the snapshot is updated now;
// otherwise roll-forward does it on the day.
func (s *Server) scheduleChange(q *req, db DB, e *employeeRecord, in *changeInput, dry bool) (*changeResult, error) {
	today := q.today()
	in.Reason, in.Note = strings.TrimSpace(in.Reason), strings.TrimSpace(in.Note)
	if e.Status == "terminated" {
		return nil, httpErr(422, "employeeTerminated", "A terminated employee cannot be changed.")
	}
	d := in.EffectiveFrom
	if _, ok := parseDate(d); !ok {
		return nil, codedErr("validation", "effectiveFrom", "Enter the day as YYYY-MM-DD.")
	}
	if d < e.HireDate {
		return nil, codedErr("validation", "effectiveFrom", "A change cannot start before the hire date "+e.HireDate+".")
	}
	if !in.hasJob() && !in.hasPay() {
		return nil, codedErr("noChange", "effectiveFrom", "Nothing to change.")
	}
	if in.hasJob() && !oneOf(in.Reason, jobReasons) {
		return nil, codedErr("validation", "reason", "Choose promotion, transfer, reorganisation, contract or correction.")
	}
	var job *jobRecord
	var curJob jobRecord
	var jobMode string
	var diff []diffRow
	var err error
	if job, curJob, jobMode, diff, err = s.planJob(db, e, in, d, today); err != nil {
		return nil, err
	}
	if curJob.ID == 0 {
		return nil, httpErr(409, "noOpenRecord", "The employee has no open job record.")
	}
	var pay *payRecord
	var payMode string
	var payDiff []diffRow
	var warnings []string
	if in.hasPay() {
		if pay, payMode, payDiff, warnings, err = s.planPay(db, e, in, job, curJob, d, today); err != nil {
			return nil, err
		}
	}
	diff = append(diff, payDiff...)
	if job == nil && pay == nil {
		return nil, codedErr("noChange", "effectiveFrom", "Nothing to change: the values are the ones in force.")
	}
	res := &changeResult{Diff: diff, Warnings: append([]string{}, warnings...), Scheduled: d > today, Job: job, Pay: pay}
	if dry {
		return res, nil
	}
	now := q.s.stamp()
	if job != nil {
		if err := writeJob(db, q, e.ID, job, curJob, jobMode, d, now); err != nil {
			return nil, err
		}
	}
	if pay != nil {
		if err := writePay(db, q, e.ID, pay, payMode, d, now); err != nil {
			return nil, err
		}
	}
	if d <= today {
		if err := applySnapshot(db, e.ID, q.user.Name, today, now); err != nil {
			return nil, err
		}
	}
	return res, nil
}

func historyRow(db DB, q *req, emp int64, now, field, old, nw string) error {
	_, err := db.Exec(`INSERT INTO history(employee_id,at,actor,field,old_value,new_value) VALUES(?,?,?,?,?,?)`, emp, now, q.user.Name, field, old, nw)
	return err
}

func writeJob(db DB, q *req, emp int64, n *jobRecord, cur jobRecord, mode, d, now string) error {
	if mode == "correct" {
		if _, err := db.Exec(`UPDATE employment_records SET department_id=?,title=?,job_family=?,level=?,manager_id=?,location_id=?,employment_type=?,fte_percent=?,work_days=?,note=? WHERE id=?`,
			n.DepartmentID, n.Title, n.JobFamily, n.Level, nullable(n.ManagerID), nullable(n.LocationID), n.EmploymentType, n.FtePercent, n.WorkDays, n.Note, cur.ID); err != nil {
			return err
		}
		return nil
	}
	if _, err := db.Exec(`UPDATE employment_records SET effective_to=? WHERE id=?`, dayBefore(d), cur.ID); err != nil {
		return err
	}
	_, err := db.Exec(`INSERT INTO employment_records(employee_id,effective_from,effective_to,department_id,title,job_family,level,manager_id,location_id,employment_type,fte_percent,work_days,reason,note,created_by,created_at)
		VALUES(?,?,NULL,?,?,?,?,?,?,?,?,?,?,?,?,?)`, emp, d, n.DepartmentID, n.Title, n.JobFamily, n.Level, nullable(n.ManagerID), nullable(n.LocationID), n.EmploymentType,
		n.FtePercent, n.WorkDays, n.Reason, n.Note, q.user.EmployeeID, now)
	return err
}

func writePay(db DB, q *req, emp int64, n *payRecord, mode, d, now string) error {
	cur, err := openPay(db, emp, q.today())
	if err != nil {
		return err
	}
	if mode == "correct" {
		if _, err := db.Exec(`UPDATE compensation_records SET salary_minor=?,currency=?,bonus_percent=?,band_id=?,note=? WHERE id=?`,
			n.SalaryMinor, n.Currency, n.BonusPercent, nullable(n.BandID), n.Note, cur.ID); err != nil {
			return err
		}
		return nil
	}
	if _, err := db.Exec(`UPDATE compensation_records SET effective_to=? WHERE id=?`, dayBefore(d), cur.ID); err != nil {
		return err
	}
	_, err = db.Exec(`INSERT INTO compensation_records(employee_id,effective_from,effective_to,salary_minor,currency,bonus_percent,band_id,reason,note,created_by,created_at)
		VALUES(?,?,NULL,?,?,?,?,?,?,?,?)`, emp, d, n.SalaryMinor, n.Currency, n.BonusPercent, nullable(n.BandID), n.Reason, n.Note, q.user.EmployeeID, now)
	return err
}

// ---- routes ----

// mayChange says whether the user may make this change to this employee: job
// parts need employment.change, pay parts compensation.change; a manager with
// employment.propose may only preview changes for someone below them.
func (s *Server) mayChange(db DB, u *User, e *employeeRecord, in *changeInput, preview bool) bool {
	propose := preview && u.can("employment.propose") && isAbove(db, u.EmployeeID, e.ID)
	if in.hasJob() && !u.can("employment.change") && !propose {
		return false
	}
	if in.hasPay() && !u.can("compensation.change") && !propose {
		return false
	}
	return true
}

func queryChange(q *req) (*changeInput, error) {
	in := &changeInput{EffectiveFrom: q.param("effectiveFrom"), Reason: q.param("reason"), PayReason: q.param("payReason"), Note: q.param("note"), OutsideBand: q.param("outsideBand") == "true"}
	bad := map[string]string{}
	num := func(name string) *int64 {
		v := q.param(name)
		if v == "" {
			return nil
		}
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			bad[name] = name + " must be a number"
		}
		return &n
	}
	asInt := func(name string) *int {
		if n := num(name); n != nil {
			i := int(*n)
			return &i
		}
		return nil
	}
	text := func(name string) *string {
		if !q.r.URL.Query().Has(name) {
			return nil
		}
		v := q.param(name)
		return &v
	}
	in.DepartmentID, in.ManagerID, in.LocationID = num("departmentId"), num("managerId"), num("locationId")
	in.Level, in.FtePercent, in.SalaryMinor, in.BonusPercent = asInt("level"), asInt("ftePercent"), asInt("salaryMinor"), asInt("bonusPercent")
	in.Title, in.JobFamily, in.EmploymentType, in.WorkDays = text("title"), text("jobFamily"), text("employmentType"), text("workDays")
	if len(bad) > 0 {
		return nil, fieldErrors(bad)
	}
	return in, nil
}

func (s *Server) changePreview(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	in, err := queryChange(q)
	if err != nil {
		return nil, err
	}
	if !s.mayChange(db, q.user, e, in, true) || !(q.user.can("employment.change") || q.user.can("compensation.change") || q.user.can("employment.propose")) {
		return nil, forbidden()
	}
	if !s.mayChange(db, q.user, e, in, false) {
		return s.planProposal(q, db, e, in)
	}
	return s.scheduleChange(q, db, e, in, true)
}

func (s *Server) createChange(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in changeInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	if !s.mayChange(db, q.user, e, &in, false) || !(q.user.can("employment.change") || q.user.can("compensation.change")) {
		return nil, forbidden()
	}
	res, err := s.scheduleChange(q, db, e, &in, false)
	if err != nil {
		return nil, err
	}
	kinds := []string{}
	if res.Job != nil {
		kinds = append(kinds, "job")
	}
	if res.Pay != nil {
		kinds = append(kinds, "pay")
	}
	if err := q.audit(db, "change", "employee", id, fmt.Sprintf("%s change for %s %s from %s", strings.Join(kinds, " and "), e.FirstName, e.LastName, in.EffectiveFrom)); err != nil {
		return nil, err
	}
	return created{res}, nil
}

// cancelScheduled cancels a record that has not started and reopens the one before.
func (s *Server) cancelScheduled(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	rid, err := q.pathID("recordId")
	if err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	table, perm := jobTable, "employment.change"
	switch q.param("kind") {
	case "job":
	case "pay":
		table, perm = payTable, "compensation.change"
	default:
		return nil, fieldErrors(map[string]string{"kind": "kind must be job or pay"})
	}
	if !q.user.can(perm) {
		return nil, forbidden()
	}
	var from, reason string
	var cancelled sql.NullString
	err = db.QueryRow(`SELECT effective_from,reason,cancelled_at FROM `+table+` WHERE id=? AND employee_id=?`, rid, id).Scan(&from, &reason, &cancelled)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && cancelled.Valid) {
		return nil, notFound("The record")
	}
	if err != nil {
		return nil, err
	}
	if from <= q.today() {
		return nil, httpErr(409, "notScheduled", "Only a change that has not started can be cancelled.")
	}
	switch reason {
	case "termination":
		return nil, httpErr(409, "notScheduled", q.say("This is the last day of the person. Use Undo the last day instead.", "Dette er siste arbeidsdag for personen. Bruk Angre siste arbeidsdag i stedet."))
	case "hire":
		// Without its first records a person has no job and no pay, and nothing could be changed after.
		return nil, httpErr(409, "notScheduled", q.say("This is how the person is hired and cannot be cancelled. Change the record instead, or end the employment.", "Dette er selve ansettelsen og kan ikke avlyses. Endre posten i stedet, eller avslutt ansettelsen."))
	}
	if err := cancelChange(db, table, id, rid, q.s.stamp()); err != nil {
		return nil, err
	}
	if err := q.audit(db, "cancelChange", "employee", id, fmt.Sprintf("Cancelled the %s change from %s for %s %s", q.param("kind"), from, e.FirstName, e.LastName)); err != nil {
		return nil, err
	}
	return nil, nil
}

// employeeRecords lists the job and pay records. Job records need the employment
// group, pay records the compensation group (reading them for someone else is logged).
func (s *Server) employeeRecords(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	g := s.groupsFor(db, q.user, e)
	if g.Employment == accNone && g.Compensation == accNone {
		return nil, forbidden()
	}
	out := map[string]any{"employeeId": id, "access": g}
	today := q.today()
	if g.Employment != accNone {
		jobs, err := loadJobs(db, id, today)
		if err != nil {
			return nil, err
		}
		out["job"] = jobs
	}
	if g.Compensation != accNone {
		pays, err := loadPays(db, id, today)
		if err != nil {
			return nil, err
		}
		out["pay"] = pays
		out["band"] = bandOfEmployee(db, e)
		writeAccessLog(db, q.user.EmployeeID, id, "compensation", today)
	}
	return out, nil
}
