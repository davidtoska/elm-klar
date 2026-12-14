package main

import (
	"fmt"
	"sort"
	"time"
)

type termSpec struct {
	id         int64
	name       string
	start, end time.Time
	status     string
	latest     bool // this year's terms
}

func day(t time.Time) string { return t.Format("2006-01-02") }

// academicCalendar builds the terms of 3.4 around today.
func (sd *seeder) academicCalendar() {
	back := sd.today.AddDate(0, 0, -18*7)
	for back.Weekday() != time.Monday {
		back = back.AddDate(0, 0, -1)
	}
	sd.yearStart = back
	type yearDef struct {
		start  time.Time
		status [2]string
		terms  [2]bool
	}
	last := back.AddDate(0, 0, -52*7)
	defs := []yearDef{
		{last, [2]string{"closed", "closed"}, [2]bool{sd.size.lastYearBothTerms, true}},
		{back, [2]string{"grading", "open"}, [2]bool{true, true}},
	}
	for yi, d := range defs {
		name := fmt.Sprintf("%d/%02d", d.start.Year(), (d.start.Year()+1)%100)
		t2start := d.start.AddDate(0, 0, 21*7)
		yid := sd.exec(`INSERT INTO academic_years(name,starts_on,ends_on) VALUES(?,?,?)`, name, day(d.start), day(t2start.AddDate(0, 0, 20*7-3)))
		for ti := 0; ti < 2; ti++ {
			if !d.terms[ti] {
				continue
			}
			start := d.start.AddDate(0, 0, ti*21*7)
			end := start.AddDate(0, 0, 20*7-3)
			ts := termSpec{name: fmt.Sprintf("Term %d %s", ti+1, name), start: start, end: end, status: d.status[ti], latest: yi == 1}
			ts.id = sd.exec(`INSERT INTO terms(academic_year_id,name,starts_on,ends_on,status) VALUES(?,?,?,?,?)`, yid, ts.name, day(start), day(end), ts.status)
			sd.terms = append(sd.terms, ts)
		}
	}
}

var departmentNames = []string{"Mathematics", "Languages", "Sciences", "Humanities", "Arts", "Physical Education", "Technology"}

func homeRoomCode(year, g int) string {
	building := map[int]string{8: "A", 9: "A", 10: "B", 11: "B", 12: "C", 13: "C"}[year]
	n := g + 3
	if year%2 == 1 {
		n += 10
	}
	return fmt.Sprintf("%s%d%02d", building, 1+g%2, n)
}

func (sd *seeder) addRoom(code, building string, floor, capacity int, typ string) {
	sd.rooms[code] = sd.exec(`INSERT INTO rooms(code,building,floor,capacity,type) VALUES(?,?,?,?,?)`, code, building, floor, capacity, typ)
	sd.roomType[code] = typ
}

func (sd *seeder) departmentsAndRooms() {
	for _, n := range departmentNames {
		sd.departments[n] = sd.exec(`INSERT INTO departments(name) VALUES(?)`, n)
	}
	for _, y := range sd.size.years {
		for g := 0; g < sd.size.groups; g++ {
			code := homeRoomCode(y, g)
			sd.addRoom(code, code[:1], int(code[1]-'0'), sd.size.perGroup+0, "classroom")
		}
	}
	// the home rooms hold a whole group; B205 is the free classroom of fixture F2
	sd.addRoom("B205", "B", 2, 30, "classroom")
	// extra classrooms take the free numbers of floor C2 (the home rooms of year 12 use some)
	for i, n := 0, 1; i < sd.size.extraClassrooms; n++ {
		if code := fmt.Sprintf("C2%02d", n); sd.rooms[code] == 0 {
			sd.addRoom(code, "C", 2, 28, "classroom")
			i++
		}
	}
	for i := 0; i < sd.size.labs; i++ {
		sd.addRoom(fmt.Sprintf("B3%02d", i+1), "B", 3, 24, "lab")
	}
	for i := 0; i < sd.size.gyms; i++ {
		sd.addRoom(fmt.Sprintf("A00%d", i+1), "A", 0, 60, "gym")
	}
	for i := 0; i < sd.size.arts; i++ {
		sd.addRoom(fmt.Sprintf("C12%d", i+1), "C", 1, 24, "art")
		sd.addRoom(fmt.Sprintf("C13%d", i+1), "C", 1, 24, "music")
	}
	if sd.size.name == "full" {
		sd.addRoom("H01", "H", 0, 200, "hall")
		sd.addRoom("H02", "H", 0, 120, "hall")
	}
}

type courseDef struct{ title, prefix, dept, room string }

var coreByYear = func(year int) []courseDef {
	maths := courseDef{"Mathematics", "MAT", "Mathematics", "classroom"}
	english := courseDef{"English", "ENG", "Languages", "classroom"}
	norwegian := courseDef{"Norwegian", "NOR", "Languages", "classroom"}
	science := courseDef{"Science", "SCI", "Sciences", "lab"}
	physics := courseDef{"Physics", "PHY", "Sciences", "lab"}
	social := courseDef{"Social Studies", "SOC", "Humanities", "classroom"}
	switch {
	case year >= 12:
		return []courseDef{maths, english, norwegian, physics}
	case year == 11:
		return []courseDef{maths, physics, english, norwegian}
	case year == 10:
		return []courseDef{maths, english, science, norwegian}
	default:
		return []courseDef{maths, english, science, social}
	}
}

// electiveList is in order of preference: the fixtures' electives come first for their year.
func electivesFor(year int) []courseDef {
	all := []courseDef{
		{"Drama", "DRA", "Arts", "classroom"}, {"Spanish", "SPA", "Languages", "classroom"}, {"Chemistry", "CHE", "Sciences", "lab"},
		{"History", "HIS", "Humanities", "classroom"}, {"Art", "ART", "Arts", "art"}, {"Music", "MUS", "Arts", "music"},
		{"Physical Education", "PE", "Physical Education", "gym"}, {"Computer Science", "CSC", "Technology", "classroom"},
		{"Biology", "BIO", "Sciences", "lab"}, {"Geography", "GEO", "Humanities", "classroom"}, {"Economics", "ECO", "Humanities", "classroom"},
		{"Psychology", "PSY", "Humanities", "classroom"},
	}
	first := map[int]string{9: "DRA", 10: "SPA", 11: "CHE"}[year]
	out := []courseDef{}
	for _, c := range all {
		if c.prefix == first {
			out = append(out, c)
		}
	}
	for _, c := range all {
		if c.prefix != first {
			out = append(out, c)
		}
	}
	rot := year % 5
	rest := out[1:]
	if first == "" {
		rest = out
	}
	rotated := append(append([]courseDef{}, rest[rot%len(rest):]...), rest[:rot%len(rest)]...)
	if first == "" {
		return rotated
	}
	return append([]courseDef{out[0]}, rotated...)
}

type courseRef struct {
	id      int64
	year    int
	def     courseDef
	core    bool
	index   int // core index c, or elective index
	offered bool
	double  bool
}

func (sd *seeder) courses() {
	if sd.err != nil {
		return
	}
	byKey := map[string]int64{}
	var all []courseRef
	for _, y := range sd.size.years {
		for ci, d := range coreByYear(y) {
			all = append(all, courseRef{year: y, def: d, core: true, index: ci, offered: true})
		}
		el := electivesFor(y)
		for ei := 0; ei < sd.size.electives+sd.size.unoffered && ei < len(el); ei++ {
			offered := ei < sd.size.electives
			// small seed: the last elective of the last year is never offered (a course with no section)
			if sd.size.name == "small" && y == 12 && ei == sd.size.electives-1 {
				offered = false
			}
			all = append(all, courseRef{year: y, def: el[ei], index: ei, offered: offered})
		}
	}
	sd.courseList = nil
	for _, c := range all {
		code := fmt.Sprintf("%s%d", c.def.prefix, c.year)
		c.double = c.def.room == "lab" || c.def.room == "gym" || c.def.room == "art" || c.def.room == "music"
		kind := "elective"
		if c.core {
			kind = "core"
		}
		var rt any
		if c.def.room != "classroom" {
			rt = c.def.room
		}
		desc := fmt.Sprintf("%s for Year %d.", c.def.title, c.year)
		c.id = sd.exec(`INSERT INTO courses(code,title,department_id,year_level,kind,credits,weekly_lessons,double_lesson,requires_room_type,description) VALUES(?,?,?,?,?,?,?,?,?,?)`,
			code, c.def.title, sd.departments[c.def.dept], c.year, kind, 1, 4, boolInt(c.double), rt, desc)
		byKey[code] = c.id
		sd.courseList = append(sd.courseList, c)
	}
	// prerequisite chains: Mathematics, English and Physics continue from the year before
	for _, p := range []string{"MAT", "ENG", "PHY", "NOR"} {
		for _, y := range sd.size.years {
			cur, prev := byKey[fmt.Sprintf("%s%d", p, y)], byKey[fmt.Sprintf("%s%d", p, y-1)]
			if cur != 0 && prev != 0 && (p == "MAT" || y >= 11) {
				sd.exec(`INSERT INTO course_prerequisites(course_id,requires_course_id,min_mark,allow_concurrent) VALUES(?,?,?,0)`, cur, prev, 2)
			}
		}
	}
}

func boolInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

// sections creates the sections of every term by the block rule of 3.4.
func (sd *seeder) sections() {
	if sd.err != nil {
		return
	}
	letters := "ABCDEFG"
	staffBusy := map[string]bool{} // term/staff/block
	roomBusy := map[string]bool{}  // term/block/room
	teacherLoad := map[int64]int{}
	cursor := 0
	ingrid, jonas := sd.staffIDs["Ingrid Solberg"], sd.staffIDs["Jonas Berg"]
	for ti, term := range sd.terms {
		clear(teacherLoad)
		type pending struct {
			course  courseRef
			name    string
			block   int
			group   int // -1 for electives
			cap     int
			roomTyp string
		}
		var list []pending
		for _, c := range sd.courseList {
			if !c.offered {
				continue
			}
			if c.core {
				for g := 0; g < sd.size.groups; g++ {
					list = append(list, pending{c, fmt.Sprintf("%s %d-%d", c.def.title, c.year, g+1), (g + 2*c.index) % 7, g, sd.size.perGroup, "classroom"})
				}
				continue
			}
			for k := 0; k < sd.size.electiveSections; k++ {
				block := (c.index*3 + c.year + k*3 + k) % 7
				cp := sd.size.perGroup
				if sd.size.name == "full" {
					cp = 24 + (c.index+k)%5
				}
				list = append(list, pending{c, fmt.Sprintf("%s %d-%d", c.def.title, c.year, k+1), block, -1, cp, c.def.room})
			}
		}
		key := func(staff int64, block int) string { return fmt.Sprintf("%d/%d/%d", ti, staff, block) }
		fixed := map[string][]int64{"Mathematics 10-2": {ingrid}, "Physics 11-1": {ingrid}, "Science 9-2": {ingrid, jonas}}
		assign := func(p pending) []int64 {
			if ids, ok := fixed[p.name]; ok {
				return ids
			}
			if p.group < 0 && teacherLoad[ingrid] < 5 && !staffBusy[key(ingrid, p.block)] && ingrid != 0 && ti >= 0 && p.course.index < 2 {
				return []int64{ingrid}
			}
			for n := 0; n < len(sd.teachers); n++ {
				t := sd.teachers[(cursor+n)%len(sd.teachers)]
				if t == ingrid || t == jonas || staffBusy[key(t, p.block)] || teacherLoad[t] >= 6 {
					continue
				}
				cursor = (cursor + n + 1) % len(sd.teachers)
				return []int64{t}
			}
			return nil
		}
		// fixtures first so the greedy rotation cannot take their blocks
		order := []pending{}
		for _, p := range list {
			if _, ok := fixed[p.name]; ok {
				order = append(order, p)
			}
		}
		for _, p := range list {
			if _, ok := fixed[p.name]; !ok {
				order = append(order, p)
			}
		}
		for _, p := range order {
			teachers := assign(p)
			if len(teachers) == 0 {
				sd.err = fmt.Errorf("seed: no teacher is free in block %c for %s", letters[p.block], p.name)
				return
			}
			var room any
			var groupID any
			if p.group >= 0 {
				code := homeRoomCode(p.course.year, p.group)
				room, groupID = sd.rooms[code], sd.groups[fmt.Sprintf("%d%c", p.course.year, 'A'+p.group)]
				if p.course.def.room != "classroom" {
					room = sd.freeRoom(ti, p.block, p.course.def.room, roomBusy)
				}
			} else {
				room = sd.freeRoom(ti, p.block, p.roomTyp, roomBusy)
			}
			if code, ok := room.(string); ok {
				room = sd.rooms[code]
			}
			gradeStatus := "approved"
			if term.status == "grading" {
				gradeStatus = []string{"approved", "approved", "submitted", "open", "returned", "approved"}[sd.rng.IntN(6)]
			} else if term.status == "open" {
				gradeStatus = "open"
			}
			status := "open"
			if term.status == "closed" {
				status = "closed"
			}
			note := ""
			if gradeStatus == "returned" {
				note = "Two students have no mark for the lab report"
			}
			sid := sd.exec(`INSERT INTO sections(course_id,term_id,name,block,group_id,capacity,room_id,status,grade_status,grade_note) VALUES(?,?,?,?,?,?,?,?,?,?)`,
				p.course.id, term.id, p.name, string(letters[p.block]), groupID, p.cap, room, status, gradeStatus, note)
			for i, t := range teachers {
				role := "primary"
				if i > 0 {
					role = "assistant"
				}
				sd.exec(`INSERT INTO section_teachers(section_id,staff_id,role) VALUES(?,?,?)`, sid, t, role)
				staffBusy[key(t, p.block)] = true
				teacherLoad[t]++
			}
		}
	}
}

// freeRoom returns the code of a room of the type that is free in the block, or nil.
func (sd *seeder) freeRoom(term, block int, typ string, busy map[string]bool) any {
	codes := []string{}
	for code, t := range sd.roomType {
		if t == typ && code != "B205" && (typ != "classroom" || !isHomeRoom(code, sd)) {
			codes = append(codes, code)
		}
	}
	sort.Strings(codes)
	for _, code := range codes {
		k := fmt.Sprintf("%d/%d/%s", term, block, code)
		if !busy[k] {
			busy[k] = true
			return code
		}
	}
	return nil
}

func isHomeRoom(code string, sd *seeder) bool {
	for _, y := range sd.size.years {
		for g := 0; g < sd.size.groups; g++ {
			if homeRoomCode(y, g) == code {
				return true
			}
		}
	}
	return false
}
