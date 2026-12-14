package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

func (s *Server) routesPeople() {
	s.get("/api/employees", "directory.view", s.listEmployees)
	s.get("/api/employee-options", "directory.view", s.employeeOptions)
	s.get("/api/employees/{id}", "directory.view", s.getEmployee)
	s.get("/api/employees/{id}/history", "directory.view", s.employeeHistory)
	s.get("/api/employees/{id}/onboarding", "onboarding.view", s.employeeOnboarding)
	s.post("/api/employees", "employees.create", s.createEmployee)
	s.put("/api/employees/{id}", "profile.edit", s.updateEmployee)

	s.get("/api/departments", "directory.view", s.listDepartments)
	s.get("/api/departments/{id}", "directory.view", s.getDepartment)
	s.post("/api/departments", "departments.edit", s.createDepartment)
	s.put("/api/departments/{id}", "departments.edit", s.updateDepartment)
	s.del("/api/departments/{id}", "departments.edit", s.deleteDepartment)

	s.get("/api/leave-requests", "leave.view", s.listLeave)
	s.get("/api/leave-requests/{id}", "leave.view", s.getLeave)
	s.post("/api/leave-requests", "leave.request", s.createLeave)
	s.post("/api/leave-requests/{id}/decision", "leave.approve", s.decideLeave)
	s.del("/api/leave-requests/{id}", "leave.request", s.cancelLeave)
	s.get("/api/leave-balance", "leave.view", s.leaveBalance)
	s.get("/api/leave-calendar", "calendar.view", s.leaveCalendar)

	s.get("/api/reviews", "reviews.view", s.listReviews)
	s.post("/api/reviews", "reviews.write", s.createReview)
	s.put("/api/reviews/{id}", "reviews.write", s.updateReview)
	s.post("/api/reviews/{id}/submit", "reviews.write", s.submitReview)

	s.get("/api/onboarding", "onboarding.view", s.onboardingSummary)
	s.put("/api/onboarding-tasks/{id}", "onboarding.view", s.setTask)

	s.get("/api/audit", "audit.view", s.listAudit)
	s.get("/api/dashboard", "dashboard.view", s.dashboard)
	s.get("/api/search", "directory.view", s.search)
}

// ---- onboarding ----

type onboardingTask struct {
	ID      int64  `json:"id"`
	Title   string `json:"title"`
	DueDate string `json:"dueDate"`
	Done    bool   `json:"done"`
	DoneAt  string `json:"doneAt"`
}

func (s *Server) employeeOnboarding(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	if !accessFor(q.user, e).SeesPersonal {
		return nil, forbidden()
	}
	rows, err := db.Query(`SELECT id,title,due_date,done,done_at FROM onboarding_tasks WHERE employee_id=? ORDER BY id`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	tasks := []onboardingTask{}
	for rows.Next() {
		var t onboardingTask
		var done int
		if err := rows.Scan(&t.ID, &t.Title, &t.DueDate, &done, &t.DoneAt); err != nil {
			return nil, err
		}
		t.Done = done == 1
		tasks = append(tasks, t)
	}
	return map[string]any{"items": tasks, "total": len(tasks)}, rows.Err()
}

type onboardingRow struct {
	EmployeeID   int64  `json:"employeeId"`
	EmployeeName string `json:"employeeName"`
	Department   string `json:"department"`
	HireDate     string `json:"hireDate"`
	Total        int    `json:"total"`
	Done         int    `json:"done"`
	NextDue      string `json:"nextDue"`
}

var onboardingSorts = listSpec{
	sorts: map[string]string{
		"hireDate": "e.hire_date", "employee": "e.last_name COLLATE NOCASE, e.first_name COLLATE NOCASE",
		"progress": "CAST(SUM(t.done) AS REAL)/COUNT(t.id)", "nextDue": "MIN(CASE WHEN t.done=0 THEN t.due_date END)",
	},
	defaultSort: "hireDate", defaultDir: "desc",
}

// onboardingSummary lists employees with an onboarding checklist, one row each.
func (s *Server) onboardingSummary(q *req, db DB) (any, error) {
	var f filter
	switch q.user.Role {
	case roleEmployee:
		f.add(`e.id=?`, q.user.EmployeeID)
	case roleManager:
		f.add(`(e.manager_id=? OR e.id=?)`, q.user.EmployeeID, q.user.EmployeeID)
	}
	if q.param("open") == "true" {
		f.add(`EXISTS (SELECT 1 FROM onboarding_tasks o WHERE o.employee_id=e.id AND o.done=0)`)
	}
	order, pageNo, size, offset, err := q.paging(onboardingSorts)
	if err != nil {
		return nil, err
	}
	base := ` FROM employees e JOIN departments d ON d.id=e.department_id JOIN onboarding_tasks t ON t.employee_id=e.id` + f.where()
	total := count(db, `SELECT COUNT(DISTINCT e.id)`+base, f.args...)
	rows, err := db.Query(`SELECT e.id,e.first_name||' '||e.last_name,d.name,e.hire_date,COUNT(t.id),SUM(t.done),COALESCE(MIN(CASE WHEN t.done=0 THEN t.due_date END),'')`+
		base+` GROUP BY e.id ORDER BY `+strings.Replace(order, ", 1 ", ", e.id ", 1), f.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	all := []onboardingRow{}
	for rows.Next() {
		var r onboardingRow
		if err := rows.Scan(&r.EmployeeID, &r.EmployeeName, &r.Department, &r.HireDate, &r.Total, &r.Done, &r.NextDue); err != nil {
			return nil, err
		}
		all = append(all, r)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	end := offset + size
	if offset > len(all) {
		offset = len(all)
	}
	if end > len(all) {
		end = len(all)
	}
	return page{all[offset:end], total, pageNo, size}, nil
}

type taskInput struct {
	Done bool `json:"done"`
}

func (s *Server) setTask(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in taskInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	var employee int64
	var manager sql.NullInt64
	var title string
	err = db.QueryRow(`SELECT t.employee_id,e.manager_id,t.title FROM onboarding_tasks t JOIN employees e ON e.id=t.employee_id WHERE t.id=?`, id).Scan(&employee, &manager, &title)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, notFound("The task")
	}
	if err != nil {
		return nil, err
	}
	if q.user.Role != roleHR && employee != q.user.EmployeeID && manager.Int64 != q.user.EmployeeID {
		return nil, forbidden()
	}
	doneAt := ""
	if in.Done {
		doneAt = s.stamp()
	}
	if _, err := db.Exec(`UPDATE onboarding_tasks SET done=?,done_at=? WHERE id=?`, boolInt(in.Done), doneAt, id); err != nil {
		return nil, err
	}
	state := "Completed"
	if !in.Done {
		state = "Reopened"
	}
	if err := q.audit(db, "update", "onboarding", id, fmt.Sprintf("%s the task \"%s\" of employee %d", state, title, employee)); err != nil {
		return nil, err
	}
	return onboardingTask{ID: id, Title: title, Done: in.Done, DoneAt: doneAt}, nil
}

func boolInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

// ---- audit log ----

type auditEntry struct {
	ID       int64  `json:"id"`
	At       string `json:"at"`
	ActorID  int64  `json:"actorId"`
	Actor    string `json:"actor"`
	Action   string `json:"action"`
	Entity   string `json:"entity"`
	EntityID int64  `json:"entityId"`
	Summary  string `json:"summary"`
}

var auditSorts = listSpec{
	sorts:       map[string]string{"id": "a.id", "at": "a.at", "actor": "a.actor_name COLLATE NOCASE", "entity": "a.entity", "action": "a.action"},
	defaultSort: "id", defaultDir: "desc",
}

func (s *Server) listAudit(q *req, db DB) (any, error) {
	var f filter
	if v := q.param("entity"); v != "" {
		f.add(`a.entity=?`, v)
	}
	if v := q.param("action"); v != "" {
		f.add(`a.action=?`, v)
	}
	if v := q.intParam("actor", 0); v != 0 {
		f.add(`a.actor_id=?`, v)
	}
	if v := q.intParam("entityId", 0); v != 0 {
		f.add(`a.entity_id=?`, v)
	}
	if v := q.param("from"); v != "" {
		f.add(`a.at>=?`, v)
	}
	if v := q.param("to"); v != "" {
		f.add(`a.at<=?`, v+"~")
	}
	if t := q.param("q"); t != "" {
		p := likePattern(t)
		f.add(`(lower(a.summary) LIKE ? ESCAPE '\' OR lower(a.actor_name) LIKE ? ESCAPE '\')`, p, p)
	}
	order, pageNo, size, offset, err := q.paging(auditSorts)
	if err != nil {
		return nil, err
	}
	total := count(db, `SELECT COUNT(*) FROM audit a`+f.where(), f.args...)
	rows, err := db.Query(`SELECT a.id,a.at,a.actor_id,a.actor_name,a.action,a.entity,a.entity_id,a.summary FROM audit a`+f.where()+` ORDER BY `+order+` LIMIT ? OFFSET ?`,
		append(append([]any{}, f.args...), size, offset)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []auditEntry{}
	for rows.Next() {
		var a auditEntry
		if err := rows.Scan(&a.ID, &a.At, &a.ActorID, &a.Actor, &a.Action, &a.Entity, &a.EntityID, &a.Summary); err != nil {
			return nil, err
		}
		items = append(items, a)
	}
	return page{items, total, pageNo, size}, rows.Err()
}

// ---- dashboard ----

type labelled struct {
	Label string `json:"label"`
	Value int    `json:"value"`
}

func queryLabelled(db DB, query string, args ...any) ([]labelled, error) {
	rows, err := db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []labelled{}
	for rows.Next() {
		var l labelled
		if err := rows.Scan(&l.Label, &l.Value); err != nil {
			return nil, err
		}
		out = append(out, l)
	}
	return out, rows.Err()
}

// dashboard answers the numbers for managers (their team) and HR (the company).
func (s *Server) dashboard(q *req, db DB) (any, error) {
	scope, args := ``, []any{}
	if q.user.Role == roleManager {
		scope, args = ` AND e.manager_id=?`, []any{q.user.EmployeeID}
	}
	today := s.today()
	headcount := count(db, `SELECT COUNT(*) FROM employees e WHERE e.status<>'terminated'`+scope, args...)
	onLeave := count(db, `SELECT COUNT(DISTINCT l.employee_id) FROM leave_days l JOIN employees e ON e.id=l.employee_id WHERE l.day=?`+scope, append([]any{today}, args...)...)
	pendingScope, pendingArgs := ``, []any{}
	if q.user.Role == roleManager {
		pendingScope, pendingArgs = ` AND e.manager_id=?`, []any{q.user.EmployeeID}
	}
	pending := count(db, `SELECT COUNT(*) FROM leave_requests r JOIN employees e ON e.id=r.employee_id WHERE r.status='pending'`+pendingScope, pendingArgs...)
	openReviews := count(db, `SELECT COUNT(*) FROM reviews v JOIN employees e ON e.id=v.employee_id WHERE v.status='draft'`+scope, args...)
	onboarding := count(db, `SELECT COUNT(DISTINCT t.employee_id) FROM onboarding_tasks t JOIN employees e ON e.id=t.employee_id WHERE t.done=0`+scope, args...)
	byDepartment, err := queryLabelled(db, `SELECT d.name,COUNT(*) FROM employees e JOIN departments d ON d.id=e.department_id WHERE e.status<>'terminated'`+scope+` GROUP BY d.id ORDER BY 2 DESC LIMIT 12`, args...)
	if err != nil {
		return nil, err
	}
	// Hires per month for the last 12 months, zero-filled.
	first := s.now().UTC().AddDate(0, -11, 0).Format("2006-01")
	hired, err := queryLabelled(db, `SELECT substr(e.hire_date,1,7),COUNT(*) FROM employees e WHERE substr(e.hire_date,1,7)>=?`+scope+` GROUP BY 1`, append([]any{first}, args...)...)
	if err != nil {
		return nil, err
	}
	byMonth := map[string]int{}
	for _, h := range hired {
		byMonth[h.Label] = h.Value
	}
	hires := []labelled{}
	for i := 11; i >= 0; i-- {
		m := time.Date(s.now().Year(), s.now().Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, -i, 0).Format("2006-01")
		hires = append(hires, labelled{m, byMonth[m]})
	}
	leaveByKind, err := queryLabelled(db, `SELECT r.kind,COALESCE(SUM(r.days),0) FROM leave_requests r JOIN employees e ON e.id=r.employee_id WHERE r.status='approved' AND r.start_date>=?`+scope+` GROUP BY r.kind ORDER BY 2 DESC`,
		append([]any{s.now().Format("2006") + "-01-01"}, args...)...)
	if err != nil {
		return nil, err
	}
	return map[string]any{
		"scope": map[bool]string{true: "company", false: "team"}[q.user.Role == roleHR], "today": today,
		"headcount": headcount, "onLeaveToday": onLeave, "pendingLeave": pending, "openReviews": openReviews, "onboarding": onboarding,
		"headcountByDepartment": byDepartment, "hiresPerMonth": hires, "leaveDaysByKind": leaveByKind,
	}, nil
}

// ---- search ----

func (s *Server) search(q *req, db DB) (any, error) {
	t := q.param("q")
	if t == "" {
		return map[string]any{"employees": []listedEmployee{}, "departments": []department{}}, nil
	}
	p := likePattern(t)
	rows, err := db.Query(employeeSelect+` WHERE e.status<>'terminated' AND (lower(e.first_name||' '||e.last_name) LIKE ? ESCAPE '\' OR lower(e.number) LIKE ? ESCAPE '\' OR lower(e.email) LIKE ? ESCAPE '\')
		ORDER BY e.last_name COLLATE NOCASE,e.first_name COLLATE NOCASE LIMIT 8`, p, p, p)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	emps := []listedEmployee{}
	for rows.Next() {
		var e employeeRecord
		if err := e.scan(rows); err != nil {
			return nil, err
		}
		emps = append(emps, e.listed())
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	deps, err := loadDepartments(db, ` WHERE lower(d.name) LIKE ? ESCAPE '\'`, p)
	if err != nil {
		return nil, err
	}
	if len(deps) > 5 {
		deps = deps[:5]
	}
	return map[string]any{"employees": emps, "departments": deps}, nil
}
