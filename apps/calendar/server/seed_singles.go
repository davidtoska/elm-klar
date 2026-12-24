package main

// Part 2 of the meetings seed (N7b): single meetings with titles per department, reply
// shares, moved and cancelled occurrences of series, out-of-office days and audit rows.
// The steps run one after the other in initialize (seedMore), each gated by a metadata
// key (meetings-v2, edge-v1, demo-v1), so a database made by N7a is topped up at start.

import (
	"database/sql"
	"fmt"
	"strings"
	"time"
)

// moreStep is one gated step of part 2.
type moreStep struct {
	gate string
	run  func(m *meetingSeeder, spec seedSpec) error
}

var moreSteps = []moreStep{
	{"meetings-v2", (*meetingSeeder).singles},
	{"edge-v1", (*meetingSeeder).edgeCases},
	{"demo-v1", (*meetingSeeder).demoFixtures},
	{"booking-v1", (*meetingSeeder).bookings},
	{"checkin-v1", (*meetingSeeder).arrivals},
	{"delegates-v1", (*meetingSeeder).delegates},
}

func (s *store) seedMore() error {
	spec := seedSpecOf(s.seedSize)
	for _, step := range moreSteps {
		if err := s.seedStep(step, spec); err != nil {
			return err
		}
	}
	return nil
}

func (s *store) seedStep(step moreStep, spec seedSpec) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if done, err := gateDone(tx, step.gate); err != nil || done {
		return err
	}
	for _, need := range []string{"company-v1", "meetings-v1"} {
		if ok, err := gateDone(tx, need); err != nil || !ok {
			return err
		}
	}
	m, err := newSeeder(tx, s.rng(), s.now())
	if err != nil || m == nil {
		return err
	}
	if err = step.run(m, spec); err != nil {
		return err
	}
	if err = gateSet(tx, step.gate, "1"); err != nil {
		return err
	}
	return tx.Commit()
}

// newSeeder reads the teams, the rooms and the room bookings the series made. It returns
// nil when the database has no calendar people.
func newSeeder(tx *sql.Tx, rng *pcg, now time.Time) (*meetingSeeder, error) {
	from, to, err := horizonOf(tx)
	if err != nil {
		return nil, err
	}
	m := &meetingSeeder{tx: tx, rng: rng, now: now, from: from, to: to,
		rooms: map[string][]struct{ id, name string }{}, roomSlots: map[string][]roomSlot{}, siteOf: map[string]string{},
		busy: map[string]map[int64]bool{}, locs: map[string]*time.Location{}, holidayDays: map[string]map[string]bool{}}
	teams, maya, err := m.readTeams()
	if err != nil {
		return nil, err
	}
	if len(teams) == 0 {
		return nil, nil
	}
	m.teams, m.maya = teams, maya
	for _, t := range teams {
		m.people = append(m.people, t.members...)
	}
	if maya != nil {
		m.people = append(m.people, *maya)
	}
	if err = m.readRooms(); err != nil {
		return nil, err
	}
	return m, m.loadRoomBusy()
}

func (m *meetingSeeder) loc(zone string) *time.Location {
	l, ok := m.locs[zone]
	if !ok {
		l = location(zone)
		m.locs[zone] = l
	}
	return l
}

const slotSeconds = 900

func (m *meetingSeeder) loadRoomBusy() error {
	// CROSS JOIN keeps the attendee table outside: few rows are rooms, and the planner otherwise
	// walks every occurrence
	rows, err := m.tx.Query(`SELECT a.email,o.start_utc,o.end_utc FROM event_attendees a CROSS JOIN occurrences o ON o.calendar_id=a.calendar_id AND o.event_id=a.event_id
WHERE a.is_resource=1 AND a.response NOT IN ('needsAction','declined') AND o.busy=1`)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var room string
		var start, end int64
		if err = rows.Scan(&room, &start, &end); err != nil {
			return err
		}
		m.markRoom(room, start, end)
	}
	return rows.Err()
}

func (m *meetingSeeder) markRoom(room string, start, end int64) {
	slots := m.busy[room]
	if slots == nil {
		slots = map[int64]bool{}
		m.busy[room] = slots
	}
	for t := start / slotSeconds; t*slotSeconds < end; t++ {
		slots[t] = true
	}
}

func (m *meetingSeeder) roomFree(room string, start, end int64) bool {
	slots := m.busy[room]
	for t := start / slotSeconds; t*slotSeconds < end; t++ {
		if slots[t] {
			return false
		}
	}
	return true
}

// isHoliday reports a public holiday of the country on a local date (YYYY-MM-DD).
func (m *meetingSeeder) isHoliday(country string, day time.Time) bool {
	key := fmt.Sprintf("%s%d", country, day.Year())
	set, ok := m.holidayDays[key]
	if !ok {
		set = map[string]bool{}
		for _, h := range holidaysOf(country, day.Year()) {
			set[h.Date] = true
		}
		m.holidayDays[key] = set
	}
	return set[day.Format("2006-01-02")]
}

// thinWeek says the week starting on this Monday is a summer week (28-30) or one of the
// Christmas weeks (a week touching 24 December to 1 January).
func thinWeek(monday time.Time) bool {
	_, week := monday.ISOWeek()
	if week >= 28 && week <= 30 {
		return true
	}
	for d := 0; d < 7; d++ {
		day := monday.AddDate(0, 0, d)
		if (day.Month() == time.December && day.Day() >= 24) || (day.Month() == time.January && day.Day() == 1) {
			return true
		}
	}
	return false
}

func mondayOf(day time.Time) time.Time {
	back := (int(day.Weekday()) + 6) % 7
	return time.Date(day.Year(), day.Month(), day.Day()-back, 0, 0, 0, 0, day.Location())
}

// demoWeekStart is the Monday of the demo week: the week of today, or the next normal
// working week when today is a Saturday, a Sunday or in a thinned week (plan, N7b).
func demoWeekStart(now time.Time) time.Time {
	day := now.In(location("Europe/Oslo"))
	day = time.Date(day.Year(), day.Month(), day.Day(), 0, 0, 0, 0, day.Location())
	switch day.Weekday() {
	case time.Saturday:
		day = day.AddDate(0, 0, 2)
	case time.Sunday:
		day = day.AddDate(0, 0, 1)
	}
	monday := mondayOf(day)
	for i := 0; i < 60 && thinWeek(monday); i++ {
		monday = monday.AddDate(0, 0, 7)
	}
	return monday
}

type singleSpec struct {
	title        string
	day          time.Time // local midnight of the first day
	days         int       // all-day length, 0 for a timed event
	clock        int
	minutes      int
	organizer    seedMember
	guests       []seedMember
	forced       map[string]string // response by guest address
	room         string
	roomName     string
	roomResponse string
	reply        func(start int64) string
	created      time.Time
	eventType    string
	tag          string
	extra        object
}

// replyAt: future meetings carry the 70/8/7/15 shares of the plan; past ones are mostly answered.
func (m *meetingSeeder) replyAt(start int64) string {
	r := m.rng.intn(100)
	if start > m.now.Unix() {
		switch {
		case r < 70:
			return "accepted"
		case r < 78:
			return "declined"
		case r < 85:
			return "tentative"
		}
		return "needsAction"
	}
	switch {
	case r < 86:
		return "accepted"
	case r < 93:
		return "declined"
	case r < 98:
		return "tentative"
	}
	return "needsAction"
}

func (m *meetingSeeder) putSingle(sp singleSpec) (string, error) {
	loc := m.loc(sp.organizer.zone)
	id := m.rng.id()
	created := sp.created
	if created.IsZero() {
		created = m.now
	}
	stamp := created.UTC().Format("2006-01-02T15:04:05.000Z")
	ev := object{"kind": "calendar#event", "id": id, "etag": m.rng.etag(), "iCalUID": id + "@calendar.local", "status": "confirmed",
		"summary":   sp.title,
		"organizer": object{"email": sp.organizer.email, "displayName": sp.organizer.name},
		"creator":   object{"email": sp.organizer.email, "displayName": sp.organizer.name},
		"created":   stamp, "updated": stamp, "sequence": 0}
	var startUnix int64
	if sp.days > 0 {
		ev["start"] = object{"date": sp.day.Format("2006-01-02")}
		ev["end"] = object{"date": sp.day.AddDate(0, 0, sp.days).Format("2006-01-02")}
		startUnix = time.Date(sp.day.Year(), sp.day.Month(), sp.day.Day(), 0, 0, 0, 0, loc).Unix()
	} else {
		start := time.Date(sp.day.Year(), sp.day.Month(), sp.day.Day(), 0, sp.clock, 0, 0, loc)
		end := time.Date(sp.day.Year(), sp.day.Month(), sp.day.Day(), 0, sp.clock+sp.minutes, 0, 0, loc)
		ev["start"] = object{"dateTime": start.Format("2006-01-02T15:04:05"), "timeZone": sp.organizer.zone}
		ev["end"] = object{"dateTime": end.Format("2006-01-02T15:04:05"), "timeZone": sp.organizer.zone}
		startUnix = start.Unix()
	}
	if len(sp.guests) > 0 || sp.room != "" {
		attendees := []object{{"email": sp.organizer.email, "displayName": sp.organizer.name, "organizer": true, "responseStatus": "accepted"}}
		for _, g := range sp.guests {
			if g.email == sp.organizer.email {
				continue
			}
			response := sp.forced[g.email]
			if response == "" {
				if sp.reply != nil {
					response = sp.reply(startUnix)
				} else {
					response = m.replyAt(startUnix)
				}
			}
			attendees = append(attendees, object{"email": g.email, "displayName": g.name, "responseStatus": response})
		}
		if sp.room != "" {
			response := sp.roomResponse
			if response == "" {
				response = "accepted"
			}
			attendees = append(attendees, object{"email": sp.room, "displayName": sp.roomName, "resource": true, "responseStatus": response})
			if response != "needsAction" && response != "declined" {
				m.markRoom(sp.room, startUnix, startUnix+int64(sp.minutes)*60)
			}
		}
		ev["attendees"] = attendees
	}
	if sp.eventType != "" {
		ev["eventType"] = sp.eventType
	}
	if sp.tag != "" {
		ev["extendedProperties"] = object{"private": object{"seedTag": sp.tag}}
	}
	for k, v := range sp.extra {
		ev[k] = v
	}
	c := &calendar{ID: sp.organizer.email, Summary: sp.organizer.name, TimeZone: sp.organizer.zone}
	return id, putEvent(m.tx, c, ev)
}

var meetingTitles = map[string][]string{
	"Operations":       {"Shift handover review", "Capacity planning", "Dock schedule", "Incident follow-up", "Site safety walk-through", "Supplier delivery review"},
	"Engineering":      {"Design review", "Architecture sync", "Release planning", "Incident post-mortem", "Backlog refinement", "Code health session"},
	"Finance":          {"Month-end review", "Budget follow-up", "Invoice exceptions", "Forecast check-in", "Audit preparation", "Cost centre review"},
	"People":           {"Interview debrief", "Onboarding plan", "Policy review", "Team health check", "Learning plan sync", "Recruiting pipeline"},
	"Sales":            {"Pipeline review", "Account plan", "Customer call prep", "Quote approval", "Forecast call", "Win-loss review"},
	"Logistics":        {"Route planning", "Carrier review", "Warehouse layout", "Stock count plan", "Delivery exceptions", "Customs follow-up"},
	"Customer success": {"Escalation review", "Renewal planning", "Support queue sync", "Onboarding call", "Feedback review", "Service level check"},
	"Compliance":       {"Control testing", "Policy exceptions", "Risk register review", "Audit finding follow-up", "Training plan", "Vendor assessment"},
}

var meetingLengths = []int{15, 25, 30, 30, 50, 60}

// startClusters are the minutes of the day meetings start at: 09:00, 10:00 and 13:00 weigh most.
var startClusters = []int{540, 540, 540, 600, 600, 600, 780, 780, 780, 570, 630, 720, 840, 900, 960}

func (m *meetingSeeder) titleFor(department string) string {
	titles := meetingTitles[department]
	if len(titles) == 0 {
		titles = meetingTitles["Operations"]
	}
	return titles[m.rng.intn(len(titles))]
}

// pickGuests takes 1-6 colleagues, mostly from the organizer's own team.
func (m *meetingSeeder) pickGuests(org seedMember, teamIndex map[string]int) []seedMember {
	n := 1 + m.rng.intn(6)
	pool := m.people
	if t, ok := teamIndex[org.email]; ok && m.rng.intn(100) < 80 {
		pool = m.teams[t].members
	}
	var guests []seedMember
	seen := map[string]bool{org.email: true}
	for i := 0; i < n*3 && len(guests) < n; i++ {
		g := pool[m.rng.intn(len(pool))]
		if !seen[g.email] {
			seen[g.email] = true
			guests = append(guests, g)
		}
	}
	return guests
}

type auditSource struct{ id, title, email, name string }

func (m *meetingSeeder) teamIndex() map[string]int {
	index := map[string]int{}
	for i, t := range m.teams {
		for _, member := range t.members {
			index[member.email] = i
		}
	}
	return index
}

func (m *meetingSeeder) dayCount() int { return int((m.to - m.from) / 86400) }

func (m *meetingSeeder) singles(spec seedSpec) error {
	m.blockDemoWindows()
	teamIndex := m.teamIndex()
	var pool []auditSource
	for n := 0; n < spec.singles; n++ {
		org := m.people[m.rng.intn(len(m.people))]
		loc := m.loc(org.zone)
		var day time.Time
		clock, minutes := 0, 0
		found := false
		for try := 0; try < 24 && !found; try++ {
			d := time.Unix(m.from+int64(m.rng.intn(m.dayCount()))*86400+43200, 0).In(loc)
			day = time.Date(d.Year(), d.Month(), d.Day(), 0, 0, 0, 0, loc)
			if day.Weekday() == time.Saturday || day.Weekday() == time.Sunday || m.isHoliday(org.country, day) {
				continue
			}
			if thinWeek(mondayOf(day)) && m.rng.intn(100) < 85 {
				continue
			}
			clock, minutes = startClusters[m.rng.intn(len(startClusters))], meetingLengths[m.rng.intn(len(meetingLengths))]
			if clock < 690 && clock+minutes > 660 {
				continue // lunch: nothing between 11:00 and 11:30
			}
			if day.Weekday() == time.Friday && clock >= 720 && m.rng.intn(100) < 75 {
				continue // light Friday afternoons
			}
			found = true
		}
		if !found {
			continue
		}
		guests := m.pickGuests(org, teamIndex)
		sp := singleSpec{title: m.titleFor(org.department), day: day, clock: clock, minutes: minutes, organizer: org, guests: guests}
		if len(guests) >= 3 && m.rng.intn(100) < 40 {
			start := time.Date(day.Year(), day.Month(), day.Day(), 0, clock, 0, 0, loc).Unix()
			for _, r := range m.rooms[m.siteOf[org.email]] {
				if m.roomFree(r.id, start, start+int64(minutes)*60) {
					sp.room, sp.roomName = r.id, r.name
					break
				}
			}
		}
		id, err := m.putSingle(sp)
		if err != nil {
			return err
		}
		if len(pool) < spec.auditRows {
			pool = append(pool, auditSource{id, sp.title, org.email, org.name})
		}
	}
	if err := m.outOfOffice(spec); err != nil {
		return err
	}
	if err := m.seriesExceptions(spec); err != nil {
		return err
	}
	return m.auditRows(spec, pool)
}

// outOfOffice writes all-day absences, half of them in the thinned weeks.
func (m *meetingSeeder) outOfOffice(spec seedSpec) error {
	var thin []time.Time
	oslo := m.loc("Europe/Oslo")
	for t := time.Unix(m.from, 0).In(oslo); t.Unix() < m.to; t = t.AddDate(0, 0, 1) {
		day := time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, oslo)
		if day.Weekday() >= time.Monday && day.Weekday() <= time.Friday && thinWeek(mondayOf(day)) {
			thin = append(thin, day)
		}
	}
	for k := 0; k < spec.outOfOffice; k++ {
		p := m.people[m.rng.intn(len(m.people))]
		loc := m.loc(p.zone)
		var day time.Time
		if k%2 == 0 && len(thin) > 0 {
			day = thin[m.rng.intn(len(thin))]
		} else {
			d := time.Unix(m.from+int64(m.rng.intn(m.dayCount()))*86400+43200, 0).In(loc)
			day = time.Date(d.Year(), d.Month(), d.Day(), 0, 0, 0, 0, oslo)
		}
		if day.Weekday() == time.Saturday || day.Weekday() == time.Sunday {
			day = day.AddDate(0, 0, 2)
		}
		if _, err := m.putSingle(singleSpec{title: "Out of office", day: day, days: 1 + m.rng.intn(5), organizer: p, eventType: "outOfOffice"}); err != nil {
			return err
		}
	}
	return nil
}

// seriesExceptions gives half as many series as the size asks exceptions a moved and a
// cancelled occurrence (plan: 3 % of series).
func (m *meetingSeeder) seriesExceptions(spec seedSpec) error {
	rows, err := m.tx.Query(`SELECT e.calendar_id,e.id FROM events e WHERE e.rrule<>'' AND e.series_id='' AND (e.summary LIKE '% team meeting' OR e.summary LIKE '% sprint review') ORDER BY e.calendar_id,e.id`)
	if err != nil {
		return err
	}
	type ref struct{ cal, id string }
	var masters []ref
	for rows.Next() {
		var r ref
		if err = rows.Scan(&r.cal, &r.id); err != nil {
			rows.Close()
			return err
		}
		masters = append(masters, r)
	}
	rows.Close()
	want := spec.exceptions / 2
	if len(masters) == 0 || want == 0 {
		return nil
	}
	step := len(masters) / want
	if step == 0 {
		step = 1
	}
	soon := m.now.Unix() + 14*86400
	for i, done := 0, 0; i < len(masters) && done < want; i, done = i+step, done+1 {
		r := masters[i]
		occurrences, err := m.occurrencesAfter(r.cal, r.id, soon, 2)
		if err != nil {
			return err
		}
		if len(occurrences) < 2 {
			continue
		}
		if err = m.exception(r.cal, r.id, occurrences[0], 60, false); err != nil {
			return err
		}
		if err = m.exception(r.cal, r.id, occurrences[1], 0, true); err != nil {
			return err
		}
	}
	return nil
}

func (m *meetingSeeder) occurrencesAfter(cal, id string, after int64, limit int) ([]int64, error) {
	rows, err := m.tx.Query("SELECT start_utc FROM occurrences WHERE calendar_id=? AND event_id=? AND start_utc>=? ORDER BY start_utc LIMIT ?", cal, id, after, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var t int64
		if err = rows.Scan(&t); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// exception moves (shiftMinutes later) or cancels one occurrence of a series: the master
// gains an EXDATE, an exception event takes the occurrence's place.
func (m *meetingSeeder) exception(calID, masterID string, originalStart int64, shiftMinutes int, cancelled bool) error {
	master, err := eventByID(m.tx, calID, masterID)
	if err != nil || master == nil {
		return err
	}
	zone := str(obj(master["start"])["timeZone"])
	loc := m.loc(zone)
	orig := time.Unix(originalStart, 0).In(loc)
	startMin, endMin := orig.Hour()*60+orig.Minute(), 0
	if s, ok := moment(obj(master["start"]), zone); ok {
		if e, ok2 := moment(obj(master["end"]), zone); ok2 {
			endMin = startMin + int(e.Sub(s).Minutes())
		}
	}
	day := time.Date(orig.Year(), orig.Month(), orig.Day(), 0, 0, 0, 0, loc)
	local := func(minute int) string {
		return time.Date(day.Year(), day.Month(), day.Day(), 0, minute, 0, 0, loc).Format("2006-01-02T15:04:05")
	}
	status := "confirmed"
	if cancelled {
		status = "cancelled"
	}
	ex := object{"kind": "calendar#event", "id": m.rng.id(), "etag": m.rng.etag(), "iCalUID": master["iCalUID"], "status": status,
		"summary": master["summary"], "recurringEventId": masterID,
		"originalStartTime": object{"dateTime": local(startMin), "timeZone": zone},
		"start":             object{"dateTime": local(startMin + shiftMinutes), "timeZone": zone},
		"end":               object{"dateTime": local(endMin + shiftMinutes), "timeZone": zone},
		"organizer":         master["organizer"], "creator": master["creator"],
		"created": m.stamp(), "updated": m.stamp(), "sequence": 1}
	var guests []object
	for _, a := range objects(master["attendees"]) {
		if a["resource"] != true {
			guests = append(guests, a)
		}
	}
	if len(guests) > 0 {
		ex["attendees"] = guests
	}
	lines := stringsOf(master["recurrence"])
	lines = append(lines, fmt.Sprintf("EXDATE;TZID=%s:%s", zone, orig.Format("20060102T150405")))
	master["recurrence"] = lines
	c := &calendar{ID: calID, TimeZone: zone}
	if err = putEvent(m.tx, c, master); err != nil {
		return err
	}
	return putEvent(m.tx, c, ex)
}

var auditActions = []struct{ action, verb string }{{"event.create", "Created"}, {"event.update", "Moved"}, {"event.respond", "Replied to"}, {"event.update", "Changed the attendees of"}}

func (m *meetingSeeder) auditRows(spec seedSpec, pool []auditSource) error {
	if len(pool) == 0 {
		return nil
	}
	stmt, err := m.tx.Prepare(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,?,?,?,?,?,'{}','')`)
	if err != nil {
		return err
	}
	defer stmt.Close()
	span := m.now.UnixMilli() - m.from*1000
	for i := 0; i < spec.auditRows; i++ {
		src := pool[i%len(pool)]
		a := auditActions[m.rng.intn(len(auditActions))]
		at := m.from*1000 + int64(i)*span/int64(spec.auditRows)
		if _, err = stmt.Exec(at, src.email, src.name, a.action, "event", src.id, a.verb+" "+strings.TrimSpace(src.title)); err != nil {
			return err
		}
	}
	return nil
}

// blockDemoWindows keeps single meetings out of the room slots the demo script needs:
// Galdhøpiggen on the Wednesday of the demo week, 10:00-11:00 and 15:00-15:45.
func (m *meetingSeeder) blockDemoWindows() {
	room := roomID("oslo", 1)
	oslo := m.loc("Europe/Oslo")
	wed := demoWeekStart(m.now).AddDate(0, 0, 2)
	at := func(minute int) int64 {
		return time.Date(wed.Year(), wed.Month(), wed.Day(), 0, minute, 0, 0, oslo).Unix()
	}
	m.markRoom(room, at(600), at(660))
	m.markRoom(room, at(900), at(945))
}
