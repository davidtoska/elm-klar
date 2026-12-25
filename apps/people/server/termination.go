package main

import (
	"fmt"
	"time"
)

var terminationReasons = []string{"resignation", "dismissal", "retirement", "contractEnd", "other"}

type terminationInput struct {
	LastDay     string `json:"lastDay"`
	Reason      string `json:"reason"`
	Note        string `json:"note"`
	SuccessorID int64  `json:"successorId"`
}

// cancelAfter cancels the records of a table that start after a day, latest first.
func cancelAfter(db DB, table string, emp int64, day, now string) (int, error) {
	rows, err := db.Query(`SELECT id FROM `+table+` WHERE employee_id=? AND cancelled_at IS NULL AND effective_from>? ORDER BY effective_from DESC,id DESC`, emp, day)
	if err != nil {
		return 0, err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return 0, err
		}
		ids = append(ids, id)
	}
	rows.Close()
	for _, id := range ids {
		if err := cancelChange(db, table, emp, id, now); err != nil {
			return 0, err
		}
	}
	return len(ids), nil
}

// insertJobCopy adds a copy of a job record that starts at from.
func insertJobCopy(db DB, q *req, emp int64, rec jobRecord, from string, to any, manager int64, reason, note string) error {
	_, err := db.Exec(`INSERT INTO employment_records(employee_id,effective_from,effective_to,department_id,title,job_family,level,manager_id,location_id,employment_type,fte_percent,work_days,reason,note,created_by,created_at)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`, emp, from, to, rec.DepartmentID, rec.Title, rec.JobFamily, rec.Level, nullable(manager), nullable(rec.LocationID),
		rec.EmploymentType, rec.FtePercent, rec.WorkDays, reason, note, q.user.EmployeeID, q.s.stamp())
	return err
}

// copyJob closes the open job record the day before from and opens a copy from
// from, with another manager when one is given. When the open record starts at or
// after from (a scheduled change), the manager changes there, and the record in
// force on from is split so the new manager holds from that day.
func copyJob(db DB, q *req, emp int64, from, reason, note string, manager *int64) error {
	today := q.today()
	cur, err := openJob(db, emp, today)
	if err != nil {
		return err
	}
	m := cur.ManagerID
	if manager != nil {
		m = *manager
	}
	if cur.EffectiveFrom >= from {
		if manager == nil {
			return nil
		}
		if _, err := db.Exec(`UPDATE employment_records SET manager_id=? WHERE id=?`, nullable(m), cur.ID); err != nil {
			return err
		}
		id := recordAt(db, jobTable, emp, from)
		if id == 0 || id == cur.ID {
			return nil
		}
		rec, err := scanJob(db.QueryRow(jobSelect+` WHERE r.id=?`, id), today)
		if err != nil {
			return err
		}
		if rec.EffectiveFrom >= from {
			_, err = db.Exec(`UPDATE employment_records SET manager_id=? WHERE id=?`, nullable(m), id)
			return err
		}
		var to any
		if rec.EffectiveTo != nil {
			to = *rec.EffectiveTo
		}
		if _, err := db.Exec(`UPDATE employment_records SET effective_to=? WHERE id=?`, dayBefore(from), id); err != nil {
			return err
		}
		return insertJobCopy(db, q, emp, rec, from, to, m, reason, note)
	}
	if _, err := db.Exec(`UPDATE employment_records SET effective_to=? WHERE id=?`, dayBefore(from), cur.ID); err != nil {
		return err
	}
	return insertJobCopy(db, q, emp, cur, from, nil, m, reason, note)
}

// terminate sets the last day (plan 3.2, without the leave and checklist parts):
// records that start after it are cancelled, the open job record is closed on the
// last day and followed by a termination record, and the reports move to the successor.
func (s *Server) terminate(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in terminationInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	today := q.today()
	if e.Status == "terminated" || e.TerminationDate != "" {
		return nil, httpErr(422, "alreadyTerminating", "This employee has already left or has a last day.")
	}
	f := map[string]string{}
	last, ok := parseDate(in.LastDay)
	todayT, _ := parseDate(today)
	switch {
	case !ok:
		f["lastDay"] = "Enter the last day as YYYY-MM-DD."
	case last.Before(todayT.AddDate(0, 0, -30)):
		f["lastDay"] = "The last day cannot be more than 30 days ago."
	case in.LastDay < e.HireDate:
		f["lastDay"] = "The last day cannot be before the hire date."
	}
	if !oneOf(in.Reason, terminationReasons) {
		f["reason"] = "Choose resignation, dismissal, retirement, contract end or other."
	}
	if len(f) > 0 {
		return nil, fieldErrors(f)
	}
	rows, err := db.Query(`SELECT id FROM employees WHERE manager_id=? AND status<>'terminated'`, id)
	if err != nil {
		return nil, err
	}
	var reports []int64
	for rows.Next() {
		var r int64
		if err := rows.Scan(&r); err != nil {
			rows.Close()
			return nil, err
		}
		reports = append(reports, r)
	}
	rows.Close()
	if len(reports) > 0 {
		var status, term string
		switch {
		case in.SuccessorID == 0:
			return nil, codedErr("successorRequired", "successorId", "Name a successor: the person has direct reports.")
		case in.SuccessorID == id || db.QueryRow(`SELECT status,termination_date FROM employees WHERE id=?`, in.SuccessorID).Scan(&status, &term) != nil:
			return nil, codedErr("validation", "successorId", "Choose another employee as successor.")
		case status == "terminated" || (term != "" && term <= in.LastDay) || reportsTo(db, in.SuccessorID, id):
			return nil, codedErr("validation", "successorId", "The successor must be active after the last day and not below this person.")
		}
	}
	now := s.stamp()
	cancelled := 0
	for _, t := range []string{jobTable, payTable} {
		n, err := cancelAfter(db, t, id, in.LastDay, now)
		if err != nil {
			return nil, err
		}
		cancelled += n
	}
	leaveCancelled, err := s.cancelLeaveAfter(q, db, id, in.LastDay)
	if err != nil {
		return nil, err
	}
	after := dayAfter(in.LastDay)
	if err := copyJob(db, q, id, after, "termination", in.Note, nil); err != nil {
		return nil, err
	}
	note := fmt.Sprintf("termination:%d", id)
	for _, r := range reports {
		sid := in.SuccessorID
		if err := copyJob(db, q, r, after, "reorganisation", note, &sid); err != nil {
			return nil, err
		}
		if after <= today {
			if err := applySnapshot(db, r, q.user.Name, today, now); err != nil {
				return nil, err
			}
		}
	}
	newStatus := e.Status
	if in.LastDay < today {
		newStatus = "terminated"
	}
	if _, err := db.Exec(`UPDATE employees SET termination_date=?,termination_reason=?,status=?,version=version+1,updated_at=? WHERE id=?`, in.LastDay, in.Reason, newStatus, now, id); err != nil {
		return nil, err
	}
	if err := historyRow(db, q, id, now, "terminationDate", "", in.LastDay); err != nil {
		return nil, err
	}
	if _, err := startRun(db, "offboarding", id, in.LastDay, today, now, q.user.EmployeeID); err != nil {
		return nil, err
	}
	if err := q.audit(db, "terminate", "employee", id, fmt.Sprintf("Last day of %s %s is %s (%s)", e.FirstName, e.LastName, in.LastDay, in.Reason)); err != nil {
		return nil, err
	}
	return map[string]any{"employeeId": id, "lastDay": in.LastDay, "cancelledRecords": cancelled, "reportsMoved": len(reports), "leaveCancelled": leaveCancelled}, nil
}

// undoTermination reverses a termination while the last day has not passed.
func (s *Server) undoTermination(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	today := q.today()
	if e.Status == "terminated" || e.TerminationDate == "" || e.TerminationDate < today {
		return nil, httpErr(409, "notLeaving", "This employee is not on the way out.")
	}
	now := s.stamp()
	var rec int64
	if err := db.QueryRow(`SELECT id FROM employment_records WHERE employee_id=? AND reason='termination' AND cancelled_at IS NULL ORDER BY id DESC LIMIT 1`, id).Scan(&rec); err == nil {
		if err := cancelChange(db, jobTable, id, rec, now); err != nil {
			return nil, err
		}
	}
	rows, err := db.Query(`SELECT id,employee_id FROM employment_records WHERE note=? AND reason='reorganisation' AND cancelled_at IS NULL`, fmt.Sprintf("termination:%d", id))
	if err != nil {
		return nil, err
	}
	type pair struct{ id, emp int64 }
	var moved []pair
	for rows.Next() {
		var p pair
		if err := rows.Scan(&p.id, &p.emp); err != nil {
			rows.Close()
			return nil, err
		}
		moved = append(moved, p)
	}
	rows.Close()
	for _, p := range moved {
		if err := cancelChange(db, jobTable, p.emp, p.id, now); err != nil {
			return nil, err
		}
	}
	if err := cancelRuns(db, id, "offboarding", now); err != nil {
		return nil, err
	}
	if _, err := db.Exec(`UPDATE employees SET termination_date='',termination_reason='',version=version+1,updated_at=? WHERE id=?`, now, id); err != nil {
		return nil, err
	}
	if err := historyRow(db, q, id, now, "terminationDate", e.TerminationDate, ""); err != nil {
		return nil, err
	}
	if err := q.audit(db, "undoTermination", "employee", id, fmt.Sprintf("Undid the last day of %s %s", e.FirstName, e.LastName)); err != nil {
		return nil, err
	}
	return map[string]any{"employeeId": id}, nil
}

var _ = time.Now
