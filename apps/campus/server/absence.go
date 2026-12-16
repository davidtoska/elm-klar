package main

// courseAbsence is the absence share of one student in one section (5.5): the lessons of the section whose
// register was taken up to today and that hold a mark for the student, and how many of those marks are
// `absent` (excused, late and present do not count). The share is `absent * 10000 / held` in basis points.
// A student with no mark has no share (held = 0, share 0).
func courseAbsence(db DB, studentID, sectionID int64, today string) (absent, held, bp int) {
	_ = db.QueryRow(`SELECT count(*), COALESCE(SUM(m.status='absent'),0)
		FROM attendance_marks m JOIN lessons l ON l.id=m.lesson_id
		WHERE l.section_id=? AND m.student_id=? AND l.register_status='taken' AND l.status<>'cancelled' AND l.date<=?`,
		sectionID, studentID, today).Scan(&held, &absent)
	if held > 0 {
		bp = absent * 10000 / held
	}
	return absent, held, bp
}
