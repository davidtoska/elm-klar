package main

import "database/sql"

type reportEntry struct {
	ID             int64  `json:"id"`
	Name           string `json:"name"`
	Title          string `json:"title"`
	DepartmentName string `json:"departmentName"`
	ReportCount    int    `json:"reportCount"`
}

// employeeReports lists direct reports now, or as of a day from the records.
func (s *Server) employeeReports(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	if _, err := loadEmployee(db, id); err != nil {
		return nil, err
	}
	asOf, err := q.dateParam("asOf")
	if err != nil {
		return nil, err
	}
	var rows *sql.Rows
	if asOf == "" {
		rows, err = db.Query(`SELECT e.id,e.first_name||' '||e.last_name,e.title,d.name,
			(SELECT COUNT(*) FROM employees c WHERE c.manager_id=e.id AND c.status<>'terminated')
			FROM employees e JOIN departments d ON d.id=e.department_id WHERE e.manager_id=? AND e.status<>'terminated' ORDER BY e.last_name COLLATE NOCASE,e.first_name COLLATE NOCASE,e.id`, id)
	} else {
		rows, err = db.Query(`SELECT e.id,e.first_name||' '||e.last_name,r.title,d.name,
			(SELECT COUNT(*) FROM employment_records r2 JOIN employees c ON c.id=r2.employee_id WHERE r2.manager_id=e.id AND r2.cancelled_at IS NULL AND r2.effective_from<=?1
				AND (r2.effective_to IS NULL OR r2.effective_to>=?1) AND c.hire_date<=?1 AND NOT (c.termination_date<>'' AND c.termination_date<?1))
			FROM employment_records r JOIN employees e ON e.id=r.employee_id JOIN departments d ON d.id=r.department_id
			WHERE r.manager_id=?2 AND r.cancelled_at IS NULL AND r.effective_from<=?1 AND (r.effective_to IS NULL OR r.effective_to>=?1)
			AND e.hire_date<=?1 AND NOT (e.termination_date<>'' AND e.termination_date<?1)
			ORDER BY e.last_name COLLATE NOCASE,e.first_name COLLATE NOCASE,e.id`, asOf, id)
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []reportEntry{}
	for rows.Next() {
		var r reportEntry
		if err := rows.Scan(&r.ID, &r.Name, &r.Title, &r.DepartmentName, &r.ReportCount); err != nil {
			return nil, err
		}
		items = append(items, r)
	}
	return map[string]any{"items": items, "total": len(items)}, rows.Err()
}
