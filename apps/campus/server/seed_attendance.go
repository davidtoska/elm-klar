package main

import (
	"strings"
	"time"
)

// Seeded registers (3.4, F6, F7). The small seed holds the last school days of Yusuf Farah's
// sections and of Ingrid Solberg's; the full seed holds the whole running term. Registers of the
// clock day are left untaken, except the first period of Emma Haugen's group.

type seedLesson struct {
	id, section int64
	date        string
	period      int
}

// attendance fills attendance_marks, the lesson counters and student_days.
func (sd *seeder) attendance() {
	if sd.err != nil {
		return
	}
	sd.exec(`DROP INDEX IF EXISTS attendance_marks_date`)
	sd.exec(`DROP INDEX IF EXISTS attendance_marks_student`)
	sd.exec(`DROP INDEX IF EXISTS attendance_marks_exceptions`)
	today := day(sd.today)
	term := sd.currentSeedTerm()
	from := day(term.start)
	scope := ""
	if sd.size == smallSeed {
		from = day(sd.today.AddDate(0, 0, -10))
		scope = ` AND (l.section_id IN (SELECT section_id FROM enrollments WHERE status='enrolled' AND student_id=(SELECT id FROM students WHERE number='S-20006'))
			OR l.section_id IN (SELECT t.section_id FROM section_teachers t JOIN staff f ON f.id=t.staff_id WHERE f.first_name='Ingrid' AND f.last_name='Solberg'))`
	}
	q := `SELECT l.id,l.section_id,l.date,p.number FROM lessons l JOIN periods p ON p.id=l.period_id JOIN sections s ON s.id=l.section_id
		WHERE s.term_id=? AND l.date>=? AND l.date<? AND l.status IN ('scheduled','substituted')` + scope
	rows, err := sd.tx.Query(q, term.id, from, today)
	if err != nil {
		sd.err = err
		return
	}
	var lessons []seedLesson
	for rows.Next() {
		var l seedLesson
		if err = rows.Scan(&l.id, &l.section, &l.date, &l.period); err != nil {
			rows.Close()
			sd.err = err
			return
		}
		lessons = append(lessons, l)
	}
	rows.Close()
	sd.markLessons(lessons, true)
	sd.emmaFirstPeriod(today)
	sd.noticeF6(today)
	sd.exec(`INSERT INTO student_days(student_id,date,marks,absent,late,excused)
		SELECT student_id,date,count(*),sum(status='absent'),sum(status='late'),sum(status='excused') FROM attendance_marks GROUP BY student_id,date`)
	// the exceptions index of migration 17 first: the older set of migration 6 has one of the same name
	for _, stmt := range strings.Split(strings.TrimSpace(attendanceExceptions)+"\n"+strings.TrimSpace(attendanceIndexes), "\n") {
		sd.exec(stmt)
	}
}

func hasID(list []int64, v int64) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}

// enrolledStudents lists the enrolled students of the sections in the name order a register uses.
func (sd *seeder) enrolledStudents(sections map[int64]bool) map[int64][]int64 {
	out := map[int64][]int64{}
	rows, err := sd.tx.Query(`SELECT e.section_id,e.student_id FROM enrollments e JOIN students st ON st.id=e.student_id
		WHERE e.status='enrolled' ORDER BY st.last_name,st.first_name,st.id`)
	if err != nil {
		sd.err = err
		return out
	}
	defer rows.Close()
	for rows.Next() {
		var sec, stu int64
		if err = rows.Scan(&sec, &stu); err != nil {
			sd.err = err
			return out
		}
		if sections[sec] {
			out[sec] = append(out[sec], stu)
		}
	}
	return out
}

const markBatch = 100

// markLessons takes the register of each lesson with the seed's distribution (3.4): 93.5 %
// present, 3 % absent, 2 % late, 1.5 % excused, worse on Mondays, Fridays and first periods;
// 2 % of the registers are never taken. Yusuf Farah's undocumented absences are planted.
func (sd *seeder) markLessons(lessons []seedLesson, skipSome bool) {
	sections := map[int64]bool{}
	for _, l := range lessons {
		sections[l.section] = true
	}
	students := sd.enrolledStudents(sections)
	var yusuf int64
	_ = sd.tx.QueryRow(`SELECT id FROM students WHERE number='S-20006'`).Scan(&yusuf)
	names := map[int64]string{}
	nr, err := sd.tx.Query(`SELECT id,name FROM sections`)
	if err != nil {
		sd.err = err
		return
	}
	for nr.Next() {
		var id int64
		var n string
		_ = nr.Scan(&id, &n)
		names[id] = n
	}
	nr.Close()
	// F7: Yusuf's undocumented absence is 12.5 % of his Physics lessons and 8 % of his English
	// lessons, as near as whole lessons allow (exact when the count divides: 8, 25). Yusuf is in 11B,
	// whose physics section is Physics 11-2. The small seed has few lessons: Physics gets at least
	// one absence (over the 10 % limit), English none (under it).
	total := map[string]int{}
	for _, l := range lessons {
		if hasID(students[l.section], yusuf) {
			total[names[l.section]]++
		}
	}
	targets := map[string]int{}
	for name, n := range total {
		switch {
		case strings.HasPrefix(name, "Physics 11"):
			targets[name] = max(1, (n+4)/8)
		case strings.HasPrefix(name, "English 11"):
			targets[name] = (n*2 + 12) / 25
		}
	}
	seen := map[string]int{}
	var pending []any
	flush := func() {
		if len(pending) == 0 || sd.err != nil {
			pending = nil
			return
		}
		n := len(pending) / 6
		sd.exec(`INSERT INTO attendance_marks(lesson_id,student_id,date,status,minutes_late,note) VALUES `+strings.TrimSuffix(strings.Repeat("(?,?,?,?,?,?),", n), ","), pending...)
		pending = nil
	}
	for _, l := range lessons {
		if len(students[l.section]) == 0 {
			continue
		}
		if skipSome && !fixtureSection(names[l.section]) && !(targets[names[l.section]] > 0 || (total[names[l.section]] > 0 && strings.HasPrefix(names[l.section], "English 11"))) && sd.chance(2) {
			continue
		}
		date, _ := time.Parse("2006-01-02", l.date)
		worse := date.Weekday() == time.Monday || date.Weekday() == time.Friday || l.period == 1
		absentAt := 30
		if worse {
			absentAt = 50
		}
		var present, absent, late, excused int
		for _, stu := range students[l.section] {
			status, minutes := "present", any(nil)
			r := sd.rng.IntN(1000)
			switch {
			case r < absentAt:
				status = "absent"
			case r < absentAt+20:
				status, minutes = "late", 2+sd.rng.IntN(14)
			case r < absentAt+35:
				status = "excused"
			}
			if stu == yusuf {
				status, minutes = "present", nil
				name := names[l.section]
				i, n, k := seen[name], total[name], targets[name]
				seen[name]++
				if n > 0 && (i+1)*k/n > i*k/n {
					status = "absent"
				}
			}
			switch status {
			case "present":
				present++
			case "absent":
				absent++
			case "late":
				late++
			default:
				excused++
			}
			note := ""
			if status == "excused" {
				note = "Reported by a guardian"
			}
			pending = append(pending, l.id, stu, l.date, status, minutes, note)
			if len(pending) >= markBatch*6 {
				flush()
			}
		}
		flush()
		sd.exec(`UPDATE lessons SET register_status='taken',taken_by=(SELECT id FROM users WHERE name='System'),taken_at=?,present_count=?,absent_count=?,late_count=?,excused_count=? WHERE id=?`,
			l.date+"T08:30:00Z", present, absent, late, excused, l.id)
	}
	flush()
}

// emmaFirstPeriod takes the first period of the clock day for Emma Haugen's group, with Emma
// absent and unexcused (F7).
func (sd *seeder) emmaFirstPeriod(today string) {
	var emma int64
	if err := sd.tx.QueryRow(`SELECT id FROM students WHERE first_name='Emma' AND last_name='Haugen'`).Scan(&emma); err != nil {
		return
	}
	var lesson, section int64
	err := sd.tx.QueryRow(`SELECT l.id,l.section_id FROM lessons l JOIN periods p ON p.id=l.period_id JOIN sections s ON s.id=l.section_id
		JOIN enrollments e ON e.section_id=l.section_id AND e.student_id=? AND e.status='enrolled'
		WHERE l.date=? AND p.number=1 AND l.status IN ('scheduled','substituted') AND l.register_status='none' AND s.name<>'Mathematics 10-2' LIMIT 1`, emma, today).Scan(&lesson, &section)
	if err != nil {
		return
	}
	present, absent := 0, 0
	rows, err := sd.tx.Query(`SELECT student_id FROM enrollments WHERE section_id=? AND status='enrolled'`, section)
	if err != nil {
		sd.err = err
		return
	}
	var ids []int64
	for rows.Next() {
		var id int64
		_ = rows.Scan(&id)
		ids = append(ids, id)
	}
	rows.Close()
	for _, id := range ids {
		status := "present"
		if id == emma {
			status = "absent"
			absent++
		} else {
			present++
		}
		sd.exec(`INSERT INTO attendance_marks(lesson_id,student_id,date,status) VALUES(?,?,?,?)`, lesson, id, today, status)
	}
	sd.exec(`UPDATE lessons SET register_status='taken',taken_by=(SELECT id FROM users WHERE name='System'),taken_at=?,present_count=?,absent_count=? WHERE id=?`,
		today+"T08:20:00Z", present, absent, lesson)
}

// noticeF6 gives one 10B student, not among the first three in name order, a notice that covers
// the clock day (F6). The notice routes arrive with S13.
func (sd *seeder) noticeF6(today string) {
	var id int64
	err := sd.tx.QueryRow(`SELECT id FROM students WHERE group_id=(SELECT id FROM groups WHERE name='10B') AND status='active'
		ORDER BY last_name,first_name,id LIMIT 1 OFFSET 3`).Scan(&id)
	if err != nil {
		return
	}
	end := day(sd.today.AddDate(0, 0, 1))
	sd.exec(`INSERT INTO absence_notices(student_id,from_date,to_date,reason,text,source,reported_by,recorded_by,recorded_at)
		VALUES(?,?,?,?,?,?,?,(SELECT id FROM users WHERE name='System'),?)`,
		id, today, end, "illness", "Fever, home for two days.", "office", "Guardian by phone", today+"T07:50:00Z")
}
