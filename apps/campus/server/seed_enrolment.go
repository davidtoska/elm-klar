package main

import (
	"fmt"
	"sort"
	"strings"
	"time"
)

// The enrolment seed of 3.4: core sections take their homeroom group, electives fill free
// blocks, closed terms have final marks, Term 2 has waiting lists, and fixture F3.

type seedStudent struct {
	id     int64
	year   int
	group  string // "11B", "" without a group
	active bool
}

type seedSection struct {
	id, term       int64
	name, block    string
	group          string // core: the group that takes it
	capacity, year int
	core           bool
}

func (sd *seeder) enrolments() {
	if sd.err != nil {
		return
	}
	sd.fixtureF2Sections()
	sd.fixtureF5Course()
	if sd.err != nil {
		return
	}
	var students []seedStudent
	rows, err := sd.tx.Query(`SELECT st.id,st.year_level,COALESCE(g.name,''),st.status FROM students st LEFT JOIN groups g ON g.id=st.group_id
		WHERE st.status IN ('active','leave') ORDER BY st.id`)
	if err != nil {
		sd.err = err
		return
	}
	for rows.Next() {
		var s seedStudent
		var status string
		if sd.err = rows.Scan(&s.id, &s.year, &s.group, &status); sd.err != nil {
			rows.Close()
			return
		}
		s.active = status == "active"
		students = append(students, s)
	}
	rows.Close()
	sections := map[int64][]seedSection{}
	rows, err = sd.tx.Query(`SELECT s.id,s.term_id,s.name,s.block,COALESCE(g.name,''),s.capacity,c.year_level,c.kind
		FROM sections s JOIN courses c ON c.id=s.course_id LEFT JOIN groups g ON g.id=s.group_id ORDER BY s.id`)
	if err != nil {
		sd.err = err
		return
	}
	for rows.Next() {
		var s seedSection
		var kind string
		if sd.err = rows.Scan(&s.id, &s.term, &s.name, &s.block, &s.group, &s.capacity, &s.year, &kind); sd.err != nil {
			rows.Close()
			return
		}
		s.core = kind == "core" && s.group != ""
		sections[s.term] = append(sections[s.term], s)
	}
	rows.Close()
	small := sd.size.name == "small"
	for _, term := range sd.terms {
		at := formatMoment(enrolledOn(term.start, sd.today))
		// who the students were in that term: a year younger last year, same group letter
		shift := 0
		if !term.latest {
			shift = 1
		}
		groupThen := func(s seedStudent) string {
			if s.group == "" {
				return ""
			}
			return fmt.Sprintf("%d%s", s.year-shift, s.group[len(s.group)-1:])
		}
		var who []seedStudent
		for _, s := range students {
			if !term.latest && (s.year-shift < 8 || (small && len(who) >= 16) || (small && s.year < 10)) {
				continue
			}
			who = append(who, s)
		}
		busy := map[int64]map[string]bool{}
		count := map[int64]int{}
		waiting := map[int64]int{}
		put := func(student int64, sec seedSection, status string) {
			var position any
			kind := "enrolled"
			if status == "waitlisted" {
				waiting[sec.id]++
				position, kind = waiting[sec.id], "waitlisted"
			} else {
				count[sec.id]++
				if busy[student] == nil {
					busy[student] = map[string]bool{}
				}
				busy[student][sec.block] = true
			}
			var mark, bp any
			if status == "completed" {
				m := []string{"2", "3", "3", "4", "4", "4", "5", "5", "6", "1"}[sd.rng.IntN(10)]
				if sd.chance(1) {
					m = "IV"
				} else {
					bp = 2000 + 1300*int(m[0]-'1') + sd.rng.IntN(1200)
				}
				mark = m
			}
			id := sd.exec(`INSERT INTO enrollments(section_id,student_id,status,waitlist_position,enrolled_at,final_percent_bp,final_mark) VALUES(?,?,?,?,?,?,?)`,
				sec.id, student, status, position, at, bp, mark)
			sd.exec(`INSERT INTO enrollment_events(enrollment_id,at,kind,note) VALUES(?,?,?,'')`, id, at, kind)
		}
		placed := "enrolled"
		if term.status == "closed" {
			placed = "completed"
		}
		for _, sec := range sections[term.id] {
			if !sec.core {
				continue
			}
			for _, s := range who {
				if groupThen(s) == sec.group {
					put(s.id, sec, placed)
				}
			}
		}
		if term.latest {
			sd.fixtureF2(sections[term.id], who, busy, put, small)
		}
		var drama seedSection
		if term.status == "open" {
			sd.fixtureF3(sections[term.id], who, busy, put)
			drama = sd.fixtureF4(sections[term.id], who, busy)
		}
		// electives: each student takes up to two (one at the small seed) in blocks that are free
		limit := 2
		if small {
			limit = 1
		}
		for i, s := range who {
			if !s.active && term.latest {
				continue
			}
			taken := 0
			list := sections[term.id]
			for k := range list {
				sec := list[(k+i)%len(list)]
				if sec.core || sec.year != s.year-shift || busy[s.id][sec.block] || taken >= limit || sd.isFixtureSection(sec, term) {
					continue
				}
				if term.latest && sec.name == "Spanish 10-1" && groupThen(s) == "10B" {
					continue // F2: only the students it placed
				}
				if term.status == "open" && sec.name == "Mathematics R 11-1" {
					if count[sec.id] < sec.capacity-2 {
						put(s.id, sec, placed) // F5: places stay left, nobody waits
						taken++
					}
				} else if count[sec.id] < sec.capacity {
					put(s.id, sec, placed)
					taken++
				} else if term.status == "open" && waiting[sec.id] < 4 && sec.id != drama.id && sd.chance(30) {
					put(s.id, sec, "waitlisted")
				}
			}
		}
		if drama.id != 0 {
			// F4: exactly one free place, whatever the fill left
			sd.exec(`UPDATE sections SET capacity=? WHERE id=?`, count[drama.id]+1, drama.id)
		}
	}
	sd.fixtureF5Student()
	// a few drops in the grading term (2 %), then the counts of 3.2
	sd.exec(`UPDATE enrollments SET status='dropped',dropped_at=enrolled_at WHERE status='enrolled' AND id%50=7
		AND section_id IN (SELECT s.id FROM sections s JOIN terms t ON t.id=s.term_id WHERE t.status='grading' AND s.group_id IS NULL AND s.name<>'Spanish 10-1')`)
	sd.exec(`INSERT INTO enrollment_events(enrollment_id,at,kind,note) SELECT id,dropped_at,'dropped','' FROM enrollments WHERE status='dropped'`)
	sd.exec(`UPDATE sections SET
		enrolled_count=(SELECT count(*) FROM enrollments WHERE section_id=sections.id AND status IN ('enrolled','completed')),
		waitlist_count=(SELECT count(*) FROM enrollments WHERE section_id=sections.id AND status='waitlisted')`)
}

// fixtureF4: in Term 2 Drama 9-1 will have exactly one free place, and Nora Vik and Elias Moe
// (Year 9) have its block free and are not in it. They are two Year 9 students with the block
// free after the core sections; the block is then kept free for them in the elective fill.
func (sd *seeder) fixtureF4(list []seedSection, who []seedStudent, busy map[int64]map[string]bool) seedSection {
	var drama seedSection
	for _, s := range list {
		if s.name == "Drama 9-1" {
			drama = s
		}
	}
	if drama.id == 0 || sd.err != nil {
		return drama
	}
	var free []seedStudent
	for _, s := range who {
		if s.year == 9 && s.active && !busy[s.id][drama.block] {
			free = append(free, s)
		}
	}
	if len(free) < 2 {
		sd.err = fmt.Errorf("seed: F4 needs two Year 9 students with block %s free (%d)", drama.block, len(free))
		return drama
	}
	for i, name := range [][2]string{{"Nora", "Vik"}, {"Elias", "Moe"}} {
		s := free[len(free)-1-i]
		sd.exec(`UPDATE students SET first_name=?,last_name=?,sort_name=?,email=? WHERE id=?`, name[0], name[1],
			strings.ToLower(name[1]+" "+name[0]), fmt.Sprintf("%s.%s%d@students.solbakken.example", strings.ToLower(name[0]), strings.ToLower(name[1]), s.id), s.id)
		if busy[s.id] == nil {
			busy[s.id] = map[string]bool{}
		}
		busy[s.id][drama.block] = true
	}
	return drama
}

// enrolledOn is when a term's students were enrolled: 09:00 on its first day, and for a term that has not
// started three weeks before today, when its enrolment opened.
func enrolledOn(start, today time.Time) time.Time {
	if !start.Before(today) {
		start = today.AddDate(0, 0, -21)
	}
	return time.Date(start.Year(), start.Month(), start.Day(), 9, 0, 0, 0, schoolZone)
}

func (sd *seeder) isFixtureSection(sec seedSection, term termSpec) bool {
	return term.status == "open" && sec.name == "Chemistry 11-1"
}

// fixtureF3: in Term 2 Chemistry 11-1 is full and three wait. The first, Jonas Lie, has the
// block free; the second and third have a core section in it (they clash).
func (sd *seeder) fixtureF3(list []seedSection, who []seedStudent, busy map[int64]map[string]bool, put func(int64, seedSection, string)) {
	var chem seedSection
	for _, s := range list {
		if s.name == "Chemistry 11-1" {
			chem = s
		}
	}
	if chem.id == 0 || sd.err != nil {
		return
	}
	var free, clash []seedStudent
	for _, s := range who {
		if s.year != 11 || !s.active {
			continue
		}
		if busy[s.id][chem.block] {
			clash = append(clash, s)
		} else {
			free = append(free, s)
		}
	}
	if len(free) < 2 || len(clash) < 2 {
		sd.err = fmt.Errorf("seed: F3 needs two free and two clashing Year 11 students (%d, %d)", len(free), len(clash))
		return
	}
	jonas := free[len(free)-1]
	free = free[:len(free)-1]
	if len(free) > chem.capacity {
		free = free[:chem.capacity]
	}
	if len(free) < chem.capacity {
		chem.capacity = len(free)
		sd.exec(`UPDATE sections SET capacity=? WHERE id=?`, chem.capacity, chem.id)
	}
	for _, s := range free {
		put(s.id, chem, "enrolled")
	}
	put(jonas.id, chem, "waitlisted")
	put(clash[0].id, chem, "waitlisted")
	put(clash[1].id, chem, "waitlisted")
	sd.exec(`UPDATE students SET first_name='Jonas',last_name='Lie',sort_name=?,email=? WHERE id=?`,
		strings.ToLower("Lie Jonas"), fmt.Sprintf("jonas.lie%d@students.solbakken.example", jonas.id), jonas.id)
	// Jonas keeps the block free: the elective fill must not give it to him
	if busy[jonas.id] == nil {
		busy[jonas.id] = map[string]bool{}
	}
	busy[jonas.id][chem.block] = true
}

// fixtureF2Sections: Spanish 10-1 of this year's terms moves to block C, where the 10B students
// have no core section and room B204 is free. Its teacher and room are swapped with a free one
// afterwards, so no other section changes block and the random sequence is untouched.
func (sd *seeder) fixtureF2Sections() {
	if sd.err != nil {
		return
	}
	for _, term := range sd.terms {
		if !term.latest || sd.err != nil {
			continue
		}
		var sec, course int64
		var block string
		var room *int64
		err := sd.tx.QueryRow(`SELECT id,block,room_id,course_id FROM sections WHERE name='Spanish 10-1' AND term_id=?`, term.id).Scan(&sec, &block, &room, &course)
		if err != nil {
			sd.err = fmt.Errorf("seed: F2 needs Spanish 10-1 in %s: %w", term.name, err)
			return
		}
		sd.exec(`UPDATE sections SET block='C' WHERE id=?`, sec)
		var teacher int64
		if err = sd.tx.QueryRow(`SELECT staff_id FROM section_teachers WHERE section_id=? AND role='primary'`, sec).Scan(&teacher); err != nil {
			sd.err = err
			return
		}
		var clashes int
		sd.err = sd.tx.QueryRow(`SELECT count(*) FROM section_teachers t JOIN sections s ON s.id=t.section_id WHERE t.staff_id=? AND s.term_id=? AND s.block='C' AND s.id<>?`, teacher, term.id, sec).Scan(&clashes)
		if sd.err == nil && clashes > 0 {
			// swap teachers with a single-teacher elective of another block that both can take
			var other, newTeacher int64
			err = sd.tx.QueryRow(`SELECT s.id,t.staff_id FROM sections s JOIN section_teachers t ON t.section_id=s.id
				WHERE s.term_id=? AND s.group_id IS NULL AND s.id<>? AND s.block<>'C' AND t.role='primary' AND t.staff_id<>?
				AND t.staff_id<>? AND (SELECT count(*) FROM section_teachers x WHERE x.section_id=s.id)=1
				AND NOT EXISTS (SELECT 1 FROM section_teachers x JOIN sections y ON y.id=x.section_id WHERE x.staff_id=t.staff_id AND y.term_id=s.term_id AND y.block='C')
				AND NOT EXISTS (SELECT 1 FROM section_teachers x JOIN sections y ON y.id=x.section_id WHERE x.staff_id=? AND y.term_id=s.term_id AND y.block=s.block AND y.id<>?)
				ORDER BY s.id LIMIT 1`, term.id, sec, teacher, sd.staffIDs["Jonas Berg"], teacher, sec).Scan(&other, &newTeacher)
			if err != nil {
				sd.err = fmt.Errorf("seed: F2 finds no teacher for Spanish 10-1 in block C: %w", err)
				return
			}
			sd.exec(`UPDATE section_teachers SET staff_id=? WHERE section_id=?`, newTeacher, sec)
			sd.exec(`UPDATE section_teachers SET staff_id=? WHERE section_id=?`, teacher, other)
		}
		var roomClash int
		if room != nil {
			sd.err = sd.tx.QueryRow(`SELECT count(*) FROM sections WHERE term_id=? AND block='C' AND room_id=? AND id<>?`, term.id, *room, sec).Scan(&roomClash)
		}
		if sd.err == nil && roomClash > 0 {
			codes := []string{}
			for code, typ := range sd.roomType {
				if typ == "classroom" && code != "B205" && code != "B204" {
					codes = append(codes, code)
				}
			}
			sort.Strings(codes)
			chosen := int64(0)
			for _, code := range codes {
				var used int
				if sd.err = sd.tx.QueryRow(`SELECT count(*) FROM sections WHERE term_id=? AND block='C' AND room_id=?`, term.id, sd.rooms[code]).Scan(&used); sd.err != nil {
					return
				}
				if used == 0 {
					chosen = sd.rooms[code]
					break
				}
			}
			if chosen == 0 {
				sd.err = fmt.Errorf("seed: F2 finds no free room for Spanish 10-1 in block C")
				return
			}
			sd.exec(`UPDATE sections SET room_id=? WHERE id=?`, chosen, sec)
		}
		_ = course
	}
}

// fixtureF2: exactly 14 students of 10B (2 at the small seed) are in Spanish 10-1 of the
// term; the elective fill keeps the rest of 10B out of it.
func (sd *seeder) fixtureF2(list []seedSection, who []seedStudent, busy map[int64]map[string]bool, put func(int64, seedSection, string), small bool) {
	var spanish seedSection
	for _, s := range list {
		if s.name == "Spanish 10-1" {
			spanish = s
		}
	}
	if spanish.id == 0 || sd.err != nil {
		return
	}
	want := 14
	if small {
		want = 2
	}
	placed := 0
	for _, s := range who {
		if placed == want {
			break
		}
		if s.year == 10 && s.active && s.group == "10B" && !busy[s.id][spanish.block] {
			put(s.id, spanish, "enrolled")
			placed++
		}
	}
	if placed < want {
		sd.err = fmt.Errorf("seed: F2 needs %d students of 10B with block %s free (%d)", want, spanish.block, placed)
	}
}

// fixtureF5Course: Year 11 elective without a special room becomes "Mathematics R 11", which
// needs MAT10 with mark 4. It replaces a course, so the number of courses stays what 3.4 says.
func (sd *seeder) fixtureF5Course() {
	if sd.err != nil {
		return
	}
	var id int64
	var oldTitle string
	err := sd.tx.QueryRow(`SELECT c.id,c.title FROM courses c WHERE c.year_level=11 AND c.kind='elective' AND c.code<>'CHE11' AND c.requires_room_type IS NULL
		AND EXISTS (SELECT 1 FROM sections s JOIN terms t ON t.id=s.term_id WHERE s.course_id=c.id AND t.status='open') ORDER BY c.id DESC LIMIT 1`).Scan(&id, &oldTitle)
	if err != nil {
		sd.err = fmt.Errorf("seed: F5 needs a Year 11 elective to replace: %w", err)
		return
	}
	var mat10 int64
	if sd.err = sd.tx.QueryRow(`SELECT id FROM courses WHERE code='MAT10'`).Scan(&mat10); sd.err != nil {
		return
	}
	sd.exec(`UPDATE courses SET code='MATR11',title='Mathematics R',department_id=?,description='Mathematics R for Year 11.' WHERE id=?`, sd.departments["Mathematics"], id)
	sd.exec(`UPDATE sections SET name='Mathematics R'||substr(name,length(?)+1) WHERE course_id=?`, oldTitle, id)
	sd.exec(`DELETE FROM course_prerequisites WHERE course_id=?`, id)
	sd.exec(`INSERT INTO course_prerequisites(course_id,requires_course_id,min_mark,allow_concurrent) VALUES(?,?,4,0)`, id, mat10)
	for i := range sd.courseList {
		if sd.courseList[i].id == id {
			sd.courseList[i].def.title, sd.courseList[i].def.prefix, sd.courseList[i].def.dept = "Mathematics R", "MATR", "Mathematics"
		}
	}
}

// fixtureF5Student: Selma Aas (Year 11) has the block of Mathematics R 11-1 free in Term 2 and
// mark 3 in MAT10 last year, one below the prerequisite's 4.
func (sd *seeder) fixtureF5Student() {
	if sd.err != nil {
		return
	}
	var sec, course int64
	var block string
	var term int64
	err := sd.tx.QueryRow(`SELECT s.id,s.block,s.course_id,s.term_id FROM sections s JOIN terms t ON t.id=s.term_id WHERE s.name='Mathematics R 11-1' AND t.status='open'`).Scan(&sec, &block, &course, &term)
	if err != nil {
		sd.err = fmt.Errorf("seed: F5 needs Mathematics R 11-1 in the open term: %w", err)
		return
	}
	var student int64
	err = sd.tx.QueryRow(`SELECT st.id FROM students st WHERE st.year_level=11 AND st.status='active' AND st.group_id IS NOT NULL
		AND NOT EXISTS (SELECT 1 FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE e.student_id=st.id AND e.status IN ('enrolled','waitlisted') AND s.term_id=? AND (s.block=? OR s.course_id=?))
		AND NOT EXISTS (SELECT 1 FROM enrollments e WHERE e.student_id=st.id AND e.status='waitlisted')
		ORDER BY EXISTS (SELECT 1 FROM enrollments e JOIN sections s ON s.id=e.section_id JOIN courses c ON c.id=s.course_id WHERE e.student_id=st.id AND e.status='completed' AND c.code='MAT10') DESC, st.id DESC LIMIT 1`,
		term, block, course).Scan(&student)
	if err != nil {
		sd.err = fmt.Errorf("seed: F5 needs a Year 11 student with block %s free: %w", block, err)
		return
	}
	sd.exec(`UPDATE students SET last_name='Lund',sort_name='lund '||lower(first_name) WHERE first_name='Selma' AND last_name='Aas' AND id<>?`, student)
	sd.exec(`UPDATE students SET first_name='Selma',last_name='Aas',sort_name='aas selma',email=? WHERE id=?`, fmt.Sprintf("selma.aas%d@students.solbakken.example", student), student)
	var done int
	if sd.err = sd.tx.QueryRow(`SELECT count(*) FROM enrollments e JOIN sections s ON s.id=e.section_id JOIN courses c ON c.id=s.course_id WHERE e.student_id=? AND e.status='completed' AND c.code='MAT10'`, student).Scan(&done); sd.err != nil {
		return
	}
	if done > 0 {
		sd.exec(`UPDATE enrollments SET final_mark='3',final_percent_bp=5200 WHERE student_id=? AND status='completed' AND section_id IN (SELECT s.id FROM sections s JOIN courses c ON c.id=s.course_id WHERE c.code='MAT10')`, student)
		return
	}
	// no history in the small seed: she completed the first MAT10 section of last year's first term
	var old, oldTerm int64
	if sd.err = sd.tx.QueryRow(`SELECT s.id,s.term_id FROM sections s JOIN courses c ON c.id=s.course_id JOIN terms t ON t.id=s.term_id WHERE c.code='MAT10' AND t.status='closed' ORDER BY s.id LIMIT 1`).Scan(&old, &oldTerm); sd.err != nil {
		return
	}
	sd.exec(`UPDATE sections SET capacity=capacity+1 WHERE id=? AND capacity<=(SELECT count(*) FROM enrollments WHERE section_id=? AND status IN ('enrolled','completed'))`, old, old)
	at := ""
	for _, t := range sd.terms {
		if t.id == oldTerm {
			at = formatMoment(time.Date(t.start.Year(), t.start.Month(), t.start.Day(), 9, 0, 0, 0, schoolZone))
		}
	}
	id := sd.exec(`INSERT INTO enrollments(section_id,student_id,status,enrolled_at,final_percent_bp,final_mark) VALUES(?,?,'completed',?,5200,'3')`, old, student, at)
	sd.exec(`INSERT INTO enrollment_events(enrollment_id,at,kind,note) VALUES(?,?,'enrolled','')`, id, at)
}
