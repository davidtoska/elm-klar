package main

import (
	"database/sql"
	"errors"
	"fmt"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// ---- onboarding ----

type onboardingTask struct {
	ID      int64  `json:"id"`
	Title   string `json:"title"`
	DueDate string `json:"dueDate"`
	Done    bool   `json:"done"`
	DoneAt  Moment `json:"doneAt"`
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
	if s.groupsFor(db, q.user, e).Personal == accNone {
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

// onboardingFrom is one row per employee with a checklist; the list filters and sorts it.
const onboardingFrom = `(SELECT e.id AS id, e.first_name AS first_name, e.last_name AS last_name, d.name AS department, e.hire_date AS hire_date,
	e.manager_id AS manager_id, COUNT(t.id) AS total, SUM(t.done) AS done, MIN(CASE WHEN t.done=0 THEN t.due_date END) AS next_due
	FROM employees e JOIN departments d ON d.id=e.department_id JOIN onboarding_tasks t ON t.employee_id=e.id GROUP BY e.id) o`

// onboardingSummary lists employees with an onboarding checklist, one row each.
func (s *Server) onboardingSummary(q *req, db DB) (any, error) {
	l := klar.List{
		Columns: `o.id,o.first_name||' '||o.last_name,o.department,o.hire_date,o.total,o.done,COALESCE(o.next_due,'')`,
		From:    onboardingFrom,
		Sorts: map[string]string{
			"hireDate": "o.hire_date", "employee": `(o.last_name||char(1)||o.first_name) COLLATE NOCASE`,
			"progress": "CAST(o.done AS REAL)/o.total", "nextDue": "o.next_due",
		},
		Sort: "hireDate", Desc: true, Key: "o.id",
	}
	if !q.user.can("checklists.manage") {
		l.Where(`(o.manager_id=? OR o.id=?)`, q.user.EmployeeID, q.user.EmployeeID)
	}
	if q.param("open") == "true" {
		l.Where(`EXISTS (SELECT 1 FROM onboarding_tasks k WHERE k.employee_id=o.id AND k.done=0)`)
	}
	l.Search(q.param("q"), `o.first_name||' '||o.last_name`)
	return q.Page(&l, func(rows *sql.Rows) (any, error) {
		var r onboardingRow
		err := rows.Scan(&r.EmployeeID, &r.EmployeeName, &r.Department, &r.HireDate, &r.Total, &r.Done, &r.NextDue)
		return r, err
	})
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
	if !q.user.can("checklists.manage") && employee != q.user.EmployeeID && manager.Int64 != q.user.EmployeeID {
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
	return onboardingTask{ID: id, Title: title, Done: in.Done, DoneAt: Moment(doneAt)}, nil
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
	At       Moment `json:"at"`
	ActorID  int64  `json:"actorId"`
	Actor    string `json:"actor"`
	Action   string `json:"action"`
	Entity   string `json:"entity"`
	EntityID int64  `json:"entityId"`
	Summary  string `json:"summary"`
}

// The audit trail is klar's table. Its user_id is the id of a user; the API names the
// person, so the actor is the user's employee (0 for the system's own rows).
func (s *Server) listAudit(q *req, db DB) (any, error) {
	l := klar.List{
		Columns: `a.id,a.at,COALESCE(u.employee_id,0),a.user_name,a.action,a.entity,a.entity_id,a.summary`,
		From:    `klar_audit a LEFT JOIN users u ON u.id=a.user_id`,
		Sorts:   map[string]string{"id": "a.id", "at": "a.at", "actor": "a.user_name COLLATE NOCASE", "entity": "a.entity", "action": "a.action"},
		Sort:    "id", Desc: true, Key: "a.id",
	}
	if v := q.param("entity"); v != "" {
		l.Where(`a.entity=?`, v)
	}
	if v := q.param("action"); v != "" {
		l.Where(`a.action=?`, v)
	}
	if v := q.intParam("actor", 0); v != 0 {
		l.Where(`u.employee_id=?`, v)
	}
	if v := q.intParam("entityId", 0); v != 0 {
		l.Where(`a.entity_id=?`, v)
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
		l.Where(`a.at>=?`, fromDay)
	}
	if toDay != "" {
		l.Where(`a.at<=?`, toDay+"~")
	}
	l.Search(q.param("q"), "a.summary", "a.user_name")
	return q.Page(&l, func(rows *sql.Rows) (any, error) {
		var a auditEntry
		err := rows.Scan(&a.ID, &a.At, &a.ActorID, &a.Actor, &a.Action, &a.Entity, &a.EntityID, &a.Summary)
		return a, err
	})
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
	if !q.user.can("reports.view") {
		scope, args = ` AND e.manager_id=?`, []any{q.user.EmployeeID}
	}
	today := s.today()
	headcount := count(db, `SELECT COUNT(*) FROM employees e WHERE e.status<>'terminated'`+scope, args...)
	onLeave := count(db, `SELECT COUNT(DISTINCT l.employee_id) FROM leave_days l JOIN employees e ON e.id=l.employee_id WHERE l.day=?`+scope, append([]any{today}, args...)...)
	pendingScope, pendingArgs := ``, []any{}
	if !q.user.can("reports.view") {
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
		"scope": map[bool]string{true: "company", false: "team"}[q.user.can("reports.view")], "today": today,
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
