package main

import (
	"database/sql"
	"encoding/json"
	"time"
)

// Approval chains (plan 3.2): a leave request that needs approval has ordered steps,
// each with named approvers. The state of a step and of the whole flow is derived
// from the decisions by the rules of Klar.ApprovalFlow, in one place (outcome and
// flowStatus), so the page and the server never disagree.

type approverRow struct {
	EmployeeID    int64  `json:"employeeId"`
	Name          string `json:"name"`
	Decision      string `json:"decision"`
	DecidedAt     Moment `json:"decidedAt"`
	Comment       string `json:"comment"`
	ActingFor     int64  `json:"actingFor"`
	ActingForName string `json:"actingForName"`
	Override      bool   `json:"override"`
	Escalated     bool   `json:"escalated"`
}

type approvalStep struct {
	ID        int64         `json:"id"`
	Position  int           `json:"position"`
	Label     string        `json:"label"`
	Quorum    string        `json:"quorum"`
	Due       string        `json:"due"`
	Status    string        `json:"status"` // approved, rejected, inProgress, waiting, skipped
	Approvers []approverRow `json:"approvers"`
}

// outcome says where one step stands: "approved", "rejected" or "open". The rules
// follow the Klar.ApprovalFlow doc: with `all` every approver must approve and one
// rejection fails the step (a rejection wins); with `any` one approval is enough and
// the step fails only when every approver rejected (an approval wins). A decision by a
// holder of leave.override is final for the step, whatever the quorum.
func (st *approvalStep) outcome() string {
	approved, rejected, seats := 0, 0, 0
	for _, a := range st.Approvers {
		if a.Override {
			if a.Decision == "approved" {
				return "approved"
			}
			if a.Decision == "rejected" {
				return "rejected"
			}
			continue
		}
		seats++
		switch a.Decision {
		case "approved":
			approved++
		case "rejected":
			rejected++
		}
	}
	if st.Quorum == "all" {
		if rejected > 0 {
			return "rejected"
		}
		if seats > 0 && approved == seats {
			return "approved"
		}
		return "open"
	}
	if approved > 0 {
		return "approved"
	}
	if seats > 0 && rejected == seats {
		return "rejected"
	}
	return "open"
}

// flowStatus sets each step's status and answers the state of the whole flow
// ("approved" for no steps, "rejected", or "pending") and the index of the step being
// decided (-1 when there is none). Steps after a failed step are "skipped" and nobody
// is asked; steps after the one in progress "wait".
func flowStatus(steps []approvalStep) (string, int) {
	overall, current := "approved", -1
	for i := range steps {
		switch {
		case overall == "rejected":
			steps[i].Status = "skipped"
		case current >= 0:
			steps[i].Status = "waiting"
		default:
			switch steps[i].outcome() {
			case "approved":
				steps[i].Status = "approved"
			case "rejected":
				steps[i].Status = "rejected"
				overall = "rejected"
			default:
				steps[i].Status = "inProgress"
				overall, current = "pending", i
			}
		}
	}
	return overall, current
}

// loadSteps reads the steps of a leave request with their approvers.
func loadSteps(db DB, request int64) ([]approvalStep, error) { return flowSteps(db, "leave", request) }

// flowSteps reads the steps of a subject: leave, change, bank or merit.
func flowSteps(db DB, subject string, id int64) ([]approvalStep, error) {
	rows, err := db.Query(`SELECT id,position,label,quorum,due FROM approval_steps WHERE subject=? AND subject_id=? ORDER BY position,id`, subject, id)
	if err != nil {
		return nil, err
	}
	steps := []approvalStep{}
	for rows.Next() {
		var st approvalStep
		if err := rows.Scan(&st.ID, &st.Position, &st.Label, &st.Quorum, &st.Due); err != nil {
			rows.Close()
			return nil, err
		}
		st.Approvers = []approverRow{}
		steps = append(steps, st)
	}
	rows.Close()
	if len(steps) == 0 {
		return steps, nil
	}
	arows, err := db.Query(`SELECT a.step_id,a.employee_id,e.first_name||' '||e.last_name,a.decision,COALESCE(a.decided_at,''),a.comment,COALESCE(a.acting_for,0),COALESCE(f.first_name||' '||f.last_name,''),a.override,a.escalated
		FROM approval_approvers a JOIN employees e ON e.id=a.employee_id LEFT JOIN employees f ON f.id=a.acting_for
		WHERE a.step_id IN (SELECT id FROM approval_steps WHERE subject=? AND subject_id=?) ORDER BY a.step_id,a.rowid`, subject, id)
	if err != nil {
		return nil, err
	}
	defer arows.Close()
	for arows.Next() {
		var step int64
		var a approverRow
		var ov, esc int
		var at string
		if err := arows.Scan(&step, &a.EmployeeID, &a.Name, &a.Decision, &at, &a.Comment, &a.ActingFor, &a.ActingForName, &ov, &esc); err != nil {
			return nil, err
		}
		a.DecidedAt, a.Override, a.Escalated = Moment(at), ov == 1, esc == 1
		for i := range steps {
			if steps[i].ID == step {
				steps[i].Approvers = append(steps[i].Approvers, a)
			}
		}
	}
	return steps, arows.Err()
}

// ---- building the chain ----

type planApprover struct {
	id, actingFor int64
	// What this approver already answered; only the seed writes a chain that is decided.
	decision, at, comment string
}

type planStep struct {
	label     string
	approvers []planApprover
}

func managerOf(db DB, id int64) int64 {
	var m sql.NullInt64
	_ = db.QueryRow(`SELECT manager_id FROM employees WHERE id=?`, id).Scan(&m)
	return m.Int64
}

// managerOn is the manager the record of the first day names (the snapshot when
// no record covers it).
func managerOn(db DB, e *leaveEmployee, day string) int64 {
	var m sql.NullInt64
	err := db.QueryRow(`SELECT manager_id FROM employment_records WHERE employee_id=? AND cancelled_at IS NULL AND effective_from<=? AND COALESCE(effective_to,'9999-12-31')>=? ORDER BY effective_from DESC LIMIT 1`, e.ID, day, day).Scan(&m)
	if err != nil || !m.Valid {
		return e.ManagerID
	}
	return m.Int64
}

// canAct says whether a person can be asked to approve: not the requester, and not
// terminated or away on leave of 30 days or more.
func canAct(db DB, id, requester int64) bool {
	if id == 0 || id == requester {
		return false
	}
	var status string
	if err := db.QueryRow(`SELECT status FROM employees WHERE id=?`, id).Scan(&status); err != nil {
		return false
	}
	return status != "terminated" && status != "on_leave"
}

// hrApprover is the HR partner of the department, else the fallback of the settings;
// 0 when that person is the requester (then any holder of leave.override may decide).
func hrApprover(db DB, e *leaveEmployee) int64 {
	var partner sql.NullInt64
	_ = db.QueryRow(`SELECT hr_partner_id FROM departments WHERE id=?`, e.DepartmentID).Scan(&partner)
	if partner.Valid && partner.Int64 != e.ID {
		return partner.Int64
	}
	var fallback int64
	if v := metaSetting(db, "hr_fallback_id"); v != "" {
		for _, c := range v {
			fallback = fallback*10 + int64(c-'0')
		}
	}
	if fallback != e.ID {
		return fallback
	}
	return 0
}

// buildChain makes the steps of a request (plan 3.2). day is the day of creation: a
// delegation that covers it adds the deputy as a second approver of the manager step.
func buildChain(db DB, e *leaveEmployee, p *leavePolicy, amountC int, startDate, day string) []planStep {
	if p == nil || p.Chain == "none" {
		return nil
	}
	return chainFrom(db, e, managerOn(db, e, startDate), p.Chain, needsHR(p, amountC), day)
}

func needsHR(p *leavePolicy, amountC int) bool {
	return p.Chain == "hr" || p.Chain == "manager_hr" || (p.HrStepOverDays > 0 && amountC > p.HrStepOverDays*100)
}

// chainFrom makes the steps from the manager m of the first day.
func chainFrom(db DB, e *leaveEmployee, m int64, chain string, hr bool, day string) []planStep {
	var out []planStep
	if chain != "hr" {
		for i := 0; i < 12 && m != 0 && !canAct(db, m, e.ID); i++ {
			m = managerOf(db, m)
		}
		if canAct(db, m, e.ID) {
			st := planStep{label: "Manager", approvers: []planApprover{{id: m}}}
			if rows, err := db.Query(`SELECT delegate_id FROM delegations WHERE manager_id=? AND from_date<=? AND to_date>=? ORDER BY id`, m, day, day); err == nil {
				var deputies []int64
				for rows.Next() {
					var d int64
					if rows.Scan(&d) == nil {
						deputies = append(deputies, d)
					}
				}
				rows.Close()
				for _, d := range deputies {
					if canAct(db, d, e.ID) {
						st.approvers = append(st.approvers, planApprover{id: d, actingFor: m})
					}
				}
			}
			out = append(out, st)
		}
	}
	if hr {
		st := planStep{label: "HR"}
		if id := hrApprover(db, e); id != 0 {
			st.approvers = append(st.approvers, planApprover{id: id})
		}
		out = append(out, st)
	}
	return out
}

// addWorkingDays is the day n weekdays after a day (the due day of a step).
func addWorkingDays(day string, n int) string {
	t, ok := parseDate(day)
	if !ok {
		return day
	}
	for n > 0 {
		t = t.AddDate(0, 0, 1)
		if t.Weekday() != time.Saturday && t.Weekday() != time.Sunday {
			n--
		}
	}
	return t.Format(dateLayout)
}

// insertChain stores the steps of a request, due five working days after the day of
// creation, and answers the approvers of the first step.
func insertChain(db DB, request int64, plan []planStep, day string) ([]int64, error) {
	return insertChainOf(db, "leave", request, plan, day)
}

func insertChainOf(db DB, subject string, request int64, plan []planStep, day string) ([]int64, error) {
	var first []int64
	due := addWorkingDays(day, 5)
	for i, st := range plan {
		res, err := db.Exec(`INSERT INTO approval_steps(subject,subject_id,position,label,quorum,due) VALUES(?,?,?,?,'any',?)`, subject, request, i+1, st.label, due)
		if err != nil {
			return nil, err
		}
		id, _ := res.LastInsertId()
		for _, a := range st.approvers {
			decision, at := "pending", any(nil)
			if a.decision != "" {
				decision, at = a.decision, a.at
			}
			if _, err := db.Exec(`INSERT INTO approval_approvers(step_id,employee_id,acting_for,decision,decided_at,comment) VALUES(?,?,?,?,?,?)`, id, a.id, nullable(a.actingFor), decision, at, a.comment); err != nil {
				return nil, err
			}
			if i == 0 {
				first = append(first, a.id)
			}
		}
	}
	return first, nil
}

// clearChain removes the steps of a request (an edit resets the approvals).
func clearChain(db DB, request int64) error {
	if _, err := db.Exec(`DELETE FROM approval_approvers WHERE step_id IN (SELECT id FROM approval_steps WHERE subject='leave' AND subject_id=?)`, request); err != nil {
		return err
	}
	_, err := db.Exec(`DELETE FROM approval_steps WHERE subject='leave' AND subject_id=?`, request)
	return err
}

// notify writes one notification row; the notification centre (S16) reads them.
func notify(db DB, employee int64, kind string, params map[string]any, entity string, entityID int64, now string) error {
	raw, _ := json.Marshal(params)
	_, err := db.Exec(`INSERT INTO notifications(employee_id,kind,params,entity,entity_id,created_at) VALUES(?,?,?,?,?,?)`, employee, kind, string(raw), entity, entityID, now)
	return err
}

// startChain builds the chain of a request just made or changed and tells the first
// approvers. A chain with no step at all (the CEO asking for a few days) approves the
// request at once.
func (s *Server) startChain(q *req, db DB, id int64, e *leaveEmployee, c *leaveCheck, in leaveInput, now string) error {
	plan := buildChain(db, e, c.policy, c.AmountC, in.StartDate, s.today())
	if len(plan) == 0 {
		l := &leaveRequest{EmployeeID: e.ID, Type: in.Type, StartDate: in.StartDate, EndDate: in.EndDate, HalfStart: in.HalfStart, HalfEnd: in.HalfEnd, GradePercent: c.GradePercent}
		if _, err := db.Exec(`UPDATE leave_requests SET status='approved',decided_at=?,updated_at=? WHERE id=?`, now, now, id); err != nil {
			return err
		}
		return approveNow(db, id, l, q.user.EmployeeID, now)
	}
	first, err := insertChain(db, id, plan, s.today())
	if err != nil {
		return err
	}
	for _, a := range first {
		if err := notify(db, a, "leave.waiting", map[string]any{"type": in.Type, "startDate": in.StartDate, "endDate": in.EndDate, "by": e.Name}, "leave", id, now); err != nil {
			return err
		}
	}
	return nil
}

// approveNow gives a request its days and its ledger row: the last step of its chain
// was approved, or it has no chain at all.
func approveNow(db DB, id int64, l *leaveRequest, by int64, now string) error {
	e, err := loadLeaveEmployee(db, l.EmployeeID)
	if err != nil {
		return err
	}
	days, _, err := workingDays(db, e, l.StartDate, l.EndDate, l.HalfStart, l.HalfEnd)
	if err != nil {
		return err
	}
	days = graded(days, l.GradePercent)
	if err := insertLeaveDays(db, id, e, l.Type, days); err != nil {
		return err
	}
	return postTaken(db, id, e.ID, l.Type, days, by, now)
}
