package main

import "strings"

// Search (screen 34 and the palette): at most ten rows of each kind, every kind narrowed by
// its own record rules. People and departments are the directory, open to everyone who may
// view it. Leave requests are those of people whose name matches and whose leave the
// signed-in person may see: their own, their reports' with leave.viewTeam, anyone's with
// leave.viewAll. Documents match on the title or the person's name: one's own that are marked
// for the employee, anyone's with documents.manage.

const searchLimit = 10

type searchLeave struct {
	ID           int64  `json:"id"`
	EmployeeID   int64  `json:"employeeId"`
	EmployeeName string `json:"employeeName"`
	Type         string `json:"type"`
	StartDate    string `json:"startDate"`
	EndDate      string `json:"endDate"`
	Status       string `json:"status"`
	Open         bool   `json:"open"`
}

func (s *Server) search(q *req, db DB) (any, error) {
	text := strings.TrimSpace(q.param("q"))
	out := map[string]any{"q": text, "people": []listedEmployee{}, "departments": []department{}, "leave": []searchLeave{}, "documents": []documentRow{}}
	if text == "" {
		return out, nil
	}
	p := likePattern(text)
	rows, err := db.Query(employeeSelect+` WHERE e.status<>'terminated' AND (lower(e.first_name||' '||e.last_name) LIKE ?1 ESCAPE '\' OR lower(e.email) LIKE ?1 ESCAPE '\' OR e.number=?2)
		ORDER BY (e.number=?2) DESC,e.last_name COLLATE NOCASE,e.first_name COLLATE NOCASE LIMIT ?3`, p, text, searchLimit)
	if err != nil {
		return nil, err
	}
	people := []listedEmployee{}
	for rows.Next() {
		var e employeeRecord
		if err := e.scan(rows); err != nil {
			rows.Close()
			return nil, err
		}
		people = append(people, e.listed())
	}
	rows.Close()
	out["people"] = people
	deps, err := loadDepartments(db, ` WHERE lower(d.name) LIKE ? ESCAPE '\'`, p)
	if err != nil {
		return nil, err
	}
	if len(deps) > searchLimit {
		deps = deps[:searchLimit]
	}
	out["departments"] = deps
	scope, args := `r.employee_id=?`, []any{q.user.EmployeeID}
	switch {
	case q.user.can("leave.viewAll"):
		scope, args = `1=1`, nil
	case q.user.can("leave.viewTeam"):
		scope, args = `(e.manager_id=? OR e.id=?)`, []any{q.user.EmployeeID, q.user.EmployeeID}
	}
	args = append(append(args, p), searchLimit)
	lrows, err := db.Query(`SELECT r.id,r.employee_id,e.first_name||' '||e.last_name,r.kind,r.start_date,r.end_date,r.status,r.is_open
		FROM leave_requests r JOIN employees e ON e.id=r.employee_id
		WHERE `+scope+` AND lower(e.first_name||' '||e.last_name) LIKE ? ESCAPE '\' ORDER BY r.start_date DESC,r.id DESC LIMIT ?`, args...)
	if err != nil {
		return nil, err
	}
	defer lrows.Close()
	leave := []searchLeave{}
	for lrows.Next() {
		var l searchLeave
		if err := lrows.Scan(&l.ID, &l.EmployeeID, &l.EmployeeName, &l.Type, &l.StartDate, &l.EndDate, &l.Status, &l.Open); err != nil {
			return nil, err
		}
		leave = append(leave, l)
	}
	out["leave"] = leave
	if err := lrows.Err(); err != nil {
		return nil, err
	}
	lrows.Close()
	scope, args = `x.employee_id=? AND x.for_employee=1`, []any{q.user.EmployeeID}
	if q.user.can("documents.manage") {
		scope, args = `1=1`, nil
	}
	docs, err := queryDocuments(db, q.today(), `x.deleted_at IS NULL AND `+scope+` AND (lower(x.title) LIKE ? ESCAPE '\' OR lower(e.first_name||' '||e.last_name) LIKE ? ESCAPE '\') ORDER BY x.uploaded_at DESC,x.id DESC LIMIT ?`, append(args, p, p, searchLimit)...)
	if err != nil {
		return nil, err
	}
	out["documents"] = docs
	return out, nil
}
