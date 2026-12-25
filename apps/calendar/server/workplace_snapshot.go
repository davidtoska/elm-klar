package main

import (
	"database/sql"
	"encoding/json"
	"strings"
	"time"
)

// Moved out of workplace.go without change: the page snapshot and the employee search.

const workPageSize = 25

func (a *application) workSnapshot(tx *sql.Tx, q *request, me workEmployee) (object, error) {
	page, err := workPage(q)
	if err != nil {
		return nil, err
	}
	v := q.r.URL.Query()
	where := "1=1"
	args := []any{}
	if search := strings.TrimSpace(v.Get("q")); search != "" {
		where += ` AND (title LIKE ? ESCAPE '\' OR id LIKE ? ESCAPE '\')`
		needle := "%" + escapeLike(search) + "%"
		args = append(args, needle, needle)
	}
	for _, key := range []string{"status", "project", "assignee", "priority"} {
		if value := v.Get(key); value != "" {
			where += " AND " + key + "=?"
			args = append(args, value)
		}
	}
	if v.Get("mine") == "true" {
		where += " AND assignee=?"
		args = append(args, me.Email)
	}
	if v.Get("overdue") == "true" {
		where += " AND due<? AND status NOT IN ('done','rejected')"
		args = append(args, time.Now().In(location("Europe/Oslo")).Format("2006-01-02"))
	}
	var total int
	if err = tx.QueryRow("SELECT COUNT(*) FROM work_tasks WHERE "+where, args...).Scan(&total); err != nil {
		return nil, err
	}
	sortColumn := v.Get("sort")
	if !map[string]bool{"title": true, "assignee": true, "project": true, "due": true, "status": true, "priority": true}[sortColumn] {
		sortColumn = "due"
	}
	direction := "ASC"
	if v.Get("direction") == "desc" {
		direction = "DESC"
	}
	rows, err := tx.Query("SELECT record FROM work_tasks WHERE "+where+" ORDER BY "+sortColumn+" "+direction+",id LIMIT ? OFFSET ?", append(args, workPageSize, page*workPageSize)...)
	if err != nil {
		return nil, err
	}
	listed := []*workTask{}
	for rows.Next() {
		var raw string
		var task workTask
		if err = rows.Scan(&raw); err != nil {
			rows.Close()
			return nil, err
		}
		if err = json.Unmarshal([]byte(raw), &task); err != nil {
			rows.Close()
			return nil, err
		}
		listed = append(listed, &task)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	tasks := []taskView{}
	for _, task := range listed {
		view, err := viewTask(tx, q.u, task)
		if err != nil {
			return nil, err
		}
		tasks = append(tasks, view)
	}
	opened, err := openedTask(tx, q.u, v.Get("open"))
	if err != nil {
		return nil, err
	}
	employees, employeeTotal, err := searchWorkEmployees(tx, v.Get("people"), page)
	if err != nil {
		return nil, err
	}
	stats := object{}
	for key, query := range map[string]string{"employees": "SELECT COUNT(*) FROM work_employees", "tasks": "SELECT COUNT(*) FROM work_tasks", "review": "SELECT COUNT(*) FROM work_tasks WHERE status='review'", "done": "SELECT COUNT(*) FROM work_tasks WHERE status='done'", "mine": "SELECT COUNT(*) FROM work_tasks WHERE assignee=? AND status NOT IN ('done','rejected')"} {
		var n int
		var e error
		if key == "mine" {
			e = tx.QueryRow(query, me.Email).Scan(&n)
		} else {
			e = tx.QueryRow(query).Scan(&n)
		}
		if e != nil {
			return nil, e
		}
		stats[key] = n
	}
	projects := []object{}
	rows, err = tx.Query("SELECT project,COUNT(*),SUM(status='done'),SUM(status='review') FROM work_tasks GROUP BY project ORDER BY project")
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var name string
		var total, done, review int
		if err = rows.Scan(&name, &total, &done, &review); err != nil {
			rows.Close()
			return nil, err
		}
		projects = append(projects, object{"name": name, "total": total, "done": done, "review": review})
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	audit := []workAudit{}
	rows, err = tx.Query("SELECT actor,action,task_id,at FROM work_audit ORDER BY id DESC LIMIT 50")
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var e workAudit
		if err = rows.Scan(&e.Actor, &e.Action, &e.TaskID, &e.At); err != nil {
			rows.Close()
			return nil, err
		}
		e.Action = legacyText(langOf(q.r), e.Action)
		audit = append(audit, e)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	calendars := []object{}
	// Only the few calendars, never their events, are needed for the schedule picker.
	rows, err = tx.Query("SELECT record FROM calendars ORDER BY id")
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var raw string
		var c calendar
		if err = rows.Scan(&raw); err != nil {
			rows.Close()
			return nil, err
		}
		if err = json.Unmarshal([]byte(raw), &c); err != nil {
			rows.Close()
			return nil, err
		}
		if roleRank[roleOf(&c, q.u)] >= 3 {
			calendars = append(calendars, object{"id": c.ID, "name": c.Summary})
		}
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	return object{"me": me.Email, "role": me.Role, "employees": employees, "employeeTotal": employeeTotal, "tasks": tasks, "opened": opened, "total": total, "page": page, "stats": stats, "projects": projects, "audit": audit, "calendars": calendars}, nil
}

// openedTask is the task the person has open, whatever the filters of the list say: one that is
// started under the filter "To do" is still being worked on. An unknown id is no task.
func openedTask(tx *sql.Tx, u *user, id string) (*taskView, error) {
	if id == "" {
		return nil, nil
	}
	var raw string
	err := tx.QueryRow("SELECT record FROM work_tasks WHERE id=?", id).Scan(&raw)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var task workTask
	if err = json.Unmarshal([]byte(raw), &task); err != nil {
		return nil, err
	}
	view, err := viewTask(tx, u, &task)
	return &view, err
}

func escapeLike(s string) string {
	return strings.NewReplacer("\\", "\\\\", "%", "\\%", "_", "\\_").Replace(s)
}
func searchWorkEmployees(tx *sql.Tx, search string, page int) ([]workEmployee, int, error) {
	needle := "%" + escapeLike(strings.TrimSpace(search)) + "%"
	where := ` WHERE (name LIKE ? ESCAPE '\' OR email LIKE ? ESCAPE '\' OR department LIKE ? ESCAPE '\')`
	var total int
	if err := tx.QueryRow("SELECT COUNT(*) FROM work_employees"+where, needle, needle, needle).Scan(&total); err != nil {
		return nil, 0, err
	}
	rows, err := tx.Query("SELECT email,name,role,department FROM work_employees"+where+" ORDER BY name,email LIMIT ? OFFSET ?", needle, needle, needle, workPageSize, page*workPageSize)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()
	people := []workEmployee{}
	for rows.Next() {
		var e workEmployee
		if err = rows.Scan(&e.Email, &e.Name, &e.Role, &e.Department); err != nil {
			return nil, 0, err
		}
		people = append(people, e)
	}
	return people, total, rows.Err()
}
