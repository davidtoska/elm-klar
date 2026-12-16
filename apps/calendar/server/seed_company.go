package main

// Solvarden Group AS (N7a): sites, rooms, the columns of every directory person, the
// people who have a calendar (a users row with an empty hash and a calendars row, both
// written by SQL with column lists), managers, teams and working hours. Gated by the
// metadata key company-v1. Everything is a pure function of the size, so two runs agree.

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"sort"
)

const companyName = "Solvarden Group AS"

// demoMoreRoles are demo identities beyond the six of config.json "demo" (plan section 2).
var demoMoreRoles = map[string]string{"employee5000@example.test": "facilities"}

type siteSeed struct{ id, name, city, zone, country, address string }

var allSites = []siteSeed{
	{"oslo", "Oslo head office", "Oslo", "Europe/Oslo", "NO", "Dronning Eufemias gate 12"},
	{"bergen", "Bergen", "Bergen", "Europe/Oslo", "NO", "Bryggen 7"},
	{"trondheim", "Trondheim", "Trondheim", "Europe/Oslo", "NO", "Munkegata 21"},
	{"stockholm", "Stockholm", "Stockholm", "Europe/Stockholm", "SE", "Kungsgatan 30"},
	{"london", "London", "London", "Europe/London", "GB", "10 Finsbury Square"},
	{"newyork", "New York", "New York", "America/New_York", "US", "200 Park Avenue"},
}

// sitesOf lists the sites of a size: small keeps Oslo, London and New York.
func sitesOf(n int) []siteSeed {
	if n >= len(allSites) {
		return allSites
	}
	return []siteSeed{allSites[0], allSites[4], allSites[5]}
}

var roomsPerSite = map[int]map[string]int{
	10: {"oslo": 5, "london": 3, "newyork": 2},
	20: {"oslo": 6, "bergen": 3, "trondheim": 2, "stockholm": 3, "london": 3, "newyork": 3},
	80: {"oslo": 12, "bergen": 12, "trondheim": 10, "stockholm": 14, "london": 14, "newyork": 18},
}

var roomNames = []string{"Galdhøpiggen", "Blåmann", "Lofoten", "Preikestolen", "Glittertind", "Snøhetta", "Skagastølstind", "Trollveggen",
	"Stetind", "Segla", "Hamperokken", "Lyngen", "Senja", "Vesterålen", "Hinnøya", "Andøya", "Kvaløya", "Sotra", "Karmøy", "Smøla",
	"Hitra", "Frøya", "Tjøme", "Hvaler", "Utsira", "Runde", "Giske", "Godøy", "Vigra", "Averøy", "Bømlo", "Stord", "Tysnes", "Osterøy",
	"Askøy", "Fedje", "Bjørnøya", "Jan Mayen", "Spitsbergen", "Nordkapp", "Rondane", "Dovrefjell", "Hardangervidda", "Folgefonna",
	"Jostedalsbreen", "Hallingskarvet", "Gaustatoppen", "Ulriken", "Fløyen", "Rundemanen", "Lyderhorn", "Storsteinen", "Kjerag",
	"Trolltunga", "Besseggen", "Gjende", "Tindeklubben", "Stortinden", "Skjomen", "Narvikfjellet", "Reinebringen", "Hoven",
	"Vestvågøy", "Austvågøy", "Flakstadøya", "Moskenesøya", "Værøy", "Røst", "Træna", "Lovund", "Vega", "Dønna", "Tomma", "Rødøy",
	"Hadseløya", "Langøya", "Skorpa", "Dyrøy", "Ringvassøya", "Arnøya", "Loppa", "Sørøya", "Seiland", "Magerøya", "Vardø", "Ona"}

var roomCapacities = []int{8, 4, 6, 10, 12, 4, 16, 6, 20, 8, 4, 24, 6, 14}

var deptTitles = map[string][]string{
	"Operations":       {"Operations coordinator", "Shift planner", "Site operator"},
	"Engineering":      {"Software engineer", "Platform engineer", "Test engineer"},
	"Finance":          {"Accountant", "Financial controller", "Procurement analyst"},
	"People":           {"HR advisor", "Recruiter", "Learning partner"},
	"Sales":            {"Account manager", "Sales representative", "Key account manager"},
	"Logistics":        {"Logistics planner", "Warehouse lead", "Transport coordinator"},
	"Customer success": {"Support specialist", "Customer success manager", "Onboarding specialist"},
	"Compliance":       {"Compliance officer", "Risk analyst", "Quality auditor"},
}

var personaSeeds = map[string]struct{ title, manager string }{
	"ada@example.com":   {"Chief executive", ""},
	"bob@example.com":   {"Head of operations", "ada@example.com"},
	"cleo@example.com":  {"Operations coordinator", "bob@example.com"},
	"dana@example.com":  {"Head of finance", "ada@example.com"},
	"evan@example.com":  {"Internal auditor", "ada@example.com"},
	"frida@example.com": {"Logistics planner", "bob@example.com"},
}

// workingHoursOf is the JSON of one site's week: per ISO weekday a list of
// [fromMinute, toMinute] pairs in the site's own zone.
func workingHoursOf(country string) string {
	from, to := 480, 960 // 08:00-16:00 in Norway and Sweden
	if country == "GB" || country == "US" {
		from, to = 540, 1020
	}
	hours := map[string][][2]int{}
	for d := 1; d <= 5; d++ {
		hours[fmt.Sprint(d)] = [][2]int{{from, to}}
	}
	raw, _ := json.Marshal(hours)
	return string(raw)
}

func employeeEmail(index int) string { return fmt.Sprintf("employee%04d@example.test", index+1) }

type teamPlan struct {
	name    string
	site    string
	members []string // the lead first
}

// planTeams groups the calendar people (employee0003 on; employee0002 is Maya Okafor)
// into teams of 6-14 at the sites other than New York.
func planTeams(spec seedSpec, sites []siteSeed, dept func(email string) string) []teamPlan {
	var weighted []string
	for _, st := range sites {
		if st.id == "newyork" {
			continue
		}
		n := 1
		if st.id == "oslo" {
			n = 3
		}
		for i := 0; i < n; i++ {
			weighted = append(weighted, st.id)
		}
	}
	sizes := []int{10, 14, 12, 11, 13}
	var teams []teamPlan
	next, last := 2, spec.calendarPeople // calendar people are employee0002 .. employee<N+1>: indexes 1..N
	for next <= last {
		size := sizes[len(teams)%len(sizes)]
		if last-next+1-size < 6 {
			size = last - next + 1
		}
		var members []string
		for i := 0; i < size; i++ {
			members = append(members, employeeEmail(next+i))
		}
		next += size
		lead := members[0]
		teams = append(teams, teamPlan{
			name:    fmt.Sprintf("%s %02d", dept(lead), len(teams)+1),
			site:    weighted[len(teams)%len(weighted)],
			members: members,
		})
	}
	return teams
}

func (s *store) seedCompany() error {
	spec := seedSpecOf(s.seedSize)
	rng := s.rng()
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if done, err := gateDone(tx, "company-v1"); err != nil || done {
		return err
	}
	var directory int
	if err = tx.QueryRow("SELECT COUNT(*) FROM work_employees WHERE email=?", employeeEmail(1)).Scan(&directory); err != nil || directory == 0 {
		return err // a database without the demo directory is left alone
	}
	if err = gateSet(tx, "company-name", companyName); err != nil {
		return err
	}
	sites := sitesOf(spec.sites)
	siteByID := map[string]siteSeed{}
	for _, st := range sites {
		siteByID[st.id] = st
		if _, err = tx.Exec("INSERT OR IGNORE INTO sites(id,name,city,zone,country,address) VALUES(?,?,?,?,?,?)", st.id, st.name, st.city, st.zone, st.country, st.address); err != nil {
			return err
		}
	}
	if err = seedRooms(tx, spec, sites); err != nil {
		return err
	}
	// the directory
	type person struct{ email, department string }
	var people []person
	rows, err := tx.Query("SELECT email,department FROM work_employees ORDER BY email")
	if err != nil {
		return err
	}
	exists := map[string]string{}
	for rows.Next() {
		var p person
		if err = rows.Scan(&p.email, &p.department); err != nil {
			rows.Close()
			return err
		}
		people = append(people, p)
		exists[p.email] = p.department
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return err
	}
	rows.Close()
	teams := planTeams(spec, sites, func(email string) string { return exists[email] })
	teamOf, leadOf, teamSite := map[string]string{}, map[string]string{}, map[string]string{}
	for _, t := range teams {
		for _, m := range t.members {
			teamOf[m], leadOf[m], teamSite[m] = t.name, t.members[0], t.site
		}
	}
	var weighted []string
	for _, st := range sites {
		n := 1
		if st.id == "oslo" {
			n = 4
		}
		for i := 0; i < n; i++ {
			weighted = append(weighted, st.id)
		}
	}
	maya := employeeEmail(1)
	hasCalendar := map[string]bool{maya: true}
	for _, t := range teams {
		for _, m := range t.members {
			hasCalendar[m] = true
		}
	}
	for email := range personaSeeds {
		hasCalendar[email] = true
	}
	gro := employeeEmail(4999)
	hasCalendar[gro] = true
	update, err := tx.Prepare("UPDATE work_employees SET site_id=?,zone=?,title=?,manager_email=?,team=?,has_calendar=?,working_hours=? WHERE email=?")
	if err != nil {
		return err
	}
	defer update.Close()
	for n, p := range people {
		siteID := weighted[n%len(weighted)]
		title, manager := "", ""
		var index int
		if persona, ok := personaSeeds[p.email]; ok {
			siteID, title, manager = "oslo", persona.title, persona.manager
		} else if _, scanErr := fmt.Sscanf(p.email, "employee%d@example.test", &index); scanErr == nil {
			index--
			titles := deptTitles[p.department]
			if len(titles) > 0 {
				title = titles[index%len(titles)]
			}
			block := employeeEmail(index - index%25)
			manager = block
			if _, ok := exists[block]; !ok || block == p.email {
				manager = "ada@example.com"
			}
			switch {
			case p.email == maya:
				siteID, title, manager = "newyork", "Sales director North America", "bob@example.com"
			case p.email == gro:
				siteID, title, manager = "oslo", "Facilities manager", "bob@example.com"
			case teamOf[p.email] != "":
				siteID = teamSite[p.email]
				if lead := leadOf[p.email]; lead == p.email {
					title, manager = "Team lead", "ada@example.com"
				} else {
					manager = lead
				}
			}
		}
		st, ok := siteByID[siteID]
		if !ok {
			st = sites[0]
		}
		if _, err = update.Exec(st.id, st.zone, title, manager, teamOf[p.email], boolInt(hasCalendar[p.email]), workingHoursOf(st.country), p.email); err != nil {
			return err
		}
	}
	if _, err = tx.Exec("UPDATE work_employees SET name='Maya Okafor' WHERE email=?", maya); err != nil {
		return err
	}
	if _, err = tx.Exec("UPDATE work_employees SET name='Gro Aasen',role='facilities' WHERE email=?", gro); err != nil {
		return err
	}
	// people with a calendar who are not personas
	var calendarPeople []string
	for email := range hasCalendar {
		if _, ok := personaSeeds[email]; !ok {
			calendarPeople = append(calendarPeople, email)
		}
	}
	sort.Strings(calendarPeople)
	for _, email := range calendarPeople {
		var name, zone string
		if err = tx.QueryRow("SELECT name,zone FROM work_employees WHERE email=?", email).Scan(&name, &zone); err != nil {
			return err
		}
		if err = putSeedPerson(tx, rng, name, email, zone); err != nil {
			return err
		}
	}
	if err = gateSet(tx, "company-v1", "1"); err != nil {
		return err
	}
	return tx.Commit()
}

// putSeedPerson writes a users row with an empty hash (nobody can sign in with a
// password) and the person's calendar, both by SQL.
func putSeedPerson(tx *sql.Tx, rng *pcg, name, email, zone string) error {
	raw, err := json.Marshal(&user{Name: name, Email: email, TimeZone: zone})
	if err != nil {
		return err
	}
	if _, err = tx.Exec("INSERT OR IGNORE INTO users(email,record) VALUES(?,?)", email, string(raw)); err != nil {
		return err
	}
	c := &calendar{ID: email, Etag: rng.etag(), Summary: name, TimeZone: zone,
		ACL: []object{{"id": "user:" + email, "role": "owner", "scope": object{"type": "user", "value": email}}}}
	return putCalendarRow(tx, c, "personal")
}

func seedRooms(tx *sql.Tx, spec seedSpec, sites []siteSeed) error {
	plan := roomsPerSite[spec.rooms]
	next := 0
	for _, st := range sites {
		count := plan[st.id]
		largest := 0
		for i := 0; i < count; i++ {
			if roomCapacities[(next+i)%len(roomCapacities)] > roomCapacities[(next+largest)%len(roomCapacities)] {
				largest = i
			}
		}
		for i := 0; i < count; i++ {
			k := next + i
			name := roomNames[k%len(roomNames)]
			if k >= len(roomNames) {
				name += " " + pad(k/len(roomNames)+1, 1)
			}
			capacity := roomCapacities[k%len(roomCapacities)]
			features := "screen"
			if capacity >= 6 {
				features = "video,screen"
			}
			if i%3 == 0 {
				features += ",whiteboard"
			}
			if capacity <= 4 {
				features += ",phone"
			}
			if i%5 == 0 {
				features += ",accessible"
			}
			policy, departments, maxMinutes, notice := "open", "", 0, 0
			if i == largest && count > 2 {
				policy, maxMinutes, notice = "approval", 240, 60
			} else if i == count-1 && count > 3 {
				policy, departments = "restricted", "Finance,Compliance"
			}
			if _, err := tx.Exec("INSERT OR IGNORE INTO resources(id,name,site_id,floor,capacity,features,policy,departments,max_minutes,min_notice_minutes) VALUES(?,?,?,?,?,?,?,?,?,?)",
				roomID(st.id, i+1), name, st.id, 1+i/4, capacity, features, policy, departments, maxMinutes, notice); err != nil {
				return err
			}
		}
		next += count
	}
	return nil
}

func roomID(site string, n int) string {
	return fmt.Sprintf("room-%s-%02d@rooms.example.test", site, n)
}
