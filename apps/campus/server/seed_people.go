package main

import (
	"fmt"
	"strings"
)

type demoAccount struct {
	name, role string
	staff      bool
	active     bool
	password   string
}

// demoSecret is the synthetic demo password of a role and number (COMMON 1.5).
func demoSecret(role string, n int) string { return fmt.Sprintf("campus-%s-%d", role, n) }

func demoEmail(name string) string {
	return strings.ReplaceAll(ascii2(name), " ", ".") + "@solbakken.example"
}

func ascii2(name string) string {
	r := strings.NewReplacer("æ", "ae", "ø", "o", "å", "a", "Æ", "Ae", "Ø", "O", "Å", "A")
	return strings.ToLower(r.Replace(name))
}

func (sd *seeder) addStaff(number int, first, last, kind string, active bool, dept string, maxLessons int) int64 {
	var deptID any
	if dept != "" {
		deptID = sd.departments[dept]
	}
	name := first + " " + last
	id := sd.exec(`INSERT INTO staff(number,first_name,last_name,kind,department_id,email,phone,active,max_weekly_lessons) VALUES(?,?,?,?,?,?,?,?,?)`,
		fmt.Sprintf("E-%04d", number), first, last, kind, deptID, demoEmail(name), sd.phone(), boolInt(active), maxLessons)
	sd.staffIDs[name] = id
	return id
}

func (sd *seeder) addUser(name, role string, staff, guardian int64, active bool, password string) {
	hash := ""
	if password != "" {
		hash = hashPassword(password)
	}
	var s, g any
	if staff != 0 {
		s = staff
	}
	if guardian != 0 {
		g = guardian
	}
	sd.exec(`INSERT INTO users(email,name,role,password_hash,active,staff_id,guardian_id) VALUES(?,?,?,?,?,?,?)`,
		demoEmail(name), name, role, hash, boolInt(active), s, g)
}

func (sd *seeder) staffAndUsers() {
	n := 1
	next := func() int { n++; return n - 1 }
	astrid := sd.addStaff(next(), "Astrid", "Lund", "office", true, "", 0)
	marte := sd.addStaff(next(), "Marte", "Nygård", "office", true, "", 0)
	ingrid := sd.addStaff(next(), "Ingrid", "Solberg", "teacher", true, "Mathematics", 24)
	jonas := sd.addStaff(next(), "Jonas", "Berg", "teacher", true, "Sciences", 24)
	signe := sd.addStaff(next(), "Signe", "Vik", "teacher", false, "Humanities", 24)
	sd.teachers = []int64{ingrid, jonas}
	for i := 0; i < sd.size.teachers-3; i++ {
		first, last, _ := sd.personName()
		max := 24
		if i >= sd.size.teachers-3-12 && sd.size.name == "full" {
			max = 8 + sd.rng.IntN(7)
		}
		id := sd.addStaff(next(), first, last, "teacher", true, departmentNames[i%len(departmentNames)], max)
		sd.teachers = append(sd.teachers, id)
	}
	for i := 0; i < sd.size.office-2; i++ {
		first, last, _ := sd.personName()
		sd.addStaff(next(), first, last, "office", true, "", 0)
	}
	sd.addUser("Astrid Lund", roleAdministrator, astrid, 0, true, demoSecret(roleAdministrator, 1))
	sd.addUser("Marte Nygård", roleRegistrar, marte, 0, true, demoSecret(roleRegistrar, 1))
	sd.addUser("Ingrid Solberg", roleTeacher, ingrid, 0, true, demoSecret(roleTeacher, 1))
	sd.addUser("Jonas Berg", roleTeacher, jonas, 0, true, demoSecret(roleTeacher, 2))
	sd.addUser("Signe Vik", roleTeacher, signe, 0, false, demoSecret(roleTeacher, 3))
	sd.addUser("Henrik Dahl", roleBursar, 0, 0, true, demoSecret(roleBursar, 1))
	sd.exec(`INSERT INTO users(email,name,role,password_hash,active) VALUES('system@solbakken.example','System','administrator','',1)`)
}

func (sd *seeder) groupsRows() {
	home := []int64{}
	ingrid, jonas := sd.staffIDs["Ingrid Solberg"], sd.staffIDs["Jonas Berg"]
	for _, t := range sd.teachers {
		if t != ingrid && t != jonas {
			home = append(home, t)
		}
	}
	i := 0
	for _, y := range sd.size.years {
		for g := 0; g < sd.size.groups; g++ {
			name := fmt.Sprintf("%d%c", y, 'A'+g)
			var teacher any
			if name == "10B" {
				teacher = ingrid
			} else if i < len(home) {
				teacher = home[i]
				i++
			}
			sd.groups[name] = sd.exec(`INSERT INTO groups(name,year_level,homeroom_teacher_id,room_id) VALUES(?,?,?,?)`, name, y, teacher, sd.rooms[homeRoomCode(y, g)])
		}
	}
}

type studentSpec struct {
	number         int
	first, last    string
	status         string
	notes, medical string
	emptyOptional  bool
	noGuardian     bool
	guardian       string // shared guardian key
}

var medicalNotes = []string{"Asthma: inhaler in the school bag.", "Peanut allergy: adrenaline pen at the office.", "Type 1 diabetes: see the care plan.", "Epilepsy: rescue medication at the office."}

func longName() (string, string) {
	first := "Alexandra"
	last := strings.Repeat("Montgomery-Vandenberghe-", 6)
	last = strings.TrimRight(last[:120-len(first)-1], "-")
	return first, last
}

// specialKey names a seat: year, group index, place in the group (30 places at the full seed).
func specialKey(year, group, place int) int { return year*10000 + group*100 + place }

func (sd *seeder) specials() map[int]studentSpec {
	f, l := longName()
	return map[int]studentSpec{
		specialKey(10, 0, 0): {number: 20001, first: f, last: l},
		specialKey(10, 0, 1): {number: 20002, first: "Bjørn", last: "Ærøy-Sæther"},
		specialKey(10, 1, 0): {number: 20003, first: "Aoife", last: "O'Connor"},
		specialKey(11, 0, 0): {number: 20004, first: "Linnea", last: "Roald", emptyOptional: true, noGuardian: true},
		specialKey(11, 0, 1): {number: 20005, first: "Mikkel", last: "Strand", notes: "=SUM(A1:A3) call the office before the trip."},
		specialKey(11, 1, 0): {number: 20006, first: "Yusuf", last: "Farah", guardian: "Omar Farah"},
		specialKey(10, 0, 2): {first: "Emma", last: "Haugen", guardian: "Kari Haugen"},
		specialKey(12, 0, 0): {first: "Magnus", last: "Haugen", guardian: "Kari Haugen"},
		specialKey(12, 1, 5): {first: "Tobias", last: "Moe", status: "leave"},
	}
}

func (sd *seeder) studentsAndGuardians() {
	if sd.err != nil {
		return
	}
	specials := sd.specials()
	shared := map[string]int64{}
	auto := 20007
	gcount := 0
	newGuardian := func(first, last string, norwegian bool) int64 {
		street, postal, city := sd.address()
		lang := "en"
		if norwegian {
			lang = "nb"
		}
		gcount++
		return sd.exec(`INSERT INTO guardians(first_name,last_name,sort_name,email,phone,address,postal_code,city,language) VALUES(?,?,?,?,?,?,?,?,?)`,
			first, last, strings.ToLower(last+" "+first), fmt.Sprintf("%s.%s%d@mail.example", ascii(first), ascii(last), gcount), sd.phone(), street, postal, city, lang)
	}
	link := func(student, guardian int64, relation string, primary bool) {
		sd.exec(`INSERT INTO student_guardians(student_id,guardian_id,relation,is_primary,is_billing,receives_messages,portal_access) VALUES(?,?,?,?,?,1,1)`,
			student, guardian, relation, boolInt(primary), boolInt(primary))
	}
	add := func(year int, g int, spec studentSpec, graduated bool, status string) {
		first, last := spec.first, spec.last
		norwegian := true
		if first == "" {
			first, last, norwegian = sd.personName()
		}
		number := spec.number
		if number == 0 {
			number = auto
			auto++
		}
		st := "active"
		if status != "" {
			st = status
		}
		if spec.status != "" {
			st = spec.status
		}
		var group any
		if g >= 0 {
			group = sd.groups[fmt.Sprintf("%d%c", year, 'A'+g)]
		}
		dob := fmt.Sprintf("%04d-%02d-%02d", sd.yearStart.Year()-(year+5), 1+sd.rng.IntN(12), 1+sd.rng.IntN(28))
		enrolled := fmt.Sprintf("%04d-08-18", sd.yearStart.Year()-sd.rng.IntN(3))
		var leftOn any
		if st == "graduated" {
			leftOn = fmt.Sprintf("%04d-06-20", sd.yearStart.Year())
		} else if st == "withdrawn" {
			leftOn = day(sd.today.AddDate(0, 0, -30-sd.rng.IntN(300)))
		}
		email, phone, street, postal, city, notes, medical := "", "", "", "", "", spec.notes, ""
		if !spec.emptyOptional {
			email = fmt.Sprintf("%s.%s%d@students.solbakken.example", ascii(first), ascii(last), number%1000)
			phone = sd.phone()
			street, postal, city = sd.address()
			if sd.chance(9) {
				medical = sd.pick(medicalNotes)
			}
		}
		id := sd.exec(`INSERT INTO students(number,first_name,last_name,sort_name,date_of_birth,year_level,group_id,status,enrolled_on,left_on,email,phone,address,postal_code,city,notes,medical_note,billing_currency)
			VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
			fmt.Sprintf("S-%d", number), first, last, strings.ToLower(last+" "+first), dob, year, group, st, enrolled, leftOn,
			email, phone, street, postal, city, notes, medical, "NOK")
		if spec.noGuardian {
			return
		}
		if spec.guardian != "" {
			gid, ok := shared[spec.guardian]
			if !ok {
				parts := strings.SplitN(spec.guardian, " ", 2)
				gid = newGuardian(parts[0], parts[1], true)
				shared[spec.guardian] = gid
			}
			link(id, gid, "guardian", true)
			return
		}
		gl := last
		if sd.chance(15) {
			_, gl, _ = sd.personName()
		}
		gf := sd.pick(norwegianFirst)
		if !norwegian {
			gf = sd.pick(intlFirst)
		}
		rel := []string{"mother", "father", "guardian"}[sd.rng.IntN(3)]
		link(id, newGuardian(gf, gl, norwegian), rel, true)
		if sd.chance(40) {
			link(id, newGuardian(sd.pick(norwegianFirst), gl, norwegian), []string{"father", "mother"}[sd.rng.IntN(2)], false)
		}
	}
	// the numbered edge cases come first, so S-20001 to S-20006 are what the README says
	for _, y := range sd.size.years {
		for g := 0; g < sd.size.groups; g++ {
			for i := 0; i < sd.size.perGroup; i++ {
				if sp, ok := specials[specialKey(y, g, i)]; ok && sp.number != 0 {
					add(y, g, sp, false, "")
				}
			}
		}
	}
	for _, y := range sd.size.years {
		for g := 0; g < sd.size.groups; g++ {
			for i := 0; i < sd.size.perGroup; i++ {
				sp := specials[specialKey(y, g, i)]
				if sp.number == 0 {
					add(y, g, sp, false, "")
				}
			}
		}
	}
	for i := 0; i < sd.size.graduated; i++ {
		add(13, -1, studentSpec{}, true, "graduated")
	}
	for i := 0; i < sd.size.withdrawn; i++ {
		add(10+i%3, -1, studentSpec{}, false, "withdrawn")
	}
	// the two demo guardians sign in; their children are linked above
	for _, d := range []struct {
		name string
		n    int
	}{{"Kari Haugen", 1}, {"Omar Farah", 2}} {
		if gid, ok := shared[d.name]; ok {
			// Kari's portal starts in English and Omar's in Norwegian, so both languages are one sign-in away
			sd.exec(`UPDATE guardians SET language=? WHERE id=?`, map[int]string{1: "en", 2: "nb"}[d.n], gid)
			sd.addUser(d.name, roleGuardian, 0, gid, true, demoSecret(roleGuardian, d.n))
		}
	}
}
