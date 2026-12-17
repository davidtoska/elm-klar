package main

import (
	"fmt"
	"math/rand/v2"
	"time"
)

// More steps of the ticker (S21): a waiting-list place frees, and cover is assigned. Both audit as
// "System", leave the fixture sections alone and tell the people it concerns through the bell.

// step picks the kind of one event: the register step takes what the others leave (COMMON 1.17).
func (s *Server) step(now time.Time, rng *rand.Rand) error {
	switch r := rng.IntN(100); {
	case r < 6:
		if done, err := s.simulateWaitingPlace(now, rng); err != nil || done {
			return err
		}
	case r < 12:
		if done, err := s.simulateCover(now, rng); err != nil || done {
			return err
		}
	}
	return s.simulateStep(now, rng)
}

func systemAudit(db DB, now time.Time, system int64, action, entity string, id int64, summary string) error {
	_, err := db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail) VALUES(?,?,?,?,?,?,?,?)`,
		formatMoment(now), system, "System", action, entity, id, summary, "{}")
	return err
}

// simulateWaitingPlace drops the latest enrolled student of a full section of a term open for enrolment that
// has a waiting list, and promotes the first waiting student who does not clash. The registrar is
// told. It reports false when there is no such section.
func (s *Server) simulateWaitingPlace(now time.Time, rng *rand.Rand) (bool, error) {
	tx, err := s.store.db.Begin()
	if err != nil {
		return false, err
	}
	defer tx.Rollback()
	rows, err := tx.Query(`SELECT s.id FROM sections s JOIN terms t ON t.id=s.term_id
		WHERE t.status IN ('planned','open') AND s.status<>'cancelled' AND s.waitlist_count>0 AND s.name NOT IN ('Mathematics 10-2','Physics 11-1','Science 9-2','Spanish 10-1','Chemistry 11-1','Drama 9-1','Mathematics R 11-1') ORDER BY s.id`)
	if err != nil {
		return false, err
	}
	var sections []int64
	for rows.Next() {
		var id int64
		if rows.Scan(&id) == nil {
			sections = append(sections, id)
		}
	}
	rows.Close()
	if len(sections) == 0 {
		return false, nil
	}
	section := sections[rng.IntN(len(sections))]
	f, err := loadSection(tx, section)
	if err != nil || fixtureSection(f.name) {
		return false, err
	}
	var dropped, dropper int64
	if err = tx.QueryRow(`SELECT e.id,e.student_id FROM enrollments e WHERE e.section_id=? AND e.status='enrolled' AND e.student_id NOT IN (SELECT sg.student_id FROM student_guardians sg JOIN users u ON u.guardian_id=sg.guardian_id) ORDER BY e.enrolled_at DESC,e.id DESC LIMIT 1`, section).Scan(&dropped, &dropper); err != nil {
		return false, nil
	}
	var system int64
	if err = tx.QueryRow(`SELECT id FROM users WHERE name='System'`).Scan(&system); err != nil {
		return false, err
	}
	at := formatMoment(now)
	if _, err = tx.Exec(`UPDATE enrollments SET status='dropped',waitlist_position=NULL,dropped_at=?,version=version+1 WHERE id=?`, at, dropped); err != nil {
		return false, err
	}
	if _, err = tx.Exec(`INSERT INTO enrollment_events(enrollment_id,at,kind,actor_id,note) VALUES(?,?,'dropped',?,'Dropped by the simulation.')`, dropped, at, system); err != nil {
		return false, err
	}
	f.enrolled--
	var waiting, student int64
	var name string
	wrows, err := tx.Query(`SELECT e.id,e.student_id,st.first_name||' '||st.last_name FROM enrollments e JOIN students st ON st.id=e.student_id
		WHERE e.section_id=? AND e.status='waitlisted' ORDER BY e.waitlist_position,e.id`, section)
	if err != nil {
		return false, err
	}
	type waitingStudent struct {
		id, student int64
		name        string
	}
	var queue []waitingStudent
	for wrows.Next() {
		var w waitingStudent
		if wrows.Scan(&w.id, &w.student, &w.name) == nil {
			queue = append(queue, w)
		}
	}
	wrows.Close()
	for _, w := range queue {
		if clashWith(tx, w.student, f) == "" {
			waiting, student, name = w.id, w.student, w.name
			break
		}
	}
	if waiting != 0 {
		if _, err = tx.Exec(`UPDATE enrollments SET status='enrolled',waitlist_position=NULL,enrolled_at=?,version=version+1 WHERE id=?`, at, waiting); err != nil {
			return false, err
		}
		if _, err = tx.Exec(`INSERT INTO enrollment_events(enrollment_id,at,kind,actor_id,note) VALUES(?,?,'promoted',?,'Promoted from the waiting list.')`, waiting, at, system); err != nil {
			return false, err
		}
		if err = notifyRole(tx, now, roleRegistrar, "waitingListPromotion", "Promoted: "+name,
			name+" moved from the waiting list of "+f.name+".", fmt.Sprintf("/sections/%d", section)); err != nil {
			return false, err
		}
	}
	_ = student
	if err = recount(tx, section); err != nil {
		return false, err
	}
	if err = systemAudit(tx, now, system, "enrolment.promote", "section", section, "A place freed in "+f.name+" (simulation)"); err != nil {
		return false, err
	}
	return true, tx.Commit()
}

// simulateCover gives the active substitute teacher a lesson of another teacher that starts later
// today, when they are free in that period. At most three cover rows ever, so the demo stays calm.
func (s *Server) simulateCover(now time.Time, rng *rand.Rand) (bool, error) {
	tx, err := s.store.db.Begin()
	if err != nil {
		return false, err
	}
	defer tx.Rollback()
	var user, staff, system int64
	if err = tx.QueryRow(`SELECT id,staff_id FROM users WHERE name='Jonas Berg' AND active=1 AND staff_id IS NOT NULL`).Scan(&user, &staff); err != nil {
		return false, nil
	}
	if err = tx.QueryRow(`SELECT id FROM users WHERE name='System'`).Scan(&system); err != nil {
		return false, err
	}
	var given int64
	if err = tx.QueryRow(`SELECT count(*) FROM notifications WHERE user_id=? AND kind='coverAssigned'`, user).Scan(&given); err != nil || given >= 3 {
		return false, err
	}
	today := schoolDate(now)
	var lesson int64
	var section, date string
	err = tx.QueryRow(`SELECT l.id,s.name,l.date FROM lessons l JOIN periods p ON p.id=l.period_id JOIN sections s ON s.id=l.section_id
		WHERE l.date=? AND l.status='scheduled' AND l.substitute_id IS NULL AND p.starts_min>? AND l.register_status='none'
		AND l.teacher_id IS NOT NULL AND l.teacher_id NOT IN (SELECT staff_id FROM users WHERE staff_id IS NOT NULL AND name IN ('Ingrid Solberg','Jonas Berg'))
		AND NOT EXISTS (SELECT 1 FROM lessons o WHERE o.date=l.date AND o.period_id=l.period_id AND o.status<>'cancelled' AND COALESCE(o.substitute_id,o.teacher_id)=?)
		ORDER BY l.id LIMIT 1 OFFSET ?`, today, nowMinutes(now), staff, rng.IntN(3)).Scan(&lesson, &section, &date)
	if err != nil || fixtureSection(section) {
		return false, nil
	}
	if _, err = tx.Exec(`UPDATE lessons SET substitute_id=?,status='substituted',version=version+1 WHERE id=?`, staff, lesson); err != nil {
		return false, err
	}
	if err = notify(tx, now, user, "coverAssigned", "Cover: "+section, fmt.Sprintf("You cover %s on %s.", section, date), fmt.Sprintf("/attendance/lessons/%d", lesson)); err != nil {
		return false, err
	}
	if err = systemAudit(tx, now, system, "lesson.update", "lesson", lesson, "Cover assigned for "+section+" (simulation)"); err != nil {
		return false, err
	}
	return true, tx.Commit()
}
