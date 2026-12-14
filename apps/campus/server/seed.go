package main

import (
	"database/sql"
	"fmt"
	"math"
	"math/rand/v2"
	"time"
)

// Demo sign-in personas. The passwords are documented in README.md; only these users can sign in.
var demoUsers = []struct{ Name, Email, Role, Team, Password string }{
	{"Ada Admin", "ada@campus.test", roleAdmin, "Office", "admin-demo-pass"},
	{"Ivar Admin", "ivar@campus.test", roleAdmin, "Office", "admin-demo-pass"},
	{"Tove Teacher", "tove@campus.test", roleTeacher, "Mathematics", "teacher-demo-pass"},
	{"Tor Teacher", "tor@campus.test", roleTeacher, "Languages", "teacher-demo-pass"},
	{"Gro Guardian", "gro@campus.test", roleGuardian, "", "guardian-demo-pass"},
}

var teacherNames = []string{
	"Tove Teacher", "Tor Teacher", "Kari Nordmann", "Lars Moen", "Marte Dahl", "Nils Foss", "Oda Berg", "Per Haugen",
	"Tora Lund", "Sindre Vik", "Hanne Strand", "Jon Aas", "Eli Brekke", "Geir Solheim", "Ingrid Roth", "Bjorn Eide",
}

var firstNames = []string{"Emma", "Noah", "Olivia", "Liam", "Sofie", "Jakob", "Nora", "Lucas", "Ella", "Oliver", "Maja", "Filip", "Ida", "Emil", "Thea", "Mathias", "Sara", "Henrik", "Julie", "Aksel", "Amalie", "Sander", "Frida", "Elias"}
var lastNames = []string{"Hansen", "Johansen", "Olsen", "Larsen", "Andersen", "Pedersen", "Nilsen", "Kristiansen", "Jensen", "Karlsen", "Johnsen", "Pettersen", "Eriksen", "Berg", "Haugen", "Hagen", "Johannessen", "Andreassen", "Jacobsen", "Dahl"}

var subjectSeeds = []struct{ Code, Name string }{
	{"MAT", "Mathematics"}, {"NOR", "Norwegian"}, {"ENG", "English"}, {"SCI", "Science"},
	{"SOC", "Social studies"}, {"PE", "Physical education"}, {"ART", "Art and design"}, {"MUS", "Music"},
}

var roomSeeds = []struct {
	Name, Kind string
	Capacity   int
}{
	{"R101", "classroom", 30}, {"R102", "classroom", 30}, {"R103", "classroom", 30}, {"R104", "classroom", 30},
	{"R201", "classroom", 30}, {"R202", "classroom", 30}, {"R203", "classroom", 30}, {"R204", "classroom", 30},
	{"R205", "classroom", 28}, {"R206", "classroom", 28}, {"R207", "classroom", 28}, {"R208", "classroom", 28},
	{"Lab 1", "lab", 24}, {"Gym", "gym", 60},
}

var assessmentKinds = []string{"test", "homework", "project", "test", "homework", "exam"}

// periodStart is the first minute of each of the six daily periods (08:30, 09:30, ...).
func periodStart(p int) int { return 8*60 + 30 + p*60 }

type seedConfig struct {
	Levels      []int // year levels
	PerLevel    int   // classes per year level
	PerClass    int   // students per class
	SchoolDays  int   // days of attendance
	Assessments int   // per course
	Anchor      time.Time
}

// fullSeed is the demo school: 288 students, 96 courses, about 20 000 attendance rows and 14 000 grades.
func fullSeed() seedConfig {
	return seedConfig{Levels: []int{8, 9, 10}, PerLevel: 4, PerClass: 24, SchoolDays: 70, Assessments: 6, Anchor: time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)}
}

func day(t time.Time) string { return t.Format("2006-01-02") }

func (s *Store) seed(cfg seedConfig) error {
	var n int
	if err := s.db.QueryRow(`SELECT count(*) FROM users`).Scan(&n); err != nil {
		return err
	}
	if n > 0 {
		return nil
	}
	rng := rand.New(rand.NewPCG(20261214, 14))
	if _, err := s.db.Exec(`PRAGMA synchronous=OFF`); err != nil {
		return err
	}
	defer s.db.Exec(`PRAGMA synchronous=NORMAL`)
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	exec := func(q string, args ...any) int64 {
		if err != nil {
			return 0
		}
		var res sql.Result
		res, err = tx.Exec(q, args...)
		if err != nil {
			err = fmt.Errorf("%s: %w", q[:min(len(q), 40)], err)
			return 0
		}
		id, _ := res.LastInsertId()
		return id
	}
	stamp := cfg.Anchor.Format(time.RFC3339)
	var adminID, demoGuardian int64
	var demoTeachers []int64
	for _, u := range demoUsers {
		salt := newSalt()
		id := exec(`INSERT INTO users(email,name,role,team,salt,password_hash) VALUES(?,?,?,?,?,?)`, u.Email, u.Name, u.Role, u.Team, salt, hashPassword(u.Password, salt))
		switch u.Role {
		case roleAdmin:
			if adminID == 0 {
				adminID = id
			}
		case roleTeacher:
			demoTeachers = append(demoTeachers, id)
		default:
			demoGuardian = id
		}
	}
	teachers := append([]int64{}, demoTeachers...)
	for i := len(demoTeachers); i < len(teacherNames); i++ {
		teachers = append(teachers, exec(`INSERT INTO users(email,name,role,team) VALUES(?,?,?,?)`, fmt.Sprintf("teacher%02d@campus.test", i+1), teacherNames[i], roleTeacher, subjectSeeds[(i/2)%len(subjectSeeds)].Name))
	}
	term := exec(`INSERT INTO terms(name,starts_on,ends_on) VALUES(?,?,?)`, "Autumn 2026", "2026-08-17", "2026-12-18")
	exec(`INSERT INTO terms(name,starts_on,ends_on) VALUES(?,?,?)`, "Spring 2027", "2027-01-05", "2027-06-18")
	var subjects []int64
	for _, sub := range subjectSeeds {
		subjects = append(subjects, exec(`INSERT INTO subjects(code,name) VALUES(?,?)`, sub.Code, sub.Name))
	}
	var rooms []int64
	for _, r := range roomSeeds {
		rooms = append(rooms, exec(`INSERT INTO rooms(name,kind,capacity) VALUES(?,?,?)`, r.Name, r.Kind, r.Capacity))
	}
	if err != nil {
		return err
	}

	type classRow struct {
		id    int64
		name  string
		level int
	}
	var classes []classRow
	for _, level := range cfg.Levels {
		for i := 0; i < cfg.PerLevel; i++ {
			name := fmt.Sprintf("%d%c", level, 'A'+i)
			id := exec(`INSERT INTO classes(name,year_level,homeroom) VALUES(?,?,?)`, name, level, teachers[(len(classes)*3)%len(teachers)])
			classes = append(classes, classRow{id, name, level})
		}
	}
	// Courses: every class takes every subject; two teachers per subject share the classes.
	type courseRow struct {
		id, teacher, subject int64
		class                int
	}
	var courses []courseRow
	for ci, c := range classes {
		for si, sub := range subjectSeeds {
			teacher := teachers[(si*2+ci%2)%len(teachers)]
			id := exec(`INSERT INTO courses(code,name,subject,class,teacher,term,capacity) VALUES(?,?,?,?,?,?,?)`,
				sub.Code+"-"+c.name, sub.Name+" "+c.name, subjects[si], c.id, teacher, term, cfg.PerClass+4)
			courses = append(courses, courseRow{id, teacher, subjects[si], ci})
		}
	}
	if err != nil {
		return err
	}
	// Timetable: a greedy scheduler that never double-books a class, a teacher or a room.
	busy := map[[3]int64]bool{} // kind (0 class, 1 teacher, 2 room), id, weekday*10+period
	for i, co := range courses {
		si := i % len(subjectSeeds)
		lessons := 3
		if si < 3 {
			lessons = 4
		}
		placed := 0
		for try := 0; try < 200 && placed < lessons; try++ {
			d, p := rng.IntN(5)+1, rng.IntN(6)
			key := int64(d*10 + p)
			if busy[[3]int64{0, int64(co.class), key}] || busy[[3]int64{1, co.teacher, key}] {
				continue
			}
			room := int64(-1)
			wantKind := "classroom"
			if si == 5 {
				wantKind = "gym"
			} else if si == 3 && rng.IntN(2) == 0 {
				wantKind = "lab"
			}
			for ri, r := range roomSeeds {
				if r.Kind == wantKind && !busy[[3]int64{2, rooms[ri], key}] {
					room = rooms[ri]
					break
				}
			}
			if room < 0 {
				continue
			}
			sameDay := false
			for q := 0; q < 6; q++ {
				if busy[[3]int64{3, co.id, int64(d*10 + q)}] {
					sameDay = true
				}
			}
			if sameDay {
				continue
			}
			busy[[3]int64{0, int64(co.class), key}] = true
			busy[[3]int64{1, co.teacher, key}] = true
			busy[[3]int64{2, room, key}] = true
			busy[[3]int64{3, co.id, key}] = true
			exec(`INSERT INTO timetable_slots(course,room,weekday,start_min,end_min) VALUES(?,?,?,?,?)`, co.id, room, d, periodStart(p), periodStart(p)+50)
			placed++
		}
	}
	if err != nil {
		return err
	}

	// Students, their guardians and their enrolments.
	type studentRow struct {
		id      int64
		class   int
		ability float64
	}
	var students []studentRow
	number := 1000
	for ci, c := range classes {
		for i := 0; i < cfg.PerClass; i++ {
			number++
			surname := lastNames[rng.IntN(len(lastNames))]
			name := firstNames[rng.IntN(len(firstNames))] + " " + surname
			born := fmt.Sprintf("%d-%02d-%02d", 2026-c.level-6+0, rng.IntN(12)+1, rng.IntN(28)+1)
			status := "active"
			if rng.IntN(100) == 0 {
				status = "withdrawn"
			}
			sid := exec(`INSERT INTO students(number,name,class,born_on,status) VALUES(?,?,?,?,?)`, fmt.Sprintf("S%d", number), name, c.id, born, status)
			students = append(students, studentRow{sid, ci, 0.45 + rng.Float64()*0.5})
			if len(students) <= 2 {
				exec(`INSERT INTO guardian_links(user,student,relation) VALUES(?,?,?)`, demoGuardian, sid, "parent")
			} else {
				gid := exec(`INSERT INTO users(email,name,role,phone) VALUES(?,?,?,?)`, fmt.Sprintf("guardian%d@campus.test", sid), firstNames[rng.IntN(len(firstNames))]+" "+surname, roleGuardian, fmt.Sprintf("+47 9%07d", rng.IntN(10000000)))
				exec(`INSERT INTO guardian_links(user,student,relation) VALUES(?,?,?)`, gid, sid, "parent")
			}
			for si := range subjectSeeds {
				st := "enrolled"
				if rng.IntN(100) == 0 {
					st = "withdrawn"
				}
				exec(`INSERT INTO enrolments(student,course,status,enrolled_at) VALUES(?,?,?,?)`, sid, courses[ci*len(subjectSeeds)+si].id, st, "2026-08-17T08:00:00Z")
			}
		}
	}
	if err != nil {
		return err
	}

	// Assessments and grades.
	insertGrade, e := tx.Prepare(`INSERT INTO grades(assessment,student,score,graded_by,updated_at) VALUES(?,?,?,?,?)`)
	if e != nil {
		return e
	}
	for ci := range classes {
		for si := range subjectSeeds {
			co := courses[ci*len(subjectSeeds)+si]
			for a := 0; a < cfg.Assessments; a++ {
				held := time.Date(2026, 8, 31, 0, 0, 0, 0, time.UTC).AddDate(0, 0, a*17+si)
				kind := assessmentKinds[a%len(assessmentKinds)]
				maxScore := 100
				if kind == "homework" {
					maxScore = 20
				}
				aid := exec(`INSERT INTO assessments(course,title,kind,weight,max_score,held_on) VALUES(?,?,?,?,?,?)`, co.id, fmt.Sprintf("%s %d", kind, a+1), kind, 1+a%3, maxScore, day(held))
				for _, st := range students {
					if st.class != ci || err != nil {
						continue
					}
					var score any
					if !(a == cfg.Assessments-1 && rng.IntN(3) == 0) {
						v := st.ability + rng.NormFloat64()*0.12
						score = math.Round(math.Max(0, math.Min(1, v))*float64(maxScore)*2) / 2
					}
					if _, err = insertGrade.Exec(aid, st.id, score, co.teacher, stamp); err != nil {
						return err
					}
				}
			}
		}
	}
	if err != nil {
		return err
	}

	// Attendance for the last school days.
	insertAtt, e := tx.Prepare(`INSERT INTO attendance(student,day,status,marked_by) VALUES(?,?,?,?)`)
	if e != nil {
		return e
	}
	var days []string
	for d := cfg.Anchor; len(days) < cfg.SchoolDays; d = d.AddDate(0, 0, -1) {
		if d.Weekday() != time.Saturday && d.Weekday() != time.Sunday {
			days = append(days, day(d))
		}
	}
	for _, st := range students {
		for _, d := range days {
			status := "present"
			switch r := rng.IntN(100); {
			case r < 3:
				status = "absent"
			case r < 6:
				status = "late"
			case r < 8:
				status = "excused"
			}
			if _, err = insertAtt.Exec(st.id, d, status, teachers[st.class%len(teachers)]); err != nil {
				return err
			}
		}
	}

	// Report cards for the autumn term.
	comments := []string{"Works steadily and asks good questions.", "Shows clear progress this term.", "Should prepare more for tests.", "A positive presence in the class.", ""}
	for _, st := range students {
		status := "draft"
		if st.id%2 == 0 {
			status = "published"
		}
		exec(`INSERT INTO report_cards(student,term,status,comment,conduct,updated_at) VALUES(?,?,?,?,?,?)`, st.id, term, status, comments[rng.IntN(len(comments))], []string{"good", "good", "very good", "satisfactory"}[rng.IntN(4)], stamp)
	}
	exec(`INSERT INTO audit(at,user,method,path,action,entity,entity_id,summary) VALUES(?,?,?,?,?,?,?,?)`, stamp, adminID, "POST", "/seed", "seed", "school", 0, "Demo school seeded")
	if err != nil {
		return err
	}
	return tx.Commit()
}
