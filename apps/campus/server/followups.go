package main

import (
	"database/sql"
	"time"
)

// Absence follow-ups (S26, screen 32). A follow-up opens when a student's marks change and one of four
// conditions holds; the register save and every notice write call afterMarksChanged, the seed calls
// it for everybody. One open follow-up per student, section and reason: a second change finds the
// first and does nothing. A resolved one is not opened again for resolvedQuietDays.

const resolvedQuietDays = 14

var followupReasons = []string{"chronic", "unexplained", "limitWarning", "limitExceeded"}

// afterMarksChanged opens the follow-ups the students' marks now call for.
func afterMarksChanged(db DB, now time.Time, students []int64) error {
	today := schoolDate(now)
	since := schoolToday(now).AddDate(0, 0, -30).Format("2006-01-02")
	var limit, warn, fromYear int
	if err := db.QueryRow(`SELECT absence_limit_bp,absence_warn_bp,absence_limit_from_year FROM school_settings WHERE id=1`).Scan(&limit, &warn, &fromYear); err != nil {
		return err
	}
	term := currentTermID(db, today)
	for _, id := range students {
		var year int
		var status string
		var homeroom sql.NullInt64
		err := db.QueryRow(`SELECT s.year_level,s.status,g.homeroom_teacher_id FROM students s LEFT JOIN groups g ON g.id=s.group_id WHERE s.id=?`, id).Scan(&year, &status, &homeroom)
		if err != nil || status != "active" {
			continue
		}
		open := func(section sql.NullInt64, reason string) error {
			return openFollowup(db, id, section, reason, today, homeroom)
		}
		var marks, away int
		if err = db.QueryRow(`SELECT COALESCE(SUM(marks),0),COALESCE(SUM(absent)+SUM(excused),0) FROM student_days WHERE student_id=? AND date>? AND date<=?`,
			id, since, today).Scan(&marks, &away); err != nil {
			return err
		}
		if marks >= 20 && away*10 >= marks {
			if err = open(sql.NullInt64{}, "chronic"); err != nil {
				return err
			}
		}
		rows, err := db.Query(`SELECT m.status FROM attendance_marks m JOIN lessons l ON l.id=m.lesson_id
			WHERE m.student_id=? AND m.date<=? ORDER BY m.date DESC,l.period_id DESC,m.id DESC LIMIT 3`, id, today)
		if err != nil {
			return err
		}
		absent := 0
		for rows.Next() {
			var st string
			if rows.Scan(&st) == nil && st == "absent" {
				absent++
			}
		}
		rows.Close()
		if absent == 3 {
			if err = open(sql.NullInt64{}, "unexplained"); err != nil {
				return err
			}
		}
		if year < fromYear {
			continue
		}
		type share struct{ section, total, absent int64 }
		var shares []share
		srows, err := db.Query(`SELECT sec.id,COUNT(*),SUM(m.status='absent') FROM attendance_marks m JOIN lessons l ON l.id=m.lesson_id
			JOIN sections sec ON sec.id=l.section_id WHERE m.student_id=? AND sec.term_id=? GROUP BY sec.id ORDER BY sec.id`, id, term)
		if err != nil {
			return err
		}
		for srows.Next() {
			var x share
			if srows.Scan(&x.section, &x.total, &x.absent) == nil {
				shares = append(shares, x)
			}
		}
		srows.Close()
		for _, x := range shares {
			section := sql.NullInt64{Int64: x.section, Valid: true}
			switch {
			case x.absent*10000 > x.total*int64(limit):
				err = open(section, "limitExceeded")
			case x.absent*10000 >= x.total*int64(warn):
				err = open(section, "limitWarning")
			}
			if err != nil {
				return err
			}
		}
	}
	return nil
}

// openFollowup inserts the follow-up unless one is open for the same key or one was resolved lately.
func openFollowup(db DB, student int64, section sql.NullInt64, reason, today string, homeroom sql.NullInt64) error {
	var n int
	quiet := parseDay(today).AddDate(0, 0, -resolvedQuietDays).Format("2006-01-02")
	if err := db.QueryRow(`SELECT count(*) FROM followups WHERE student_id=? AND COALESCE(section_id,0)=? AND reason=?
		AND (status<>'resolved' OR resolved_on>=?)`, student, section.Int64, reason, quiet).Scan(&n); err != nil || n > 0 {
		return err
	}
	_, err := db.Exec(`INSERT INTO followups(student_id,section_id,opened_on,reason,assigned_to) VALUES(?,?,?,?,?)`,
		student, nullInt(section), today, reason, nullInt(homeroom))
	return err
}

func parseDay(s string) time.Time {
	d, _ := time.Parse("2006-01-02", s)
	return d
}

// seedFollowups opens the follow-ups of the seeded marks, as the first register saves would have.
func (sd *seeder) followups() {
	if sd.err != nil {
		return
	}
	rows, err := sd.tx.Query(`SELECT DISTINCT student_id FROM student_days`)
	if err != nil {
		sd.err = err
		return
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if rows.Scan(&id) == nil {
			ids = append(ids, id)
		}
	}
	rows.Close()
	sd.err = afterMarksChanged(sd.tx, sd.today, ids)
}
