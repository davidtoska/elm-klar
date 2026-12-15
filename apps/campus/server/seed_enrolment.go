package main

import (
	"fmt"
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
		at := formatMoment(time.Date(term.start.Year(), term.start.Month(), term.start.Day(), 9, 0, 0, 0, schoolZone))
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
				if count[sec.id] < sec.capacity {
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
	// a few drops in the grading term (2 %), then the counts of 3.2
	sd.exec(`UPDATE enrollments SET status='dropped',dropped_at=enrolled_at WHERE status='enrolled' AND id%50=7
		AND section_id IN (SELECT s.id FROM sections s JOIN terms t ON t.id=s.term_id WHERE t.status='grading' AND s.group_id IS NULL)`)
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
