package main

// Demo fixtures (N7b, gate demo-v1): what the demo script names exists on any day. The demo
// week is demoWeekStart(today). For each of the seven personas (the six sign-in identities
// and Maya Okafor in New York) the week holds 18-25 events, 2 double bookings, 3
// unanswered invitations (Cleo's first one starts today), 1 moved occurrence and 1
// colleague out of office; Bob has a weekday 09:00 stand-up with 9 guests. Galdhøpiggen is
// booked Wednesday 10:00-11:00 and free 15:00-15:45; 12 pending and 6 declined room
// requests wait on the approval rooms. Every fixture event has a seedTag "demo:...".

import (
	"fmt"
	"time"
)

var personaEmails = []string{"ada@example.com", "bob@example.com", "cleo@example.com", "dana@example.com", "evan@example.com", "frida@example.com"}

type interval struct{ from, to int64 }

// busyOf lists a person's busy occurrences in a window (declined ones do not count).
func (m *meetingSeeder) busyOf(email string, from, to int64) ([]interval, error) {
	rows, err := m.tx.Query(`SELECT o.start_utc,o.end_utc FROM occurrences o JOIN event_attendees a ON a.calendar_id=o.calendar_id AND a.event_id=o.event_id
WHERE a.email=? AND a.response<>'declined' AND o.busy=1 AND o.all_day=0 AND o.start_utc<? AND o.end_utc>?`, email, to, from)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []interval
	for rows.Next() {
		var iv interval
		if err = rows.Scan(&iv.from, &iv.to); err != nil {
			return nil, err
		}
		out = append(out, iv)
	}
	return out, rows.Err()
}

// freeClock finds a start minute on a local day where a meeting of that length fits between
// the person's other meetings, outside lunch and not before notBefore (unix). -1: none.
func (m *meetingSeeder) freeClock(email string, loc *time.Location, day time.Time, minutes int, notBefore int64) (int, error) {
	dayStart := time.Date(day.Year(), day.Month(), day.Day(), 0, 0, 0, 0, loc)
	busy, err := m.busyOf(email, dayStart.Unix(), dayStart.AddDate(0, 0, 1).Unix())
	if err != nil {
		return -1, err
	}
	steps := (16*60 + 30 - 8*60) / 15
	offset := m.rng.intn(steps)
	for i := 0; i < steps; i++ {
		clock := 8*60 + ((offset+i)%steps)*15
		if clock+minutes > 17*60 || (clock < 690 && clock+minutes > 660) {
			continue
		}
		start := time.Date(day.Year(), day.Month(), day.Day(), 0, clock, 0, 0, loc).Unix()
		end := start + int64(minutes)*60
		if start < notBefore {
			continue
		}
		free := true
		for _, iv := range busy {
			if start < iv.to+300 && iv.from < end+300 { // five minutes of air
				free = false
				break
			}
		}
		if free {
			return clock, nil
		}
	}
	return -1, nil
}

func (m *meetingSeeder) personaOf(email string) (seedMember, bool, error) {
	var p seedMember
	p.email = email
	err := m.tx.QueryRow(`SELECT e.name,e.zone,COALESCE(s.country,''),e.department,e.title FROM work_employees e LEFT JOIN sites s ON s.id=e.site_id WHERE e.email=?`, email).
		Scan(&p.name, &p.zone, &p.country, &p.department, &p.title)
	if err != nil {
		return p, false, nil
	}
	var n int
	if err = m.tx.QueryRow("SELECT COUNT(*) FROM calendars WHERE id=?", email).Scan(&n); err != nil || n == 0 {
		return p, false, err
	}
	if p.zone == "" {
		p.zone = "Europe/Oslo"
	}
	return p, true, nil
}

func (m *meetingSeeder) weekCount(email string, monday time.Time, loc *time.Location) (int, error) {
	from := time.Date(monday.Year(), monday.Month(), monday.Day(), 0, 0, 0, 0, loc).Unix()
	var n int
	err := m.tx.QueryRow(`SELECT COUNT(*) FROM occurrences o JOIN event_attendees a ON a.calendar_id=o.calendar_id AND a.event_id=o.event_id
WHERE a.email=? AND o.busy=1 AND o.start_utc>=? AND o.start_utc<?`, email, from, from+5*86400).Scan(&n)
	return n, err
}

func (m *meetingSeeder) demoFixtures(spec seedSpec) error {
	oslo := m.loc("Europe/Oslo")
	monday := demoWeekStart(m.now)
	today := m.now.In(oslo)
	today = time.Date(today.Year(), today.Month(), today.Day(), 0, 0, 0, 0, oslo)
	emails := append(append([]string{}, personaEmails...), employeeEmail(1))
	var personas []seedMember
	for _, e := range emails {
		p, ok, err := m.personaOf(e)
		if err != nil {
			return err
		}
		if ok {
			personas = append(personas, p)
		}
	}
	if err := m.galdhopiggen(personas, monday); err != nil {
		return err
	}
	for i, p := range personas {
		if err := m.persona(i, p, personas, monday, today); err != nil {
			return err
		}
	}
	return m.roomRequests(monday)
}

// galdhopiggen books the room Wednesday 10:00-11:00 with a visible meeting (unless a
// series already does); 15:00-15:45 stays free because the single meetings were kept out.
func (m *meetingSeeder) galdhopiggen(personas []seedMember, monday time.Time) error {
	room := roomID("oslo", 1)
	oslo := m.loc("Europe/Oslo")
	wed := monday.AddDate(0, 0, 2)
	from := time.Date(wed.Year(), wed.Month(), wed.Day(), 10, 0, 0, 0, oslo).Unix()
	var n int
	if err := m.tx.QueryRow(`SELECT COUNT(*) FROM occurrences o JOIN event_attendees a ON a.calendar_id=o.calendar_id AND a.event_id=o.event_id
WHERE a.email=? AND a.response='accepted' AND o.busy=1 AND o.start_utc<? AND o.end_utc>?`, room, from+3600, from).Scan(&n); err != nil || n > 0 {
		return err
	}
	for _, p := range personas {
		if p.email == "bob@example.com" {
			guests := m.people[:min(3, len(m.people))]
			_, err := m.putSingle(singleSpec{title: "Warehouse capacity review", day: wed, clock: 600, minutes: 60, organizer: p, guests: guests,
				room: room, roomName: "Galdhøpiggen", tag: "demo:galdhopiggen"})
			return err
		}
	}
	return nil
}

func (m *meetingSeeder) guestsFor(i, n int) []seedMember {
	var out []seedMember
	for k := 0; k < n; k++ {
		out = append(out, m.people[(i*7+k*5)%len(m.people)])
	}
	return out
}

func (m *meetingSeeder) persona(i int, p seedMember, personas []seedMember, monday, today time.Time) error {
	loc := m.loc(p.zone)
	tag := "demo:%s:" + p.email
	if p.email == "bob@example.com" {
		if err := m.putSeries(seriesSpec{title: "Operations stand-up", rule: "FREQ=WEEKLY;COUNT=60;BYDAY=MO,TU,WE,TH,FR", // twelve weeks: Ada sees Bob's calendar, and a second 09:00 stand-up hides her own label in the grid (J8)
			match:     weekdayIn(time.Monday, time.Tuesday, time.Wednesday, time.Thursday, time.Friday),
			startDate: time.Date(monday.Year(), monday.Month(), monday.Day()-28, 0, 0, 0, 0, loc), clock: 540, minutes: 15,
			organizer: p, guests: m.guestsFor(i, 9)}); err != nil {
			return err
		}
	}
	// the weekly sync, one occurrence of it moved by an hour in the demo week
	syncDay := monday.AddDate(0, 0, 1+i%3)
	clock, err := m.freeClock(p.email, loc, syncDay, 60, 0)
	if err != nil {
		return err
	}
	if clock >= 0 {
		guests := m.guestsFor(i+3, 3)
		start := time.Date(syncDay.Year(), syncDay.Month(), syncDay.Day()-28, 0, 0, 0, 0, loc)
		if err = m.putSeries(seriesSpec{title: p.name + " weekly sync", rule: "FREQ=WEEKLY;BYDAY=" + isoDayCode[syncDay.Weekday()],
			match: weekdayIn(syncDay.Weekday()), startDate: start, clock: clock, minutes: 45, organizer: p, guests: guests}); err != nil {
			return err
		}
		originals, err := m.occurrencesAfter(p.email, m.lastID, time.Date(syncDay.Year(), syncDay.Month(), syncDay.Day(), 0, 0, 0, 0, loc).Unix(), 1)
		if err != nil {
			return err
		}
		if len(originals) == 1 {
			if err = m.exception(p.email, m.lastID, originals[0], 60, false); err != nil {
				return err
			}
			if _, err = m.tx.Exec(`UPDATE events SET record=json_set(record,'$.extendedProperties',json('{"private":{"seedTag":"demo:moved:`+p.email+`"}}')) WHERE calendar_id=? AND series_id=?`, p.email, m.lastID); err != nil {
				return err
			}
		}
		// a colleague out of office on the Wednesday
		if _, err = m.putSingle(singleSpec{title: "Out of office", day: monday.AddDate(0, 0, 2), days: 1, organizer: guests[0], eventType: "outOfOffice",
			tag: fmt.Sprintf(tag, "ooo")}); err != nil {
			return err
		}
	}
	// two double bookings: a meeting and a colleague's meeting that overlaps it by 15 minutes
	for d := 0; d < 2; d++ {
		day := monday.AddDate(0, 0, (i+d*2)%5)
		clock, err := m.freeClock(p.email, loc, day, 45, 0)
		if err != nil {
			return err
		}
		if clock < 0 {
			continue
		}
		if _, err = m.putSingle(singleSpec{title: m.titleFor(p.department), day: day, clock: clock, minutes: 30, organizer: p, guests: m.guestsFor(i+d, 1),
			tag: fmt.Sprintf(tag, "double")}); err != nil {
			return err
		}
		other := m.guestsFor(i+d+11, 1)[0]
		oday, oclock := m.asSeenBy(other, loc, day, clock+15)
		if _, err = m.putSingle(singleSpec{title: "Quick sync", day: oday, clock: oclock, minutes: 30, organizer: other, guests: []seedMember{p},
			forced: map[string]string{p.email: "accepted"}, tag: fmt.Sprintf(tag, "double")}); err != nil {
			return err
		}
	}
	// three unanswered invitations; Cleo's first starts today
	for k := 0; k < 3; k++ {
		notBefore := m.now.Unix() + 3600
		day := monday
		if today.After(monday) && today.Weekday() != time.Saturday && today.Weekday() != time.Sunday {
			day = today
		}
		shift := k
		if p.email != "cleo@example.com" {
			shift += i % 2
		} else if k == 0 && today.Weekday() != time.Saturday && today.Weekday() != time.Sunday {
			day = today // Cleo's first invitation starts today, also when the demo week is later
		}
		for ; shift > 0; shift-- {
			day = day.AddDate(0, 0, 1)
			for day.Weekday() == time.Saturday || day.Weekday() == time.Sunday {
				day = day.AddDate(0, 0, 1)
			}
		}
		var clock int
		for try := 0; try < 7; try++ {
			if clock, err = m.freeClock(p.email, loc, day, 30, notBefore); err != nil {
				return err
			}
			if clock >= 0 {
				break
			}
			day = day.AddDate(0, 0, 1)
			if day.Weekday() == time.Saturday {
				day = day.AddDate(0, 0, 2)
			}
		}
		if clock < 0 {
			continue
		}
		organizer := m.guestsFor(i+k+20, 1)[0]
		oday, oclock := m.asSeenBy(organizer, loc, day, clock)
		if _, err = m.putSingle(singleSpec{title: m.titleFor(organizer.department), day: oday, clock: oclock, minutes: 30, organizer: organizer, guests: []seedMember{p},
			forced: map[string]string{p.email: "needsAction"}, tag: fmt.Sprintf(tag, "invite")}); err != nil {
			return err
		}
	}
	// fill the week to 18-25 events
	target := 18 + i%6
	for try := 0; try < 60; try++ {
		n, err := m.weekCount(p.email, monday, loc)
		if err != nil {
			return err
		}
		if n >= target {
			break
		}
		day := monday.AddDate(0, 0, m.rng.intn(5))
		minutes := []int{25, 30, 50, 60}[m.rng.intn(4)]
		clock, err := m.freeClock(p.email, loc, day, minutes, 0)
		if err != nil {
			return err
		}
		if clock < 0 {
			continue
		}
		if _, err = m.putSingle(singleSpec{title: m.titleFor(p.department), day: day, clock: clock, minutes: minutes, organizer: p, guests: m.guestsFor(i+try, 1+m.rng.intn(3)),
			reply: func(int64) string { return "accepted" }, tag: fmt.Sprintf(tag, "fill")}); err != nil {
			return err
		}
	}
	return nil
}

// roomRequests: 12 pending requests (3 older than two working days, 2 overlapping on the
// board room, the first approval room) and 6 declined ones, as events whose approval-room
// attendee row says needsAction or declined.
func (m *meetingSeeder) roomRequests(monday time.Time) error {
	rows, err := m.tx.Query("SELECT id,name,site_id FROM resources WHERE policy='approval' AND active=1 ORDER BY site_id,id")
	if err != nil {
		return err
	}
	type room struct{ id, name, site string }
	var rooms []room
	for rows.Next() {
		var r room
		if err = rows.Scan(&r.id, &r.name, &r.site); err != nil {
			rows.Close()
			return err
		}
		rooms = append(rooms, r)
	}
	rows.Close()
	if len(rooms) == 0 {
		return nil
	}
	old := map[int]bool{1: true, 4: true, 7: true}
	for k := 0; k < 18; k++ {
		r := rooms[k%len(rooms)]
		slot := k / len(rooms)
		day := monday.AddDate(0, 0, 7*(slot/5)+slot%5)
		clock, minutes := 780, 120
		var organizer seedMember
		found := false
		for j := 0; j < len(m.people) && !found; j++ {
			c := m.people[(k*3+j)%len(m.people)]
			if m.siteOf[c.email] == r.site {
				organizer, found = c, true
			}
		}
		if !found {
			organizer = m.people[k%len(m.people)]
		}
		created := m.now.Add(-time.Duration(2+k%5) * time.Hour)
		if old[k] {
			created = m.now.AddDate(0, 0, -6)
		}
		response, comment := "needsAction", ""
		if k >= 12 {
			response, comment = "declined", "Room not available for the period"
		}
		guests := m.guestsFor(k, 4)
		// the second request on the board room (the first approval room) overlaps the first
		if k == len(rooms) {
			day, clock = monday, 840
		}
		id, err := m.putSingle(singleSpec{title: "Board workshop: " + m.titleFor(organizer.department), day: day, clock: clock, minutes: minutes,
			organizer: organizer, guests: guests, room: r.id, roomName: r.name, roomResponse: response, created: created,
			reply: func(int64) string { return "accepted" }, tag: fmt.Sprintf("demo:request:%d", k)})
		if err != nil {
			return err
		}
		if comment != "" {
			if _, err = m.tx.Exec("UPDATE event_attendees SET comment=? WHERE email=? AND event_id=?", comment, r.id, id); err != nil {
				return err
			}
		}
	}
	return nil
}

// asSeenBy converts a wall time in one zone into the organizer's own local day and minute.
func (m *meetingSeeder) asSeenBy(org seedMember, loc *time.Location, day time.Time, clock int) (time.Time, int) {
	t := time.Date(day.Year(), day.Month(), day.Day(), 0, clock, 0, 0, loc).In(m.loc(org.zone))
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, t.Location()), t.Hour()*60 + t.Minute()
}
