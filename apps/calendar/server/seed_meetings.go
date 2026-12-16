package main

// Part 1 of the meetings seed (N7a): the four holiday calendars and the repeating series
// of the realism rules, written through putEvent in one transaction. The generator keeps
// its own interval list per room so that no seeded room is booked twice. Gated by the
// metadata key meetings-v1. N7b adds single meetings, replies, exceptions and fixtures.

import (
	"database/sql"
	"fmt"
	"sort"
	"strings"
	"time"
)

const holidayCalendarPrefix = "holidays-"

var holidayCountries = []string{"NO", "SE", "GB", "US"}

// codeName turns "no.constitutionDay" into the English fallback "Constitution day".
func codeName(code string) string {
	name := code
	if i := strings.LastIndex(code, "."); i >= 0 {
		name = code[i+1:]
	}
	var b strings.Builder
	for i, r := range name {
		switch {
		case i == 0:
			b.WriteString(strings.ToUpper(string(r)))
		case r >= 'A' && r <= 'Z':
			b.WriteString(" " + strings.ToLower(string(r)))
		default:
			b.WriteRune(r)
		}
	}
	return b.String()
}

type seedMember struct{ email, name, title, zone, country, department string }

type seedTeam struct {
	name    string
	members []seedMember // the lead first
}

type roomSlot struct{ weekday, from, to int }

type meetingSeeder struct {
	tx          *sql.Tx
	rng         *pcg
	now         time.Time
	from, to    int64
	rooms       map[string][]struct{ id, name string } // by site id
	roomSlots   map[string][]roomSlot
	siteOf      map[string]string // member email -> site id
	busy        map[string]map[int64]bool
	locs        map[string]*time.Location
	holidayDays map[string]map[string]bool
	teams       []seedTeam
	maya        *seedMember
	people      []seedMember
	lastID      string
}

func (s *store) seedMeetings() error {
	spec := seedSpecOf(s.seedSize)
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if done, err := gateDone(tx, "meetings-v1"); err != nil || done {
		return err
	}
	if company, err := gateDone(tx, "company-v1"); err != nil || !company {
		return err
	}
	from, to, err := horizonOf(tx)
	if err != nil {
		return err
	}
	m := &meetingSeeder{tx: tx, rng: s.rng(), now: s.now(), from: from, to: to,
		rooms: map[string][]struct{ id, name string }{}, roomSlots: map[string][]roomSlot{}, siteOf: map[string]string{}}
	if err = m.holidayCalendars(); err != nil {
		return err
	}
	teams, maya, err := m.readTeams()
	if err != nil {
		return err
	}
	if err = m.readRooms(); err != nil {
		return err
	}
	if err = m.series(teams, maya, spec); err != nil {
		return err
	}
	if err = gateSet(tx, "meetings-v1", "1"); err != nil {
		return err
	}
	return tx.Commit()
}

func (m *meetingSeeder) stamp() string { return m.now.UTC().Format("2006-01-02T15:04:05.000Z") }

func (m *meetingSeeder) holidayCalendars() error {
	fromDay := int(m.from / 86400)
	toDay := int(m.to / 86400)
	fromYear, toYear := time.Unix(m.from, 0).UTC().Year(), time.Unix(m.to, 0).UTC().Year()
	for _, country := range holidayCountries {
		c := &calendar{ID: holidayCalendarPrefix + strings.ToLower(country), Etag: m.rng.etag(), Summary: "Public holidays " + country, TimeZone: "UTC",
			ACL: []object{{"id": "default", "role": "reader", "scope": object{"type": "default"}}}}
		if err := putCalendarRow(m.tx, c, "holiday"); err != nil {
			return err
		}
		if _, err := m.tx.Exec("UPDATE calendars SET country=? WHERE id=?", country, c.ID); err != nil {
			return err
		}
		for year := fromYear; year <= toYear; year++ {
			for _, h := range holidaysOf(country, year) {
				day, ok := dayOfISO(h.Date)
				if !ok || day < fromDay || day > toDay {
					continue
				}
				id := m.rng.id()
				ev := object{"kind": "calendar#event", "id": id, "etag": m.rng.etag(), "iCalUID": id + "@calendar.local", "status": "confirmed",
					"summary": codeName(h.Code), "code": h.Code, "transparency": "transparent",
					"start": object{"date": h.Date}, "end": object{"date": isoOfDay(day + 1)},
					"organizer": object{"email": c.ID, "displayName": c.Summary}, "creator": object{"email": c.ID},
					"created": m.stamp(), "updated": m.stamp(), "sequence": 0}
				if err := putEvent(m.tx, c, ev); err != nil {
					return err
				}
			}
		}
	}
	return nil
}

func (m *meetingSeeder) readTeams() ([]seedTeam, *seedMember, error) {
	rows, err := m.tx.Query(`SELECT e.email,e.name,e.title,e.zone,COALESCE(s.country,''),e.department,e.team,e.site_id,e.has_calendar
FROM work_employees e LEFT JOIN sites s ON s.id=e.site_id WHERE e.has_calendar=1 AND (e.team<>'' OR e.name='Maya Okafor') ORDER BY e.team,e.email`)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	var teams []seedTeam
	index := map[string]int{}
	var maya *seedMember
	for rows.Next() {
		var p seedMember
		var team, site string
		var has int
		if err = rows.Scan(&p.email, &p.name, &p.title, &p.zone, &p.country, &p.department, &team, &site, &has); err != nil {
			return nil, nil, err
		}
		m.siteOf[p.email] = site
		if team == "" {
			cp := p
			maya = &cp
			continue
		}
		i, ok := index[team]
		if !ok {
			i = len(teams)
			index[team] = i
			teams = append(teams, seedTeam{name: team})
		}
		if p.title == "Team lead" {
			teams[i].members = append([]seedMember{p}, teams[i].members...)
		} else {
			teams[i].members = append(teams[i].members, p)
		}
	}
	return teams, maya, rows.Err()
}

func (m *meetingSeeder) readRooms() error {
	rows, err := m.tx.Query("SELECT id,name,site_id FROM resources WHERE active=1 AND policy='open' AND capacity>=6 ORDER BY site_id,id")
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var id, name, site string
		if err = rows.Scan(&id, &name, &site); err != nil {
			return err
		}
		m.rooms[site] = append(m.rooms[site], struct{ id, name string }{id, name})
	}
	return rows.Err()
}

// takeRoom books the first room of the site that is free every week at that weekday and
// time; weekly occupancy is the conservative reading of a fortnightly series.
func (m *meetingSeeder) takeRoom(site string, weekday, from, to int) (string, string) {
	for _, r := range m.rooms[site] {
		clash := false
		for _, s := range m.roomSlots[r.id] {
			if s.weekday == weekday && from < s.to && s.from < to {
				clash = true
				break
			}
		}
		if !clash {
			m.roomSlots[r.id] = append(m.roomSlots[r.id], roomSlot{weekday, from, to})
			return r.id, r.name
		}
	}
	return "", ""
}

// spec of one series
type seriesSpec struct {
	title     string
	rule      string // after RRULE:
	match     func(t time.Time) bool
	startDate time.Time // zero: the first match on or after the horizon start
	clock     int       // minute of the day, local
	minutes   int
	organizer seedMember
	guests    []seedMember
	room      string
	roomName  string
}

func (m *meetingSeeder) reply() string {
	switch r := m.rng.intn(100); {
	case r < 70:
		return "accepted"
	case r < 78:
		return "declined"
	case r < 85:
		return "tentative"
	}
	return "needsAction"
}

func (m *meetingSeeder) putSeries(sp seriesSpec) error {
	loc := location(sp.organizer.zone)
	start := sp.startDate
	if start.IsZero() {
		start = time.Unix(m.from, 0).In(loc)
		start = time.Date(start.Year(), start.Month(), start.Day(), 0, 0, 0, 0, loc)
		for i := 0; i < 800 && !sp.match(start); i++ {
			start = start.AddDate(0, 0, 1)
		}
	}
	local := func(t time.Time, minute int) string {
		return fmt.Sprintf("%sT%02d:%02d:00", t.Format("2006-01-02"), minute/60, minute%60)
	}
	recurrence := []string{"RRULE:" + sp.rule}
	end := time.Unix(m.to, 0).In(loc)
	for _, country := range []string{sp.organizer.country} {
		year := start.Year()
		for ; year <= end.Year(); year++ {
			for _, h := range holidaysOf(country, year) {
				t, err := time.ParseInLocation("2006-01-02", h.Date, loc)
				if err != nil || t.Before(start) || t.After(end) || !sp.match(t) {
					continue
				}
				recurrence = append(recurrence, fmt.Sprintf("EXDATE;TZID=%s:%sT%02d%02d00", sp.organizer.zone, t.Format("20060102"), sp.clock/60, sp.clock%60))
			}
		}
	}
	id := m.rng.id()
	m.lastID = id
	attendees := []object{{"email": sp.organizer.email, "displayName": sp.organizer.name, "organizer": true, "responseStatus": "accepted"}}
	for _, g := range sp.guests {
		if g.email == sp.organizer.email {
			continue
		}
		attendees = append(attendees, object{"email": g.email, "displayName": g.name, "responseStatus": m.reply()})
	}
	if sp.room != "" {
		attendees = append(attendees, object{"email": sp.room, "displayName": sp.roomName, "resource": true, "responseStatus": "accepted"})
	}
	ev := object{"kind": "calendar#event", "id": id, "etag": m.rng.etag(), "iCalUID": id + "@calendar.local", "status": "confirmed",
		"summary": sp.title, "recurrence": recurrence,
		"start":     object{"dateTime": local(start, sp.clock), "timeZone": sp.organizer.zone},
		"end":       object{"dateTime": local(start, sp.clock+sp.minutes), "timeZone": sp.organizer.zone},
		"organizer": object{"email": sp.organizer.email, "displayName": sp.organizer.name},
		"creator":   object{"email": sp.organizer.email, "displayName": sp.organizer.name},
		"created":   m.stamp(), "updated": m.stamp(), "sequence": 0}
	if len(attendees) > 1 || sp.room != "" {
		ev["attendees"] = attendees
	}
	c := &calendar{ID: sp.organizer.email, Summary: sp.organizer.name, TimeZone: sp.organizer.zone}
	return putEvent(m.tx, c, ev)
}

func weekdayIn(days ...time.Weekday) func(time.Time) bool {
	return func(t time.Time) bool {
		for _, d := range days {
			if t.Weekday() == d {
				return true
			}
		}
		return false
	}
}

var isoDayCode = []string{"SU", "MO", "TU", "WE", "TH", "FR", "SA"}

func (m *meetingSeeder) series(teams []seedTeam, maya *seedMember, spec seedSpec) error {
	if len(teams) == 0 {
		return nil
	}
	var guestsOf = func(t seedTeam) []seedMember { return t.members[1:] }
	departments := map[string][]seedMember{}
	var order []string
	for ti, t := range teams {
		lead := t.members[0]
		site := m.siteOf[lead.email]
		if err := m.putSeries(seriesSpec{title: t.name + " stand-up", rule: "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR",
			match: weekdayIn(time.Monday, time.Tuesday, time.Wednesday, time.Thursday, time.Friday), clock: 540, minutes: 15,
			organizer: lead, guests: guestsOf(t)}); err != nil {
			return err
		}
		// the weekly team meeting and the sprint review take a room when one is free
		for kind, sp := range []struct {
			title, ruleFmt string
			minutes        int
		}{{t.name + " team meeting", "FREQ=WEEKLY;BYDAY=%s", 60}, {t.name + " sprint review", "FREQ=WEEKLY;INTERVAL=2;BYDAY=%s", 60}} {
			var room, roomName string
			weekday, clock := 0, 0
			for attempt := 0; attempt < 10 && room == ""; attempt++ {
				weekday = (ti+attempt)%4 + 1 // Monday to Thursday: Friday afternoons stay light
				clock = []int{600, 780}[(attempt+kind)%2]
				room, roomName = m.takeRoom(site, weekday, clock, clock+sp.minutes)
			}
			if room == "" {
				weekday, clock = (ti+kind)%4+1, 600
			}
			day := time.Weekday(weekday)
			if err := m.putSeries(seriesSpec{title: sp.title, rule: fmt.Sprintf(sp.ruleFmt, isoDayCode[weekday]), match: weekdayIn(day),
				clock: clock, minutes: sp.minutes, organizer: lead, guests: t.members, room: room, roomName: roomName}); err != nil {
				return err
			}
		}
		if _, ok := departments[lead.department]; !ok {
			order = append(order, lead.department)
		}
		departments[lead.department] = append(departments[lead.department], lead)
	}
	sort.Strings(order)
	for _, department := range order {
		leads := departments[department]
		if err := m.putSeries(seriesSpec{title: department + " department meeting", rule: "FREQ=MONTHLY;BYDAY=1TU",
			match: func(t time.Time) bool { return t.Weekday() == time.Tuesday && t.Day() <= 7 }, clock: 600, minutes: 60,
			organizer: leads[0], guests: leads}); err != nil {
			return err
		}
	}
	// one-to-ones: half of the calendar people, weekly or every second week, with the lead
	ones := spec.calendarPeople / 2
	k := 0
	for _, t := range teams {
		for _, member := range t.members[1:] {
			if k >= ones {
				break
			}
			rule := fmt.Sprintf("FREQ=WEEKLY;BYDAY=%s", isoDayCode[k%4+1])
			if k%2 == 1 {
				rule = fmt.Sprintf("FREQ=WEEKLY;INTERVAL=2;BYDAY=%s", isoDayCode[k%4+1])
			}
			if err := m.putSeries(seriesSpec{title: "One-to-one " + member.name, rule: rule, match: weekdayIn(time.Weekday(k%4 + 1)),
				clock: []int{540, 600, 780}[k%3], minutes: 30, organizer: t.members[0], guests: []seedMember{member}}); err != nil {
				return err
			}
			k++
		}
	}
	// Oslo and New York meet 14:00-17:00 Oslo time
	lead := teams[0].members[0]
	if maya != nil {
		guests := []seedMember{*maya}
		if len(teams[0].members) > 3 {
			guests = append(guests, teams[0].members[1:3]...)
		}
		if err := m.putSeries(seriesSpec{title: "Oslo and New York sync", rule: "FREQ=WEEKLY;BYDAY=TU", match: weekdayIn(time.Tuesday),
			clock: 900, minutes: 45, organizer: lead, guests: guests}); err != nil {
			return err
		}
	}
	// a monthly series on the 31st and a 29 February series (the awkward calendars)
	if err := m.putSeries(seriesSpec{title: "Month-end close", rule: "FREQ=MONTHLY;BYMONTHDAY=31", match: func(t time.Time) bool { return t.Day() == 31 },
		clock: 840, minutes: 30, organizer: lead}); err != nil {
		return err
	}
	loc := location(lead.zone)
	return m.putSeries(seriesSpec{title: "Leap-day review", rule: "FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=29", match: func(t time.Time) bool { return t.Month() == 2 && t.Day() == 29 },
		startDate: time.Date(2024, 2, 29, 0, 0, 0, 0, loc), clock: 600, minutes: 60, organizer: lead})
}
