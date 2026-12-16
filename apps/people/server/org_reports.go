package main

import "database/sql"

type reportEntry struct {
	ID             int64  `json:"id"`
	Name           string `json:"name"`
	Title          string `json:"title"`
	DepartmentName string `json:"departmentName"`
	ReportCount    int    `json:"reportCount"`
	// BelowCount is everyone below the person in the reporting line, not only the direct reports.
	BelowCount int `json:"belowCount"`
	// Status is the derived state of 3.2 on the day asked for (starting, leaving, on_leave, active).
	Status string `json:"status"`
	// NoSuccessor is true for a leaver with direct reports who gets no new manager after the last day.
	NoSuccessor bool `json:"noSuccessor"`
}

// noSuccessorSQL: a leaving person with a direct report that has no record after the last day.
const noSuccessorSQL = `CASE WHEN e.status != 'terminated' AND e.termination_date != '' AND e.termination_date >= ?
	AND EXISTS (SELECT 1 FROM employees c WHERE c.manager_id=e.id AND c.status<>'terminated'
		AND NOT EXISTS (SELECT 1 FROM employment_records rc WHERE rc.employee_id=c.id AND rc.cancelled_at IS NULL AND rc.effective_from>e.termination_date))
	THEN 1 ELSE 0 END`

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
	day := asOf
	if day == "" {
		day = q.today()
	}
	var rows *sql.Rows
	if asOf == "" {
		rows, err = db.Query(`SELECT e.id,e.first_name||' '||e.last_name,e.title,d.name,
			(SELECT COUNT(*) FROM employees c WHERE c.manager_id=e.id AND c.status<>'terminated'),
			`+derivedState+`, `+noSuccessorSQL+`
			FROM employees e JOIN departments d ON d.id=e.department_id WHERE e.manager_id=? AND e.status<>'terminated' ORDER BY e.last_name COLLATE NOCASE,e.first_name COLLATE NOCASE,e.id`,
			day, day, day, id)
	} else {
		rows, err = db.Query(`SELECT e.id,e.first_name||' '||e.last_name,r.title,d.name,
			(SELECT COUNT(*) FROM employment_records r2 JOIN employees c ON c.id=r2.employee_id WHERE r2.manager_id=e.id AND r2.cancelled_at IS NULL AND r2.effective_from<=?1
				AND (r2.effective_to IS NULL OR r2.effective_to>=?1) AND c.hire_date<=?1 AND NOT (c.termination_date<>'' AND c.termination_date<?1)),
			CASE WHEN e.status != 'terminated' AND e.termination_date != '' AND e.termination_date >= ?1 THEN 'leaving'
				WHEN e.status = 'on_leave' THEN 'on_leave' ELSE 'active' END, 0
			FROM employment_records r JOIN employees e ON e.id=r.employee_id JOIN departments d ON d.id=r.department_id
			WHERE r.manager_id=?2 AND r.cancelled_at IS NULL AND r.effective_from<=?1 AND (r.effective_to IS NULL OR r.effective_to>=?1)
			AND e.hire_date<=?1 AND NOT (e.termination_date<>'' AND e.termination_date<?1)
			ORDER BY e.last_name COLLATE NOCASE,e.first_name COLLATE NOCASE,e.id`, asOf, id)
	}
	if err != nil {
		return nil, err
	}
	items := []reportEntry{}
	for rows.Next() {
		var r reportEntry
		var none int
		if err := rows.Scan(&r.ID, &r.Name, &r.Title, &r.DepartmentName, &r.ReportCount, &r.Status, &none); err != nil {
			rows.Close()
			return nil, err
		}
		r.NoSuccessor = none == 1
		items = append(items, r)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()
	below, err := belowCounts(db, id, asOf)
	if err != nil {
		return nil, err
	}
	for i := range items {
		items[i].BelowCount = below[items[i].ID]
	}
	return map[string]any{"items": items, "total": len(items)}, nil
}

// belowCounts counts, for each direct report of boss, everyone below that person, in the
// snapshot or as of a day from the records. The chain is cut at 12 levels (plan 2).
func belowCounts(db DB, boss int64, asOf string) (map[int64]int, error) {
	var rows *sql.Rows
	var err error
	if asOf == "" {
		rows, err = db.Query(`WITH RECURSIVE sub(root, id, depth) AS (
			SELECT id, id, 0 FROM employees WHERE manager_id=? AND status<>'terminated'
			UNION ALL SELECT sub.root, e.id, sub.depth+1 FROM employees e JOIN sub ON e.manager_id=sub.id
				WHERE e.status<>'terminated' AND sub.depth<12)
			SELECT root, COUNT(*)-1 FROM sub GROUP BY root`, boss)
	} else {
		rows, err = db.Query(`WITH RECURSIVE sub(root, id, depth) AS (
			SELECT e.id, e.id, 0 FROM employment_records r JOIN employees e ON e.id=r.employee_id
				WHERE r.manager_id=?2 AND r.cancelled_at IS NULL AND r.effective_from<=?1 AND (r.effective_to IS NULL OR r.effective_to>=?1)
				AND e.hire_date<=?1 AND NOT (e.termination_date<>'' AND e.termination_date<?1)
			UNION ALL SELECT sub.root, e.id, sub.depth+1 FROM sub
				JOIN employment_records r ON r.manager_id=sub.id AND r.cancelled_at IS NULL AND r.effective_from<=?1 AND (r.effective_to IS NULL OR r.effective_to>=?1)
				JOIN employees e ON e.id=r.employee_id AND e.hire_date<=?1 AND NOT (e.termination_date<>'' AND e.termination_date<?1)
				WHERE sub.depth<12)
			SELECT root, COUNT(*)-1 FROM sub GROUP BY root`, asOf, boss)
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]int{}
	for rows.Next() {
		var root int64
		var n int
		if err := rows.Scan(&root, &n); err != nil {
			return nil, err
		}
		out[root] = n
	}
	return out, rows.Err()
}
