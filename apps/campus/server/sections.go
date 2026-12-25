package main

import (
	klar "github.com/davidtoska/elm-klar/klar-go"

	"database/sql"
	"errors"
)

var gradeStatuses = []string{"open", "submitted", "returned", "approved"}

// sectionsList is the section list of 6.1: term defaults to the current term.
func (s *Server) sectionsList(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `s.id,s.name,s.block,s.course_id,c.code,c.title,c.year_level,c.department_id,s.term_id,s.group_id,s.capacity,
			s.enrolled_count,s.waitlist_count,s.status,s.grade_status,s.room_id,COALESCE(r.code,''),s.version,
			COALESCE((SELECT group_concat(st.first_name||' '||st.last_name, ', ') FROM section_teachers t JOIN staff st ON st.id=t.staff_id WHERE t.section_id=s.id),'')`,
		From: `sections s JOIN courses c ON c.id=s.course_id LEFT JOIN rooms r ON r.id=s.room_id`,
		Sorts: map[string]string{"name": "s.name", "course": "c.code", "block": "s.block",
			"fill": "(s.enrolled_count*1000/MAX(s.capacity,1))", "waitlist": "s.waitlist_count", "gradeStatus": "s.grade_status"},
		Sort: "name", Key: "s.id",
	}
	terms, err := c.Ints("term")
	if err != nil {
		return nil, err
	}
	if len(terms) == 0 {
		terms = []int64{currentTermID(c.DB, schoolDate(c.Now()))}
	}
	klar.In(l, "s.term_id", terms)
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
	teachers, err := c.Ints("teacher")
	if err != nil {
		return nil, err
	}
	if len(teachers) > 0 {
		args := make([]any, len(teachers))
		for i, t := range teachers {
			args[i] = t
		}
		l.Where(`EXISTS (SELECT 1 FROM section_teachers t WHERE t.section_id=s.id AND t.staff_id IN (`+placeholders(len(args))+`))`, args...)
	}
	full, err := c.Bool("full")
	if err != nil {
		return nil, err
	}
	if full != nil {
		if *full {
			l.Where("s.enrolled_count>=s.capacity")
		} else {
			l.Where("s.enrolled_count<s.capacity")
		}
	}
	grades, err := c.Values("gradeStatus", gradeStatuses...)
	if err != nil {
		return nil, err
	}
	klar.In(l, "s.grade_status", grades)
	l.Search(c.Param("q"), "s.name", "c.code")
	return c.Page(l, func(rows *sql.Rows) (any, error) {
		var id, course, dept, term, capacity, enrolled, waiting, version int64
		var year int
		var group, room sql.NullInt64
		var name, block, code, title, status, gradeStatus, roomCode, teacherNames string
		if err := rows.Scan(&id, &name, &block, &course, &code, &title, &year, &dept, &term, &group, &capacity,
			&enrolled, &waiting, &status, &gradeStatus, &room, &roomCode, &version, &teacherNames); err != nil {
			return nil, err
		}
		return map[string]any{"id": id, "name": name, "block": block, "courseId": course, "courseCode": code, "courseTitle": title,
			"yearLevel": year, "departmentId": dept, "termId": term, "groupId": nullInt(group), "capacity": capacity,
			"enrolled": enrolled, "waiting": waiting, "status": status, "gradeStatus": gradeStatus, "roomId": nullInt(room),
			"room": roomCode, "version": version, "teachers": teacherNames}, nil
	})
}

func (s *Server) sectionGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var name, block, code, title, termName, termStatus, status, gradeStatus, gradeNote, groupName, roomCode string
	var course, term, capacity, enrolled, waiting, version int64
	var year int
	var group, room sql.NullInt64
	err = c.DB.QueryRow(`SELECT s.name,s.block,s.course_id,c.code,c.title,c.year_level,s.term_id,t.name,t.status,s.group_id,COALESCE(g.name,''),
		s.capacity,s.enrolled_count,s.waitlist_count,s.status,s.grade_status,s.grade_note,s.room_id,COALESCE(r.code,''),s.version
		FROM sections s JOIN courses c ON c.id=s.course_id JOIN terms t ON t.id=s.term_id
		LEFT JOIN groups g ON g.id=s.group_id LEFT JOIN rooms r ON r.id=s.room_id WHERE s.id=?`, id).
		Scan(&name, &block, &course, &code, &title, &year, &term, &termName, &termStatus, &group, &groupName,
			&capacity, &enrolled, &waiting, &status, &gradeStatus, &gradeNote, &room, &roomCode, &version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	teachers, err := rowsToList(c.DB, `SELECT st.id,st.first_name,st.last_name,t.role FROM section_teachers t JOIN staff st ON st.id=t.staff_id
		WHERE t.section_id=? ORDER BY t.role DESC, st.last_name, st.id`, []string{"staffId", "firstName", "lastName", "role"}, id)
	if err != nil {
		return nil, err
	}
	meetings, err := sectionMeetings(c.DB, id)
	if err != nil {
		return nil, err
	}
	open, err := openLessons(c.DB, id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "name": name, "block": block, "courseId": course, "courseCode": code, "courseTitle": title,
		"openLessons": open, "termStatus": termStatus, "yearLevel": year, "termId": term, "term": termName, "meetings": meetings, "groupId": nullInt(group), "group": groupName,
		"capacity": capacity, "enrolled": enrolled, "waiting": waiting, "status": status, "gradeStatus": gradeStatus,
		"gradeNote": gradeNote, "roomId": nullInt(room), "room": roomCode, "version": version, "teachers": teachers,
		"teaches": c.teachesSection(id)}, nil
}
