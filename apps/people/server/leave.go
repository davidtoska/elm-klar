package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

var leaveKinds = []string{"annual", "sick", "parental", "unpaid", "study"}

const annualEntitlement = 25

func weekdaysBetween(start, end time.Time) []string {
	days := []string{}
	for d := start; !d.After(end); d = d.AddDate(0, 0, 1) {
		if wd := d.Weekday(); wd != time.Saturday && wd != time.Sunday {
			days = append(days, d.Format("2006-01-02"))
		}
	}
	return days
}

type leaveRequest struct {
	ID              int64  `json:"id"`
	EmployeeID      int64  `json:"employeeId"`
	EmployeeName    string `json:"employeeName"`
	DepartmentName  string `json:"departmentName"`
	Kind            string `json:"kind"`
	StartDate       string `json:"startDate"`
	EndDate         string `json:"endDate"`
	Days            int    `json:"days"`
	Status          string `json:"status"`
	Reason          string `json:"reason"`
	CreatedAt       Moment `json:"createdAt"`
	DecidedByName   string `json:"decidedByName"`
	DecidedAt       Moment `json:"decidedAt"`
	DecisionComment string `json:"decisionComment"`
	CanDecide       bool   `json:"canDecide"`
	CanCancel       bool   `json:"canCancel"`
	managerID       int64
}

const leaveSelect = `SELECT r.id,r.employee_id,e.first_name||' '||e.last_name,d.name,r.kind,r.start_date,r.end_date,r.days,r.status,r.reason,r.created_at,
	COALESCE(b.first_name||' '||b.last_name,''),r.decided_at,r.decision_comment,COALESCE(e.manager_id,0)
	FROM leave_requests r JOIN employees e ON e.id=r.employee_id JOIN departments d ON d.id=e.department_id LEFT JOIN employees b ON b.id=r.decided_by`

func (s *Server) scanLeave(rows interface{ Scan(...any) error }, u *User) (leaveRequest, error) {
	var l leaveRequest
	err := rows.Scan(&l.ID, &l.EmployeeID, &l.EmployeeName, &l.DepartmentName, &l.Kind, &l.StartDate, &l.EndDate, &l.Days, &l.Status, &l.Reason, &l.CreatedAt,
		&l.DecidedByName, &l.DecidedAt, &l.DecisionComment, &l.managerID)
	if err != nil {
		return l, err
	}
	l.CanDecide = l.Status == "pending" && l.EmployeeID != u.EmployeeID && u.can("leave.approve") && (u.can("leave.override") || l.managerID == u.EmployeeID)
	l.CanCancel = (l.Status == "pending" || (l.Status == "approved" && l.EndDate >= s.today())) && (l.EmployeeID == u.EmployeeID || u.can("leave.override"))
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

// canSeeLeave: own, direct reports for a manager, everyone for HR.
func canSeeLeave(u *User, employeeID, managerID int64) bool {
	return u.can("leave.viewAll") || employeeID == u.EmployeeID || (u.can("leave.viewTeam") && managerID == u.EmployeeID)
}

var leaveSorts = listSpec{
	sorts: map[string]string{
		"startDate": "r.start_date", "created": "r.created_at", "days": "r.days", "status": "r.status", "kind": "r.kind",
		"employee": "e.last_name COLLATE NOCASE, e.first_name COLLATE NOCASE",
	},
	defaultSort: "startDate", defaultDir: "desc",
}

func (s *Server) listLeave(q *req, db DB) (any, error) {
	var f filter
	switch scope := q.param("scope"); scope {
	case "", "mine":
		f.add(`r.employee_id=?`, q.user.EmployeeID)
	case "team":
		if !q.user.can("leave.viewTeam") && !q.user.can("leave.viewAll") {
			return nil, forbidden()
		}
		f.add(`e.manager_id=?`, q.user.EmployeeID)
	case "all":
		if !q.user.can("leave.viewAll") {
			return nil, forbidden()
		}
	default:
		return nil, fieldErrors(map[string]string{"scope": "scope must be mine, team or all"})
	}
	if v := q.param("status"); v != "" {
		if !oneOf(v, []string{"pending", "approved", "rejected", "cancelled"}) {
			return nil, fieldErrors(map[string]string{"status": "Unknown status " + v})
		}
		f.add(`r.status=?`, v)
	}
	if v := q.param("kind"); v != "" {
		if !oneOf(v, leaveKinds) {
			return nil, fieldErrors(map[string]string{"kind": "Unknown kind " + v})
		}
		f.add(`r.kind=?`, v)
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
		f.add(`r.end_date>=?`, fromDay)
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

func (s *Server) getLeave(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	l, err := s.loadLeave(db, id, q.user)
	if err != nil {
		return nil, err
	}
	if !canSeeLeave(q.user, l.EmployeeID, l.managerID) {
		return nil, forbidden()
	}
	return l, nil
}

func (s *Server) leaveBalance(q *req, db DB) (any, error) {
	year := q.intParam("year", s.now().Year())
	employee := q.user.EmployeeID
	if v := q.intParam("employee", 0); v != 0 && int64(v) != employee {
		var manager sql.NullInt64
		if err := db.QueryRow(`SELECT manager_id FROM employees WHERE id=?`, v).Scan(&manager); err != nil {
			return nil, notFound("The employee")
		}
		if !canSeeLeave(q.user, int64(v), manager.Int64) {
			return nil, forbidden()
		}
		employee = int64(v)
	}
	used, pending := annualUsage(db, employee, year, 0)
	return map[string]int{"year": year, "entitlement": annualEntitlement, "used": used, "pending": pending, "remaining": annualEntitlement - used - pending}, nil
}

// annualUsage counts annual leave days that start in a year; except is a request to leave out.
func annualUsage(db DB, employee int64, year int, except int64) (used, pending int) {
	prefix := fmt.Sprintf("%04d-%%", year)
	used = count(db, `SELECT COALESCE(SUM(days),0) FROM leave_requests WHERE employee_id=? AND kind='annual' AND status='approved' AND start_date LIKE ? AND id<>?`, employee, prefix, except)
	pending = count(db, `SELECT COALESCE(SUM(days),0) FROM leave_requests WHERE employee_id=? AND kind='annual' AND status='pending' AND start_date LIKE ? AND id<>?`, employee, prefix, except)
	return
}

type leaveInput struct {
	EmployeeID int64  `json:"employeeId"`
	Kind       string `json:"kind"`
	StartDate  string `json:"startDate"`
	EndDate    string `json:"endDate"`
	Reason     string `json:"reason"`
}

func (s *Server) createLeave(q *req, db DB) (any, error) {
	var in leaveInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if in.EmployeeID == 0 {
		in.EmployeeID = q.user.EmployeeID
	}
	if in.EmployeeID != q.user.EmployeeID && !q.user.can("leave.override") {
		return nil, forbidden()
	}
	if count(db, `SELECT COUNT(*) FROM employees WHERE id=? AND status<>'terminated'`, in.EmployeeID) == 0 {
		return nil, fieldErrors(map[string]string{"employeeId": "This employee cannot take leave."})
	}
	in.Reason = strings.TrimSpace(in.Reason)
	f := map[string]string{}
	if !oneOf(in.Kind, leaveKinds) {
		f["kind"] = "Choose a kind of leave."
	}
	start, okStart := parseDate(in.StartDate)
	end, okEnd := parseDate(in.EndDate)
	if !okStart {
		f["startDate"] = "Enter the first day as YYYY-MM-DD."
	}
	if !okEnd {
		f["endDate"] = "Enter the last day as YYYY-MM-DD."
	}
	var days []string
	if okStart && okEnd {
		switch {
		case end.Before(start):
			f["endDate"] = "The last day cannot be before the first day."
		case end.Sub(start) > 120*24*time.Hour:
			f["endDate"] = "A request can cover at most 120 days."
		case start.Before(s.now().AddDate(0, 0, -30)):
			f["startDate"] = "Leave cannot start more than 30 days in the past."
		default:
			days = weekdaysBetween(start, end)
			if len(days) == 0 {
				f["endDate"] = "The period has no working days."
			}
		}
	}
	if len([]rune(in.Reason)) > 500 {
		f["reason"] = "The reason can be at most 500 characters."
	}
	if in.Kind == "unpaid" && in.Reason == "" {
		f["reason"] = "Give a reason for unpaid leave."
	}
	if len(f) == 0 {
		if n := count(db, `SELECT COUNT(*) FROM leave_requests WHERE employee_id=? AND status IN ('pending','approved') AND start_date<=? AND end_date>=?`, in.EmployeeID, in.EndDate, in.StartDate); n > 0 {
			f["startDate"] = "These dates overlap another leave request."
		}
	}
	if len(f) == 0 && in.Kind == "annual" {
		if start.Year() != end.Year() {
			f["endDate"] = "Split annual leave that crosses the new year into two requests."
		} else {
			used, pending := annualUsage(db, in.EmployeeID, start.Year(), 0)
			if left := annualEntitlement - used - pending; len(days) > left {
				f["endDate"] = fmt.Sprintf("This needs %d days but only %d annual leave days remain.", len(days), left)
			}
		}
	}
	if len(f) > 0 {
		return nil, fieldErrors(f)
	}
	var id int64
	if err := db.QueryRow(`SELECT COALESCE(MAX(id),0)+1 FROM leave_requests`).Scan(&id); err != nil {
		return nil, err
	}
	if _, err := db.Exec(`INSERT INTO leave_requests(id,employee_id,kind,start_date,end_date,days,status,reason,created_at) VALUES(?,?,?,?,?,?,'pending',?,?)`,
		id, in.EmployeeID, in.Kind, in.StartDate, in.EndDate, len(days), in.Reason, s.stamp()); err != nil {
		return nil, err
	}
	if err := q.audit(db, "create", "leave", id, fmt.Sprintf("Requested %d days of %s leave from %s", len(days), in.Kind, in.StartDate)); err != nil {
		return nil, err
	}
	l, err := s.loadLeave(db, id, q.user)
	if err != nil {
		return nil, err
	}
	return created{l}, nil
}

type decisionInput struct {
	Decision string `json:"decision"`
	Comment  string `json:"comment"`
}

func (s *Server) decideLeave(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in decisionInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	l, err := s.loadLeave(db, id, q.user)
	if err != nil {
		return nil, err
	}
	if l.EmployeeID == q.user.EmployeeID || (!q.user.can("leave.override") && l.managerID != q.user.EmployeeID) {
		return nil, forbidden()
	}
	in.Comment = strings.TrimSpace(in.Comment)
	f := map[string]string{}
	if in.Decision != "approve" && in.Decision != "reject" {
		f["decision"] = "Choose approve or reject."
	}
	if in.Decision == "reject" && in.Comment == "" {
		f["comment"] = "Explain why the request is rejected."
	}
	if len([]rune(in.Comment)) > 500 {
		f["comment"] = "The comment can be at most 500 characters."
	}
	if len(f) > 0 {
		return nil, fieldErrors(f)
	}
	if l.Status != "pending" {
		e := httpErr(409, "conflict", "This request was already "+l.Status+".")
		e.Current = l
		return nil, e
	}
	status := "approved"
	if in.Decision == "reject" {
		status = "rejected"
	}
	if _, err := db.Exec(`UPDATE leave_requests SET status=?,decided_by=?,decided_at=?,decision_comment=? WHERE id=?`, status, q.user.EmployeeID, s.stamp(), in.Comment, id); err != nil {
		return nil, err
	}
	if status == "approved" {
		start, _ := parseDate(l.StartDate)
		end, _ := parseDate(l.EndDate)
		for _, day := range weekdaysBetween(start, end) {
			if _, err := db.Exec(`INSERT INTO leave_days(request_id,employee_id,day) VALUES(?,?,?)`, id, l.EmployeeID, day); err != nil {
				return nil, err
			}
		}
	}
	if err := q.audit(db, in.Decision, "leave", id, fmt.Sprintf("%s the %s leave of %s (%s to %s)", strings.ToUpper(status[:1])+status[1:], l.Kind, l.EmployeeName, l.StartDate, l.EndDate)); err != nil {
		return nil, err
	}
	return s.loadLeave(db, id, q.user)
}

func (s *Server) cancelLeave(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	l, err := s.loadLeave(db, id, q.user)
	if err != nil {
		return nil, err
	}
	if l.EmployeeID != q.user.EmployeeID && !q.user.can("leave.override") {
		return nil, forbidden()
	}
	if !l.CanCancel {
		return nil, httpErr(409, "conflict", "Only pending requests and approved leave that has not ended can be cancelled.")
	}
	if _, err := db.Exec(`UPDATE leave_requests SET status='cancelled' WHERE id=?`, id); err != nil {
		return nil, err
	}
	if _, err := db.Exec(`DELETE FROM leave_days WHERE request_id=?`, id); err != nil {
		return nil, err
	}
	if err := q.audit(db, "cancel", "leave", id, fmt.Sprintf("Cancelled the %s leave of %s (%s to %s)", l.Kind, l.EmployeeName, l.StartDate, l.EndDate)); err != nil {
		return nil, err
	}
	return nil, nil
}

type calendarEntry struct {
	RequestID  int64  `json:"requestId"`
	EmployeeID int64  `json:"employeeId"`
	Name       string `json:"name"`
	Department string `json:"department"`
	Kind       string `json:"kind"`
	Status     string `json:"status"`
	StartDate  string `json:"startDate"`
	EndDate    string `json:"endDate"`
}

// leaveCalendar lists approved and pending leave overlapping a month for the
// manager's team, or for everyone (optionally one department) for HR.
func (s *Server) leaveCalendar(q *req, db DB) (any, error) {
	month := q.param("month")
	if month == "" {
		month = s.now().Format("2006-01")
	}
	first, err := time.Parse("2006-01", month)
	if err != nil {
		return nil, fieldErrors(map[string]string{"month": "month must be YYYY-MM"})
	}
	last := first.AddDate(0, 1, -1)
	var f filter
	f.add(`r.status IN ('pending','approved')`)
	f.add(`r.start_date<=? AND r.end_date>=?`, last.Format("2006-01-02"), first.Format("2006-01-02"))
	if q.user.can("leave.viewAll") {
		if v := q.intParam("department", 0); v != 0 {
			f.add(`e.department_id IN (WITH RECURSIVE t(id) AS (SELECT ? UNION ALL SELECT d2.id FROM departments d2 JOIN t ON d2.parent_id=t.id) SELECT id FROM t)`, v)
		}
	} else {
		f.add(`(e.manager_id=? OR e.id=?)`, q.user.EmployeeID, q.user.EmployeeID)
	}
	rows, err := db.Query(`SELECT r.id,e.id,e.first_name||' '||e.last_name,d.name,r.kind,r.status,r.start_date,r.end_date
		FROM leave_requests r JOIN employees e ON e.id=r.employee_id JOIN departments d ON d.id=e.department_id`+f.where()+` ORDER BY r.start_date,r.id LIMIT 500`, f.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []calendarEntry{}
	for rows.Next() {
		var c calendarEntry
		if err := rows.Scan(&c.RequestID, &c.EmployeeID, &c.Name, &c.Department, &c.Kind, &c.Status, &c.StartDate, &c.EndDate); err != nil {
			return nil, err
		}
		items = append(items, c)
	}
	return map[string]any{"month": month, "items": items, "truncated": len(items) == 500}, rows.Err()
}
