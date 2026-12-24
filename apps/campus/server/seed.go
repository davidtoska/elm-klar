package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"strings"
	"time"
)

// seedSizeSpec holds the row counts of one seed size (COMMON 1.4).
type seedSizeSpec struct {
	name                 string
	years                []int
	groups, perGroup     int
	electives            int // elective courses per year level
	electiveSections     int // sections per elective course
	unoffered            int // extra courses per year that no term offers
	teachers, office     int
	lastYearBothTerms    bool
	graduated, withdrawn int
	auditRows            int
	extraClassrooms      int
	labs, gyms, arts     int
}

type seedSize = *seedSizeSpec

var smallSeed = &seedSizeSpec{name: "small", years: []int{9, 10, 11, 12}, groups: 2, perGroup: 6, electives: 3, electiveSections: 1,
	teachers: 12, office: 4, auditRows: 200, labs: 1, gyms: 1, extraClassrooms: 3}
var fullSeed = &seedSizeSpec{name: "full", years: []int{8, 9, 10, 11, 12, 13}, groups: 6, perGroup: 30, electives: 8, electiveSections: 2,
	unoffered: 2, teachers: 56, office: 14, lastYearBothTerms: true, graduated: 180, withdrawn: 25, auditRows: 6000,
	extraClassrooms: 5, labs: 6, gyms: 2, arts: 3}

// seeder carries the transaction, the random source and the first error of a seed run.
type seeder struct {
	tx    *sql.Tx
	rng   *rand.Rand
	today time.Time
	size  seedSize
	err   error
	stmts map[string]*sql.Stmt // the inserts, compiled once: a multi-row insert costs as much to parse as to run
	// results other seed files use
	yearStart   time.Time
	departments map[string]int64
	rooms       map[string]int64
	roomType    map[string]string
	groups      map[string]int64 // "10B" -> id
	staffIDs    map[string]int64 // "Ingrid Solberg" -> id
	teachers    []int64          // assignable teachers (active)
	terms       []termSpec
	courseList  []courseRef
}

func (sd *seeder) exec(query string, args ...any) int64 {
	if sd.err != nil {
		return 0
	}
	res, err := sd.run(query, args)
	if err != nil {
		sd.err = fmt.Errorf("seed: %w (%s)", err, strings.Join(strings.Fields(query)[:3], " "))
		return 0
	}
	id, _ := res.LastInsertId()
	return id
}

// run executes through a compiled statement when there are values; at most 200 are kept (the last chunk of a
// multi-row insert has a length of its own).
func (sd *seeder) run(query string, args []any) (sql.Result, error) {
	if len(args) == 0 {
		return sd.tx.Exec(query)
	}
	stmt := sd.stmts[query]
	if stmt == nil {
		if len(sd.stmts) >= 200 {
			return sd.tx.Exec(query, args...)
		}
		var err error
		if stmt, err = sd.tx.Prepare(query); err != nil {
			return nil, err
		}
		if sd.stmts == nil {
			sd.stmts = map[string]*sql.Stmt{}
		}
		sd.stmts[query] = stmt // closed with the transaction
	}
	return stmt.Exec(args...)
}

func (sd *seeder) pick(list []string) string { return list[sd.rng.IntN(len(list))] }

func (sd *seeder) chance(percent int) bool { return sd.rng.IntN(100) < percent }

// seedDemo fills an empty database and does nothing when it already has users (COMMON 1.4).
func seedDemo(store *Store, today time.Time, size seedSize) error {
	var users int
	if err := store.db.QueryRow(`SELECT count(*) FROM users`).Scan(&users); err != nil {
		return err
	}
	if users > 0 {
		return nil
	}
	tx, err := store.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	sd := &seeder{tx: tx, rng: rand.New(rand.NewPCG(20260101, 7)), today: today, size: size,
		departments: map[string]int64{}, rooms: map[string]int64{}, roomType: map[string]string{},
		groups: map[string]int64{}, staffIDs: map[string]int64{}}
	sd.exec(`PRAGMA cache_size=-131072`) // 128 MB while the seed runs, so pages are written once
	sd.settingsAndPeriods()
	sd.academicCalendar()
	sd.departmentsAndRooms()
	sd.staffAndUsers()
	sd.groupsRows()
	sd.studentsAndGuardians()
	sd.courses()
	sd.sections()
	sd.enrolments()
	sd.timetable()
	sd.attendance()
	sd.gradebooks()
	sd.reportCards()
	sd.messages()
	sd.followups()
	sd.cover()
	sd.auditHistory()
	sd.admissions()
	sd.fees()
	sd.exec(`PRAGMA cache_size=-2000`) // the default of SQLite
	if sd.err != nil {
		return sd.err
	}
	return tx.Commit()
}

func (sd *seeder) settingsAndPeriods() {
	sd.exec(`INSERT INTO school_settings(id,name) VALUES(1,'Solbakken International School')`)
	bell := [][2]int{{8*60 + 15, 9 * 60}, {9 * 60, 9*60 + 45}, {10 * 60, 10*60 + 45}, {10*60 + 45, 11*60 + 30}, {12 * 60, 12*60 + 45}, {12*60 + 45, 13*60 + 30}, {13*60 + 45, 14*60 + 30}}
	for i, p := range bell {
		sd.exec(`INSERT INTO periods(number,starts_min,ends_min) VALUES(?,?,?)`, i+1, p[0], p[1])
	}
}

// ascii turns Norwegian letters into the ones an email address uses.
func ascii(s string) string {
	r := strings.NewReplacer("æ", "ae", "ø", "o", "å", "a", "Æ", "Ae", "Ø", "O", "Å", "A", "é", "e", "á", "a", "ö", "o", "ü", "u", "ć", "c", "š", "s", "'", "", " ", "", "-", "")
	return strings.ToLower(r.Replace(s))
}

var norwegianFirst = []string{"Emil", "Nora", "Jakob", "Sofie", "Lucas", "Ingrid", "Oliver", "Maja", "Filip", "Thea", "Mathias", "Sara", "Henrik", "Ida", "Sander", "Amalie", "Kristian", "Julie", "Magnus", "Emilie", "Andreas", "Hanna", "Tobias", "Lea", "Sebastian", "Mia", "Elias", "Frida", "Odin", "Selma"}
var norwegianLast = []string{"Hansen", "Johansen", "Olsen", "Larsen", "Andersen", "Pedersen", "Nilsen", "Kristiansen", "Jensen", "Karlsen", "Johnsen", "Pettersen", "Eriksen", "Berg", "Haugen", "Hagen", "Johannessen", "Andreassen", "Jacobsen", "Dahl", "Jørgensen", "Halvorsen", "Henriksen", "Lund", "Sørensen", "Moe", "Aas", "Lie", "Brenna", "Vik", "Strand", "Solheim", "Bakken", "Gundersen", "Næss", "Ødegård"}
var intlFirst = []string{"Aisha", "Yusuf", "Mateo", "Anya", "Liam", "Fatima", "Noah", "Chloe", "Rafael", "Mei", "Daniel", "Amira", "Arjun", "Elena", "Omar", "Sofia", "Hugo", "Leila", "Ivan", "Zara", "Tariq", "Camille", "Mikael", "Priya"}
var intlLast = []string{"Farah", "Khan", "Garcia", "Petrov", "Smith", "Ali", "Nguyen", "Dubois", "Silva", "Chen", "Rossi", "Haddad", "Patel", "Kowalski", "Müller", "Okafor", "Tanaka", "Ibrahim", "Novak", "Murphy"}
var streets = []string{"Strandgaten", "Nygårdsgaten", "Kong Oscars gate", "Fjøsangerveien", "Haukelandsbakken", "Olav Kyrres gate", "Møhlenpris", "Sandviksveien", "Lungegårdskaien", "Kalfarveien"}

// personName draws a name: 60 % Norwegian, 40 % international.
func (sd *seeder) personName() (first, last string, norwegian bool) {
	if sd.chance(60) {
		return sd.pick(norwegianFirst), sd.pick(norwegianLast), true
	}
	return sd.pick(intlFirst), sd.pick(intlLast), false
}

func (sd *seeder) phone() string {
	return fmt.Sprintf("+47 9%02d %02d %03d", sd.rng.IntN(100), sd.rng.IntN(100), sd.rng.IntN(1000))
}

func (sd *seeder) address() (street, postal, city string) {
	return fmt.Sprintf("%s %d", sd.pick(streets), 1+sd.rng.IntN(120)), fmt.Sprintf("50%02d", sd.rng.IntN(60)), "Bergen"
}

func (sd *seeder) auditHistory() {
	if sd.err != nil {
		return
	}
	var systemID int64
	if err := sd.tx.QueryRow(`SELECT id FROM users WHERE name='System'`).Scan(&systemID); err != nil {
		sd.err = err
		return
	}
	var maxStudent int64
	_ = sd.tx.QueryRow(`SELECT COALESCE(MAX(id),0) FROM students`).Scan(&maxStudent)
	start := sd.today.AddDate(-2, 0, 0)
	span := int(sd.today.Sub(start).Hours() / 24)
	for i := 0; i < sd.size.auditRows; i++ {
		at := start.AddDate(0, 0, sd.rng.IntN(span)).Add(time.Duration(8+sd.rng.IntN(8))*time.Hour + time.Duration(sd.rng.IntN(60))*time.Minute)
		sid := 1 + sd.rng.Int64N(maxStudent)
		sd.exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail) VALUES(?,?,?,?,?,?,?,?)`,
			formatMoment(at), systemID, "System", "student.update", "student", sid, "Student record updated", "{}")
	}
}
