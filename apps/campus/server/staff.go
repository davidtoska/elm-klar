package main

import (
	klar "github.com/davidtoska/elm-klar/klar-go"

	"database/sql"
	"errors"
	"strings"
)

var staffKinds = []string{"teacher", "office"}

func (s *Server) staffList(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `st.id,st.number,st.first_name,st.last_name,st.kind,st.department_id,COALESCE(d.name,''),st.email,st.phone,st.active,st.max_weekly_lessons,st.version`,
		From:    `staff st LEFT JOIN departments d ON d.id=st.department_id`,
		Sorts: map[string]string{"name": "lower(st.last_name||' '||st.first_name)", "number": "st.number",
			"department": "COALESCE(d.name,'')", "kind": "st.kind"},
		Sort: "name", Key: "st.id",
	}
	kinds, err := c.Values("kind", staffKinds...)
	if err != nil {
		return nil, err
	}
	klar.In(l, "st.kind", kinds)
	depts, err := c.Ints("department")
	if err != nil {
		return nil, err
	}
	if len(depts) > 0 {
		klar.In(l, "st.department_id", depts)
	}
	active, err := c.Bool("active")
	if err != nil {
		return nil, err
	}
	if active != nil {
		l.Where("st.active=?", *active)
	}
	l.Search(c.Param("q"), "lower(st.last_name||' '||st.first_name)", "st.number")
	return c.Page(l, func(rows *sql.Rows) (any, error) {
		var id, maxLessons, version int64
		var dept sql.NullInt64
		var number, first, last, kind, deptName, email, phone string
		var isActive bool
		if err := rows.Scan(&id, &number, &first, &last, &kind, &dept, &deptName, &email, &phone, &isActive, &maxLessons, &version); err != nil {
			return nil, err
		}
		return map[string]any{"id": id, "number": number, "firstName": first, "lastName": last, "kind": kind,
			"departmentId": nullInt(dept), "department": deptName, "email": email, "phone": phone, "active": isActive,
			"maxWeeklyLessons": maxLessons, "version": version}, nil
	})
}

func (s *Server) staffGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var number, first, last, kind, deptName, email, phone string
	var dept sql.NullInt64
	var active bool
	var maxLessons, version int64
	err = c.DB.QueryRow(`SELECT st.number,st.first_name,st.last_name,st.kind,st.department_id,COALESCE(d.name,''),st.email,st.phone,st.active,st.max_weekly_lessons,st.version
		FROM staff st LEFT JOIN departments d ON d.id=st.department_id WHERE st.id=?`, id).
		Scan(&number, &first, &last, &kind, &dept, &deptName, &email, &phone, &active, &maxLessons, &version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	term := currentTermID(c.DB, schoolDate(c.Now()))
	sections, err := rowsToList(c.DB, `SELECT s.id,s.name,s.block,c.code,t.role,s.enrolled_count,s.capacity FROM section_teachers t
		JOIN sections s ON s.id=t.section_id JOIN courses c ON c.id=s.course_id
		WHERE t.staff_id=? AND s.term_id=? ORDER BY s.block, s.name`, []string{"id", "name", "block", "course", "role", "enrolled", "capacity"}, id, term)
	if err != nil {
		return nil, err
	}
	homeroom, err := rowsToList(c.DB, `SELECT id,name FROM groups WHERE homeroom_teacher_id=? ORDER BY name`, []string{"id", "name"}, id)
	if err != nil {
		return nil, err
	}
	out := map[string]any{"id": id, "number": number, "firstName": first, "lastName": last, "kind": kind,
		"departmentId": nullInt(dept), "department": deptName, "active": active, "maxWeeklyLessons": maxLessons,
		"version": version, "sections": sections, "homeroomGroups": homeroom}
	if c.User.Role != roleTeacher || c.User.StaffID == id {
		out["email"], out["phone"] = email, phone
	} else {
		out["email"] = strings.TrimSpace(email) // work email is shown to colleagues; the phone is not
	}
	return out, nil
}
