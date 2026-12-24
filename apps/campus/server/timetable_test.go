package main

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
)

type clashReply struct {
	clashes    []map[string]any
	overloaded int
	unsched    int
}

func (a *testApp) clashes() clashReply {
	a.t.Helper()
	term := a.one(`SELECT id FROM terms WHERE name='Term 1 2026/27'`)
	r := a.get(fmt.Sprintf("/api/timetable/clashes?term=%d", term), a.registrar())
	if r.status != 200 {
		a.t.Fatalf("clashes: %d %s", r.status, r.body)
	}
	j := r.json()
	out := clashReply{overloaded: int(j["overloaded"].(float64)), unsched: len(j["unscheduled"].([]any))}
	for _, c := range j["clashes"].([]any) {
		out.clashes = append(out.clashes, c.(map[string]any))
	}
	return out
}

func (c clashReply) kind(kind string) int {
	n := 0
	for _, x := range c.clashes {
		if x["kind"] == kind {
			n++
		}
	}
	return n
}

// Three faults are planted in the current term and nothing else breaks (3.4).
func TestSeedTimetableHasOnlyThePlantedClashes(t *testing.T) {
	a := newApp(t, true)
	c := a.clashes()
	if len(c.clashes) != 3 || c.kind("room") != 1 || c.kind("teacher") != 1 || c.kind("capacity") != 1 {
		t.Errorf("clashes: want one room, one teacher, one capacity; got %v", c.clashes)
	}
	if c.overloaded != 3 {
		t.Errorf("over-loaded teachers: %d, want 3", c.overloaded)
	}
	if c.unsched != 1 {
		t.Errorf("sections with no meeting in Term 1: %d, want 1", c.unsched)
	}
	if n := a.count("lessons"); n < 100 || n > 600 {
		t.Errorf("lessons at the small seed: %d", n)
	}
}

// No lesson is generated on a no-school day, and the calendar answers those days.
func TestSeedSkipsNoSchoolDays(t *testing.T) {
	a := newApp(t, true)
	if n := a.one(`SELECT count(*) FROM lessons WHERE date IN ('2026-12-24','2026-12-25')`); n != 0 {
		t.Errorf("%d lessons on Christmas Eve and Day", n)
	}
	if n := a.one(`SELECT count(*) FROM lessons WHERE date='2026-12-14'`); n == 0 {
		t.Error("no lessons on the clock day")
	}
	r := a.get("/api/calendar?from=2026-12-01&to=2026-12-31", a.ingrid())
	if r.status != 200 {
		t.Fatalf("calendar: %d %s", r.status, r.body)
	}
	days, _ := r.json()["noSchool"].([]any)
	if len(days) == 0 || days[0] != "2026-12-24" {
		t.Errorf("no-school days: %v", days)
	}
	if r = a.get("/api/calendar?from=2026-12-01&to=2027-06-30", a.ingrid()); r.status != 422 {
		t.Errorf("a range over 130 days: %d", r.status)
	}
}

// The day view of building B at the test clock has Mathematics 10-2 in B204 at 10:00.
func TestTimetableDayShowsMathematicsInB204(t *testing.T) {
	a := newApp(t, true)
	r := a.get("/api/timetable?from=2026-12-14&to=2026-12-14&building=B", a.registrar())
	if r.status != 200 {
		t.Fatalf("timetable: %d %s", r.status, r.body)
	}
	found := false
	for _, x := range r.json()["lessons"].([]any) {
		l := x.(map[string]any)
		if l["section"] == "Mathematics 10-2" && l["period"] == float64(3) {
			found = l["room"] == "B204" && l["startsMin"] == float64(600) && l["endsMin"] == float64(645) && l["status"] == "scheduled"
		}
	}
	if !found {
		t.Errorf("Mathematics 10-2 in B204 at 10:00 is missing: %s", r.body)
	}
	if r = a.get("/api/timetable?from=2026-12-14", a.registrar()); r.status != 422 {
		t.Errorf("a missing 'to': %d", r.status)
	}
	if r = a.get("/api/timetable?from=2026-12-14&to=2026-12-14", a.kari()); r.status != 403 {
		t.Errorf("a guardian: %d", r.status)
	}
	if n := a.get("/api/sections/"+fmt.Sprint(a.one(`SELECT s.id FROM sections s JOIN terms t ON t.id=s.term_id WHERE s.name='Mathematics 10-2' AND t.name='Term 1 2026/27'`)), a.registrar()).json()["meetings"]; len(n.([]any)) != 4 {
		t.Errorf("meetings of Mathematics 10-2: %v", n)
	}
}

const sameBlockPair = `SELECT a.id,b.id FROM sections a JOIN sections b ON b.term_id=a.term_id AND b.block=a.block AND b.id>a.id
	JOIN terms t ON t.id=a.term_id WHERE t.name='Term 1 2026/27' AND a.room_id<>b.room_id AND a.room_id IS NOT NULL AND b.room_id IS NOT NULL
	AND EXISTS (SELECT 1 FROM meetings WHERE section_id=a.id) AND EXISTS (SELECT 1 FROM meetings WHERE section_id=b.id)
	AND NOT EXISTS (SELECT 1 FROM section_teachers x JOIN section_teachers y ON y.staff_id=x.staff_id WHERE x.section_id=a.id AND y.section_id=b.id)
	ORDER BY a.id, b.id LIMIT 1`

func (a *testApp) pair() (int64, int64) {
	var x, y int64
	if err := a.store.db.QueryRow(sameBlockPair).Scan(&x, &y); err != nil {
		a.t.Fatal(err)
	}
	return x, y
}

func TestRoomClash(t *testing.T) {
	a := newApp(t, true)
	before := a.clashes().kind("room")
	x, y := a.pair()
	a.store.db.Exec(`UPDATE meetings SET room_id=(SELECT room_id FROM sections WHERE id=?) WHERE section_id=?`, x, y)
	a.store.db.Exec(`UPDATE sections SET room_id=(SELECT room_id FROM sections WHERE id=?) WHERE id=?`, x, y)
	if got := a.clashes().kind("room"); got != before+1 {
		t.Errorf("room clashes %d -> %d", before, got)
	}
}

func TestTeacherClash(t *testing.T) {
	a := newApp(t, true)
	before := a.clashes().kind("teacher")
	x, y := a.pair()
	a.store.db.Exec(`UPDATE section_teachers SET staff_id=(SELECT staff_id FROM section_teachers WHERE section_id=? AND role='primary') WHERE section_id=?`, x, y)
	c := a.clashes()
	if c.kind("teacher") != before+1 {
		t.Errorf("teacher clashes %d -> %d", before, c.kind("teacher"))
	}
}

func TestStudentClashNamesSection(t *testing.T) {
	a := newApp(t, true)
	x, y := a.pair()
	student := a.one(`SELECT e.student_id FROM enrollments e WHERE e.section_id=? AND e.status='enrolled'
		AND NOT EXISTS (SELECT 1 FROM enrollments f WHERE f.section_id=? AND f.student_id=e.student_id) ORDER BY e.id LIMIT 1`, x, y)
	if _, err := a.store.db.Exec(`INSERT INTO enrollments(section_id,student_id,status,enrolled_at) VALUES(?,?,'enrolled','2026-08-10T07:00:00Z')`, y, student); err != nil {
		t.Fatal(err)
	}
	nx := a.one(`SELECT 1`)
	_ = nx
	var nameX, nameY string
	a.store.db.QueryRow(`SELECT name FROM sections WHERE id=?`, x).Scan(&nameX)
	a.store.db.QueryRow(`SELECT name FROM sections WHERE id=?`, y).Scan(&nameY)
	found := false
	for _, c := range a.clashes().clashes {
		if c["kind"] == "students" {
			msg := c["message"].(string)
			found = strings.Contains(msg, nameX) && strings.Contains(msg, nameY) && c["count"] == float64(1)
		}
	}
	if !found {
		t.Errorf("no student clash that names %s and %s", nameX, nameY)
	}
}

// A double lesson occupies its second period too: a room used in that period clashes.
func TestDoubleLessonOccupiesBothPeriods(t *testing.T) {
	a := newApp(t, true)
	before := a.clashes().kind("room")
	var sec, room, periodNo, weekday int64
	err := a.store.db.QueryRow(`SELECT m.section_id,m.room_id,p.number,m.weekday FROM meetings m JOIN periods p ON p.id=m.period_id
		JOIN sections s ON s.id=m.section_id JOIN terms t ON t.id=s.term_id WHERE m.length=2 AND t.name='Term 1 2026/27' ORDER BY m.id LIMIT 1`).Scan(&sec, &room, &periodNo, &weekday)
	if err != nil {
		t.Fatal(err)
	}
	other := a.one(`SELECT s.id FROM sections s JOIN terms t ON t.id=s.term_id WHERE t.name='Term 1 2026/27' AND s.id<>? AND s.block<>(SELECT block FROM sections WHERE id=?)
		AND EXISTS (SELECT 1 FROM meetings WHERE section_id=s.id) ORDER BY s.id LIMIT 1`, sec, sec)
	// the other section meets in the second period of the double lesson, in the same room
	if _, err = a.store.db.Exec(`INSERT INTO meetings(section_id,weekday,period_id,length,room_id,effective_from)
		VALUES(?,?,(SELECT id FROM periods WHERE number=?),1,?,'2026-08-10')`, other, weekday, periodNo+1, room); err != nil {
		t.Fatal(err)
	}
	if got := a.clashes().kind("room"); got != before+1 {
		t.Errorf("room clashes %d -> %d; the second period of a double lesson is taken", before, got)
	}
	// the first period of the next pair is free: no clash
	a.store.db.Exec(`UPDATE meetings SET period_id=(SELECT id FROM periods WHERE number=?) WHERE section_id=? AND room_id=? AND period_id=(SELECT id FROM periods WHERE number=?)`, periodNo+2, other, room, periodNo+1)
	if got := a.clashes().kind("room"); got != before {
		t.Errorf("room clashes %d after moving clear of the double lesson, want %d", got, before)
	}
}

// S9: the week of one teacher, one homeroom group and one student, and lessons this week on rooms.
func (a *testApp) weekLessons(query string) []map[string]any {
	a.t.Helper()
	r := a.get("/api/timetable?from=2026-12-14&to=2026-12-18&"+query, a.registrar())
	if r.status != 200 {
		a.t.Fatalf("timetable %s: %d %s", query, r.status, r.body)
	}
	var out []map[string]any
	for _, x := range r.json()["lessons"].([]any) {
		out = append(out, x.(map[string]any))
	}
	return out
}

func TestTimetableWeekOfOneTeacher(t *testing.T) {
	a := newApp(t, true)
	id := a.one(`SELECT id FROM staff WHERE first_name='Ingrid' AND last_name='Solberg'`)
	ls := a.weekLessons(fmt.Sprintf("teacher=%d", id))
	if len(ls) < 8 {
		t.Errorf("Ingrid's lessons of the week: %d", len(ls))
	}
	for _, l := range ls {
		if l["date"].(string) < "2026-12-14" || l["date"].(string) > "2026-12-18" {
			t.Errorf("lesson outside the week: %v", l["date"])
		}
	}
	if r := a.get("/api/timetable/teachers", a.ingrid()); r.status != 200 || !strings.Contains(string(r.body), "Ingrid Solberg") {
		t.Errorf("teachers: %d %s", r.status, r.body)
	}
}

func TestTimetableGroupShowsOnlyItsSections(t *testing.T) {
	a := newApp(t, true)
	g := a.one(`SELECT id FROM groups WHERE name='10B'`)
	ls := a.weekLessons(fmt.Sprintf("group=%d", g))
	if len(ls) == 0 {
		t.Fatal("no lessons for 10B")
	}
	for _, l := range ls {
		if n := a.one(`SELECT count(*) FROM sections WHERE id=? AND group_id=?`, int64(l["sectionId"].(float64)), g); n != 1 {
			t.Errorf("%v is not a section of 10B", l["section"])
		}
	}
}

func TestTimetableOfOneStudent(t *testing.T) {
	a := newApp(t, true)
	st := a.studentID("S-20006")
	ls := a.weekLessons(fmt.Sprintf("student=%d", st))
	if len(ls) == 0 {
		t.Fatal("no lessons for the student")
	}
	for _, l := range ls {
		if n := a.one(`SELECT count(*) FROM enrollments WHERE section_id=? AND student_id=? AND status='enrolled'`, int64(l["sectionId"].(float64)), st); n != 1 {
			t.Errorf("%v: student is not enrolled", l["section"])
		}
	}
}

func TestRoomsCountLessonsOfTheWeek(t *testing.T) {
	a := newApp(t, true)
	r := a.get("/api/rooms", a.registrar())
	if r.status != 200 {
		t.Fatalf("rooms: %d", r.status)
	}
	total := 0
	var list []map[string]any
	if err := json.Unmarshal(r.body, &list); err != nil {
		t.Fatal(err)
	}
	for _, x := range list {
		total += int(x["lessonsWeek"].(float64))
	}
	want := a.one(`SELECT count(*) FROM lessons WHERE date BETWEEN '2026-12-14' AND '2026-12-18' AND status<>'cancelled' AND room_id IS NOT NULL`)
	if int64(total) != want || total == 0 {
		t.Errorf("lessons this week on rooms: %d, want %d", total, want)
	}
}

// Every clash of the report says where to look: a date, a period, and for a room the building.
func TestClashReportLocatesEachClash(t *testing.T) {
	a := newApp(t, true)
	for _, x := range a.clashes().clashes {
		if x["date"] == nil || x["period"] == nil || x["building"] == nil || x["roomPage"] == nil {
			t.Errorf("clash without a slot: %v", x)
		}
	}
}
