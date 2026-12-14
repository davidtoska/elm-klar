package main

import (
	"database/sql"
	"fmt"
	"log"
	"math/rand/v2"
	"strings"
	"time"
)

// seedVersion rises when the shape of the demo company changes. A database
// seeded with another version is left alone and the start says so.
const seedVersion = "2"

// seedSize is the number of rows a seed makes. smallSeed is for tests and browser
// files; fullSeed is the demo company.
type seedSize struct{ employees int }

var (
	smallSeed = seedSize{employees: 60}
	fullSeed  = seedSize{employees: 3650}
)

// demoAccount is a named person of the seed with a sign-in (plan 2 and 3.4).
// Passwords are people-<key>-1 (COMMON 1.5) and are hashed before storage.
type demoAccount struct {
	key, first, last, title, role string
	number                        int // employee number, and 10000 + employee id
	inactive                      bool
}

func (a demoAccount) email() string    { return a.key + "@people.example" }
func (a demoAccount) password() string { return "people-" + a.key + "-1" }

var demoAccounts = []demoAccount{
	{"employee", "Maja", "Lunde", "Product Designer", roleEmployee, 10020, false},
	{"manager", "Henrik", "Solberg", "Engineering Manager", roleManager, 10021, false},
	{"director", "Astrid", "Haugen", "Director of Engineering", roleManager, 10022, false},
	{"hr", "Kari", "Moen", "HR Business Partner", roleHR, 10023, false},
	{"payroll", "Erik", "Lindqvist", "Payroll Specialist", rolePayroll, 10024, false},
	{"auditor", "Priya", "Shah", "Internal Auditor", roleAuditor, 10025, false},
	{"admin", "Tor", "Halvorsen", "Systems Administrator", roleAdmin, 10026, false},
	{"newhire", "Sofie", "Dahl", "Backend Engineer", roleEmployee, 10027, false},
	{"deactivated", "Olav", "Strand", "Support Agent", roleEmployee, 10028, true},
}

func (a demoAccount) employeeID() int64 { return int64(a.number - 10000) }

func namedAccount(id int64) (demoAccount, bool) {
	for _, a := range demoAccounts {
		if a.employeeID() == id {
			return a, true
		}
	}
	return demoAccount{}, false
}

type rng struct{ r *rand.Rand }

func newRng() *rng { return &rng{rand.New(rand.NewPCG(20260101, 7))} }

func (r *rng) intn(n int) int { return r.r.IntN(n) }
func (r *rng) between(lo, hi int) int {
	return lo + r.intn(hi-lo+1)
}
func (r *rng) pick(list []string) string { return list[r.intn(len(list))] }

var firstNames = strings.Fields(`Anders Bjorn Camilla Dag Eirik Frida Gunnar Hanne Ida Jon Kari Lars Mari Nils Ola Per Randi Silje Tor Unni
Vegard Wenche Ylva Aksel Birgit Christian Dina Espen Fredrik Gro Henrik Ingrid Johan Kristin Live Magnus Nora Oskar Pia Rune Sara Thea Ulrik
Vilde Wilhelm Yngve Astrid Bendik Cecilie Daniel Elise Felix Guro Håkon Iben Jakob Karoline Leif Mina Noah Olivia Preben Rikke Sondre Tiril Viktor`)

var lastNames = strings.Fields(`Aasen Berg Christiansen Dahl Eriksen Fossum Gundersen Haugen Isaksen Johansen Knutsen Larsen Moen Nilsen Olsen Pedersen
Quist Rasmussen Solberg Thomassen Ulvestad Vik Wold Ystad Andersen Bakken Corneliussen Danielsen Engen Finstad Granli Hagen Iversen Jacobsen
Kristiansen Lund Myhre Nygaard Ohlsen Paulsen Rustad Strand Tangen Utne Vang Wiik Amundsen Bye Carlsen Dybvik Edvardsen Fjeld Gran Helle
Ingebrigtsen Jensen Kvam Lie Mathisen Nordby`)

var asciiFold = strings.NewReplacer("å", "a", "ø", "o", "æ", "ae", "Å", "A", "Ø", "O", "Æ", "AE")

type deptDef struct {
	name, parent string
	weight       int
	fixed        int
	titles       []string
}

var deptDefs = []deptDef{
	{"Executive", "", 0, 4, []string{"Chief Operating Officer", "Chief Financial Officer", "Chief People Officer"}},
	{"Engineering", "", 0, 2, []string{"Engineering Director"}},
	{"Sales", "", 0, 2, []string{"Sales Director"}},
	{"Operations", "", 0, 2, []string{"Operations Director"}},
	{"Platform", "Engineering", 330, 0, []string{"Backend Engineer", "Site Reliability Engineer", "Platform Engineer", "Staff Engineer"}},
	{"Product Engineering", "Engineering", 420, 0, []string{"Frontend Engineer", "Full-stack Engineer", "QA Engineer", "Product Designer"}},
	{"Data", "Engineering", 160, 0, []string{"Data Engineer", "Data Analyst", "Data Scientist", "Analytics Engineer"}},
	{"Sales EMEA", "Sales", 260, 0, []string{"Account Executive", "Sales Development Rep", "Solutions Consultant", "Account Manager"}},
	{"Sales Americas", "Sales", 300, 0, []string{"Account Executive", "Sales Development Rep", "Solutions Consultant", "Account Manager"}},
	{"Customer Support", "Operations", 380, 0, []string{"Support Agent", "Senior Support Agent", "Support Specialist", "Escalation Manager"}},
	{"Logistics", "Operations", 300, 0, []string{"Logistics Coordinator", "Warehouse Operator", "Planner", "Procurement Specialist"}},
	{"Customer Success", "Operations", 250, 0, []string{"Customer Success Manager", "Onboarding Specialist", "Implementation Consultant", "Renewals Manager"}},
	{"Facilities", "Operations", 126, 0, []string{"Facilities Coordinator", "Office Manager", "Receptionist", "Technician"}},
	{"Finance", "", 120, 0, []string{"Accountant", "Financial Controller", "Payroll Specialist", "Financial Analyst"}},
	{"People & Culture", "", 90, 0, []string{"HR Business Partner", "Recruiter", "HR Coordinator", "Learning Specialist"}},
	{"Marketing", "", 160, 0, []string{"Content Marketer", "Marketing Manager", "Brand Designer", "Growth Marketer"}},
	{"Legal", "", 40, 0, []string{"Legal Counsel", "Paralegal", "Compliance Officer", "Contract Manager"}},
	{"Security", "", 60, 0, []string{"Security Engineer", "Security Analyst", "Risk Officer", "Incident Responder"}},
}

var seniority = []string{"", "Senior ", "Lead ", "Junior "}

// seedDemo fills an empty database with a synthetic company, relative to today
// (COMMON 1.4). It does nothing when users exist, so a restart never resets data.
func seedDemo(db *sql.DB, today time.Time, size seedSize) error {
	if count(db, `SELECT COUNT(*) FROM employees`) > 0 || count(db, `SELECT COUNT(*) FROM users`) > 0 {
		var version string
		_ = db.QueryRow(`SELECT value FROM meta WHERE key='seed_version'`).Scan(&version)
		if version != seedVersion {
			log.Print("Demo data is from an older seed: delete data/people.sqlite for the new company")
		}
		return nil
	}
	n := max(size.employees, 60)
	today = time.Date(today.Year(), today.Month(), today.Day(), 0, 0, 0, 0, time.UTC)
	seedToday := today.Format("2006-01-02")
	seedDate := func(offsetDays int) time.Time { return today.AddDate(0, 0, -offsetDays) }
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	r := newRng()
	anchor := seedDate(0)

	// Department sizes: fixed ones first, the rest by weight, the last weighted one takes the remainder.
	sizes := make([]int, len(deptDefs))
	fixedTotal, weightTotal, lastWeighted := 0, 0, 0
	for i, d := range deptDefs {
		if d.fixed > 0 {
			sizes[i] = d.fixed
			fixedTotal += d.fixed
		} else {
			weightTotal += d.weight
			lastWeighted = i
		}
	}
	remaining := n - fixedTotal
	assigned := 0
	for i, d := range deptDefs {
		if d.fixed == 0 && i != lastWeighted {
			sizes[i] = max(3, remaining*d.weight/weightTotal)
			assigned += sizes[i]
		}
	}
	sizes[lastWeighted] = max(3, remaining-assigned)

	deptID := map[string]int64{}
	for i, d := range deptDefs {
		id := int64(i + 1)
		deptID[d.name] = id
		var parent any
		if d.parent != "" {
			parent = deptID[d.parent]
		}
		if _, err := tx.Exec(`INSERT INTO departments(id,name,parent_id,cost_center) VALUES(?,?,?,?)`, id, d.name, parent, fmt.Sprintf("CC%03d", 100+i*10)); err != nil {
			return err
		}
	}

	insertEmployee, err := tx.Prepare(`INSERT INTO employees(id,number,first_name,last_name,email,phone,title,department_id,manager_id,status,location,employment_type,hire_date,birth_date,address,salary,currency,bonus_percent,emergency_name,emergency_phone,emergency_relation,version,updated_at)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer insertEmployee.Close()
	insertHistory, err := tx.Prepare(`INSERT INTO history(employee_id,at,actor,field,old_value,new_value) VALUES(?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer insertHistory.Close()

	type person struct {
		id, manager, dept int64
		hire              time.Time
		status            string
		leave             bool
	}
	people := []person{}
	emails := map[string]int{}
	heads := map[string]int64{}
	var ceo, platformLead, platformMember, hrMember int64
	var nextID int64

	streets := []string{"Storgata", "Kirkeveien", "Parkveien", "Havnegata", "Skolegata", "Bryggen", "Fjordveien", "Sjøgata"}
	relations := []string{"Spouse", "Parent", "Sibling", "Partner", "Friend"}
	cities := map[string]string{"Oslo": "0150", "Bergen": "5003", "Trondheim": "7011", "Stavanger": "4006", "Stockholm": "111 29", "Copenhagen": "1050", "London": "SW1A", "Remote": "9990"}
	currencyOf := map[string]string{"Stockholm": "SEK", "Copenhagen": "DKK", "London": "GBP"}

	for di, d := range deptDefs {
		var lead int64
		for i := 0; i < sizes[di]; i++ {
			nextID++
			id := nextID
			first, last := r.pick(firstNames), r.pick(lastNames)
			named, isNamed := namedAccount(id)
			if isNamed {
				first, last = named.first, named.last
			}
			base := strings.ToLower(asciiFold.Replace(first)) + "." + strings.ToLower(asciiFold.Replace(last))
			emails[base]++
			email := base + "@northwind.example"
			if emails[base] > 1 {
				email = fmt.Sprintf("%s%d@northwind.example", base, emails[base])
			}
			if isNamed {
				email = named.email()
			}
			var manager int64
			title := seniority[r.intn(len(seniority))] + r.pick(d.titles)
			switch {
			case id == 1:
				title, manager = "Chief Executive Officer", 0
				ceo = id
			case d.name == "Executive":
				title, manager = d.titles[(i-1)%len(d.titles)], ceo
			case i == 0:
				title = "Head of " + d.name
				if d.fixed > 0 {
					title = d.titles[0]
				}
				manager = ceo
				if d.parent != "" {
					manager = heads[d.parent]
				}
				heads[d.name] = id
			case d.fixed > 0:
				title, manager = "Executive Assistant", heads[d.name]
			case i%12 == 1:
				title, manager = "Team Lead", heads[d.name]
				lead = id
			default:
				manager = lead
				if lead == 0 {
					manager = heads[d.name]
				}
			}
			if isNamed {
				title = named.title
			}
			if d.name == "Executive" && i == 0 {
				heads[d.name] = id
			}
			if d.name == "Platform" && i == 1 {
				platformLead = id
			}
			if d.name == "Platform" && i == 2 {
				platformMember = id
			}
			if d.name == "People & Culture" && i == 2 {
				hrMember = id
			}
			hireDays := 60 + r.intn(4800)
			if r.intn(100) < 5 {
				hireDays = r.intn(60)
			}
			if id == 1 {
				hireDays = 5200
			}
			hire := seedDate(hireDays)
			if isNamed && named.key == "newhire" {
				hire = today.AddDate(0, 0, 9) // starts in 9 days, onboarding open
			}
			starting := !isNamed && i > 2 && i%12 != 1 && id%90 == 45 // about 40 people start within 8 weeks
			if starting {
				hire = today.AddDate(0, 0, 1+int(id)%56)
			}
			status := "active"
			switch roll := r.intn(100); {
			case roll < 3:
				status = "on_leave"
			case roll < 20:
				status = "terminated"
			}
			if isNamed || starting || i < 3 || i%12 == 1 || id == platformLead || id == platformMember || id == hrMember {
				status = "active"
			}
			location := r.pick(locations)
			if id == 8 || (isNamed && named.key == "auditor") {
				location = "London"
			}
			if id == 11 {
				location = "Oslo"
			}
			currency := "NOK"
			if c, ok := currencyOf[location]; ok {
				currency = c
			}
			salary := 480000 + r.intn(700000)
			if i == 0 {
				salary += 400000
			}
			emergency := [3]string{}
			if r.intn(100) < 80 {
				emergency = [3]string{r.pick(firstNames) + " " + last, fmt.Sprintf("+47 9%02d %02d %03d", r.intn(100), r.intn(100), r.intn(1000)), r.pick(relations)}
			}
			birth := time.Date(1962+r.intn(40), time.Month(1+r.intn(12)), 1+r.intn(28), 0, 0, 0, 0, time.UTC)
			kind := "permanent"
			switch roll := r.intn(100); {
			case roll < 6:
				kind = "fixed_term"
			case roll < 9:
				kind = "contractor"
			case roll < 11:
				kind = "intern"
			}
			address := fmt.Sprintf("%s %d, %s %s", r.pick(streets), 1+r.intn(120), cities[location], strings.Split(location, " ")[0])
			var managerValue any
			if manager != 0 {
				managerValue = manager
			}
			if _, err := insertEmployee.Exec(id, fmt.Sprint(10000+id), first, last, email, fmt.Sprintf("+47 4%02d %02d %03d", r.intn(100), r.intn(100), r.intn(1000)), title, deptID[d.name], managerValue,
				status, location, kind, hire.Format("2006-01-02"), birth.Format("2006-01-02"), address, salary, currency, r.intn(4)*5, emergency[0], emergency[1], emergency[2], 1, seedToday+"T08:00:00Z"); err != nil {
				return err
			}
			people = append(people, person{id, manager, deptID[d.name], hire, status, false})

			// Change history: one creation entry and a few later changes in date order.
			hire8 := hire.Format("2006-01-02") + "T09:00:00Z"
			if _, err := insertHistory.Exec(id, hire8, "System import", "created", "", title); err != nil {
				return err
			}
			changes := 2 + r.intn(4)
			span := int(anchor.Sub(hire).Hours() / 24)
			at := hire
			currentSalary := salary
			for c := 0; c < changes; c++ {
				step := 20 + r.intn(max(21, span/changes))
				at = at.AddDate(0, 0, step)
				if at.After(anchor) {
					at = anchor
				}
				stamp := at.Format("2006-01-02") + "T10:00:00Z"
				actor := "Hanne Berg"
				var field, oldV, newV string
				switch r.intn(4) {
				case 0:
					field, oldV, newV = "title", title, title
				case 1:
					field, oldV, newV = "salary", fmt.Sprint(currentSalary*95/100), fmt.Sprint(currentSalary)
				case 2:
					field, oldV, newV = "location", r.pick(locations), location
				default:
					field, oldV, newV = "phone", fmt.Sprintf("+47 4%02d %02d %03d", r.intn(100), r.intn(100), r.intn(1000)), fmt.Sprintf("+47 4%02d %02d %03d", r.intn(100), r.intn(100), r.intn(1000))
				}
				if field == "title" {
					oldV = strings.TrimPrefix(strings.TrimPrefix(title, "Senior "), "Lead ")
					if oldV == title {
						oldV = "Junior " + title
					}
				}
				if _, err := insertHistory.Exec(id, stamp, actor, field, oldV, newV); err != nil {
					return err
				}
			}
		}
	}
	// The named people's reporting lines (plan 3.4): nobody reports to a named
	// person except as written here. Reports of a named person move up one level
	// first, so the tree stays free of loops. Henrik leads exactly 8 people, Maja
	// one of them; Astrid is his manager and reports to the first employee.
	for _, a := range demoAccounts {
		if _, err := tx.Exec(`UPDATE employees SET manager_id=(SELECT manager_id FROM employees WHERE id=?) WHERE manager_id=?`, a.employeeID(), a.employeeID()); err != nil {
			return err
		}
	}
	director, lead, maja := int64(22), int64(21), int64(20)
	if _, err := tx.Exec(`UPDATE employees SET manager_id=1 WHERE id=?`, director); err != nil {
		return err
	}
	if _, err := tx.Exec(`UPDATE employees SET manager_id=? WHERE id=?`, director, lead); err != nil {
		return err
	}
	var leadDept int64
	if err := tx.QueryRow(`SELECT department_id FROM employees WHERE id=?`, lead).Scan(&leadDept); err != nil {
		return err
	}
	if _, err := tx.Exec(`UPDATE employees SET manager_id=?, department_id=? WHERE id=?`, lead, leadDept, maja); err != nil {
		return err
	}
	if _, err := tx.Exec(`UPDATE employees SET manager_id=?, department_id=? WHERE id IN (
		SELECT e.id FROM employees e WHERE e.id>1 AND (e.id<20 OR e.id>28) AND e.status<>'terminated'
		AND NOT EXISTS (SELECT 1 FROM employees c WHERE c.manager_id=e.id) ORDER BY e.id LIMIT 7)`, lead, leadDept); err != nil {
		return err
	}
	moved, err := tx.Query(`SELECT id, COALESCE(manager_id,0), department_id FROM employees`)
	if err != nil {
		return err
	}
	for moved.Next() {
		var id, manager, dept int64
		if err := moved.Scan(&id, &manager, &dept); err != nil {
			moved.Close()
			return err
		}
		people[id-1].manager, people[id-1].dept = manager, dept
	}
	moved.Close()
	for name, id := range heads {
		if _, err := tx.Exec(`UPDATE departments SET head_id=? WHERE id=?`, id, deptID[name]); err != nil {
			return err
		}
	}

	// Accounts: the demo users have passwords; everyone else has none and cannot sign in.
	for _, a := range demoAccounts {
		if _, err := tx.Exec(`INSERT INTO users(employee_id,email,role,password_hash,active) VALUES(?,?,?,?,?)`, a.employeeID(), a.email(), a.role, hashPassword(a.password()), boolInt(!a.inactive)); err != nil {
			return err
		}
	}

	// Leave: requests and the approved days (the largest table).
	insertLeave, err := tx.Prepare(`INSERT INTO leave_requests(id,employee_id,kind,start_date,end_date,days,status,reason,created_at,decided_by,decided_at,decision_comment) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer insertLeave.Close()
	insertDay, err := tx.Prepare(`INSERT INTO leave_days(request_id,employee_id,day) VALUES(?,?,?)`)
	if err != nil {
		return err
	}
	defer insertDay.Close()
	kinds := []string{"annual", "annual", "annual", "annual", "sick", "sick", "study", "parental", "unpaid"}
	var leaveID int64
	for _, p := range people {
		if p.status == "terminated" || p.hire.After(anchor) {
			continue
		}
		cursor := time.Date(today.Year()-1, 1, 6, 0, 0, 0, 0, time.UTC)
		if cursor.Before(p.hire) {
			cursor = p.hire
		}
		for k, requests := 0, r.intn(5); k < requests; k++ {
			start := cursor.AddDate(0, 0, 20+r.intn(110))
			for start.Weekday() == time.Saturday || start.Weekday() == time.Sunday {
				start = start.AddDate(0, 0, 1)
			}
			if start.After(anchor.AddDate(0, 3, 0)) {
				break
			}
			kind := r.pick(kinds)
			length := 1 + r.intn(9)
			if kind == "sick" {
				length = 1 + r.intn(3)
			}
			if kind == "parental" {
				length = 10 + r.intn(30)
			}
			end := start.AddDate(0, 0, length-1)
			if start.Year() != end.Year() {
				end = time.Date(start.Year(), 12, 31, 0, 0, 0, 0, time.UTC)
			}
			days := weekdaysBetween(start, end)
			if len(days) == 0 {
				cursor = end.AddDate(0, 0, 1)
				continue
			}
			cursor = end.AddDate(0, 0, 1)
			status := "approved"
			switch roll := r.intn(100); {
			case start.After(anchor):
				if roll < 70 {
					status = "pending"
				}
			case roll < 8:
				status = "rejected"
			case roll < 12:
				status = "cancelled"
			}
			if p.manager == 0 && status != "pending" {
				status = "approved"
			}
			var decidedBy any
			decidedAt, comment := "", ""
			if status != "pending" && p.manager != 0 {
				decidedBy = p.manager
				decidedAt = start.AddDate(0, 0, -10).Format("2006-01-02") + "T12:00:00Z"
				if status == "rejected" {
					comment = "The team is short-staffed in this period."
				}
			}
			reason := ""
			if kind == "unpaid" || kind == "study" {
				reason = "Planned in agreement with my manager."
			}
			leaveID++
			if _, err := insertLeave.Exec(leaveID, p.id, kind, start.Format("2006-01-02"), end.Format("2006-01-02"), len(days), status, reason,
				start.AddDate(0, 0, -20).Format("2006-01-02")+"T09:00:00Z", decidedBy, decidedAt, comment); err != nil {
				return err
			}
			if status == "approved" {
				for _, day := range days {
					if _, err := insertDay.Exec(leaveID, p.id, day); err != nil {
						return err
					}
				}
			}
		}
	}

	// Reviews: a closed 2025-H2 round and some open 2026-H2 drafts.
	insertReview, err := tx.Prepare(`INSERT INTO reviews(employee_id,reviewer_id,period,rating,status,summary,updated_at) VALUES(?,?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer insertReview.Close()
	summaries := []string{
		"Reliable delivery and good collaboration across the team. Keep growing ownership of larger topics.",
		"Strong results this period. Communicates clearly and supports colleagues when work is under pressure.",
		"Meets expectations. Focus next period on planning ahead and sharing progress earlier with stakeholders.",
		"Great initiative and quality. Ready to take on more responsibility in the coming half year.",
	}
	for _, p := range people {
		if p.manager == 0 || p.status == "terminated" {
			continue
		}
		if p.hire.Before(seedDate(400)) && r.intn(100) < 60 {
			if _, err := insertReview.Exec(p.id, p.manager, "2025-H2", 1+r.intn(5), "submitted", r.pick(summaries), "2026-01-20T09:00:00Z"); err != nil {
				return err
			}
		}
		if p.hire.Before(seedDate(100)) && r.intn(100) < 12 {
			if _, err := insertReview.Exec(p.id, p.manager, "2026-H2", 0, "draft", "", seedToday+"T09:00:00Z"); err != nil {
				return err
			}
		}
	}

	// Onboarding for everyone hired in the last 60 days.
	insertTask, err := tx.Prepare(`INSERT INTO onboarding_tasks(employee_id,title,due_date,done,done_at) VALUES(?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer insertTask.Close()
	for _, p := range people {
		if p.status == "terminated" || p.hire.Before(seedDate(60)) {
			continue
		}
		for _, t := range defaultOnboarding {
			due := p.hire.AddDate(0, 0, t.days)
			done := 0
			doneAt := ""
			if !due.After(anchor.AddDate(0, 0, -r.intn(10))) && r.intn(100) < 80 {
				done, doneAt = 1, due.Format("2006-01-02")+"T15:00:00Z"
			}
			if _, err := insertTask.Exec(p.id, t.title, due.Format("2006-01-02"), done, doneAt); err != nil {
				return err
			}
		}
	}

	if err := seedOrg(tx, today, n); err != nil {
		return err
	}
	if err := seedRecords(tx, today, n); err != nil {
		return err
	}
	if _, err := tx.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary) VALUES(?,?,?,?,?,?,?)`,
		seedToday+"T07:00:00Z", 0, "System", "seed", "company", 0, fmt.Sprintf("Seeded %d employees", len(people))); err != nil {
		return err
	}
	if _, err := tx.Exec(`INSERT INTO meta(key,value) VALUES('seed_version',?)`, seedVersion); err != nil {
		return err
	}
	return tx.Commit()
}
