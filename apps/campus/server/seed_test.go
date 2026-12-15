package main

import (
	"fmt"
	"path/filepath"
	"strings"
	"testing"
)

func TestSeedIsDeterministic(t *testing.T) {
	counts := func() map[string]int {
		a := newApp(t, true)
		out := map[string]int{}
		for _, tb := range tables(a) {
			out[tb] = a.count(tb)
		}
		rows, _ := a.store.db.Query(`SELECT number||first_name||sort_name||date_of_birth FROM students ORDER BY id`)
		sum := 0
		for rows.Next() {
			var s string
			rows.Scan(&s)
			for _, r := range s {
				sum = (sum*31 + int(r)) % 1000003
			}
		}
		rows.Close()
		rows, _ = a.store.db.Query(`SELECT name||block||capacity FROM sections ORDER BY id`)
		for rows.Next() {
			var s string
			rows.Scan(&s)
			for _, r := range s {
				sum = (sum*31 + int(r)) % 1000003
			}
		}
		rows.Close()
		out["checksum"] = sum
		return out
	}
	first, second := counts(), counts()
	for k, v := range first {
		if second[k] != v {
			t.Errorf("%s: %d then %d", k, v, second[k])
		}
	}
}

func TestSeedDoesNothingOnAFilledDatabase(t *testing.T) {
	a := newApp(t, true)
	before := a.count("students")
	if err := seedDemo(a.store, schoolToday(testNow), smallSeed); err != nil {
		t.Fatal(err)
	}
	if a.count("students") != before {
		t.Fatal("seeding twice duplicated rows")
	}
}

func TestSmallSeedSizes(t *testing.T) {
	a := newApp(t, true)
	for _, tb := range tables(a) {
		if n := a.count(tb); n > 600 {
			t.Errorf("%s has %d rows at the small seed", tb, n)
		}
	}
	if n := a.count("students"); n != 48 {
		t.Errorf("%d students, want 48", n)
	}
	for _, s := range []string{"active", "leave"} {
		if a.one(`SELECT count(*) FROM students WHERE status=?`, s) < 1 {
			t.Errorf("no student with status %s", s)
		}
	}
	for _, s := range []string{"planned", "open", "grading", "closed"} {
		_ = s
	}
	if a.one(`SELECT count(DISTINCT status) FROM terms`) < 3 {
		t.Error("terms need open, grading and closed")
	}
	if a.count("periods") != 7 {
		t.Error("the bell schedule has seven periods")
	}
}

func TestCalendarRelativeToToday(t *testing.T) {
	a := newApp(t, true)
	var name, start, end, status string
	if err := a.store.db.QueryRow(`SELECT name,starts_on,ends_on,status FROM terms WHERE status='grading'`).Scan(&name, &start, &end, &status); err != nil {
		t.Fatal(err)
	}
	if name != "Term 1 2026/27" || start != "2026-08-10" || end != "2026-12-25" {
		t.Fatalf("%s %s %s", name, start, end)
	}
	if a.one(`SELECT count(*) FROM terms WHERE name='Term 2 2026/27' AND starts_on='2027-01-04' AND ends_on='2027-05-21' AND status='open'`) != 1 {
		t.Fatal("Term 2 runs 4 Jan to 21 May and is open")
	}
}

func TestDemoFixturesExist(t *testing.T) {
	a := newApp(t, true)
	ingrid := a.one(`SELECT id FROM staff WHERE first_name='Ingrid' AND last_name='Solberg'`)
	if a.one(`SELECT count(*) FROM groups WHERE name='10B' AND homeroom_teacher_id=?`, ingrid) != 1 {
		t.Error("Ingrid is homeroom teacher of 10B")
	}
	for _, n := range []string{"Mathematics 10-2", "Physics 11-1", "Science 9-2"} {
		if a.one(`SELECT count(*) FROM sections s JOIN section_teachers t ON t.section_id=s.id WHERE s.name=? AND t.staff_id=?`, n, ingrid) < 1 {
			t.Errorf("Ingrid teaches %s", n)
		}
	}
	if a.one(`SELECT count(*) FROM sections s JOIN rooms r ON r.id=s.room_id JOIN terms t ON t.id=s.term_id WHERE s.name='Mathematics 10-2' AND s.block='B' AND r.code='B204' AND t.name='Term 1 2026/27'`) != 1 {
		t.Error("Mathematics 10-2 is block B in B204")
	}
	if a.one(`SELECT count(*) FROM sections s JOIN section_teachers t ON t.section_id=s.id WHERE s.name='Science 9-2' AND t.role='assistant' AND t.staff_id=(SELECT id FROM staff WHERE last_name='Berg')`) < 1 {
		t.Error("Jonas Berg assists in Science 9-2")
	}
	if a.one(`SELECT count(DISTINCT s.id) FROM sections s JOIN section_teachers t ON t.section_id=s.id JOIN terms x ON x.id=s.term_id WHERE t.staff_id=? AND x.name='Term 1 2026/27'`, ingrid) != 5 {
		t.Error("Ingrid has five sections in Term 1")
	}
	if a.one(`SELECT count(*) FROM users WHERE active=0 AND name='Signe Vik'`) != 1 {
		t.Error("the deactivated teacher")
	}
	if a.one(`SELECT count(*) FROM students s JOIN student_guardians g ON g.student_id=s.id JOIN guardians x ON x.id=g.guardian_id WHERE x.first_name='Kari' AND x.last_name='Haugen'`) != 2 {
		t.Error("Kari Haugen has two children")
	}
	if a.one(`SELECT count(*) FROM students WHERE first_name='Yusuf' AND last_name='Farah' AND number='S-20006' AND group_id=(SELECT id FROM groups WHERE name='11B')`) != 1 {
		t.Error("Yusuf Farah, 11B")
	}
	for _, n := range []string{"Chemistry 11-1", "Spanish 10-1", "Drama 9-1"} {
		if a.one(`SELECT count(*) FROM sections WHERE name=?`, n) < 1 {
			t.Errorf("section %s", n)
		}
	}
	if a.one(`SELECT count(*) FROM sections s JOIN terms t ON t.id=s.term_id JOIN enrollments e ON e.section_id=s.id JOIN students st ON st.id=e.student_id
		WHERE s.name='Chemistry 11-1' AND t.status='open' AND s.enrolled_count=s.capacity AND s.waitlist_count=3
		AND e.waitlist_position=1 AND st.first_name='Jonas' AND st.last_name='Lie'`) != 1 {
		t.Error("F3: Chemistry 11-1 in Term 2 is full, three wait, Jonas Lie first")
	}
	drama := a.one(`SELECT s.id FROM sections s JOIN terms t ON t.id=s.term_id WHERE s.name='Drama 9-1' AND t.status='open' AND s.capacity=s.enrolled_count+1`)
	if drama == 0 {
		t.Error("F4: Drama 9-1 in Term 2 has exactly one free place")
	}
	for _, n := range [][2]string{{"Nora", "Vik"}, {"Elias", "Moe"}} {
		if a.one(`SELECT count(*) FROM students st WHERE st.first_name=? AND st.last_name=? AND st.year_level=9
			AND NOT EXISTS (SELECT 1 FROM enrollments e JOIN sections s ON s.id=e.section_id WHERE e.student_id=st.id AND e.status IN ('enrolled','waitlisted')
				AND s.term_id=(SELECT term_id FROM sections WHERE id=?) AND s.block=(SELECT block FROM sections WHERE id=?))`, n[0], n[1], drama, drama) != 1 {
			t.Errorf("F4: %s %s has the block of Drama 9-1 free", n[0], n[1])
		}
	}
	if a.one(`SELECT count(*) FROM courses WHERE id NOT IN (SELECT course_id FROM sections)`) < 1 {
		t.Error("a course with no section")
	}
}

func TestEdgeCaseStudents(t *testing.T) {
	a := newApp(t, true)
	if a.one(`SELECT length(first_name||' '||last_name) FROM students WHERE number='S-20001'`) != 120 {
		t.Error("S-20001 has a name of 120 characters")
	}
	if a.one(`SELECT count(*) FROM students WHERE number='S-20002' AND last_name='Ærøy-Sæther'`) != 1 || a.one(`SELECT count(*) FROM students WHERE number='S-20003' AND last_name LIKE '%''%'`) != 1 {
		t.Error("æøå and apostrophe names")
	}
	if a.one(`SELECT count(*) FROM students s WHERE number='S-20004' AND email='' AND phone='' AND address='' AND notes='' AND medical_note='' AND NOT EXISTS(SELECT 1 FROM student_guardians WHERE student_id=s.id)`) != 1 {
		t.Error("S-20004 has every optional field empty and no guardian")
	}
	if a.one(`SELECT count(*) FROM students WHERE number='S-20005' AND notes LIKE '=%'`) != 1 {
		t.Error("S-20005 note starts with =")
	}
}

func TestTeachersHaveOneSectionPerBlock(t *testing.T) {
	a := newApp(t, true)
	if n := a.one(`SELECT count(*) FROM (SELECT t.staff_id, s.term_id, s.block FROM section_teachers t JOIN sections s ON s.id=t.section_id GROUP BY 1,2,3 HAVING count(*)>1)`); n != 0 {
		t.Fatalf("%d teacher/block clashes", n)
	}
	if n := a.one(`SELECT count(*) FROM (SELECT room_id, term_id, block FROM sections WHERE room_id IS NOT NULL GROUP BY 1,2,3 HAVING count(*)>1)`); n != 0 {
		t.Fatalf("%d room/block clashes", n)
	}
}

func TestOnlyDemoUsersHavePasswords(t *testing.T) {
	a := newApp(t, true)
	if n := a.one(`SELECT count(*) FROM users WHERE password_hash<>''`); n != 5+2 {
		t.Fatalf("%d users with a password, want 7", n)
	}
	if a.one(`SELECT count(*) FROM users WHERE password_hash<>'' AND password_hash NOT LIKE 'pbkdf2$%$%$%'`) != 0 {
		t.Fatal("hash format")
	}
}

func TestPasswordHash(t *testing.T) {
	h := hashPassword("campus-teacher-1")
	if !checkPassword("campus-teacher-1", h) || checkPassword("campus-teacher-2", h) || checkPassword("x", "") || checkPassword("x", "pbkdf2$a$b$c") {
		t.Fatal("password check")
	}
	if h == hashPassword("campus-teacher-1") {
		t.Fatal("each hash has its own salt")
	}
}

func TestFullSeed(t *testing.T) {
	if testing.Short() {
		t.Skip("full seed")
	}
	store, err := openStore(filepath.Join(t.TempDir(), "full.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer store.db.Close()
	if err = seedDemo(store, schoolToday(testNow), fullSeed); err != nil {
		t.Fatal(err)
	}
	a := &testApp{t: t, store: store}
	if n := a.one(`SELECT count(*) FROM students WHERE status IN ('active','leave')`); n != 1080 {
		t.Errorf("%d active and on-leave students", n)
	}
	if n := a.count("staff"); n != 70 {
		t.Errorf("%d staff", n)
	}
	if n := a.count("courses"); n != 84 {
		t.Errorf("%d courses", n)
	}
	if n := a.count("rooms"); n < 50 || n > 62 {
		t.Errorf("%d rooms", n)
	}
	if !strings.HasPrefix(fmt.Sprint(a.count("sections")), "7") && a.count("sections") < 400 {
		t.Errorf("%d sections", a.count("sections"))
	}
}
