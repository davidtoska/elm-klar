package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
)

// (list, detail, create, edit, cancel and shorten) and the holidays. Decisions,
// the approval chain and the calendar are S9b.

type leaveRequest struct {
	ID               int64  `json:"id"`
	EmployeeID       int64  `json:"employeeId"`
	EmployeeName     string `json:"employeeName"`
	DepartmentName   string `json:"departmentName"`
	Type             string `json:"type"`
	StartDate        string `json:"startDate"`
	EndDate          string `json:"endDate"`
	HalfStart        bool   `json:"halfStart"`
	HalfEnd          bool   `json:"halfEnd"`
	AmountC          int    `json:"amountC"`
	Days             int    `json:"days"`
	Status           string `json:"status"`
	Reason           string `json:"reason"`
	NeedsCertificate bool   `json:"needsCertificate"`
	Version          int    `json:"version"`
	CreatedAt        Moment `json:"createdAt"`
	DecidedByName    string `json:"decidedByName"`
	DecidedAt        Moment `json:"decidedAt"`
	DecisionComment  string `json:"decisionComment"`
	CanEdit          bool   `json:"canEdit"`
	CanCancel        bool   `json:"canCancel"`
	CanShorten       bool   `json:"canShorten"`
	managerID        int64
}

const leaveSelect = `SELECT r.id,r.employee_id,e.first_name||' '||e.last_name,d.name,r.kind,r.start_date,r.end_date,r.half_start,r.half_end,r.amount_c,r.days,r.status,r.reason,r.needs_certificate,r.version,r.created_at,
	COALESCE(b.first_name||' '||b.last_name,''),r.decided_at,r.decision_comment,COALESCE(e.manager_id,0)
	FROM leave_requests r JOIN employees e ON e.id=r.employee_id JOIN departments d ON d.id=e.department_id LEFT JOIN employees b ON b.id=r.decided_by`

func (s *Server) scanLeave(rows interface{ Scan(...any) error }, u *User) (leaveRequest, error) {
	var l leaveRequest
	var hs, he, nc int
	err := rows.Scan(&l.ID, &l.EmployeeID, &l.EmployeeName, &l.DepartmentName, &l.Type, &l.StartDate, &l.EndDate, &hs, &he, &l.AmountC, &l.Days, &l.Status, &l.Reason, &nc, &l.Version, &l.CreatedAt,
		&l.DecidedByName, &l.DecidedAt, &l.DecisionComment, &l.managerID)
	if err != nil {
		return l, err
	}
	l.HalfStart, l.HalfEnd, l.NeedsCertificate = hs == 1, he == 1, nc == 1
	today := s.today()
	mine := l.EmployeeID == u.EmployeeID || u.can("leave.override")
	started := l.StartDate < today
	l.CanEdit = l.Status == "pending" && mine
	l.CanCancel = mine && (l.Status == "pending" || (l.Status == "approved" && l.EndDate >= today && (!started || u.can("leave.override"))))
	l.CanShorten = l.Status == "approved" && started && l.EndDate >= today && u.can("leave.override")
	return l, nil
}

func (s *Server) loadLeave(db DB, id int64, u *User) (*leaveRequest, error) {
	l, err := s.scanLeave(db.QueryRow(leaveSelect+` WHERE r.id=?`, id), u)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, notFound("The leave request")
	}
	if err != nil {
		return nil, err
	}
	return &l, nil
}

// canSeeLeaveOf says whether the user may see the leave of an employee: their own,
// that of their reports with leave.viewTeam, anyone's with leave.viewAll.
func canSeeLeaveOf(db DB, u *User, employee int64) bool {
	return employee == u.EmployeeID || u.can("leave.viewAll") || (u.can("leave.viewTeam") && reportsTo(db, employee, u.EmployeeID))
}

var leaveSorts = listSpec{
	sorts: map[string]string{
		"start": "r.start_date", "created": "r.created_at", "days": "r.amount_c", "status": "r.status", "type": "r.kind",
		"person": "e.last_name COLLATE NOCASE, e.first_name COLLATE NOCASE",
	},
	defaultSort: "start", defaultDir: "desc",
}

func (q *req) multi(name string, allowed []string) ([]string, error) {
	v := q.param(name)
	if v == "" {
		return nil, nil
	}
	vals := strings.Split(v, ",")
	for _, x := range vals {
		if !oneOf(x, allowed) {
			return nil, fieldErrors(map[string]string{name: q.say("Unknown value "+x, "Ukjent verdi "+x)})
		}
	}
	return vals, nil
}

func (s *Server) listLeave(q *req, db DB) (any, error) {
	var f filter
	scope := q.param("scope")
	if scope == "" {
		scope = "mine"
		switch {
		case q.user.can("leave.viewAll"):
			scope = "all"
		case q.user.can("leave.viewTeam"):
			scope = "team"
		}
	}
	switch scope {
	case "mine":
		f.add(`r.employee_id=?`, q.user.EmployeeID)
	case "team":
		if !q.user.can("leave.viewTeam") && !q.user.can("leave.viewAll") {
			return nil, forbidden()
		}
		f.add(`(e.manager_id=? OR e.id=?)`, q.user.EmployeeID, q.user.EmployeeID)
	case "all":
		if !q.user.can("leave.viewAll") {
			return nil, forbidden()
		}
	default:
		return nil, fieldErrors(map[string]string{"scope": q.say("scope must be mine, team or all", "scope må være mine, team eller all")})
	}
	statuses, err := q.multi("status", []string{"pending", "approved", "rejected", "cancelled"})
	if err != nil {
		return nil, err
	}
	f.in(`r.status`, statuses)
	types, err := q.multi("type", typeCodes(db))
	if err != nil {
		return nil, err
	}
	f.in(`r.kind`, types)
	if v := q.param("waitingFor"); v != "" {
		if v != "me" {
			return nil, fieldErrors(map[string]string{"waitingFor": q.say("waitingFor must be me", "waitingFor må være me")})
		}
		f.add(`r.status='pending' AND EXISTS (SELECT 1 FROM approval_steps s JOIN approval_approvers a ON a.step_id=s.id WHERE s.subject='leave' AND s.subject_id=r.id AND a.employee_id=? AND a.decision='pending')`, q.user.EmployeeID)
	}
	if v := q.param("certificate"); v != "" {
		if v != "missing" {
			return nil, fieldErrors(map[string]string{"certificate": q.say("certificate must be missing", "certificate må være missing")})
		}
		f.add(`r.needs_certificate=1`)
	}
	if v := q.intParam("department", 0); v != 0 {
		f.add(`e.department_id IN (WITH RECURSIVE t(id) AS (SELECT ? UNION ALL SELECT d2.id FROM departments d2 JOIN t ON d2.parent_id=t.id) SELECT id FROM t)`, v)
	}
	fromDay, err := q.dateParam("from")
	if err != nil {
		return nil, err
	}
	toDay, err := q.dateParam("to")
	if err != nil {
		return nil, err
	}
	if fromDay != "" {
		f.add(`r.start_date>=?`, fromDay)
	}
	if toDay != "" {
		f.add(`r.start_date<=?`, toDay)
	}
	if t := q.param("q"); t != "" {
		f.add(`lower(e.first_name||' '||e.last_name) LIKE ? ESCAPE '\'`, likePattern(t))
	}
	order, pageNo, size, offset, err := q.paging(leaveSorts)
	if err != nil {
		return nil, err
	}
	from := leaveSelect[strings.Index(leaveSelect, "FROM"):]
	total := count(db, `SELECT COUNT(*) `+from+f.where(), f.args...)
	rows, err := db.Query(leaveSelect+f.where()+` ORDER BY `+order+` LIMIT ? OFFSET ?`, append(append([]any{}, f.args...), size, offset)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []leaveRequest{}
	for rows.Next() {
		l, err := s.scanLeave(rows, q.user)
		if err != nil {
			return nil, err
		}
		items = append(items, l)
	}
	return page{items, total, pageNo, size}, rows.Err()
}

type trailRow struct {
	At       Moment `json:"at"`
	UserName string `json:"userName"`
	Action   string `json:"action"`
	Summary  string `json:"summary"`
}

func (s *Server) getLeave(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	l, err := s.loadLeave(db, id, q.user)
	if err != nil {
		return nil, err
	}
	if !canSeeLeaveOf(db, q.user, l.EmployeeID) {
		return nil, notFound("The leave request")
	}
	trail := []trailRow{}
	rows, err := db.Query(`SELECT at,user_name,action,summary FROM audit_log WHERE entity='leave' AND entity_id=? ORDER BY id DESC LIMIT 100`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var t trailRow
		if err := rows.Scan(&t.At, &t.UserName, &t.Action, &t.Summary); err != nil {
			return nil, err
		}
		trail = append(trail, t)
	}
	return map[string]any{"request": l, "steps": []any{}, "comments": []any{}, "trail": trail}, rows.Err()
}

func (q *req) actingFor(db DB, id int64) (*leaveEmployee, error) {
	if id == 0 {
		id = q.user.EmployeeID
	}
	if id != q.user.EmployeeID && !q.user.can("leave.override") {
		return nil, forbidden()
	}
	return loadLeaveEmployee(db, id)
}

// leavePreview answers the facts of a request before it is sent. A rule that
// refuses it comes back in fields with status 200, so the form can show it live.
func (s *Server) leavePreview(q *req, db DB) (any, error) {
	e, err := q.actingFor(db, int64(q.intParam("employeeId", 0)))
	if err != nil {
		return nil, err
	}
	in := leaveInput{EmployeeID: e.ID, Type: q.param("type"), StartDate: q.param("startDate"), EndDate: q.param("endDate"),
		HalfStart: q.param("halfStart") == "true", HalfEnd: q.param("halfEnd") == "true", Reason: q.param("reason")}
	return q.checkLeave(db, e, in, s.today(), int64(q.intParam("requestId", 0)))
}

func (s *Server) createLeave(q *req, db DB) (any, error) {
	var in leaveInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	e, err := q.actingFor(db, in.EmployeeID)
	if err != nil {
		return nil, err
	}
	if e.Status == "terminated" {
		return nil, fieldErrors(map[string]string{"employeeId": q.say("This employee cannot take leave.", "Denne ansatte kan ikke ta fravær.")})
	}
	c, err := q.checkLeave(db, e, in, s.today(), 0)
	if err != nil {
		return nil, err
	}
	if len(c.Fields) > 0 {
		return nil, fieldErrors(c.Fields)
	}
	now := s.stamp()
	res, err := db.Exec(`INSERT INTO leave_requests(employee_id,kind,start_date,end_date,days,status,reason,created_at,half_start,half_end,amount_c,needs_certificate,registered_by,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		e.ID, in.Type, in.StartDate, in.EndDate, c.Days, c.Status, strings.TrimSpace(in.Reason), now, boolInt(in.HalfStart), boolInt(in.HalfEnd), c.AmountC, boolInt(c.NeedsCertificate), nullable(registeredBy(q, e)), now)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if c.Status == "approved" { // a type without a chain is registered, not requested
		if err := insertLeaveDays(db, id, e, in.Type, c.WorkingDays); err != nil {
			return nil, err
		}
		if err := postTaken(db, id, e.ID, in.Type, c.WorkingDays, q.user.EmployeeID, now); err != nil {
			return nil, err
		}
	}
	verb := "Requested"
	if c.Status == "approved" {
		verb = "Registered"
	}
	if err := q.audit(db, "create", "leave", id, fmt.Sprintf("%s %s of %s leave for %s from %s", verb, fmtDays(c.AmountC), in.Type, e.Name, in.StartDate)); err != nil {
		return nil, err
	}
	l, err := s.loadLeave(db, id, q.user)
	if err != nil {
		return nil, err
	}
	return created{l}, nil
}

func registeredBy(q *req, e *leaveEmployee) int64 {
	if e.ID != q.user.EmployeeID {
		return q.user.EmployeeID
	}
	return 0
}

func (s *Server) updateLeave(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in leaveInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	l, err := s.loadLeave(db, id, q.user)
	if err != nil {
		return nil, err
	}
	if l.EmployeeID != q.user.EmployeeID && !q.user.can("leave.override") {
		if !canSeeLeaveOf(db, q.user, l.EmployeeID) {
			return nil, notFound("The leave request")
		}
		return nil, forbidden()
	}
	if in.EmployeeID != 0 && in.EmployeeID != l.EmployeeID {
		return nil, fieldErrors(map[string]string{"employeeId": q.say("The person of a request cannot be changed.", "Personen på en søknad kan ikke endres.")})
	}
	if l.Status != "pending" {
		return nil, httpErr(409, "notPending", q.say("Only a pending request can be changed.", "Bare en ventende søknad kan endres."))
	}
	if in.Version != l.Version {
		e := httpErr(409, "conflict", q.say("This request was changed by someone else.", "Denne søknaden er endret av noen andre."))
		e.Current = l
		return nil, e
	}
	e, err := loadLeaveEmployee(db, l.EmployeeID)
	if err != nil {
		return nil, err
	}
	c, err := q.checkLeave(db, e, in, s.today(), id)
	if err != nil {
		return nil, err
	}
	if len(c.Fields) > 0 {
		return nil, fieldErrors(c.Fields)
	}
	if _, err := db.Exec(`UPDATE leave_requests SET kind=?,start_date=?,end_date=?,days=?,reason=?,half_start=?,half_end=?,amount_c=?,needs_certificate=?,version=version+1,updated_at=? WHERE id=?`,
		in.Type, in.StartDate, in.EndDate, c.Days, strings.TrimSpace(in.Reason), boolInt(in.HalfStart), boolInt(in.HalfEnd), c.AmountC, boolInt(c.NeedsCertificate), s.stamp(), id); err != nil {
		return nil, err
	}
	// Editing resets the approvals: the chain is built again by S9b.
	if _, err := db.Exec(`DELETE FROM approval_approvers WHERE step_id IN (SELECT id FROM approval_steps WHERE subject='leave' AND subject_id=?)`, id); err != nil {
		return nil, err
	}
	if _, err := db.Exec(`DELETE FROM approval_steps WHERE subject='leave' AND subject_id=?`, id); err != nil {
		return nil, err
	}
	if err := q.audit(db, "update", "leave", id, fmt.Sprintf("Changed the leave of %s to %s to %s", e.Name, in.StartDate, in.EndDate)); err != nil {
		return nil, err
	}
	return s.loadLeave(db, id, q.user)
}
