package main

// absence is the absence share of a student in a section, in basis points of the lessons held.
type absence struct{ absent, held, bp int }

// sectionAbsence is the absence of every student of one section (5.5): the lessons of the section whose
// register was taken up to today and that hold a mark for the student, and how many of those marks are
// `absent` (excused, late and present do not count). The share is `absent * 10000 / held` in basis points.
// A student with no mark is not in the map: no share. One query per section, since the approvals page asks
// for every submitted section at once.
func sectionAbsence(db DB, sectionID int64, today string) (map[int64]absence, error) {
	rows, err := db.Query(`SELECT m.student_id, count(*), SUM(m.status='absent')
		FROM lessons l JOIN attendance_marks m ON m.lesson_id=l.id
		WHERE l.section_id=? AND l.register_status='taken' AND l.status<>'cancelled' AND l.date<=? GROUP BY m.student_id`, sectionID, today)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]absence{}
	for rows.Next() {
		var student int64
		var a absence
		if err = rows.Scan(&student, &a.held, &a.absent); err != nil {
			return nil, err
		}
		a.bp = a.absent * 10000 / a.held
		out[student] = a
	}
	return out, rows.Err()
}
