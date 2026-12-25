package main

// The two extra parts of a teacher's "My day" (S21): the assessments waiting for scores and the
// homeroom card.

// toGrade lists the teacher's assessments past due that still have an enrolled student without a
// score (no row, or an empty one that is not flagged), oldest due date first.
func (c *Ctx) toGrade(today string, term int64) ([]map[string]any, error) {
	rows, err := c.DB.Query(`SELECT a.id,a.section_id,s.name,a.title,COALESCE(a.due_on,''),
		(SELECT count(*) FROM enrollments e WHERE e.section_id=a.section_id AND e.status='enrolled'
			AND NOT EXISTS (SELECT 1 FROM scores sc WHERE sc.assessment_id=a.id AND sc.student_id=e.student_id AND (sc.points_x10 IS NOT NULL OR sc.flag IN ('excused','missing')))) AS open
		FROM assessments a JOIN sections s ON s.id=a.section_id
		WHERE s.term_id=? AND a.published=1 AND a.due_on IS NOT NULL AND a.due_on<=?
		AND a.section_id IN (SELECT section_id FROM section_teachers WHERE staff_id=?)
		AND s.status<>'cancelled' AND s.grade_status IN ('open','returned')
		AND (SELECT count(*) FROM enrollments e WHERE e.section_id=a.section_id AND e.status='enrolled'
			AND NOT EXISTS (SELECT 1 FROM scores sc WHERE sc.assessment_id=a.id AND sc.student_id=e.student_id AND (sc.points_x10 IS NOT NULL OR sc.flag IN ('excused','missing'))))>0
		ORDER BY a.due_on,a.id LIMIT 20`, term, today, c.User.StaffID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		var id, section, open int64
		var name, title, due string
		if err = rows.Scan(&id, &section, &name, &title, &due, &open); err != nil {
			return nil, err
		}
		out = append(out, map[string]any{"assessmentId": id, "sectionId": section, "section": name, "title": title, "due": due, "open": open})
	}
	return out, rows.Err()
}

// homeroomCard is the card of a homeroom teacher: for each group they lead, the students absent
// today and the students whose undocumented absence in a course is at 80 % of the school's limit.
func (c *Ctx) homeroomCard(today string, term int64) ([]map[string]any, error) {
	groups, err := c.DB.Query(`SELECT id,name FROM groups WHERE homeroom_teacher_id=? ORDER BY name`, c.User.StaffID)
	if err != nil {
		return nil, err
	}
	type group struct {
		id   int64
		name string
	}
	var gs []group
	for groups.Next() {
		var g group
		if err = groups.Scan(&g.id, &g.name); err != nil {
			groups.Close()
			return nil, err
		}
		gs = append(gs, g)
	}
	groups.Close()
	out := []map[string]any{}
	for _, g := range gs {
		absent, err := c.studentList(`SELECT DISTINCT st.id,st.first_name||' '||st.last_name FROM students st JOIN attendance_marks m ON m.student_id=st.id
			WHERE st.group_id=? AND st.status='active' AND m.date=? AND m.status='absent' ORDER BY st.last_name,st.first_name,st.id`, g.id, today)
		if err != nil {
			return nil, err
		}
		near, err := c.studentList(`SELECT st.id,st.first_name||' '||st.last_name FROM students st
			WHERE st.group_id=? AND st.status='active' AND st.year_level>=(SELECT absence_limit_from_year FROM school_settings WHERE id=1) AND EXISTS (
			SELECT 1 FROM attendance_marks m JOIN lessons l ON l.id=m.lesson_id JOIN sections sec ON sec.id=l.section_id
			WHERE m.student_id=st.id AND sec.term_id=? GROUP BY sec.id
			HAVING SUM(m.status='absent')*100000>COUNT(*)*(SELECT absence_limit_bp FROM school_settings WHERE id=1)*8)
			ORDER BY st.last_name,st.first_name,st.id`, g.id, term)
		if err != nil {
			return nil, err
		}
		out = append(out, map[string]any{"groupId": g.id, "group": g.name, "absent": absent, "near": near})
	}
	return out, nil
}

func (c *Ctx) studentList(query string, args ...any) ([]map[string]any, error) {
	rows, err := c.DB.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		var id int64
		var name string
		if err = rows.Scan(&id, &name); err != nil {
			return nil, err
		}
		out = append(out, map[string]any{"studentId": id, "name": name})
	}
	return out, rows.Err()
}
