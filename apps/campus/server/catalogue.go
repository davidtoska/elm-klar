package main

import (
	klar "github.com/davidtoska/elm-klar/klar-go"

	"database/sql"
	"errors"
)

var courseKinds = []string{"core", "elective"}

func (s *Server) coursesList(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `c.id,c.code,c.title,c.department_id,d.name,c.year_level,c.kind,c.credits,c.active,c.version`,
		From:    `courses c JOIN departments d ON d.id=c.department_id`,
		Sorts:   map[string]string{"code": "c.code", "title": "c.title", "yearLevel": "c.year_level", "department": "d.name"},
		Sort:    "code", Key: "c.id",
	}
	depts, err := c.Ints("department")
	if err != nil {
		return nil, err
	}
	if len(depts) > 0 {
		klar.In(l, "c.department_id", depts)
	}
	years, err := c.Ints("yearLevel")
	if err != nil {
		return nil, err
	}
	if len(years) > 0 {
		klar.In(l, "c.year_level", years)
	}
	kinds, err := c.Values("kind", courseKinds...)
	if err != nil {
		return nil, err
	}
	klar.In(l, "c.kind", kinds)
	active, err := c.Bool("active")
	if err != nil {
		return nil, err
	}
	if active != nil {
		l.Where("c.active=?", *active)
	}
	l.Search(c.Param("q"), "c.title", "c.code")
	return c.Page(l, func(rows *sql.Rows) (any, error) {
		var id, dept, credits, version int64
		var year int
		var code, title, deptName, kind string
		var active bool
		if err := rows.Scan(&id, &code, &title, &dept, &deptName, &year, &kind, &credits, &active, &version); err != nil {
			return nil, err
		}
		return map[string]any{"id": id, "code": code, "title": title, "departmentId": dept, "department": deptName,
			"yearLevel": year, "kind": kind, "credits": credits, "active": active, "version": version}, nil
	})
}

// courseGet is the course record with its prerequisites and this term's sections.
func (s *Server) courseGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var code, title, deptName, kind, description string
	var dept, credits, weekly, version int64
	var year int
	var double, active bool
	var roomType sql.NullString
	err = c.DB.QueryRow(`SELECT c.code,c.title,c.department_id,d.name,c.year_level,c.kind,c.credits,c.weekly_lessons,c.double_lesson,c.requires_room_type,c.description,c.active,c.version
		FROM courses c JOIN departments d ON d.id=c.department_id WHERE c.id=?`, id).
		Scan(&code, &title, &dept, &deptName, &year, &kind, &credits, &weekly, &double, &roomType, &description, &active, &version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	prereq, err := rowsToList(c.DB, `SELECT p.requires_course_id,r.code,r.title,p.min_mark,p.allow_concurrent FROM course_prerequisites p JOIN courses r ON r.id=p.requires_course_id
		WHERE p.course_id=? ORDER BY r.code`, []string{"courseId", "code", "title", "minMark", "allowConcurrent"}, id)
	if err != nil {
		return nil, err
	}
	sections, err := rowsToList(c.DB, `SELECT s.id,s.name,s.block,s.capacity,s.enrolled_count,s.waitlist_count,s.status,t.name FROM sections s JOIN terms t ON t.id=s.term_id
		WHERE s.course_id=? ORDER BY t.starts_on DESC, s.name`, []string{"id", "name", "block", "capacity", "enrolled", "waiting", "status", "term"}, id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "code": code, "title": title, "departmentId": dept, "department": deptName, "yearLevel": year,
		"kind": kind, "credits": credits, "weeklyLessons": weekly, "doubleLesson": double, "requiresRoomType": nullString(roomType),
		"description": description, "active": active, "version": version, "prerequisites": prereq, "sections": sections}, nil
}
