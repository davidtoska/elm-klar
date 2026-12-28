package main

import (
	"database/sql"
	klar "github.com/davidtoska/elm-klar/klar-go"
)

// treeNode is one department of the organisation tree. People counts the department
// and everything below it; Direct only the department itself.
type treeNode struct {
	department
	People int `json:"people"`
	Direct int `json:"direct"`
}

// directCounts counts people per department today (the snapshot) or on a day
// (the employment records that cover it).
func directCounts(db DB, asOf string) (map[int64]int, error) {
	var rows *sql.Rows
	var err error
	if asOf == "" {
		rows, err = db.Query(`SELECT department_id,COUNT(*) FROM employees WHERE status<>'terminated' GROUP BY department_id`)
	} else {
		rows, err = db.Query(`SELECT r.department_id,COUNT(*) FROM employment_records r JOIN employees e ON e.id=r.employee_id
			WHERE r.cancelled_at IS NULL AND r.effective_from<=?1 AND (r.effective_to IS NULL OR r.effective_to>=?1)
			AND e.hire_date<=?1 AND NOT (e.termination_date<>'' AND e.termination_date<?1) GROUP BY r.department_id`, asOf)
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]int{}
	for rows.Next() {
		var id int64
		var n int
		if err := rows.Scan(&id, &n); err != nil {
			return nil, err
		}
		out[id] = n
	}
	return out, rows.Err()
}

// departmentTree answers every open department, parents first, with its people count
// (recursive) today or on a day.
func (s *Server) departmentTree(q *req, db DB) (any, error) {
	asOf, err := q.dateParam("asOf")
	if err != nil {
		return nil, err
	}
	all, err := loadDepartments(db, "")
	if err != nil {
		return nil, err
	}
	direct, err := directCounts(db, asOf)
	if err != nil {
		return nil, err
	}
	flat := flatten(all)
	total := map[int64]int{}
	parent := map[int64]int64{}
	for _, d := range flat {
		parent[d.ID] = d.ParentID
		for p, i := d.ID, 0; p != 0 && i < 50; i++ {
			total[p] += direct[d.ID]
			p = parent[p]
		}
	}
	items := make([]treeNode, 0, len(flat))
	for _, d := range flat {
		d.EmployeeCount = direct[d.ID]
		items = append(items, treeNode{department: d, People: total[d.ID], Direct: direct[d.ID]})
	}
	// The top of the reporting line: the first active person with no manager.
	var rootID int64
	var rootName, rootTitle string
	_ = db.QueryRow(`SELECT id,first_name||' '||last_name,title FROM employees WHERE manager_id IS NULL AND status<>'terminated' ORDER BY id LIMIT 1`).Scan(&rootID, &rootName, &rootTitle)
	return map[string]any{"items": items, "total": len(items), "asOf": asOf, "rootId": rootID, "rootName": rootName, "rootTitle": rootTitle}, nil
}

type plannedMove struct {
	EmployeeID     int64  `json:"employeeId"`
	Number         string `json:"number"`
	Name           string `json:"name"`
	EffectiveFrom  string `json:"effectiveFrom"`
	Reason         string `json:"reason"`
	OldTitle       string `json:"oldTitle"`
	NewTitle       string `json:"newTitle"`
	OldDepartment  string `json:"oldDepartment"`
	NewDepartment  string `json:"newDepartment"`
	OldManager     string `json:"oldManager"`
	NewManager     string `json:"newManager"`
	OldDepartmentI int64  `json:"oldDepartmentId"`
	NewDepartmentI int64  `json:"newDepartmentId"`
}

// plannedMoves lists the records that start after today and on or before the day:
// who moves, and the old and new title, department and manager.
func (s *Server) plannedMoves(q *req, db DB) (any, error) {
	asOf, err := q.dateParam("asOf")
	if err != nil {
		return nil, err
	}
	items := []plannedMove{}
	if asOf != "" {
		rows, err := db.Query(`SELECT e.id,e.number,e.first_name||' '||e.last_name,r.effective_from,r.reason,
			COALESCE(p.title,r.title),r.title,COALESCE(p.department_id,r.department_id),r.department_id,
			COALESCE(pd.name,nd.name),nd.name,
			COALESCE(pm.first_name||' '||pm.last_name,''),COALESCE(nm.first_name||' '||nm.last_name,'')
			FROM employment_records r JOIN employees e ON e.id=r.employee_id
			LEFT JOIN employment_records p ON p.id=(SELECT p2.id FROM employment_records p2 WHERE p2.employee_id=r.employee_id AND p2.cancelled_at IS NULL AND p2.effective_from<r.effective_from ORDER BY p2.effective_from DESC LIMIT 1)
			JOIN departments nd ON nd.id=r.department_id LEFT JOIN departments pd ON pd.id=p.department_id
			LEFT JOIN employees nm ON nm.id=r.manager_id LEFT JOIN employees pm ON pm.id=p.manager_id
			WHERE r.cancelled_at IS NULL AND r.reason<>'termination' AND r.effective_from>? AND r.effective_from<=?
			ORDER BY r.effective_from,e.last_name COLLATE NOCASE,e.id`, q.today(), asOf)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		for rows.Next() {
			var m plannedMove
			if err := rows.Scan(&m.EmployeeID, &m.Number, &m.Name, &m.EffectiveFrom, &m.Reason, &m.OldTitle, &m.NewTitle, &m.OldDepartmentI, &m.NewDepartmentI,
				&m.OldDepartment, &m.NewDepartment, &m.OldManager, &m.NewManager); err != nil {
				return nil, err
			}
			items = append(items, m)
		}
		if err := rows.Err(); err != nil {
			return nil, err
		}
	}
	return map[string]any{"items": items, "total": len(items), "asOf": asOf}, nil
}

// getDepartment answers a department with its sub-departments and its span of control
// (the direct reports of its head).
func (s *Server) getDepartment(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	d, err := oneDepartment(db, id)
	if err != nil {
		return nil, err
	}
	subs, err := loadDepartments(db, ` WHERE d.parent_id=?`, id)
	if err != nil {
		return nil, err
	}
	span := 0
	if d.HeadID != 0 {
		span = count(db, `SELECT COUNT(*) FROM employees WHERE manager_id=? AND status<>'terminated'`, d.HeadID)
	}
	return map[string]any{"department": d, "children": subs, "spanOfControl": span}, nil
}

type member struct {
	ID       int64  `json:"id"`
	Number   string `json:"number"`
	Name     string `json:"name"`
	Title    string `json:"title"`
	Status   string `json:"status"`
	HireDate string `json:"hireDate"`
}

// departmentMembers lists the people who belong to the department itself.
func (s *Server) departmentMembers(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	if _, err := oneDepartment(db, id); err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT id,number,first_name||' '||last_name,title,status,hire_date FROM employees
		WHERE department_id=? AND status<>'terminated' ORDER BY last_name COLLATE NOCASE,first_name COLLATE NOCASE,id`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []member{}
	for rows.Next() {
		var m member
		if err := rows.Scan(&m.ID, &m.Number, &m.Name, &m.Title, &m.Status, &m.HireDate); err != nil {
			return nil, err
		}
		items = append(items, m)
	}
	return map[string]any{"items": items, "total": len(items)}, rows.Err()
}

// moveDepartment puts a department under another (or at the top with parentId 0).
func (s *Server) moveDepartment(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		ParentID int64 `json:"parentId"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	d, err := oneDepartment(db, id)
	if err != nil {
		return nil, err
	}
	if d.ParentID == in.ParentID {
		return q.asItIs(d, nil)
	}
	if msg := checkParent(db, in.ParentID, id); msg != "" {
		return nil, fieldErrors(map[string]string{"parentId": msg})
	}
	if _, err := db.Exec(`UPDATE departments SET parent_id=?,version=version+1,updated_at=? WHERE id=?`, nullable(in.ParentID), q.now().UTC().Format("2006-01-02T15:04:05Z"), id); err != nil {
		return nil, err
	}
	if err := q.auditChanges(db, "update", "department", id, "Moved department "+d.Name, klar.Change{Field: "parentId", From: d.ParentID, To: in.ParentID}); err != nil {
		return nil, err
	}
	return oneDepartment(db, id)
}
