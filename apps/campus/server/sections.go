package main

import (
	"database/sql"
	"errors"
)

var gradeStatuses = []string{"open", "submitted", "returned", "approved"}

// sectionsList is the section list of 6.1: term defaults to the current term.
func (s *Server) sectionsList(c *Ctx) (any, error) {
	l := &listSpec{
		columns: `s.id,s.name,s.block,s.course_id,c.code,c.title,c.year_level,c.department_id,s.term_id,s.group_id,s.capacity,
			s.enrolled_count,s.waitlist_count,s.status,s.grade_status,s.room_id,COALESCE(r.code,''),s.version,
			COALESCE((SELECT group_concat(st.first_name||' '||st.last_name, ', ') FROM section_teachers t JOIN staff st ON st.id=t.staff_id WHERE t.section_id=s.id),'')`,
		from: `sections s JOIN courses c ON c.id=s.course_id LEFT JOIN rooms r ON r.id=s.room_id`,
		sorts: map[string]string{"name": "s.name", "course": "c.code", "block": "s.block",
			"fill": "(s.enrolled_count*1000/MAX(s.capacity,1))", "waitlist": "s.waitlist_count", "gradeStatus": "s.grade_status"},
		defaultSort: "name", defaultDir: "ASC", pk: "s.id",
	}
	terms, err := c.intsParam("term")
	if err != nil {
		return nil, err
	}
	if len(terms) == 0 {
		terms = []int64{currentTermID(c.db, schoolDate(c.now()))}
	}
	l.inInts("s.term_id", terms)
	depts, err := c.intsParam("department")
	if err != nil {
		return nil, err
	}
	if len(depts) > 0 {
		l.inInts("c.department_id", depts)
	}
	years, err := c.intsParam("yearLevel")
	if err != nil {
		return nil, err
	}
	if len(years) > 0 {
		l.inInts("c.year_level", years)
	}
	teachers, err := c.intsParam("teacher")
	if err != nil {
		return nil, err
	}
	if len(teachers) > 0 {
		args := make([]any, len(teachers))
		for i, t := range teachers {
			args[i] = t
		}
		l.and(`EXISTS (SELECT 1 FROM section_teachers t WHERE t.section_id=s.id AND t.staff_id IN (`+placeholders(len(args))+`))`, args...)
	}
	full, err := c.boolParam("full")
	if err != nil {
		return nil, err
	}
	if full != nil {
		if *full {
			l.and("s.enrolled_count>=s.capacity")
		} else {
			l.and("s.enrolled_count<s.capacity")
		}
	}
	grades, err := c.oneOf("gradeStatus", gradeStatuses...)
	if err != nil {
		return nil, err
	}
	l.in("s.grade_status", grades)
	l.like(c.q("q"), "s.name", "c.code")
	return c.paged(l, func(rows *sql.Rows) (any, error) {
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
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var name, block, code, title, termName, status, gradeStatus, gradeNote, groupName, roomCode string
	var course, term, capacity, enrolled, waiting, version int64
	var year int
	var group, room sql.NullInt64
	err = c.db.QueryRow(`SELECT s.name,s.block,s.course_id,c.code,c.title,c.year_level,s.term_id,t.name,s.group_id,COALESCE(g.name,''),
		s.capacity,s.enrolled_count,s.waitlist_count,s.status,s.grade_status,s.grade_note,s.room_id,COALESCE(r.code,''),s.version
		FROM sections s JOIN courses c ON c.id=s.course_id JOIN terms t ON t.id=s.term_id
		LEFT JOIN groups g ON g.id=s.group_id LEFT JOIN rooms r ON r.id=s.room_id WHERE s.id=?`, id).
		Scan(&name, &block, &course, &code, &title, &year, &term, &termName, &group, &groupName,
			&capacity, &enrolled, &waiting, &status, &gradeStatus, &gradeNote, &room, &roomCode, &version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.notFound()
	}
	if err != nil {
		return nil, err
	}
	teachers, err := rowsToList(c.db, `SELECT st.id,st.first_name,st.last_name,t.role FROM section_teachers t JOIN staff st ON st.id=t.staff_id
		WHERE t.section_id=? ORDER BY t.role DESC, st.last_name, st.id`, []string{"staffId", "firstName", "lastName", "role"}, id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "name": name, "block": block, "courseId": course, "courseCode": code, "courseTitle": title,
		"yearLevel": year, "termId": term, "term": termName, "groupId": nullInt(group), "group": groupName,
		"capacity": capacity, "enrolled": enrolled, "waiting": waiting, "status": status, "gradeStatus": gradeStatus,
		"gradeNote": gradeNote, "roomId": nullInt(room), "room": roomCode, "version": version, "teachers": teachers,
		"teaches": c.teachesSection(id)}, nil
}
