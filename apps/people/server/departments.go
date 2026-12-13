package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
)

type department struct {
	ID            int64  `json:"id"`
	Name          string `json:"name"`
	ParentID      int64  `json:"parentId"`
	HeadID        int64  `json:"headId"`
	HeadName      string `json:"headName"`
	CostCenter    string `json:"costCenter"`
	EmployeeCount int    `json:"employeeCount"`
	Depth         int    `json:"depth"`
}

const departmentSelect = `SELECT d.id,d.name,COALESCE(d.parent_id,0),COALESCE(d.head_id,0),COALESCE(h.first_name||' '||h.last_name,''),d.cost_center,
	(SELECT COUNT(*) FROM employees e WHERE e.department_id=d.id AND e.status<>'terminated')
	FROM departments d LEFT JOIN employees h ON h.id=d.head_id`

func loadDepartments(db DB, where string, args ...any) ([]department, error) {
	rows, err := db.Query(departmentSelect+where+` ORDER BY d.name COLLATE NOCASE`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []department{}
	for rows.Next() {
		var d department
		if err := rows.Scan(&d.ID, &d.Name, &d.ParentID, &d.HeadID, &d.HeadName, &d.CostCenter, &d.EmployeeCount); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

// listDepartments answers the whole tree flattened depth first, parents before children.
func (s *Server) listDepartments(q *req, db DB) (any, error) {
	all, err := loadDepartments(db, "")
	if err != nil {
		return nil, err
	}
	children := map[int64][]department{}
	for _, d := range all {
		children[d.ParentID] = append(children[d.ParentID], d)
	}
	out := []department{}
	var walk func(parent int64, depth int)
	walk = func(parent int64, depth int) {
		for _, d := range children[parent] {
			d.Depth = depth
			out = append(out, d)
			walk(d.ID, depth+1)
		}
	}
	walk(0, 0)
	return map[string]any{"items": out, "total": len(out)}, nil
}

func (s *Server) getDepartment(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	ds, err := loadDepartments(db, ` WHERE d.id=?`, id)
	if err != nil {
		return nil, err
	}
	if len(ds) == 0 {
		return nil, notFound("The department")
	}
	subs, err := loadDepartments(db, ` WHERE d.parent_id=?`, id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"department": ds[0], "children": subs}, nil
}

type departmentInput struct {
	Name       string `json:"name"`
	ParentID   int64  `json:"parentId"`
	HeadID     int64  `json:"headId"`
	CostCenter string `json:"costCenter"`
}

func validateDepartment(db DB, in *departmentInput, id int64) map[string]string {
	f := map[string]string{}
	in.Name, in.CostCenter = strings.TrimSpace(in.Name), strings.TrimSpace(in.CostCenter)
	if in.Name == "" {
		f["name"] = "Name is required."
	} else if len([]rune(in.Name)) > 60 {
		f["name"] = "Name can be at most 60 characters."
	} else if count(db, `SELECT COUNT(*) FROM departments WHERE name=? COLLATE NOCASE AND id<>?`, in.Name, id) > 0 {
		f["name"] = "A department with this name already exists."
	}
	if in.ParentID != 0 {
		if count(db, `SELECT COUNT(*) FROM departments WHERE id=?`, in.ParentID) == 0 {
			f["parentId"] = "This parent department does not exist."
		} else if id != 0 {
			// A department cannot sit below itself.
			for p, i := in.ParentID, 0; p != 0 && i < 50; i++ {
				if p == id {
					f["parentId"] = "A department cannot be placed below itself."
					break
				}
				var next sql.NullInt64
				if err := db.QueryRow(`SELECT parent_id FROM departments WHERE id=?`, p).Scan(&next); err != nil || !next.Valid {
					break
				}
				p = next.Int64
			}
		}
	}
	if in.HeadID != 0 && count(db, `SELECT COUNT(*) FROM employees WHERE id=?`, in.HeadID) == 0 {
		f["headId"] = "This employee does not exist."
	}
	if len(in.CostCenter) > 20 {
		f["costCenter"] = "Cost center can be at most 20 characters."
	}
	return f
}

func (s *Server) createDepartment(q *req, db DB) (any, error) {
	var in departmentInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if f := validateDepartment(db, &in, 0); len(f) > 0 {
		return nil, fieldErrors(f)
	}
	var id int64
	if err := db.QueryRow(`SELECT COALESCE(MAX(id),0)+1 FROM departments`).Scan(&id); err != nil {
		return nil, err
	}
	if _, err := db.Exec(`INSERT INTO departments(id,name,parent_id,head_id,cost_center) VALUES(?,?,?,?,?)`, id, in.Name, nullable(in.ParentID), nullable(in.HeadID), in.CostCenter); err != nil {
		return nil, err
	}
	if err := q.audit(db, "create", "department", id, "Created department "+in.Name); err != nil {
		return nil, err
	}
	ds, err := loadDepartments(db, ` WHERE d.id=?`, id)
	if err != nil {
		return nil, err
	}
	return created{ds[0]}, nil
}

func (s *Server) updateDepartment(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in departmentInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if count(db, `SELECT COUNT(*) FROM departments WHERE id=?`, id) == 0 {
		return nil, notFound("The department")
	}
	if f := validateDepartment(db, &in, id); len(f) > 0 {
		return nil, fieldErrors(f)
	}
	if _, err := db.Exec(`UPDATE departments SET name=?,parent_id=?,head_id=?,cost_center=? WHERE id=?`, in.Name, nullable(in.ParentID), nullable(in.HeadID), in.CostCenter, id); err != nil {
		return nil, err
	}
	if err := q.audit(db, "update", "department", id, "Changed department "+in.Name); err != nil {
		return nil, err
	}
	ds, err := loadDepartments(db, ` WHERE d.id=?`, id)
	if err != nil {
		return nil, err
	}
	return ds[0], nil
}

func (s *Server) deleteDepartment(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var name string
	if err := db.QueryRow(`SELECT name FROM departments WHERE id=?`, id).Scan(&name); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, notFound("The department")
		}
		return nil, err
	}
	if n := count(db, `SELECT COUNT(*) FROM employees WHERE department_id=?`, id); n > 0 {
		return nil, httpErr(409, "notEmpty", fmt.Sprintf("%s still has %d employees. Move them first.", name, n))
	}
	if n := count(db, `SELECT COUNT(*) FROM departments WHERE parent_id=?`, id); n > 0 {
		return nil, httpErr(409, "notEmpty", fmt.Sprintf("%s still has %d sub-departments.", name, n))
	}
	if _, err := db.Exec(`DELETE FROM departments WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := q.audit(db, "delete", "department", id, "Deleted department "+name); err != nil {
		return nil, err
	}
	return nil, nil
}
