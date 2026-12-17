package main

import "database/sql"

// seedCover plants F-cover (S27): two teachers away on the clock day. One has all their lessons
// covered, the other has exactly one lesson without cover. Ingrid and Jonas stay present (the
// browser journeys use them). Needs the timetable and the staff rows.
func (sd *seeder) cover() {
	if sd.err != nil {
		return
	}
	today := day(sd.today)
	rows, err := sd.tx.Query(`SELECT l.id,l.teacher_id,p.number,l.length,COALESCE(co.department_id,0) FROM lessons l JOIN periods p ON p.id=l.period_id
		JOIN sections s ON s.id=l.section_id JOIN courses co ON co.id=s.course_id
		WHERE l.date=? AND l.status='scheduled' AND l.teacher_id IS NOT NULL AND l.substitute_id IS NULL AND l.teacher_id NOT IN (?,?)
		ORDER BY l.teacher_id,p.number,l.id`, today, sd.staffIDs["Ingrid Solberg"], sd.staffIDs["Jonas Berg"])
	if err != nil {
		sd.err = err
		return
	}
	type lesson struct {
		id, teacher, dept int64
		period, length    int
	}
	byTeacher := map[int64][]lesson{}
	var order []int64
	for rows.Next() {
		var l lesson
		if err = rows.Scan(&l.id, &l.teacher, &l.period, &l.length, &l.dept); err != nil {
			rows.Close()
			sd.err = err
			return
		}
		if _, ok := byTeacher[l.teacher]; !ok {
			order = append(order, l.teacher)
		}
		byTeacher[l.teacher] = append(byTeacher[l.teacher], l)
	}
	rows.Close()
	if len(order) < 2 {
		return
	}
	absent := order[:2]
	for _, t := range absent {
		sd.exec(`INSERT INTO staff_absences(staff_id,from_date,to_date,reason,note,recorded_at) VALUES(?,?,?,?,?,?)`,
			t, today, today, "illness", "", formatMoment(sd.today))
	}
	for i, t := range absent {
		list := byTeacher[t]
		keep := 0
		if i == 1 { // the second teacher keeps their last lesson uncovered
			keep = 1
		}
		for _, l := range list[:len(list)-keep] {
			var sub int64
			err := sd.tx.QueryRow(`SELECT st.id FROM staff st WHERE st.kind='teacher' AND st.active=1 AND st.id NOT IN (?,?,?)
				AND NOT EXISTS (SELECT 1 FROM staff_absences a WHERE a.staff_id=st.id AND ? BETWEEN a.from_date AND a.to_date)
				AND NOT EXISTS (SELECT 1 FROM lessons o JOIN periods op ON op.id=o.period_id WHERE o.date=? AND o.status<>'cancelled'
				  AND COALESCE(o.substitute_id,o.teacher_id)=st.id AND op.number<?+? AND ?<op.number+o.length)
				ORDER BY COALESCE(st.department_id,0)=? DESC,st.id LIMIT 1`,
				absent[0], absent[1], sd.staffIDs["Ingrid Solberg"], today, today, l.period, l.length, l.period, l.dept).Scan(&sub)
			if err == sql.ErrNoRows {
				continue
			}
			if err != nil {
				sd.err = err
				return
			}
			sd.exec(`UPDATE lessons SET substitute_id=?,status='substituted',version=version+1 WHERE id=?`, sub, l.id)
		}
	}
}
