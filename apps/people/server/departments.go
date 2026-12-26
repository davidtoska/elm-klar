package main

import (
	"database/sql"
	"errors"
	"fmt"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"strings"
)

type department struct {
	ID                 int64  `json:"id"`
	Name               string `json:"name"`
	ParentID           int64  `json:"parentId"`
	HeadID             int64  `json:"headId"`
	HeadName           string `json:"headName"`
	CostCenter         string `json:"costCenter"`
	HrPartnerID        int64  `json:"hrPartnerId"`
	HrPartnerName      string `json:"hrPartnerName"`
	MinCoveragePercent int    `json:"minCoveragePercent"`
	Version            int    `json:"version"`
	EmployeeCount      int    `json:"employeeCount"`
	Depth              int    `json:"depth"`
}

const departmentSelect = `SELECT d.id,d.name,COALESCE(d.parent_id,0),COALESCE(d.head_id,0),COALESCE(h.first_name||' '||h.last_name,''),d.cost_center,
	COALESCE(d.hr_partner_id,0),COALESCE(p.first_name||' '||p.last_name,''),d.min_coverage_percent,d.version,
	(SELECT COUNT(*) FROM employees e WHERE e.department_id=d.id AND e.status<>'terminated')
	FROM departments d LEFT JOIN employees h ON h.id=d.head_id LEFT JOIN employees p ON p.id=d.hr_partner_id`

// loadDepartments reads the open departments (a closed one is never listed).
func loadDepartments(db DB, where string, args ...any) ([]department, error) {
	if where == "" {
		where = ` WHERE d.active=1`
	} else {
		where += ` AND d.active=1`
	}
	rows, err := db.Query(departmentSelect+where+` ORDER BY d.name COLLATE NOCASE`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []department{}
	for rows.Next() {
		var d department
		if err := rows.Scan(&d.ID, &d.Name, &d.ParentID, &d.HeadID, &d.HeadName, &d.CostCenter, &d.HrPartnerID, &d.HrPartnerName, &d.MinCoveragePercent, &d.Version, &d.EmployeeCount); err != nil {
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
	return map[string]any{"items": flatten(all), "total": len(all)}, nil
}

// flatten orders departments depth first, parents before children, and sets Depth.
func flatten(all []department) []department {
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
	return out
}

type departmentInput struct {
	Name               string `json:"name"`
	ParentID           int64  `json:"parentId"`
	HeadID             int64  `json:"headId"`
	CostCenter         string `json:"costCenter"`
	HrPartnerID        int64  `json:"hrPartnerId"`
	MinCoveragePercent *int   `json:"minCoveragePercent"`
	Version            int    `json:"version"`
}

// checkParent refuses a parent that does not exist or that sits below the department.
func checkParent(db DB, parent, id int64) string {
	if parent == 0 {
		return ""
	}
	if count(db, `SELECT COUNT(*) FROM departments WHERE id=? AND active=1`, parent) == 0 {
		return "This parent department does not exist."
	}
	for p, i := parent, 0; p != 0 && i < 50; i++ {
		if id != 0 && p == id {
			return "A department cannot be placed below itself."
		}
		var next sql.NullInt64
		if err := db.QueryRow(`SELECT parent_id FROM departments WHERE id=?`, p).Scan(&next); err != nil || !next.Valid {
			break
		}
		p = next.Int64
	}
	return ""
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
	if msg := checkParent(db, in.ParentID, id); msg != "" {
		f["parentId"] = msg
	}
	if in.HeadID != 0 && count(db, `SELECT COUNT(*) FROM employees WHERE id=?`, in.HeadID) == 0 {
		f["headId"] = "This employee does not exist."
	}
	if in.HrPartnerID == 0 {
		f["hrPartnerId"] = "An HR partner is required."
	} else if count(db, `SELECT COUNT(*) FROM employees WHERE id=? AND status<>'terminated'`, in.HrPartnerID) == 0 {
		f["hrPartnerId"] = "This employee does not exist."
	}
	if in.MinCoveragePercent != nil && (*in.MinCoveragePercent < 0 || *in.MinCoveragePercent > 100) {
		f["minCoveragePercent"] = "Coverage must be between 0 and 100 percent."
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
	cover := 50
	if in.MinCoveragePercent != nil {
		cover = *in.MinCoveragePercent
	}
	var id int64
	if err := db.QueryRow(`SELECT COALESCE(MAX(id),0)+1 FROM departments`).Scan(&id); err != nil {
		return nil, err
	}
	if _, err := db.Exec(`INSERT INTO departments(id,name,parent_id,head_id,cost_center,hr_partner_id,min_coverage_percent,updated_at) VALUES(?,?,?,?,?,?,?,?)`,
		id, in.Name, nullable(in.ParentID), nullable(in.HeadID), in.CostCenter, in.HrPartnerID, cover, q.now().UTC().Format("2006-01-02T15:04:05Z")); err != nil {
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
	old, err := oneDepartment(db, id)
	if err != nil {
		return nil, err
	}
	if f := validateDepartment(db, &in, id); len(f) > 0 {
		return nil, fieldErrors(f)
	}
	if in.Version != 0 && in.Version != old.Version {
		e := httpErr(409, "conflict", q.say("Someone else changed this department. Review the current values and save again.", "Noen andre har endret denne avdelingen. Se gjennom gjeldende verdier og lagre igjen."))
		e.Current = old
		return nil, e
	}
	cover := old.MinCoveragePercent
	if in.MinCoveragePercent != nil {
		cover = *in.MinCoveragePercent
	}
	if _, err := db.Exec(`UPDATE departments SET name=?,parent_id=?,head_id=?,cost_center=?,hr_partner_id=?,min_coverage_percent=?,version=version+1,updated_at=? WHERE id=?`,
		in.Name, nullable(in.ParentID), nullable(in.HeadID), in.CostCenter, in.HrPartnerID, cover, q.now().UTC().Format("2006-01-02T15:04:05Z"), id); err != nil {
		return nil, err
	}
	if err := q.auditChanges(db, "update", "department", id, "Changed department "+in.Name,
		klar.Change{Field: "name", From: old.Name, To: in.Name}, klar.Change{Field: "parentId", From: old.ParentID, To: in.ParentID},
		klar.Change{Field: "headId", From: old.HeadID, To: in.HeadID}, klar.Change{Field: "costCenter", From: old.CostCenter, To: in.CostCenter},
		klar.Change{Field: "hrPartnerId", From: old.HrPartnerID, To: in.HrPartnerID}, klar.Change{Field: "minCoveragePercent", From: old.MinCoveragePercent, To: cover}); err != nil {
		return nil, err
	}
	return oneDepartment(db, id)
}

func oneDepartment(db DB, id int64) (*department, error) {
	ds, err := loadDepartments(db, ` WHERE d.id=?`, id)
	if err != nil {
		return nil, err
	}
	if len(ds) == 0 {
		return nil, notFound("The department")
	}
	return &ds[0], nil
}

// deleteDepartment closes a department: it stays in the database (people's records
// refer to it) and leaves every list. It is refused while it has people or open
// sub-departments.
func (s *Server) deleteDepartment(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var name string
	if err := db.QueryRow(`SELECT name FROM departments WHERE id=? AND active=1`, id).Scan(&name); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, notFound("The department")
		}
		return nil, err
	}
	if n := count(db, `SELECT COUNT(*) FROM employees WHERE department_id=? AND status<>'terminated'`, id); n > 0 {
		return nil, httpErr(409, "notEmpty", q.say(fmt.Sprintf("%s still has %d people. Move them first.", name, n), fmt.Sprintf("%s har fortsatt %d ansatte. Flytt dem først.", name, n)))
	}
	if n := count(db, `SELECT COUNT(*) FROM departments WHERE parent_id=? AND active=1`, id); n > 0 {
		return nil, httpErr(409, "notEmpty", q.say(fmt.Sprintf("%s still has %d sub-departments.", name, n), fmt.Sprintf("%s har fortsatt %d underavdelinger.", name, n)))
	}
	if n := count(db, `SELECT COUNT(*) FROM employment_records WHERE department_id=? AND cancelled_at IS NULL AND effective_from>?`, id, q.today()); n > 0 {
		return nil, httpErr(409, "notEmpty", q.say(fmt.Sprintf("%s has %d planned moves into it.", name, n), fmt.Sprintf("%s har %d planlagte flyttinger inn.", name, n)))
	}
	if _, err := db.Exec(`UPDATE departments SET active=0,version=version+1,updated_at=? WHERE id=?`, q.now().UTC().Format("2006-01-02T15:04:05Z"), id); err != nil {
		return nil, err
	}
	if err := q.audit(db, "delete", "department", id, "Closed department "+name); err != nil {
		return nil, err
	}
	return nil, nil
}
