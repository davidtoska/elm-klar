package main

import (
	"fmt"
	"sort"
)

// The read side of the clash rules (5.2): what the timetable of a term already breaks.
// Two meetings overlap when they are on the same weekday, their period ranges meet (a
// double lesson covers two periods) and their effective dates meet. termClashes is the one
// place that decides this; the write side of S10 shares its overlap condition.

// roomWord is a type of room in a sentence: English with its article, and Norwegian.
func roomWord(lang int, kind string) string {
	if words, known := map[string][2]string{
		"classroom": {"a classroom", "klasserom"}, "lab": {"a laboratory", "laboratorium"}, "gym": {"a gym", "gymsal"},
		"music": {"a music room", "musikkrom"}, "art": {"an art room", "formingsrom"}, "hall": {"a hall", "aula"},
	}[kind]; known {
		return words[lang]
	}
	return kind
}

type clash struct {
	Kind       string  `json:"kind"` // room, teacher, students, capacity, roomType
	Message    string  `json:"message"`
	SectionIDs []int64 `json:"sectionIds"`
	RoomID     int64   `json:"roomId,omitempty"`
	StaffID    int64   `json:"staffId,omitempty"`
	Count      int     `json:"count,omitempty"`
	Soft       bool    `json:"soft,omitempty"`
	// Where to look at it (the report only): the first lesson at or after today in which the
	// clash happens, as a date and period, with the building and the page of rooms holding the room.
	Date     string `json:"date,omitempty"`
	Period   int    `json:"period,omitempty"`
	Building string `json:"building,omitempty"`
	RoomPage int    `json:"roomPage,omitempty"`
}

// slotOf is what the overlap condition reads of a meeting.
type slotOf struct {
	section, room       int64 // room 0: no room
	weekday, first, end int   // period numbers, end is the one after the last
	from, to            string
}

// overlaps lists every pair of meetings of two different sections of the term in the same slot. The pairs are
// made here and not in SQL: a self-join of the meetings took over a second at the full seed.
func overlaps(db DB, term int64) ([][2]slotOf, error) {
	rows, err := db.Query(`SELECT m.section_id,COALESCE(m.room_id,0),m.weekday,p.number,p.number+m.length,m.effective_from,COALESCE(m.effective_to,'9999-12-31')
		FROM meetings m JOIN sections s ON s.id=m.section_id JOIN periods p ON p.id=m.period_id WHERE s.term_id=? AND s.status<>'cancelled' ORDER BY m.id`, term)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	days := map[int][]slotOf{}
	for rows.Next() {
		var m slotOf
		if err = rows.Scan(&m.section, &m.room, &m.weekday, &m.first, &m.end, &m.from, &m.to); err != nil {
			return nil, err
		}
		days[m.weekday] = append(days[m.weekday], m)
	}
	out := [][2]slotOf{}
	for _, day := range days {
		for i, x := range day {
			for _, y := range day[i+1:] {
				if x.section != y.section && x.first < y.end && y.first < x.end && x.from <= y.to && y.from <= x.to {
					if x.section > y.section {
						out = append(out, [2]slotOf{y, x})
					} else {
						out = append(out, [2]slotOf{x, y})
					}
				}
			}
		}
	}
	return out, rows.Err()
}

type sectionPair struct{ a, b, other int64 }

// sorted answers each pair once, in the order of the sections.
func sorted(found map[sectionPair]bool) []sectionPair {
	out := make([]sectionPair, 0, len(found))
	for p := range found {
		out = append(out, p)
	}
	sort.Slice(out, func(i, j int) bool {
		x, y := out[i], out[j]
		return x.a < y.a || x.a == y.a && (x.b < y.b || x.b == y.b && x.other < y.other)
	})
	return out
}

// membersOf reads who belongs to each section: rows of (section, person).
func membersOf(db DB, query string, term int64) (map[int64][]int64, error) {
	rows, err := db.Query(query, term)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64][]int64{}
	for rows.Next() {
		var section, person int64
		if err = rows.Scan(&section, &person); err != nil {
			return nil, err
		}
		out[section] = append(out[section], person)
	}
	return out, rows.Err()
}

// common is who stands in both lists.
func common(x, y []int64) []int64 {
	in, out := map[int64]bool{}, []int64{}
	for _, id := range x {
		in[id] = true
	}
	for _, id := range y {
		if in[id] {
			out = append(out, id)
			delete(in, id)
		}
	}
	return out
}

func nameMap(db DB, query string, args ...any) (map[int64]string, error) {
	rows, err := db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64]string{}
	for rows.Next() {
		var id int64
		var n string
		if err = rows.Scan(&id, &n); err != nil {
			return nil, err
		}
		out[id] = n
	}
	return out, rows.Err()
}

// termClashes lists the clashes of one term, each once per pair of sections (or per section).
func termClashes(c *Ctx, term int64) ([]clash, error) {
	names, err := nameMap(c.DB, `SELECT id,name FROM sections WHERE term_id=?`, term)
	if err != nil {
		return nil, err
	}
	rooms, err := nameMap(c.DB, `SELECT id,code FROM rooms`)
	if err != nil {
		return nil, err
	}
	staff, err := nameMap(c.DB, `SELECT id,first_name||' '||last_name FROM staff`)
	if err != nil {
		return nil, err
	}
	out := []clash{}
	slots, err := overlaps(c.DB, term)
	if err != nil {
		return nil, err
	}
	teachersOf, err := membersOf(c.DB, `SELECT t.section_id,t.staff_id FROM section_teachers t JOIN sections s ON s.id=t.section_id WHERE s.term_id=?`, term)
	if err != nil {
		return nil, err
	}
	studentsOf, err := membersOf(c.DB, `SELECT e.section_id,e.student_id FROM sections s JOIN enrollments e ON e.section_id=s.id AND e.status='enrolled' WHERE s.term_id=?`, term)
	if err != nil {
		return nil, err
	}
	inRoom, byTeacher, together := map[sectionPair]bool{}, map[sectionPair]bool{}, map[sectionPair]bool{}
	for _, m := range slots {
		p := sectionPair{a: m[0].section, b: m[1].section}
		if m[0].room != 0 && m[0].room == m[1].room {
			inRoom[sectionPair{p.a, p.b, m[0].room}] = true
		}
		if together[p] {
			continue
		}
		together[p] = true
		for _, id := range common(teachersOf[p.a], teachersOf[p.b]) {
			byTeacher[sectionPair{p.a, p.b, id}] = true
		}
	}
	roomPairs, teacherPairs := sorted(inRoom), sorted(byTeacher)
	for _, p := range roomPairs {
		out = append(out, clash{Kind: "room", SectionIDs: []int64{p.a, p.b}, RoomID: p.other,
			Message: c.Say(fmt.Sprintf("%s and %s are both in %s at the same time.", names[p.a], names[p.b], rooms[p.other]),
				fmt.Sprintf("%s og %s er begge i %s samtidig.", names[p.a], names[p.b], rooms[p.other]))})
	}
	for _, p := range teacherPairs {
		out = append(out, clash{Kind: "teacher", SectionIDs: []int64{p.a, p.b}, StaffID: p.other,
			Message: c.Say(fmt.Sprintf("%s teaches %s and %s at the same time.", staff[p.other], names[p.a], names[p.b]),
				fmt.Sprintf("%s underviser i %s og %s samtidig.", staff[p.other], names[p.a], names[p.b]))})
	}
	// students: the enrolled students that two overlapping sections share
	for _, p := range sorted(together) {
		n := len(common(studentsOf[p.a], studentsOf[p.b]))
		if n == 0 {
			continue
		}
		out = append(out, clash{Kind: "students", SectionIDs: []int64{p.a, p.b}, Count: n,
			Message: c.Say(fmt.Sprintf("%s both %s and %s at the same time.", plural(n, "student has", "students have"), names[p.a], names[p.b]),
				fmt.Sprintf("%s har både %s og %s samtidig.", plural(n, "elev", "elever"), names[p.a], names[p.b]))})
	}
	caps, err := c.DB.Query(`SELECT DISTINCT s.id,r.id,s.enrolled_count,r.capacity,COALESCE(co.requires_room_type,''),r.type
		FROM meetings m JOIN sections s ON s.id=m.section_id JOIN courses co ON co.id=s.course_id JOIN rooms r ON r.id=m.room_id
		WHERE s.term_id=? AND s.status<>'cancelled' AND (s.enrolled_count>r.capacity OR (co.requires_room_type IS NOT NULL AND co.requires_room_type<>r.type)) ORDER BY s.id`, term)
	if err != nil {
		return nil, err
	}
	defer caps.Close()
	for caps.Next() {
		var sec, room int64
		var enrolled, capacity int
		var need, have string
		if err = caps.Scan(&sec, &room, &enrolled, &capacity, &need, &have); err != nil {
			return nil, err
		}
		if enrolled > capacity {
			out = append(out, clash{Kind: "capacity", SectionIDs: []int64{sec}, RoomID: room, Count: enrolled,
				Message: c.Say(fmt.Sprintf("%s has %d students and %s holds %d.", names[sec], enrolled, rooms[room], capacity),
					fmt.Sprintf("%s har %d elever og %s rommer %d.", names[sec], enrolled, rooms[room], capacity))})
		}
		if need != "" && need != have {
			out = append(out, clash{Kind: "roomType", SectionIDs: []int64{sec}, RoomID: room,
				Message: c.Say(fmt.Sprintf("%s needs %s and is in %s.", names[sec], roomWord(0, need), rooms[room]),
					fmt.Sprintf("%s trenger %s og er i %s.", names[sec], roomWord(1, need), rooms[room]))})
		}
	}
	return out, caps.Err()
}

// clashReport is GET /api/timetable/clashes: clashes, sections with no meeting, teacher load.
func (s *Server) clashReport(c *Ctx) (any, error) {
	terms, err := c.Ints("term")
	if err != nil {
		return nil, err
	}
	term := currentTermID(c.DB, schoolDate(c.Now()))
	if len(terms) > 0 {
		term = terms[0]
	}
	list, err := termClashes(c, term)
	if err != nil {
		return nil, err
	}
	if err = locateClashes(c, list); err != nil {
		return nil, err
	}
	unscheduled, err := rowsToList(c.DB, `SELECT s.id,s.name,s.block,s.enrolled_count FROM sections s
		WHERE s.term_id=? AND s.status<>'cancelled' AND NOT EXISTS (SELECT 1 FROM meetings m WHERE m.section_id=s.id) ORDER BY s.name`,
		[]string{"id", "name", "block", "enrolled"}, term)
	if err != nil {
		return nil, err
	}
	load, err := rowsToList(c.DB, `SELECT st.id,st.first_name||' '||st.last_name,COALESCE(SUM(m.length),0),st.max_weekly_lessons
		FROM staff st JOIN section_teachers t ON t.staff_id=st.id JOIN sections s ON s.id=t.section_id AND s.term_id=? AND s.status<>'cancelled'
		LEFT JOIN meetings m ON m.section_id=s.id GROUP BY st.id
		ORDER BY (COALESCE(SUM(m.length),0)>st.max_weekly_lessons) DESC, COALESCE(SUM(m.length),0)*1.0/st.max_weekly_lessons DESC, st.id`,
		[]string{"staffId", "name", "lessons", "max"}, term)
	if err != nil {
		return nil, err
	}
	over := 0
	for _, l := range load {
		if l["lessons"].(int64) > l["max"].(int64) {
			over++
		}
	}
	return map[string]any{"termId": term, "clashes": list, "unscheduled": unscheduled, "load": load, "overloaded": over}, nil
}

// locateClashes gives each clash of the report the first concrete slot at or after today in
// which it happens (else the first of the term): the overlapping lessons of its two sections, or
// the first lesson of its one section. The report's rows link to the day view at that slot.
func locateClashes(c *Ctx, list []clash) error {
	today := schoolDate(c.Now())
	for i := range list {
		k := &list[i]
		if len(k.SectionIDs) == 0 {
			continue
		}
		var date string
		var period int
		var room *int64
		var err error
		if len(k.SectionIDs) == 2 {
			err = c.DB.QueryRow(`SELECT l1.date, MAX(p1.number,p2.number), l1.room_id FROM lessons l1 JOIN periods p1 ON p1.id=l1.period_id
				JOIN lessons l2 ON l2.date=l1.date AND l2.section_id=? JOIN periods p2 ON p2.id=l2.period_id
				WHERE l1.section_id=? AND l1.status<>'cancelled' AND l2.status<>'cancelled' AND p1.number<p2.number+l2.length AND p2.number<p1.number+l1.length
				ORDER BY l1.date<?, l1.date LIMIT 1`, k.SectionIDs[1], k.SectionIDs[0], today).Scan(&date, &period, &room)
		} else {
			err = c.DB.QueryRow(`SELECT l.date, p.number, l.room_id FROM lessons l JOIN periods p ON p.id=l.period_id
				WHERE l.section_id=? AND l.status<>'cancelled' ORDER BY l.date<?, l.date LIMIT 1`, k.SectionIDs[0], today).Scan(&date, &period, &room)
		}
		if err != nil {
			continue // no lesson to point at: the row links to the section
		}
		k.Date, k.Period = date, period
		roomID := k.RoomID
		if roomID == 0 && room != nil {
			roomID = *room
		}
		if roomID == 0 {
			continue
		}
		var building string
		if err = c.DB.QueryRow(`SELECT building FROM rooms WHERE id=?`, roomID).Scan(&building); err != nil {
			continue
		}
		var before int
		if err = c.DB.QueryRow(`SELECT count(*) FROM rooms WHERE active=1 AND building=? AND code<(SELECT code FROM rooms WHERE id=?)`, building, roomID).Scan(&before); err != nil {
			continue
		}
		k.Building, k.RoomPage = building, before/10+1
	}
	return nil
}
