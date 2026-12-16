package main

import (
	"database/sql"
	"errors"
	"time"
)

// The Attendance tab of a student (S13): a dot per day with an absence, the week table (one row
// per school day, one column per period), counts per status, and undocumented absence per course
// against the school's limit. Every figure is read from attendance_marks (student_days for the
// day dots, which the register keeps equal to the marks).

const maxAttendanceDays = 100

type attendanceDay struct {
	Date    string `json:"date"`
	Marks   int    `json:"marks"`
	Absent  int    `json:"absent"`
	Late    int    `json:"late"`
	Excused int    `json:"excused"`
}

type weekMark struct {
	Date        string `json:"date"`
	Period      int    `json:"period"`
	Section     string `json:"section"`
	Course      string `json:"course"`
	Status      string `json:"status"`
	MinutesLate *int   `json:"minutesLate"`
	Note        string `json:"note"`
}

type courseAbsenceRow struct {
	SectionID int64  `json:"sectionId"`
	Section   string `json:"section"`
	Course    string `json:"course"`
	Marks     int    `json:"marks"`
	Absent    int    `json:"absent"`
	ShareBp   int    `json:"shareBp"`
	Over      bool   `json:"overLimit"`
	Warn      bool   `json:"warning"`
}

// shareBp is absent marks over marks in basis points, integer division (3.3).
func shareBp(absent, marks int) int {
	if marks == 0 {
		return 0
	}
	return absent * 10000 / marks
}

func monday(d time.Time) time.Time {
	return d.AddDate(0, 0, -((int(d.Weekday()) + 6) % 7))
}

func (s *Server) studentAttendance(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var group sql.NullInt64
	var year int
	err = c.DB.QueryRow(`SELECT group_id,year_level FROM students WHERE id=?`, id).Scan(&group, &year)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if !c.studentFull(group, c.fullGroups()) {
		return nil, forbidden(c, "attendance.read")
	}
	return c.attendanceBody(id, year)
}

// attendanceBody is the answer for one student, once the caller has been allowed (a staff member or the guardian).
func (c *Ctx) attendanceBody(id int64, year int) (any, error) {
	today := schoolDate(c.Now())
	todayT, _ := time.Parse("2006-01-02", today)
	from, err := c.Date("from")
	if err != nil {
		return nil, err
	}
	to, err := c.Date("to")
	if err != nil {
		return nil, err
	}
	if to == "" {
		to = today
	}
	if from == "" {
		t, _ := time.Parse("2006-01-02", to)
		from = t.AddDate(0, 0, -(maxAttendanceDays - 11)).Format("2006-01-02")
	}
	a, _ := time.Parse("2006-01-02", from)
	b, _ := time.Parse("2006-01-02", to)
	if b.Before(a) {
		return nil, c.Invalid("to", "The last day is before the first.", "Siste dag er før første.")
	}
	if b.Sub(a) > maxAttendanceDays*24*time.Hour {
		return nil, c.Invalid("to", "At most 100 days at a time.", "Høyst 100 dager om gangen.")
	}
	week, err := c.Date("week")
	if err != nil {
		return nil, err
	}
	weekT := todayT
	if week != "" {
		weekT, _ = time.Parse("2006-01-02", week)
	}
	weekFrom := monday(weekT)
	weekTo := weekFrom.AddDate(0, 0, 4)

	days := []attendanceDay{}
	rows, err := c.DB.Query(`SELECT date,marks,absent,late,excused FROM student_days WHERE student_id=? AND date BETWEEN ? AND ? ORDER BY date`, id, from, to)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var d attendanceDay
		if err = rows.Scan(&d.Date, &d.Marks, &d.Absent, &d.Late, &d.Excused); err != nil {
			rows.Close()
			return nil, err
		}
		days = append(days, d)
	}
	if err = rows.Close(); err != nil {
		return nil, err
	}

	counts := map[string]int{"present": 0, "absent": 0, "late": 0, "excused": 0, "activity": 0}
	rows, err = c.DB.Query(`SELECT status,count(*) FROM attendance_marks WHERE student_id=? AND date BETWEEN ? AND ? GROUP BY status`, id, from, to)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var st string
		var n int
		if err = rows.Scan(&st, &n); err != nil {
			rows.Close()
			return nil, err
		}
		counts[st] = n
	}
	if err = rows.Close(); err != nil {
		return nil, err
	}

	marks := []weekMark{}
	rows, err = c.DB.Query(`SELECT m.date,p.number,sec.name,co.title,m.status,m.minutes_late,m.note
		FROM attendance_marks m JOIN lessons l ON l.id=m.lesson_id JOIN periods p ON p.id=l.period_id
		JOIN sections sec ON sec.id=l.section_id JOIN courses co ON co.id=sec.course_id
		WHERE m.student_id=? AND m.date BETWEEN ? AND ? ORDER BY m.date,p.number,sec.name`, id, weekFrom.Format("2006-01-02"), weekTo.Format("2006-01-02"))
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var m weekMark
		var minutes sql.NullInt64
		if err = rows.Scan(&m.Date, &m.Period, &m.Section, &m.Course, &m.Status, &minutes, &m.Note); err != nil {
			rows.Close()
			return nil, err
		}
		if minutes.Valid {
			v := int(minutes.Int64)
			m.MinutesLate = &v
		}
		marks = append(marks, m)
	}
	if err = rows.Close(); err != nil {
		return nil, err
	}

	var limit, warn, fromYear int
	_ = c.DB.QueryRow(`SELECT absence_limit_bp,absence_warn_bp,absence_limit_from_year FROM school_settings WHERE id=1`).Scan(&limit, &warn, &fromYear)
	courses := []courseAbsenceRow{}
	rows, err = c.DB.Query(`SELECT sec.id,sec.name,co.title,count(*),sum(m.status='absent')
		FROM attendance_marks m JOIN lessons l ON l.id=m.lesson_id JOIN sections sec ON sec.id=l.section_id JOIN courses co ON co.id=sec.course_id
		WHERE m.student_id=? AND sec.term_id=? GROUP BY sec.id ORDER BY sec.name`, id, currentTermID(c.DB, today))
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var k courseAbsenceRow
		if err = rows.Scan(&k.SectionID, &k.Section, &k.Course, &k.Marks, &k.Absent); err != nil {
			rows.Close()
			return nil, err
		}
		k.ShareBp = shareBp(k.Absent, k.Marks)
		if year >= fromYear {
			k.Over, k.Warn = k.ShareBp > limit, k.ShareBp > warn && k.ShareBp <= limit
		}
		courses = append(courses, k)
	}
	if err = rows.Close(); err != nil {
		return nil, err
	}
	return map[string]any{"from": from, "to": to, "today": today, "days": days, "counts": counts,
		"week":    map[string]any{"from": weekFrom.Format("2006-01-02"), "to": weekTo.Format("2006-01-02"), "marks": marks},
		"courses": courses, "limitBp": limit, "warnBp": warn, "limitFromYear": fromYear, "yearLevel": year}, nil
}
