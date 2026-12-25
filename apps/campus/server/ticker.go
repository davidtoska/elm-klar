package main

import (
	"context"
	"fmt"
	"math/rand/v2"
	"time"
)

// The ticker (COMMON 1.17): with --simulate a teacher now and then takes the register of a lesson
// that has started. It never touches the fixtures (Mathematics 10-2, whose register the demo
// leaves open) nor a lesson that is cancelled or already taken, and it audits as "System".

// runTicker steps until ctx ends.
func (s *Server) runTicker(ctx context.Context, every time.Duration, seed uint64) {
	rng := rand.New(rand.NewPCG(seed, seed^0x9e3779b97f4a7c15))
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			_ = s.step(s.now(), rng)
		}
	}
}

// simulateStep is one event in one transaction: a register is taken, with a few absences and late
// arrivals. It reports nothing when no lesson of today has started and is still open.
func (s *Server) simulateStep(now time.Time, rng *rand.Rand) error {
	tx, err := s.store.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var lesson int64
	var date string
	var section int64
	err = tx.QueryRow(`SELECT l.id,l.date,l.section_id FROM lessons l JOIN periods p ON p.id=l.period_id JOIN sections s ON s.id=l.section_id
		WHERE l.date=? AND l.register_status='none' AND l.status<>'cancelled' AND p.starts_min<=? AND s.name<>'Mathematics 10-2'
		ORDER BY l.id LIMIT 1 OFFSET ?`, schoolDate(now), nowMinutes(now), rng.IntN(5)).Scan(&lesson, &date, &section)
	if err != nil {
		// No lesson at that offset: try the first one, else nothing to do.
		err = tx.QueryRow(`SELECT l.id,l.date,l.section_id FROM lessons l JOIN periods p ON p.id=l.period_id JOIN sections s ON s.id=l.section_id
			WHERE l.date=? AND l.register_status='none' AND l.status<>'cancelled' AND p.starts_min<=? AND s.name<>'Mathematics 10-2'
			ORDER BY l.id LIMIT 1`, schoolDate(now), nowMinutes(now)).Scan(&lesson, &date, &section)
		if err != nil {
			return nil
		}
	}
	var system int64
	if err = tx.QueryRow(`SELECT id FROM users WHERE name='System'`).Scan(&system); err != nil {
		return err
	}
	rows, err := tx.Query(`SELECT e.student_id FROM enrollments e WHERE e.section_id=? AND e.status IN ('enrolled','completed')`, section)
	if err != nil {
		return err
	}
	var students []int64
	for rows.Next() {
		var id int64
		if rows.Scan(&id) == nil {
			students = append(students, id)
		}
	}
	rows.Close()
	for _, st := range students {
		status, minutes := "present", any(nil)
		switch r := rng.IntN(100); {
		case r < 4:
			status = "absent"
		case r < 8:
			status, minutes = "late", 1+rng.IntN(15)
		}
		if _, err = tx.Exec(`INSERT INTO attendance_marks(lesson_id,student_id,date,status,minutes_late) VALUES(?,?,?,?,?)`, lesson, st, date, status, minutes); err != nil {
			return err
		}
	}
	if _, err = tx.Exec(`UPDATE lessons SET register_status='taken',taken_by=?,taken_at=?,
		present_count=(SELECT count(*) FROM attendance_marks WHERE lesson_id=? AND status IN ('present','activity')),
		absent_count=(SELECT count(*) FROM attendance_marks WHERE lesson_id=? AND status='absent'),
		late_count=(SELECT count(*) FROM attendance_marks WHERE lesson_id=? AND status='late'),
		excused_count=0 WHERE id=?`, system, formatMoment(now), lesson, lesson, lesson, lesson); err != nil {
		return err
	}
	if _, err = tx.Exec(`DELETE FROM student_days WHERE date=? AND student_id IN (SELECT student_id FROM attendance_marks WHERE lesson_id=?)`, date, lesson); err != nil {
		return err
	}
	if _, err = tx.Exec(`INSERT INTO student_days(student_id,date,marks,absent,late,excused)
		SELECT student_id,date,count(*),sum(status='absent'),sum(status='late'),sum(status='excused') FROM attendance_marks
		WHERE date=? AND student_id IN (SELECT student_id FROM attendance_marks WHERE lesson_id=?) GROUP BY student_id,date`, date, lesson); err != nil {
		return err
	}
	if err = writeTickerAudit(tx, now, system, fmt.Sprintf("Register of lesson %d saved by the simulation", lesson), lesson); err != nil {
		return err
	}
	return tx.Commit()
}

func writeTickerAudit(db DB, now time.Time, system int64, summary string, lesson int64) error {
	_, err := db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail) VALUES(?,?,?,?,?,?,?,?)`,
		formatMoment(now), system, "System", "register.save", "lesson", lesson, summary, "{}")
	return err
}
