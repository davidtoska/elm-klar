package main

import (
	"fmt"
	"sort"
	"time"
)

// findClashes is the one place that decides whether a dated lesson may stand in a slot
// (5.2). Hard clashes refuse the change; soft ones (capacity, room type, load) need
// timetable.override and a reason. The read side of a term's meetings is termClashes.

// slotMove is a lesson as it would be: the slot, the room and the teacher who takes it.
type slotMove struct {
	lessonID  int64 // the lesson itself, which never clashes with itself; 0 for none
	sectionID int64
	date      string
	period    int // first period number
	length    int
	roomID    int64 // 0 for none
	teacherID int64 // the substitute, else the teacher; 0 for none
	// what the change touches: a soft clash is reported only for what is new
	roomFit  bool // the room is a new one: capacity and room type
	loadFit  bool // the teacher or the week is a new one: weekly load
	moves    bool // the date or period changes, or the lesson is cancelled: a register blocks it
	roomless bool // the slot is checked without a room (suggestions)
	// where the lesson is now: a suggestion never offers it back
	origDate   string
	origPeriod int
	origRoom   int64
}

const lastPeriod = 7

func overlapSQL() string {
	return ` AND p.number<?+? AND ?<p.number+l.length`
}

// firstString reads the first column of every row of a query, so no cursor stays open.
func firstStrings(c *Ctx, query string, args ...any) ([]string, error) {
	rows, err := c.DB.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var s string
		if err = rows.Scan(&s); err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}

func weekOf(date string) (from, to string) {
	d, err := time.Parse("2006-01-02", date)
	if err != nil {
		return date, date
	}
	back := (int(d.Weekday()) + 6) % 7
	mon := d.AddDate(0, 0, -back)
	return mon.Format("2006-01-02"), mon.AddDate(0, 0, 6).Format("2006-01-02")
}

func (c *Ctx) findClashes(m slotMove) ([]clash, error) {
	out := []clash{}
	hard := func(kind, en, nb string, ids ...int64) {
		out = append(out, clash{Kind: kind, Message: c.Say(en, nb), SectionIDs: ids})
	}
	d, err := time.Parse("2006-01-02", m.date)
	if err != nil {
		return nil, c.Invalid("date", "Give a date as year-month-day.", "Oppgi en dato som år-måned-dag.")
	}
	var noSchool int
	if err = c.DB.QueryRow(`SELECT count(*) FROM calendar_events WHERE no_school=1 AND from_date<=? AND to_date>=?`, m.date, m.date).Scan(&noSchool); err != nil {
		return nil, err
	}
	if !isWeekday(d) || noSchool > 0 {
		hard("noSchool", fmt.Sprintf("There is no school on %s.", m.date), fmt.Sprintf("Det er ikke skole %s.", dayText(1, m.date)))
	}
	if today := schoolDate(c.Now()); m.origDate != "" && m.date != m.origDate && m.date < today {
		hard("past", fmt.Sprintf("%s has passed. Choose today or a later day.", m.date), fmt.Sprintf("%s er passert. Velg i dag eller en senere dag.", dayText(1, m.date)))
	}
	if m.moves && m.lessonID != 0 {
		var taken int
		_ = c.DB.QueryRow(`SELECT count(*) FROM lessons WHERE id=? AND register_status='taken'`, m.lessonID).Scan(&taken)
		if taken > 0 {
			hard("registerTaken", "The register of this lesson is taken, so it cannot move or be cancelled.", "Oppmøtet i denne timen er ført, så den kan ikke flyttes eller avlyses.")
		}
	}
	ov := overlapSQL()
	base := []any{m.date, m.lessonID}
	with := func(extra ...any) []any {
		a := append(append([]any{}, base...), extra...)
		return append(a, m.period, m.length, m.period)
	}
	own, err := firstStrings(c, `SELECT s.name FROM lessons l JOIN periods p ON p.id=l.period_id JOIN sections s ON s.id=l.section_id
		WHERE l.date=? AND l.id<>? AND l.section_id=? AND l.status<>'cancelled'`+ov+` LIMIT 1`, with(m.sectionID)...)
	if err != nil {
		return nil, err
	}
	if len(own) > 0 {
		hard("section", "This section already has a lesson then.", "Denne gruppen har allerede en time da.", m.sectionID)
	}
	if m.roomID != 0 && !m.roomless {
		names, err := firstStrings(c, `SELECT s.name||' ('||r.code||')' FROM lessons l JOIN periods p ON p.id=l.period_id JOIN sections s ON s.id=l.section_id JOIN rooms r ON r.id=l.room_id
			WHERE l.date=? AND l.id<>? AND l.room_id=? AND l.status<>'cancelled'`+ov+` LIMIT 1`, with(m.roomID)...)
		if err != nil {
			return nil, err
		}
		if len(names) > 0 {
			hard("room", fmt.Sprintf("The room is taken then by %s.", names[0]), fmt.Sprintf("Rommet er opptatt da av %s.", names[0]))
		}
	}
	if m.teacherID != 0 {
		names, err := firstStrings(c, `SELECT s.name FROM lessons l JOIN periods p ON p.id=l.period_id JOIN sections s ON s.id=l.section_id
			WHERE l.date=? AND l.id<>? AND COALESCE(l.substitute_id,l.teacher_id)=? AND l.status<>'cancelled'`+ov+` LIMIT 1`, with(m.teacherID)...)
		if err != nil {
			return nil, err
		}
		if len(names) > 0 {
			var who string
			_ = c.DB.QueryRow(`SELECT first_name||' '||last_name FROM staff WHERE id=?`, m.teacherID).Scan(&who)
			hard("teacher", fmt.Sprintf("%s has %s then.", who, names[0]), fmt.Sprintf("%s har %s da.", who, names[0]))
		}
	}
	rows, err := c.DB.Query(`SELECT s.name,count(DISTINCT e1.student_id) FROM lessons l JOIN periods p ON p.id=l.period_id JOIN sections s ON s.id=l.section_id
		JOIN enrollments e1 ON e1.section_id=l.section_id AND e1.status='enrolled'
		JOIN enrollments e2 ON e2.section_id=? AND e2.student_id=e1.student_id AND e2.status='enrolled'
		WHERE l.date=? AND l.id<>? AND l.section_id<>? AND l.status<>'cancelled'`+ov+` GROUP BY s.id ORDER BY 2 DESC,s.name LIMIT 1`,
		m.sectionID, m.date, m.lessonID, m.sectionID, m.period, m.length, m.period)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var name string
		var n int
		if err = rows.Scan(&name, &n); err != nil {
			rows.Close()
			return nil, err
		}
		out = append(out, clash{Kind: "students", Count: n, SectionIDs: []int64{m.sectionID},
			Message: c.Say(fmt.Sprintf("%s %s then.", plural(n, "student of this section has", "students of this section have"), name), fmt.Sprintf("%s i denne gruppen har %s da.", plural(n, "elev", "elever"), name))})
	}
	rows.Close()
	if m.roomID != 0 && m.roomFit {
		var enrolled, capacity int
		var need, have, code string
		if err = c.DB.QueryRow(`SELECT s.enrolled_count,r.capacity,COALESCE(co.requires_room_type,''),r.type,r.code FROM sections s JOIN courses co ON co.id=s.course_id, rooms r WHERE s.id=? AND r.id=?`,
			m.sectionID, m.roomID).Scan(&enrolled, &capacity, &need, &have, &code); err != nil {
			return nil, err
		}
		if enrolled > capacity {
			out = append(out, clash{Kind: "capacity", Soft: true, Count: enrolled, RoomID: m.roomID, SectionIDs: []int64{m.sectionID},
				Message: c.Say(fmt.Sprintf("%s holds %d and the section has %d.", code, capacity, enrolled), fmt.Sprintf("%s rommer %d og gruppen har %d.", code, capacity, enrolled))})
		}
		if need != "" && need != have {
			out = append(out, clash{Kind: "roomType", Soft: true, RoomID: m.roomID, SectionIDs: []int64{m.sectionID},
				Message: c.Say(fmt.Sprintf("The course needs %s and %s is %s.", roomWord(0, need), code, roomWord(0, have)), fmt.Sprintf("Faget trenger %s og %s er %s.", roomWord(1, need), code, roomWord(1, have)))})
		}
	}
	if m.teacherID != 0 && m.loadFit {
		from, to := weekOf(m.date)
		var lessons, max int
		var who string
		_ = c.DB.QueryRow(`SELECT COALESCE(SUM(l.length),0) FROM lessons l WHERE COALESCE(l.substitute_id,l.teacher_id)=? AND l.date BETWEEN ? AND ? AND l.status<>'cancelled' AND l.id<>?`,
			m.teacherID, from, to, m.lessonID).Scan(&lessons)
		_ = c.DB.QueryRow(`SELECT max_weekly_lessons,first_name||' '||last_name FROM staff WHERE id=?`, m.teacherID).Scan(&max, &who)
		if lessons+m.length > max {
			out = append(out, clash{Kind: "load", Soft: true, StaffID: m.teacherID, Count: lessons + m.length,
				Message: c.Say(fmt.Sprintf("%s would have %d lessons that week; the limit is %d.", who, lessons+m.length, max),
					fmt.Sprintf("%s ville fått %d timer den uka; grensen er %d.", who, lessons+m.length, max))})
		}
	}
	return out, nil
}

func hardOf(list []clash) []clash {
	out := []clash{}
	for _, x := range list {
		if !x.Soft {
			out = append(out, x)
		}
	}
	return out
}

// suggestion is a slot a lesson could take with no hard clash.
type suggestion struct {
	Date      string   `json:"date"`
	Period    int      `json:"period"`
	StartsMin int      `json:"startsMin"`
	EndsMin   int      `json:"endsMin"`
	RoomID    int64    `json:"roomId"`
	Room      string   `json:"room"`
	Soft      []string `json:"soft"`
}

const maxSuggestions = 8

type roomInfo struct {
	id           int64
	code, typ    string
	building     string
	sameBuilding bool
	capacity     int
}

// roomOnly: only the wanted room stands in the way of the change, so another room solves it.
func roomOnly(list []clash) bool {
	for _, x := range list {
		if x.Kind != "room" && x.Kind != "capacity" && x.Kind != "roomType" {
			return false
		}
	}
	return len(list) > 0
}

// suggest answers up to eight slots for the lesson as base describes it, cheapest change first:
// when only the room is in the way, the same period in another room; then other periods of the day, then
// of the week, in the wanted room when it is free, else another. The rooms are of the type the course
// needs (else the type of the wanted room) and hold the section, when the school has any that do.
// A user without timetable.override gets no slot with a soft clash.
func (c *Ctx) suggest(base slotMove, week bool, onlyRoomClash bool) ([]suggestion, error) {
	bells, err := c.DB.Query(`SELECT number,starts_min,ends_min FROM periods ORDER BY number`)
	if err != nil {
		return nil, err
	}
	starts, ends := map[int]int{}, map[int]int{}
	for bells.Next() {
		var n, a, b int
		if err = bells.Scan(&n, &a, &b); err != nil {
			bells.Close()
			return nil, err
		}
		starts[n], ends[n] = a, b
	}
	bells.Close()
	var typ, building, need string
	var enrolled int
	if err = c.DB.QueryRow(`SELECT COALESCE(co.requires_room_type,''),s.enrolled_count FROM sections s JOIN courses co ON co.id=s.course_id WHERE s.id=?`, base.sectionID).Scan(&need, &enrolled); err != nil {
		return nil, err
	}
	_ = c.DB.QueryRow(`SELECT type,building FROM rooms WHERE id=?`, base.roomID).Scan(&typ, &building)
	if need != "" {
		typ = need
	} else if typ == "" {
		typ = "classroom"
	}
	var rooms, fitting []roomInfo
	list, err := c.DB.Query(`SELECT id,code,type,building,capacity FROM rooms WHERE active=1 AND type=? ORDER BY (building=?) DESC,(id=?) DESC,code`, typ, building, base.roomID)
	if err != nil {
		return nil, err
	}
	for list.Next() {
		var r roomInfo
		if err = list.Scan(&r.id, &r.code, &r.typ, &r.building, &r.capacity); err != nil {
			list.Close()
			return nil, err
		}
		rooms = append(rooms, r)
		if r.capacity >= enrolled || r.id == base.origRoom {
			fitting = append(fitting, r)
		}
	}
	list.Close()
	if len(fitting) > 0 {
		rooms = fitting
	}
	// the wanted room first
	sort.SliceStable(rooms, func(i, j int) bool { return rooms[i].id == base.roomID && rooms[j].id != base.roomID })
	dates := []string{base.date}
	if week {
		from, _ := weekOf(base.date)
		start, _ := time.Parse("2006-01-02", from)
		bd, _ := time.Parse("2006-01-02", base.date)
		for i := 0; i < 5; i++ {
			if d := start.AddDate(0, 0, i); !d.Equal(bd) {
				dates = append(dates, d.Format("2006-01-02"))
			}
		}
		sort.SliceStable(dates[1:], func(i, j int) bool {
			a, _ := time.Parse("2006-01-02", dates[1+i])
			b, _ := time.Parse("2006-01-02", dates[1+j])
			return abs(a.Sub(bd)) < abs(b.Sub(bd))
		})
	}
	canOverride := c.User.Can("timetable.override")
	out := []suggestion{} // never nil: the list goes into the answer
	seen := map[string]bool{}
	try := func(date string, period int, perSlot int) error {
		if period < 1 || period+base.length-1 > lastPeriod || !allowedPeriod(period, base.length) || seen[fmt.Sprint(date, period)] {
			return nil
		}
		seen[fmt.Sprint(date, period)] = true
		m := base
		m.date, m.period, m.roomless, m.roomFit = date, period, true, false
		pre, err := c.findClashes(m)
		if err != nil || len(hardOf(pre)) > 0 {
			return err
		}
		m.roomless = false
		of, _ := weekOf(m.origDate)
		nf, _ := weekOf(date)
		m.loadFit = base.loadFit || of != nf
		given := 0
		for _, r := range rooms {
			if len(out) >= maxSuggestions || given >= perSlot {
				break
			}
			if date == m.origDate && period == m.origPeriod && r.id == m.origRoom {
				continue
			}
			m.roomID, m.roomFit = r.id, r.id != m.origRoom
			all, err := c.findClashes(m)
			if err != nil {
				return err
			}
			if len(hardOf(all)) > 0 {
				continue
			}
			soft := []string{}
			for _, x := range all {
				soft = append(soft, x.Kind)
			}
			if len(soft) > 0 && !canOverride {
				continue
			}
			out = append(out, suggestion{Date: date, Period: period, StartsMin: starts[period], EndsMin: ends[period+base.length-1], RoomID: r.id, Room: r.code, Soft: soft})
			given++
		}
		return nil
	}
	if onlyRoomClash {
		if err = try(base.date, base.period, 3); err != nil {
			return nil, err
		}
	}
	for _, date := range dates {
		order := make([]int, 0, lastPeriod)
		for p := 1; p <= lastPeriod; p++ {
			order = append(order, p)
		}
		sort.SliceStable(order, func(i, j int) bool {
			return abs(time.Duration(order[i]-base.period)) < abs(time.Duration(order[j]-base.period))
		})
		for _, p := range order {
			if len(out) >= maxSuggestions {
				return out, nil
			}
			if err = try(date, p, 1); err != nil {
				return nil, err
			}
		}
	}
	return out, nil
}

func abs(d time.Duration) time.Duration {
	if d < 0 {
		return -d
	}
	return d
}
