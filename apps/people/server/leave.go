package main

import (
	"database/sql"
	"errors"
	"fmt"
	"regexp"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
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
	Open             bool   `json:"open"`
	GradePercent     int    `json:"gradePercent"`
	RegisteredByName string `json:"registeredByName"`
	CanEdit          bool   `json:"canEdit"`
	CanCancel        bool   `json:"canCancel"`
	CanShorten       bool   `json:"canShorten"`
	managerID        int64
}

const leaveColumns = `r.id,r.employee_id,e.first_name||' '||e.last_name,d.name,r.kind,r.start_date,r.end_date,r.half_start,r.half_end,r.amount_c,r.days,r.status,r.reason,r.needs_certificate,r.version,r.created_at,
	COALESCE(b.first_name||' '||b.last_name,''),r.decided_at,r.decision_comment,COALESCE(e.manager_id,0),r.is_open,r.grade_percent,COALESCE(g.first_name||' '||g.last_name,'')`

const leaveFrom = `leave_requests r ` + leavePerson + ` ` + leaveNames

// leavePerson is the join the filters and the sort by person need, leaveNames the ones that only
// give a row its names.
const (
	leavePerson = `JOIN employees e ON e.id=r.employee_id`
	leaveNames  = `JOIN departments d ON d.id=e.department_id LEFT JOIN employees b ON b.id=r.decided_by LEFT JOIN employees g ON g.id=r.registered_by`
)

const leaveSelect = `SELECT ` + leaveColumns + `
	FROM ` + leaveFrom

func (s *Server) scanLeave(rows interface{ Scan(...any) error }, u *User) (leaveRequest, error) {
	var l leaveRequest
	var hs, he, nc int
	err := rows.Scan(&l.ID, &l.EmployeeID, &l.EmployeeName, &l.DepartmentName, &l.Type, &l.StartDate, &l.EndDate, &hs, &he, &l.AmountC, &l.Days, &l.Status, &l.Reason, &nc, &l.Version, &l.CreatedAt,
		&l.DecidedByName, &l.DecidedAt, &l.DecisionComment, &l.managerID, &l.Open, &l.GradePercent, &l.RegisteredByName)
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

func leaveList() klar.List {
	return klar.List{
		Columns: leaveColumns,
		From:    leaveFrom,
		Sorts: map[string]string{
			"start": "r.start_date", "created": "r.created_at", "days": "r.amount_c", "status": "r.status", "type": "r.kind",
			"person": byPerson,
		},
		Sort: "start", Desc: true, Key: "r.id",
	}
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

// leaveFilter is the list of leave requests the person may see, narrowed by the filters of
// the query string (scope, status, type, waitingFor, certificate, department, from, to, q).
// The list and the bulk decision over all matching rows read the same one.
func (s *Server) leaveFilter(q *req, db DB) (klar.List, error) {
	l := leaveList()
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
		l.Where(`r.employee_id=?`, q.user.EmployeeID)
	case "team":
		if !q.user.can("leave.viewTeam") && !q.user.can("leave.viewAll") {
			return l, forbidden()
		}
		l.Where(`(e.manager_id=? OR e.id=?)`, q.user.EmployeeID, q.user.EmployeeID)
	case "all":
		if !q.user.can("leave.viewAll") {
			return l, forbidden()
		}
	default:
		return l, fieldErrors(map[string]string{"scope": q.say("scope must be mine, team or all", "scope må være mine, team eller all")})
	}
	statuses, err := q.multi("status", []string{"pending", "approved", "rejected", "cancelled"})
	if err != nil {
		return l, err
	}
	klar.In(&l, `r.status`, statuses)
	types, err := q.multi("type", typeCodes(db))
	if err != nil {
		return l, err
	}
	klar.In(&l, `r.kind`, types)
	if v := q.param("waitingFor"); v != "" {
		if v != "me" {
			return l, fieldErrors(map[string]string{"waitingFor": q.say("waitingFor must be me", "waitingFor må være me")})
		}
		l.Where(waitingForMe, q.user.EmployeeID)
	}
	if v := q.param("certificate"); v != "" {
		if v != "missing" {
			return l, fieldErrors(map[string]string{"certificate": q.say("certificate must be missing", "certificate må være missing")})
		}
		l.Where(`r.needs_certificate=1`)
	}
	if v := q.intParam("department", 0); v != 0 {
		l.Where(`e.department_id IN (WITH RECURSIVE t(id) AS (SELECT ? UNION ALL SELECT d2.id FROM departments d2 JOIN t ON d2.parent_id=t.id) SELECT id FROM t)`, v)
	}
	fromDay, err := q.dateParam("from")
	if err != nil {
		return l, err
	}
	toDay, err := q.dateParam("to")
	if err != nil {
		return l, err
	}
	if fromDay != "" {
		l.Where(`r.start_date>=?`, fromDay)
	}
	if toDay != "" {
		l.Where(`r.start_date<=?`, toDay)
	}
	l.Search(q.param("q"), `e.first_name||' '||e.last_name`)
	return l, nil
}

func (s *Server) listLeave(q *req, db DB) (any, error) {
	l, err := s.leaveFilter(q, db)
	if err != nil {
		return nil, err
	}
	// Only the rows of the page are joined with their names (List.Joins): page 850 skips 21 000
	// rows in the index. The employee is joined to every row when a filter or the sort reads it.
	cond, _, err := q.Filter(&l)
	if err != nil {
		return nil, err
	}
	if employeeColumn.MatchString(cond) || q.param("sort") == "person" {
		l.From, l.Joins = "leave_requests r "+leavePerson, leaveNames
	} else {
		l.From, l.Joins = "leave_requests r", leavePerson+" "+leaveNames
	}
	page, err := q.Page(&l, func(rows *sql.Rows) (any, error) { return s.scanLeave(rows, q.user) })
	if err != nil {
		return nil, err
	}
	// A decision on many has many records, so the newest event of all goes back with it (events.go).
	out := leavePage{Page: page}
	return out, db.QueryRow(`SELECT COALESCE(MAX(id),0) FROM klar_audit`).Scan(&out.Event)
}

type leavePage struct {
	*klar.Page
	Event int64 `json:"event"`
}

// employeeColumn finds a column of the employees table in the conditions of the list.
var employeeColumn = regexp.MustCompile(`\be\.`)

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
	return s.leaveDetail(q, db, id)
}

// leaveDetail is the answer of the request page: the request, its steps with their
// approvers, the comments and the trail, and what the viewer may do now.
func (s *Server) leaveDetail(q *req, db DB, id int64) (any, error) {
	l, err := s.loadLeave(db, id, q.user)
	if err != nil {
		return nil, err
	}
	if !canSeeLeaveOf(db, q.user, l.EmployeeID) && !isApprover(db, id, q.user.EmployeeID) && !q.user.can("leave.override") {
		return nil, notFound("The leave request")
	}
	steps, err := loadSteps(db, id)
	if err != nil {
		return nil, err
	}
	flow, cur := flowStatus(steps)
	canDecide := false
	if l.Status == "pending" && cur >= 0 && l.EmployeeID != q.user.EmployeeID {
		canDecide = myPendingSeat(&steps[cur], q.user.EmployeeID) != nil || q.user.can("leave.override")
	}
	comments, err := loadComments(db, id)
	if err != nil {
		return nil, err
	}
	question := l.Status == "pending" && len(comments) > 0 && comments[len(comments)-1].AuthorID != l.EmployeeID
	trail := []trailRow{}
	rows, err := db.Query(`SELECT at,user_name,action,summary FROM klar_audit WHERE entity='leave' AND entity_id=? ORDER BY id DESC LIMIT 100`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var t trailRow
		if err := rows.Scan(&t.At, &t.UserName, &t.Action, &t.Summary); err != nil {
			return nil, err
		}
		t.Summary = q.trailText(t.Summary)
		trail = append(trail, t)
	}
	rows.Close()
	certificate, err := s.certificateState(q, db, l)
	if err != nil {
		return nil, err
	}
	spell, err := s.spellOf(q, db, l)
	if err != nil {
		return nil, err
	}
	if l.Status == "cancelled" {
		flow = "cancelled" // whoever had not answered will not be asked any more
	}
	event, err := newestEvent(db, "leave", id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"request": l, "event": event, "spell": spell, "certificate": certificate, "steps": steps, "flow": flow, "comments": comments, "trail": trail,
		"canDecide": canDecide, "canComment": mayComment(db, q.user, l), "canRevoke": canRevoke(steps, q.user.EmployeeID, l, s.today()), "questionAsked": question}, rows.Err()
}

// actingFor resolves who a request is made for: oneself, a direct report whose sick or
// care leave their manager registers, or anyone with leave.override.
func (q *req) actingFor(db DB, id int64, typ string) (*leaveEmployee, error) {
	if id == 0 || id == q.user.EmployeeID {
		return loadLeaveEmployee(db, q.user.EmployeeID)
	}
	e, err := loadLeaveEmployee(db, id)
	if q.user.can("leave.override") {
		return e, err
	}
	if err != nil || !mayRegisterFor(q, e, typ) {
		return nil, forbidden()
	}
	return e, nil
}

// leavePreview answers the facts of a request before it is sent. A rule that
// refuses it comes back in fields with status 200, so the form can show it live.
func (s *Server) leavePreview(q *req, db DB) (any, error) {
	e, err := q.actingFor(db, int64(q.intParam("employeeId", 0)), q.param("type"))
	if err != nil {
		return nil, err
	}
	in := leaveInput{EmployeeID: e.ID, Type: q.param("type"), StartDate: q.param("startDate"), EndDate: q.param("endDate"),
		HalfStart: q.param("halfStart") == "true", HalfEnd: q.param("halfEnd") == "true", Reason: q.param("reason"), GradePercent: q.intParam("gradePercent", 100)}
	return q.checkLeave(db, e, in, s.today(), int64(q.intParam("requestId", 0)))
}

func (s *Server) createLeave(q *req, db DB) (any, error) {
	var in leaveInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	e, err := q.actingFor(db, in.EmployeeID, in.Type)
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
	in.StartDate, in.EndDate = c.StartDate, c.EndDate
	now := s.stamp()
	res, err := db.Exec(`INSERT INTO leave_requests(employee_id,kind,start_date,end_date,days,status,reason,created_at,half_start,half_end,amount_c,needs_certificate,registered_by,updated_at,is_open,grade_percent) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		e.ID, in.Type, in.StartDate, in.EndDate, c.Days, c.Status, strings.TrimSpace(in.Reason), now, boolInt(in.HalfStart), boolInt(in.HalfEnd), c.AmountC, boolInt(c.NeedsCertificate), nullable(registeredBy(q, e)), now, boolInt(c.Open), c.GradePercent)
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
	} else if err := s.startChain(q, db, id, e, c, in, now); err != nil {
		return nil, err
	}
	if err := q.audit(db, "create", "leave", id, fmt.Sprintf("%s %s days of %s leave for %s from %s", verb, fmtDays(c.AmountC), in.Type, e.Name, in.StartDate)); err != nil {
		return nil, err
	}
	if e.ID != q.user.EmployeeID && c.Status == "approved" {
		if err := notify(db, e.ID, "leave.registered", map[string]any{"type": in.Type, "startDate": in.StartDate, "by": q.user.Name}, "leave", id, now); err != nil {
			return nil, err
		}
	}
	if in.Type == "sick" { // one registered weeks late may already be past a follow-up day
		if err := makeFollowUps(db, s.today(), now); err != nil {
			return nil, err
		}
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
	if _, err := db.Exec(`UPDATE leave_requests SET kind=?,start_date=?,end_date=?,days=?,reason=?,half_start=?,half_end=?,amount_c=?,needs_certificate=?,grade_percent=?,version=version+1,updated_at=? WHERE id=?`,
		in.Type, in.StartDate, in.EndDate, c.Days, strings.TrimSpace(in.Reason), boolInt(in.HalfStart), boolInt(in.HalfEnd), c.AmountC, boolInt(c.NeedsCertificate && !hasCertificate(db, id)), c.GradePercent, s.stamp(), id); err != nil {
		return nil, err
	}
	// Editing resets the approvals: the chain is built again for the new dates.
	if err := clearChain(db, id); err != nil {
		return nil, err
	}
	if err := s.startChain(q, db, id, e, c, in, s.stamp()); err != nil {
		return nil, err
	}
	if err := q.audit(db, "update", "leave", id, fmt.Sprintf("Changed the leave of %s to %s to %s", e.Name, in.StartDate, in.EndDate)); err != nil {
		return nil, err
	}
	return s.loadLeave(db, id, q.user)
}
