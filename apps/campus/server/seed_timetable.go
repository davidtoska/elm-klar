package main

import (
	"fmt"
	"math/rand/v2"
	"sort"
)

// The timetable seed of 3.4: meetings from the block grid, lessons for this year's terms
// without the no-school days, the rooms the sections still lack, and the planted faults.

type slot struct{ weekday, period int }

// blockSlots is the block grid of 3.4: the weekly slots of each block.
var blockSlots = map[string][]slot{
	"A": {{1, 1}, {1, 2}, {3, 3}, {4, 4}},
	"B": {{1, 3}, {1, 4}, {3, 4}, {4, 5}},
	"C": {{1, 5}, {1, 6}, {3, 5}, {4, 6}},
	"D": {{2, 1}, {2, 2}, {3, 6}, {5, 1}},
	"E": {{2, 3}, {2, 4}, {4, 1}, {5, 2}},
	"F": {{2, 5}, {2, 6}, {4, 2}, {5, 3}},
	"G": {{3, 1}, {3, 2}, {4, 3}, {5, 4}},
}

// blockDouble is the adjacent pair of each block that a double lesson uses.
var blockDouble = map[string]slot{"A": {1, 1}, "B": {1, 3}, "C": {1, 5}, "D": {2, 1}, "E": {2, 3}, "F": {2, 5}, "G": {3, 1}}

type ttSection struct {
	id, term, room    int64
	name, block, typ  string
	enrolled          int
	core, double      bool
	teachers          []int64
	noMeeting, locked bool
	fixture, staff    bool
}

type ttRoom struct {
	id       int64
	code, ty string
	capacity int
}

// fixtureSection names the sections the demo script and the fixtures rely on.
func fixtureSection(name string) bool {
	switch name {
	case "Mathematics 10-2", "Physics 11-1", "Science 9-2", "Spanish 10-1", "Chemistry 11-1", "Drama 9-1", "Mathematics R 11-1":
		return true
	}
	return false
}

func (sd *seeder) timetable() {
	if sd.err != nil {
		return
	}
	noSchool := sd.calendarEvents()
	secs := sd.ttSections()
	sd.ttRooms(secs)
	sd.ttMeetings(secs, noSchool)
	sd.ttPlant(secs)
	sd.ttLoads()
}

func (sd *seeder) latestTermIDs() []int64 {
	var ids []int64
	for _, t := range sd.terms {
		if t.latest {
			ids = append(ids, t.id)
		}
	}
	return ids
}

// currentSeedTerm is the term of this year that holds today.
func (sd *seeder) currentSeedTerm() termSpec {
	var first termSpec
	for _, t := range sd.terms {
		if !t.latest {
			continue
		}
		if first.id == 0 {
			first = t
		}
		if !sd.today.Before(t.start) && !sd.today.After(t.end) {
			return t
		}
	}
	return first
}

func (sd *seeder) ttSections() []*ttSection {
	ids := sd.latestTermIDs()
	args := make([]any, len(ids))
	for i, id := range ids {
		args[i] = id
	}
	rows, err := sd.tx.Query(`SELECT s.id,s.term_id,s.name,s.block,COALESCE(s.room_id,0),s.enrolled_count,s.group_id IS NOT NULL,c.double_lesson,
		COALESCE(c.requires_room_type,'classroom') FROM sections s JOIN courses c ON c.id=s.course_id
		WHERE s.term_id IN (`+placeholders(len(ids))+`) ORDER BY s.id`, args...)
	if err != nil {
		sd.err = err
		return nil
	}
	var out []*ttSection
	byID := map[int64]*ttSection{}
	for rows.Next() {
		s := &ttSection{}
		var dbl int
		if err = rows.Scan(&s.id, &s.term, &s.name, &s.block, &s.room, &s.enrolled, &s.core, &dbl, &s.typ); err != nil {
			rows.Close()
			sd.err = err
			return nil
		}
		s.double = dbl == 1
		out = append(out, s)
		byID[s.id] = s
	}
	rows.Close()
	rows, err = sd.tx.Query(`SELECT section_id,staff_id FROM section_teachers ORDER BY section_id, role, staff_id`)
	if err != nil {
		sd.err = err
		return nil
	}
	for rows.Next() {
		var sec, staff int64
		if err = rows.Scan(&sec, &staff); err != nil {
			rows.Close()
			sd.err = err
			return nil
		}
		if s := byID[sec]; s != nil {
			s.teachers = append(s.teachers, staff)
		}
	}
	rows.Close()
	ingrid, jonas := sd.staffIDs["Ingrid Solberg"], sd.staffIDs["Jonas Berg"]
	last := map[int64]*ttSection{}
	for _, s := range out {
		for _, t := range s.teachers {
			if t == ingrid || t == jonas {
				s.locked, s.staff = true, true
			}
		}
		if fixtureSection(s.name) {
			s.locked, s.fixture = true, true
		}
		if !s.core && !s.locked {
			last[s.term] = s
		}
	}
	for _, s := range last {
		s.noMeeting = true // "a section with no meeting" (3.4)
		s.locked = true
	}
	return out
}

// ttRooms gives a room to every section that the seed left without one and makes every room
// big enough for the section in it (the capacity fault is planted later, on purpose).
func (sd *seeder) ttRooms(secs []*ttSection) {
	if sd.err != nil {
		return
	}
	rows, err := sd.tx.Query(`SELECT id,code,type,capacity FROM rooms ORDER BY code`)
	if err != nil {
		sd.err = err
		return
	}
	var rooms []ttRoom
	for rows.Next() {
		var r ttRoom
		if sd.err = rows.Scan(&r.id, &r.code, &r.ty, &r.capacity); sd.err != nil {
			rows.Close()
			return
		}
		rooms = append(rooms, r)
	}
	rows.Close()
	busy := map[string]bool{} // term/block/room
	for _, s := range secs {
		if s.room != 0 {
			busy[fmt.Sprintf("%d/%s/%d", s.term, s.block, s.room)] = true
		}
	}
	taken := map[string]bool{}
	for _, r := range rooms {
		taken[r.code] = true
	}
	for _, s := range secs {
		if s.room != 0 {
			continue
		}
		for _, r := range rooms {
			k := fmt.Sprintf("%d/%s/%d", s.term, s.block, r.id)
			if r.ty != s.typ || busy[k] || r.code == "B205" || (r.ty == "classroom" && isHomeRoom(r.code, sd)) {
				continue
			}
			s.room = r.id
			break
		}
		if s.room == 0 {
			prefix := map[string]string{"lab": "B3%02d", "music": "C13%02d", "art": "C12%02d", "gym": "A0%02d", "classroom": "C2%02d", "hall": "H%02d"}[s.typ]
			code := ""
			for n := 1; code == ""; n++ {
				if c := fmt.Sprintf(prefix, n); !taken[c] {
					code = c
				}
			}
			taken[code] = true
			capacity := 28
			id := sd.exec(`INSERT INTO rooms(code,building,floor,capacity,type) VALUES(?,?,?,?,?)`, code, code[:1], int(code[1]-'0'), capacity, s.typ)
			rooms = append(rooms, ttRoom{id, code, s.typ, capacity})
			s.room = id
		}
		busy[fmt.Sprintf("%d/%s/%d", s.term, s.block, s.room)] = true
		sd.exec(`UPDATE sections SET room_id=? WHERE id=?`, s.room, s.id)
	}
	sd.exec(`UPDATE rooms SET capacity=MAX(capacity,COALESCE((SELECT MAX(enrolled_count) FROM sections WHERE room_id=rooms.id),0))`)
}

func (sd *seeder) periodIDs() map[int]int64 {
	out := map[int]int64{}
	rows, err := sd.tx.Query(`SELECT number,id FROM periods`)
	if err != nil {
		sd.err = err
		return out
	}
	defer rows.Close()
	for rows.Next() {
		var n int
		var id int64
		if sd.err = rows.Scan(&n, &id); sd.err != nil {
			return out
		}
		out[n] = id
	}
	return out
}

func (sd *seeder) ttMeetings(secs []*ttSection, noSchool map[string]bool) {
	if sd.err != nil {
		return
	}
	periods := sd.periodIDs()
	terms := map[int64]termSpec{}
	for _, t := range sd.terms {
		terms[t.id] = t
	}
	type meeting struct {
		id              int64
		sec             *ttSection
		weekday, period int
		length          int
	}
	var list []meeting
	for _, s := range secs {
		if s.noMeeting {
			continue
		}
		term := terms[s.term]
		add := func(w, p, l int) {
			id := sd.exec(`INSERT INTO meetings(section_id,weekday,period_id,length,room_id,effective_from) VALUES(?,?,?,?,?,?)`,
				s.id, w, periods[p], l, s.room, day(term.start))
			list = append(list, meeting{id, s, w, p, l})
		}
		if s.double {
			d := blockDouble[s.block]
			add(d.weekday, d.period, 2)
			for _, sl := range blockSlots[s.block] {
				if sl.weekday == d.weekday && (sl.period == d.period || sl.period == d.period+1) {
					continue
				}
				add(sl.weekday, sl.period, 1)
			}
			continue
		}
		for _, sl := range blockSlots[s.block] {
			add(sl.weekday, sl.period, 1)
		}
	}
	if sd.err != nil {
		return
	}
	stmt, err := sd.tx.Prepare(`INSERT INTO lessons(meeting_id,section_id,date,period_id,length,room_id,teacher_id,status,cancel_reason,substitute_id) VALUES(?,?,?,?,?,?,?,?,?,?)`)
	if err != nil {
		sd.err = err
		return
	}
	defer stmt.Close()
	rng := rand.New(rand.NewPCG(20260101, 8))
	small := sd.size.name == "small"
	from := sd.today.AddDate(0, 0, -10)
	reasons := []string{"Teacher away on a course", "Excursion", "Exam supervision", "Teacher ill"}
	for _, m := range list {
		term := terms[m.sec.term]
		if small && (term.status != "grading") {
			continue
		}
		first := term.start
		if small && first.Before(from) {
			first = from
		}
		for d := first; !d.After(term.end); d = d.AddDate(0, 0, 1) {
			if int(d.Weekday()) != m.weekday || noSchool[day(d)] {
				continue
			}
			status, reason := "scheduled", ""
			var sub any
			var teacher any
			if len(m.sec.teachers) > 0 {
				teacher = m.sec.teachers[0]
			}
			if !m.sec.locked && day(d) != day(sd.today) {
				switch r := rng.IntN(1000); {
				case r < 15:
					status, reason = "cancelled", reasons[rng.IntN(len(reasons))]
				case r < 35:
					status = "substituted"
					for k := 0; k < 8; k++ {
						c := sd.teachers[rng.IntN(len(sd.teachers))]
						if len(m.sec.teachers) > 0 && c != m.sec.teachers[0] && c != sd.staffIDs["Ingrid Solberg"] && c != sd.staffIDs["Jonas Berg"] {
							sub = c
							break
						}
					}
					if sub == nil {
						status = "scheduled"
					}
				}
			}
			if _, err := stmt.Exec(m.id, m.sec.id, day(d), periods[m.period], m.length, m.sec.room, teacher, status, reason, sub); err != nil {
				sd.err = err
				return
			}
		}
	}
}

// ttPlant plants the three faults of 3.4 in the current term: one room booked twice, one
// teacher booked twice, one section in a room smaller than its enrolment.
func (sd *seeder) ttPlant(secs []*ttSection) {
	if sd.err != nil {
		return
	}
	term := sd.currentSeedTerm()
	var pool []*ttSection
	for _, s := range secs {
		if s.term == term.id && !s.fixture && !s.staff && !s.noMeeting && s.typ == "classroom" && len(s.teachers) == 1 {
			pool = append(pool, s)
		}
	}
	sort.Slice(pool, func(i, j int) bool { return pool[i].id < pool[j].id })
	var roomHost, roomGuest, teachHost, teachGuest, tight *ttSection
	var roomCap int
	for _, a := range pool {
		for _, b := range pool {
			if roomHost == nil && a.block == b.block && a.room != b.room && a.id < b.id {
				if err := sd.tx.QueryRow(`SELECT capacity FROM rooms WHERE id=?`, a.room).Scan(&roomCap); err == nil && b.enrolled <= roomCap {
					roomHost, roomGuest = a, b
				}
			}
		}
	}
	for _, a := range pool {
		for _, b := range pool {
			if teachHost == nil && roomHost != nil && a.block == b.block && a.id < b.id && a.teachers[0] != b.teachers[0] &&
				a != roomHost && a != roomGuest && b != roomHost && b != roomGuest {
				teachHost, teachGuest = a, b
			}
		}
	}
	for _, s := range pool {
		if tight == nil && s.enrolled >= 3 && s != roomHost && s != roomGuest && s != teachHost && s != teachGuest {
			tight = s
		}
	}
	if roomHost == nil || teachHost == nil || tight == nil {
		sd.err = fmt.Errorf("seed: the planted timetable faults need three free elective sections (%d in the pool)", len(pool))
		return
	}
	sd.exec(`UPDATE sections SET room_id=? WHERE id=?`, roomHost.room, roomGuest.id)
	sd.exec(`UPDATE meetings SET room_id=? WHERE section_id=?`, roomHost.room, roomGuest.id)
	sd.exec(`UPDATE lessons SET room_id=? WHERE section_id=?`, roomHost.room, roomGuest.id)
	sd.exec(`UPDATE section_teachers SET staff_id=? WHERE section_id=?`, teachHost.teachers[0], teachGuest.id)
	sd.exec(`UPDATE lessons SET teacher_id=? WHERE section_id=?`, teachHost.teachers[0], teachGuest.id)
	var code string
	for n := 6; code == ""; n++ {
		c := fmt.Sprintf("B2%02d", n)
		var used int
		if sd.err = sd.tx.QueryRow(`SELECT count(*) FROM rooms WHERE code=?`, c).Scan(&used); sd.err != nil {
			return
		}
		if used == 0 {
			code = c
		}
	}
	room := sd.exec(`INSERT INTO rooms(code,building,floor,capacity,type) VALUES(?,?,?,?,?)`, code, "B", 2, tight.enrolled-2, "classroom")
	sd.exec(`UPDATE sections SET room_id=? WHERE id=?`, room, tight.id)
	sd.exec(`UPDATE meetings SET room_id=? WHERE section_id=?`, room, tight.id)
	sd.exec(`UPDATE lessons SET room_id=? WHERE section_id=?`, room, tight.id)
}

// ttLoads keeps every teacher within max_weekly_lessons except three part-time teachers,
// whose limit is set one below their load (the over-loaded teachers of the clash report).
func (sd *seeder) ttLoads() {
	if sd.err != nil {
		return
	}
	term := sd.currentSeedTerm()
	rows, err := sd.tx.Query(`SELECT t.staff_id,SUM(m.length),st.max_weekly_lessons FROM meetings m
		JOIN sections s ON s.id=m.section_id JOIN section_teachers t ON t.section_id=s.id JOIN staff st ON st.id=t.staff_id
		WHERE s.term_id=? GROUP BY t.staff_id ORDER BY SUM(m.length) DESC, t.staff_id`, term.id)
	if err != nil {
		sd.err = err
		return
	}
	type load struct {
		staff        int64
		lessons, max int
	}
	var loads []load
	for rows.Next() {
		var l load
		if sd.err = rows.Scan(&l.staff, &l.lessons, &l.max); sd.err != nil {
			rows.Close()
			return
		}
		loads = append(loads, l)
	}
	rows.Close()
	ingrid, jonas := sd.staffIDs["Ingrid Solberg"], sd.staffIDs["Jonas Berg"]
	planted := 0
	for _, l := range loads {
		if planted < 3 && l.staff != ingrid && l.staff != jonas && l.lessons >= 4 {
			sd.exec(`UPDATE staff SET max_weekly_lessons=? WHERE id=?`, l.lessons-1, l.staff)
			planted++
		} else if l.lessons > l.max {
			sd.exec(`UPDATE staff SET max_weekly_lessons=? WHERE id=?`, l.lessons, l.staff)
		}
	}
	if sd.err == nil && planted < 3 {
		sd.err = fmt.Errorf("seed: only %d teachers could be planted as over-loaded", planted)
	}
}
