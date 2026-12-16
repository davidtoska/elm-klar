package main

import "fmt"

// The read side of the clash rules (5.2): what the timetable of a term already breaks.
// Two meetings overlap when they are on the same weekday, their period ranges meet (a
// double lesson covers two periods) and their effective dates meet. termClashes is the one
// place that decides this; the write side of S10 shares its overlap condition.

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

// overlapping is the join of two different sections' meetings of one term in the same slot;
// extra joins and conditions go between the two parts.
func overlapping(columns, extraJoin, extraWhere string) string {
	return `SELECT DISTINCT ` + columns + ` FROM meetings m1 JOIN sections s1 ON s1.id=m1.section_id JOIN periods p1 ON p1.id=m1.period_id
	JOIN meetings m2 ON m2.id>m1.id AND m2.weekday=m1.weekday
	JOIN sections s2 ON s2.id=m2.section_id AND s2.term_id=s1.term_id AND s2.id<>s1.id JOIN periods p2 ON p2.id=m2.period_id ` + extraJoin + `
	WHERE s1.term_id=? AND p1.number<p2.number+m2.length AND p2.number<p1.number+m1.length
	AND m1.effective_from<=COALESCE(m2.effective_to,'9999-12-31') AND m2.effective_from<=COALESCE(m1.effective_to,'9999-12-31') ` + extraWhere
}

type sectionPair struct{ a, b, other int64 }

func pairs(db DB, query string, term int64) ([]sectionPair, error) {
	rows, err := db.Query(query, term)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []sectionPair
	for rows.Next() {
		var p sectionPair
		if err = rows.Scan(&p.a, &p.b, &p.other); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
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
	pair := `MIN(s1.id,s2.id),MAX(s1.id,s2.id),`
	roomPairs, err := pairs(c.DB, overlapping(pair+`m1.room_id`, ``, `AND m1.room_id IS NOT NULL AND m1.room_id=m2.room_id ORDER BY 1,2`), term)
	if err != nil {
		return nil, err
	}
	for _, p := range roomPairs {
		out = append(out, clash{Kind: "room", SectionIDs: []int64{p.a, p.b}, RoomID: p.other,
			Message: c.Say(fmt.Sprintf("%s and %s are both in %s at the same time.", names[p.a], names[p.b], rooms[p.other]),
				fmt.Sprintf("%s og %s er begge i %s samtidig.", names[p.a], names[p.b], rooms[p.other]))})
	}
	teacherPairs, err := pairs(c.DB, overlapping(pair+`t1.staff_id`,
		`JOIN section_teachers t1 ON t1.section_id=s1.id JOIN section_teachers t2 ON t2.section_id=s2.id AND t2.staff_id=t1.staff_id`, `ORDER BY 1,2`), term)
	if err != nil {
		return nil, err
	}
	for _, p := range teacherPairs {
		out = append(out, clash{Kind: "teacher", SectionIDs: []int64{p.a, p.b}, StaffID: p.other,
			Message: c.Say(fmt.Sprintf("%s teaches %s and %s at the same time.", staff[p.other], names[p.a], names[p.b]),
				fmt.Sprintf("%s underviser i %s og %s samtidig.", staff[p.other], names[p.a], names[p.b]))})
	}
	// students: the enrolled students that two overlapping sections share
	rows, err := c.DB.Query(`SELECT a,b,count(DISTINCT e1.student_id) FROM (`+
		overlapping(`MIN(s1.id,s2.id) AS a,MAX(s1.id,s2.id) AS b`, ``, ``)+`) x
		JOIN enrollments e1 ON e1.section_id=x.a AND e1.status='enrolled'
		JOIN enrollments e2 ON e2.section_id=x.b AND e2.student_id=e1.student_id AND e2.status='enrolled'
		GROUP BY a,b ORDER BY a,b`, term)
	if err != nil {
		return nil, err
	}
	type shared struct {
		a, b int64
		n    int
	}
	var sh []shared
	for rows.Next() {
		var s shared
		if err = rows.Scan(&s.a, &s.b, &s.n); err != nil {
			rows.Close()
			return nil, err
		}
		sh = append(sh, s)
	}
	rows.Close()
	for _, s := range sh {
		out = append(out, clash{Kind: "students", SectionIDs: []int64{s.a, s.b}, Count: s.n,
			Message: c.Say(fmt.Sprintf("%d students have both %s and %s at the same time.", s.n, names[s.a], names[s.b]),
				fmt.Sprintf("%d elever har både %s og %s samtidig.", s.n, names[s.a], names[s.b]))})
	}
	caps, err := c.DB.Query(`SELECT DISTINCT s.id,r.id,s.enrolled_count,r.capacity,COALESCE(co.requires_room_type,''),r.type
		FROM meetings m JOIN sections s ON s.id=m.section_id JOIN courses co ON co.id=s.course_id JOIN rooms r ON r.id=m.room_id
		WHERE s.term_id=? AND (s.enrolled_count>r.capacity OR (co.requires_room_type IS NOT NULL AND co.requires_room_type<>r.type)) ORDER BY s.id`, term)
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
				Message: c.Say(fmt.Sprintf("%s needs a %s and is in %s.", names[sec], need, rooms[room]),
					fmt.Sprintf("%s trenger %s og er i %s.", names[sec], need, rooms[room]))})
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
		FROM staff st JOIN section_teachers t ON t.staff_id=st.id JOIN sections s ON s.id=t.section_id AND s.term_id=?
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
