package main

import (
	"fmt"
	"time"
)

// The term calendar of 3.4: no-school days (week 9 of each term, Christmas, New Year, 1 and
// 17 May when a term covers them) and a few events. A no-school day that would fall on
// today or on one of the two school days before it is left out, so the demo days have lessons.

func isWeekday(t time.Time) bool { return t.Weekday() != time.Saturday && t.Weekday() != time.Sunday }

// protectedDays are today and the two school days before it.
func protectedDays(today time.Time) map[string]bool {
	out := map[string]bool{day(today): true}
	d, n := today, 0
	for n < 2 {
		d = d.AddDate(0, 0, -1)
		if isWeekday(d) {
			out[day(d)] = true
			n++
		}
	}
	return out
}

type calendarSpec struct {
	title, kind, description string
	from, to                 time.Time
	startMin, endMin         int
	noSchool                 bool
}

// calendarEvents inserts the events of this year's terms and returns the set of no-school dates.
func (sd *seeder) calendarEvents() map[string]bool {
	noSchoolDays := map[string]bool{}
	if sd.err != nil {
		return noSchoolDays
	}
	protected := protectedDays(sd.today)
	var specs []calendarSpec
	covered := func(t time.Time) bool {
		for _, term := range sd.terms {
			if term.latest && !t.Before(term.start) && !t.After(term.end) {
				return true
			}
		}
		return false
	}
	date := func(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 0, 0, 0, 0, time.UTC) }
	for ti, term := range sd.terms {
		if !term.latest {
			continue
		}
		break1 := term.start.AddDate(0, 0, 8*7)
		title := "Autumn break"
		if ti%2 == 1 {
			title = "Winter break"
		}
		specs = append(specs, calendarSpec{title: title, kind: "holiday", from: break1, to: break1.AddDate(0, 0, 4), noSchool: true,
			description: "No school for pupils or teachers."})
	}
	for _, y := range []int{sd.yearStart.Year(), sd.yearStart.Year() + 1} {
		if covered(date(y, 12, 24)) {
			specs = append(specs, calendarSpec{title: "Christmas holiday", kind: "holiday", from: date(y, 12, 24), to: date(y, 12, 26), noSchool: true})
		}
		if covered(date(y, 12, 31)) {
			specs = append(specs, calendarSpec{title: "New Year's Eve", kind: "holiday", from: date(y, 12, 31), to: date(y, 12, 31), noSchool: true})
		}
		if covered(date(y, 1, 1)) {
			specs = append(specs, calendarSpec{title: "New Year's Day", kind: "holiday", from: date(y, 1, 1), to: date(y, 1, 1), noSchool: true})
		}
		if covered(date(y, 5, 1)) {
			specs = append(specs, calendarSpec{title: "Labour Day", kind: "holiday", from: date(y, 5, 1), to: date(y, 5, 1), noSchool: true})
		}
		if covered(date(y, 5, 17)) {
			specs = append(specs, calendarSpec{title: "Constitution Day", kind: "holiday", from: date(y, 5, 17), to: date(y, 5, 17), noSchool: true})
		}
	}
	// events that do not cancel lessons, as many as the seed size wants
	want := 12
	if sd.size.name == "full" {
		want = 60
	}
	fillers := []calendarSpec{
		{title: "Exam week", kind: "exam", description: "Written exams in the hall and in the classrooms."},
		{title: "Parents' evening", kind: "parents", startMin: 17 * 60, endMin: 20 * 60, description: "Ten-minute meetings with the homeroom teachers."},
		{title: "Sports day", kind: "event", startMin: 9 * 60, endMin: 14 * 60},
		{title: "Grade submission deadline", kind: "deadline", description: "Teachers submit term grades to the office."},
		{title: "Open house for new families", kind: "event", startMin: 16 * 60, endMin: 18 * 60},
		{title: "Staff meeting", kind: "event", startMin: 14*60 + 45, endMin: 16 * 60},
	}
	for k := 0; len(specs) < want && k < 200; k++ {
		term := sd.terms[k%len(sd.terms)]
		if !term.latest {
			continue
		}
		f := fillers[k%len(fillers)]
		off := 14 + (k/len(sd.terms))*9 + (k%3)*2
		start := term.start.AddDate(0, 0, off)
		for !isWeekday(start) {
			start = start.AddDate(0, 0, 1)
		}
		if start.After(term.end) {
			continue
		}
		f.from, f.to = start, start
		if f.kind == "exam" {
			f.to = start.AddDate(0, 0, 4)
		}
		specs = append(specs, f)
	}
	for _, sp := range specs {
		skip := false
		for d := sp.from; !d.After(sp.to); d = d.AddDate(0, 0, 1) {
			if sp.noSchool && protected[day(d)] {
				skip = true
			}
		}
		if skip {
			continue
		}
		var sm, em any
		if sp.startMin > 0 {
			sm, em = sp.startMin, sp.endMin
		}
		sd.exec(`INSERT INTO calendar_events(title,kind,from_date,to_date,starts_min,ends_min,no_school,audience,description) VALUES(?,?,?,?,?,?,?,?,?)`,
			sp.title, sp.kind, day(sp.from), day(sp.to), sm, em, boolInt(sp.noSchool), "all", sp.description)
		if sp.noSchool {
			for d := sp.from; !d.After(sp.to); d = d.AddDate(0, 0, 1) {
				noSchoolDays[day(d)] = true
			}
		}
	}
	if sd.err == nil && len(noSchoolDays) == 0 {
		sd.err = fmt.Errorf("seed: the calendar has no no-school day")
	}
	return noSchoolDays
}
