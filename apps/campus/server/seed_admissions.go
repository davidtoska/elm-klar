package main

import (
	"fmt"
	"strings"
	"time"
)

// admissions seeds the intake of next August (S28, S29): places per year level and applications in every
// stage. F11: Aksel Brenna stands in Accepted for Year 8, Interview for Year 8 holds exactly twelve, one
// offer there has run out. It runs last, so the random source gives every other seed file the rows it always had.
func (sd *seeder) admissions() {
	if sd.err != nil {
		return
	}
	start := sd.yearStart.AddDate(0, 0, 52*7)
	year := start.Year()
	yearID := sd.exec(`INSERT INTO academic_years(name,starts_on,ends_on) VALUES(?,?,?)`, fmt.Sprintf("%d/%02d", year, (year+1)%100), day(start), day(start.AddDate(0, 0, 41*7-3)))
	var office, admin int64
	_ = sd.tx.QueryRow(`SELECT id FROM users WHERE name='Marte Nygård'`).Scan(&office)
	_ = sd.tx.QueryRow(`SELECT id FROM users WHERE name='Astrid Lund'`).Scan(&admin)
	small := sd.size.name == "small"
	schools := []string{"Nygård skole", "Fridalen skole", "Rothaugen skole", "Bergen Montessori", "Landås skole", "Oslo International School", "Stavanger British School", "St Paul skole"}
	number := 0
	type plan struct {
		stage string
		count int
	}
	for _, level := range []int{8, 9, 10, 11, 12} {
		places := 24
		plans := []plan{{"inquiry", 12}, {"applied", 11}, {"reviewing", 8}, {"interview", 7}, {"waitlisted", 5}, {"offered", 6}, {"accepted", 6}, {"enrolled", 0}, {"declined", 6}, {"withdrawn", 5}}
		if level == 8 {
			places = 60
			plans = []plan{{"inquiry", 30}, {"applied", 24}, {"reviewing", 14}, {"interview", maxInterviews}, {"waitlisted", 10}, {"offered", 16}, {"accepted", 14}, {"enrolled", 0}, {"declined", 12}, {"withdrawn", 8}}
		}
		if small {
			places = 6
			plans = []plan{{"inquiry", 2}, {"applied", 2}, {"reviewing", 2}, {"interview", 1}, {"waitlisted", 1}, {"offered", 1}, {"accepted", 1}, {"enrolled", 0}, {"declined", 1}, {"withdrawn", 1}}
			if level == 8 {
				places = 8
				plans = []plan{{"inquiry", 3}, {"applied", 3}, {"reviewing", 3}, {"interview", maxInterviews}, {"waitlisted", 3}, {"offered", 3}, {"accepted", 2}, {"enrolled", 0}, {"declined", 2}, {"withdrawn", 1}}
			} else if level > 10 {
				continue
			}
		}
		sd.exec(`INSERT INTO intakes(academic_year_id,year_level,places) VALUES(?,?,?)`, yearID, level, places)
		for _, pl := range plans {
			for i := 0; i < pl.count; i++ {
				number++
				first, last, norwegian := sd.personName()
				if level == 8 && pl.stage == "accepted" && i == 0 {
					first, last, norwegian = "Aksel", "Brenna", true
				}
				parentFirst := sd.pick(intlFirst)
				if norwegian {
					parentFirst = sd.pick(norwegianFirst)
				}
				sd.application(seedApplication{yearID: yearID, level: level, number: fmt.Sprintf("A-%d-%04d", year, number), first: first, last: last,
					parent: parentFirst + " " + last, school: sd.pick(schools), stage: pl.stage, position: i,
					dob: fmt.Sprintf("%04d-%02d-%02d", year-(level+5), 1+sd.rng.IntN(12), 1+sd.rng.IntN(28)), office: office, admin: admin})
			}
		}
	}
	sd.exec(`INSERT INTO counters(name,value) VALUES(?,?)`, fmt.Sprintf("application-%d", year), number)
}

type seedApplication struct {
	yearID                              int64
	level                               int
	number, first, last, parent, school string
	stage, dob                          string
	position                            int
	office, admin                       int64
}

// application writes one application with the path that led to its stage, a few days per step.
func (sd *seeder) application(a seedApplication) {
	path := map[string][]string{
		"inquiry": {"inquiry"}, "applied": {"inquiry", "applied"}, "reviewing": {"inquiry", "applied", "reviewing"},
		"interview": {"inquiry", "applied", "reviewing", "interview"}, "waitlisted": {"inquiry", "applied", "reviewing", "waitlisted"},
		"offered":  {"inquiry", "applied", "reviewing", "interview", "offered"},
		"accepted": {"inquiry", "applied", "reviewing", "interview", "offered", "accepted"},
		"declined": {"inquiry", "applied", "declined"}, "withdrawn": {"inquiry", "withdrawn"},
	}[a.stage]
	since := sd.today.AddDate(0, 0, -sd.rng.IntN(24))
	if a.stage == "offered" {
		since = sd.today.AddDate(0, 0, -sd.rng.IntN(10))
		if a.position == 0 && a.level == 8 { // the offer that has run out
			since = sd.today.AddDate(0, 0, -20)
		}
	}
	var interview, score, expires, sibling any
	source, note := []string{"web", "web", "referral", "fair"}[sd.rng.IntN(4)], ""
	if a.stage == "interview" {
		d := sd.today.AddDate(0, 0, 2+a.position%8)
		for d.Weekday() == time.Saturday || d.Weekday() == time.Sunday {
			d = d.AddDate(0, 0, 1)
		}
		interview = fmt.Sprintf("%sT%02d:%02d", day(d), 9+a.position%5, 30*(a.position%2))
	}
	if len(path) >= 4 && (a.stage != "interview" || a.position%2 == 0) {
		score = 55 + sd.rng.IntN(44)
	}
	if a.stage == "offered" || a.stage == "accepted" {
		expires = day(since.AddDate(0, 0, offerDays))
		note = "Good fit after the interview."
	}
	if a.position == 1 {
		var id int64
		if sd.tx.QueryRow(`SELECT id FROM students WHERE status='active' AND year_level<>? ORDER BY id LIMIT 1 OFFSET ?`, a.level, 6+a.level).Scan(&id) == nil {
			sibling, source = id, "sibling"
		}
	}
	mailName := ascii(strings.ReplaceAll(a.parent, " ", ".")) // "kari.moe"
	id := sd.exec(`INSERT INTO applications(number,intake_year_id,year_level,first_name,last_name,date_of_birth,current_school,stage,position,stage_since,guardian_name,guardian_email,guardian_phone,interview_at,score,offer_expires_on,decision_note,source,sibling_of)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`, a.number, a.yearID, a.level, a.first, a.last, a.dob, a.school, a.stage, a.position, day(since), a.parent,
		fmt.Sprintf("%s.%s@example.org", mailName, strings.ToLower(a.number[len(a.number)-4:])), sd.phone(), interview, score, expires, note, source, sibling)
	at := since
	for i := len(path) - 1; i >= 0; i-- {
		from, actor := "", a.office
		if i > 0 {
			from = path[i-1]
		}
		if path[i] == "offered" || path[i] == "declined" {
			actor = a.admin
		}
		sd.exec(`INSERT INTO application_events(application_id,at,actor_id,from_stage,to_stage) VALUES(?,?,?,?,?)`, id, formatMoment(at.Add(time.Duration(9+i)*time.Hour)), actor, from, path[i])
		at = at.AddDate(0, 0, -3-sd.rng.IntN(5))
	}
	have := map[string]int{"inquiry": 0, "applied": 2 + a.position%4, "withdrawn": 1, "declined": 3}
	n, partial := have[a.stage]
	if !partial {
		n = len(documentKinds)
	}
	for i, kind := range documentKinds {
		if i < n {
			sd.exec(`INSERT INTO application_documents(application_id,kind,received_on) VALUES(?,?,?)`, id, kind, day(at))
		}
	}
}
