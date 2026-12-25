package main

import "fmt"

// The attendance figures of the students list (S13). The dates are made by the server from its
// own clock, never read from a request, so they are written into the SQL text.

// attendanceRate is the share of marks that were not absent or excused over the last 30 days, in
// basis points; NULL for a student with no marks.
func attendanceRate(since, today string) string {
	return fmt.Sprintf(`(SELECT ((SUM(d.marks)-SUM(d.absent)-SUM(d.excused))*10000+SUM(d.marks)/2)/SUM(d.marks) FROM student_days d
		WHERE d.student_id=s.id AND d.date>'%s' AND d.date<='%s')`, since, today)
}

// chronicCondition is "chronic absence": 10 % or more of at least 20 marks over the last 30 days
// absent or excused, or, from the school's limit year, a course of this term with undocumented
// absence over the school's limit.
func chronicCondition(since, today string, term int64) string {
	return fmt.Sprintf(`(s.id IN (SELECT d.student_id FROM student_days d WHERE d.date>'%s' AND d.date<='%s'
			GROUP BY d.student_id HAVING SUM(d.marks)>=20 AND (SUM(d.absent)+SUM(d.excused))*10>=SUM(d.marks))
		OR (s.year_level>=(SELECT absence_limit_from_year FROM school_settings WHERE id=1) AND EXISTS (
			SELECT 1 FROM attendance_marks m JOIN lessons l ON l.id=m.lesson_id JOIN sections sec ON sec.id=l.section_id
			WHERE m.student_id=s.id AND sec.term_id=%d GROUP BY sec.id
			HAVING SUM(m.status='absent')*10000>COUNT(*)*(SELECT absence_limit_bp FROM school_settings WHERE id=1))))`, since, today, term)
}
