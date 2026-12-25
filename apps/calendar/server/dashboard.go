package main

// N18a: the dashboard. Each tile is its own small read (GET api/dashboard/<tile>), so one that
// fails or is slow leaves the others alone. The definitions are those of plan section 6: a
// conflict is two busy occurrences of the caller that overlap; focus time is what is left of the
// caller's working hours this week in free stretches of an hour or more; bookable hours of a room
// are the working hours of its site's working days.

import (
	"sort"
	"time"
)

func init() {
	for tile, h := range map[string]struct {
		permission string
		handle     func(*Ctx) (any, error)
	}{
		"conflicts":     {"calendar.read", conflictsTile},
		"unanswered":    {"calendar.read", unansweredTile},
		"no-room":       {"calendar.read", noRoomTile},
		"focus":         {"calendar.read", focusTile},
		"next-free":     {"calendar.read", nextFreeTile},
		"next":          {"calendar.read", nextTile},
		"hours-by-week": {"calendar.read", hoursByWeekTile},
		"team-hours":    {"report.read", teamHoursTile},
		"rooms-now":     {"room.read", roomsNowTile},
		"requests":      {"room.read", requestsTile},
		"over-capacity": {"room.read", overCapacityTile},
		"sites-today":   {"room.read", sitesTodayTile},
	} {
		baseRoutes = append(baseRoutes, route{kindRead, "GET", "/api/dashboard/" + tile, h.permission, h.handle})
	}
}

const (
	focusStretch   = 60 * 60     // the shortest free stretch that counts as focus time
	freeBlock      = 2 * 60 * 60 // the "next free" block
	lookAheadDays  = 14
	siteGuests     = 3 // guests at one site that need a room
	dashboardWeeks = 26
	weeksBack      = 13
	fullWeek       = 25 * 60 // meeting minutes a week that are too many
	maxReports     = 200
)

// dashboardZone is the zone the caller looks from; an unknown one is 422.
func dashboardZone(c *Ctx) (string, *time.Location, error) {
	zone := first(c.r.URL.Query().Get("zone"), zoneOrEmpty(accountZone(c)), "UTC")
	loc, known := loadZone(zone)
	if !known {
		return "", nil, invalid(c, map[string]string{"zone": c.say("unknownZone")})
	}
	return zone, loc, nil
}

// thisWeek is the caller's week by their own first day, as days and as moments.
func thisWeek(c *Ctx, zone string, loc *time.Location) (day int, from, to int64, err error) {
	settings, _, err := loadSettings(c)
	if err != nil {
		return 0, 0, 0, err
	}
	first, last := eventPeriodDays("week", localToday(c, zone), settings.WeekStart)
	return first, wallInstant(loc, first, 0), wallInstant(loc, last+1, 0), nil
}

// conflictsTile counts what the saved view "Conflicts this week" of the events list shows.
func conflictsTile(c *Ctx) (any, error) {
	zone, _, err := dashboardZone(c)
	if err != nil {
		return nil, err
	}
	occ, err := periodQuery(c, zone, "week")
	if err != nil {
		return nil, err
	}
	occ.allCalendars = true
	rows, _, err := eventRows(c, &eventList{occ: occ, zone: zone, sortKey: "start", conflict: "yes"})
	return object{"count": len(rows)}, err
}

// unansweredTile counts the caller's invitations without a reply, as the inbox does.
func unansweredTile(c *Ctx) (any, error) {
	n, err := unansweredCount(c)
	return object{"count": n}, err
}

// ownMeetings are the caller's timed events that have not ended, from now on for some days,
// earliest first. Declined ones and focus blocks are not meetings.
func ownMeetings(c *Ctx, zone string, loc *time.Location, days int) ([]object, error) {
	today, now := localToday(c, zone), c.now().Unix()
	items, _, _, err := occurrencesFor(c, &occurrenceQuery{fromDay: today, toDay: today + days, lo: now, hi: wallInstant(loc, today+days+1, 0), calendars: []string{c.user.Email}})
	if err != nil {
		return nil, err
	}
	out := []object{}
	for _, item := range items {
		if item["allDay"] != true && item["endMs"].(int64) > now*1000 && item["response"] != "declined" && item["eventType"] != "focus" && item["eventType"] != "outOfOffice" {
			out = append(out, item)
		}
	}
	return out, nil
}

// meetingRef is what a tile needs to name a meeting and link to it.
func meetingRef(item object) object {
	return object{"calendarId": item["calendarId"], "eventId": item["eventId"], "startMs": item["startMs"], "endMs": item["endMs"], "title": item["title"], "location": item["location"]}
}

// needingRoom: meetings the caller organises in the next two weeks, without a room though three or
// more of the guests work at one site. A series counts once, as its next date. The tile counts them,
// and the events list shows them (hasRoom=needed).
func needingRoom(c *Ctx, zone string, loc *time.Location) ([]object, error) {
	items, err := ownMeetings(c, zone, loc, lookAheadDays)
	if err != nil {
		return nil, err
	}
	seen, found := map[string]bool{}, []object{}
	for _, item := range items {
		key := str(item["calendarId"]) + "\x00" + str(item["eventId"])
		if seen[key] || item["hasRoom"] == true || str(item["organizer"]) != c.user.Email {
			continue
		}
		seen[key] = true
		most := 0
		if err = c.tx.QueryRow(`SELECT COALESCE(MAX(n),0) FROM (SELECT COUNT(*) AS n FROM event_attendees a JOIN work_employees w ON w.email=a.email
WHERE a.calendar_id=? AND a.event_id=? AND a.is_resource=0 AND a.response<>'declined' AND w.site_id<>'' GROUP BY w.site_id)`,
			item["calendarId"], item["eventId"]).Scan(&most); err != nil {
			return nil, err
		}
		if most >= siteGuests {
			found = append(found, item)
		}
	}
	return found, nil
}

func noRoomTile(c *Ctx) (any, error) {
	zone, loc, err := dashboardZone(c)
	if err != nil {
		return nil, err
	}
	items, err := needingRoom(c, zone, loc)
	if err != nil {
		return nil, err
	}
	found := []object{}
	for _, item := range items {
		found = append(found, meetingRef(item))
	}
	return object{"count": len(found), "days": lookAheadDays, "items": found[:min(len(found), 5)]}, nil
}

func nextTile(c *Ctx) (any, error) {
	zone, loc, err := dashboardZone(c)
	if err != nil {
		return nil, err
	}
	items, err := ownMeetings(c, zone, loc, maxRangeDays-1)
	if err != nil {
		return nil, err
	}
	out := []object{}
	for _, item := range items[:min(len(items), 3)] {
		out = append(out, meetingRef(item))
	}
	return object{"items": out}, nil
}

// ownSchedule is the caller as free/busy sees them.
func ownSchedule(c *Ctx, from, to int64) (schedulePerson, error) {
	people, _, err := scheduleOf(c, []object{{"email": c.user.Email}}, from, to)
	if err != nil {
		return schedulePerson{}, err
	}
	return people[0], nil
}

// focusLeft: the free stretches of an hour or more inside the working hours of [from, to). A
// tentative meeting takes its time; a focus block is focus time.
func (p schedulePerson) focusLeft(from, to int64) int64 {
	taken, total := unionOf(append(append([]interval{}, p.Busy...), p.Tentative...)), int64(0)
	for _, day := range p.workingIn(from, to) {
		for _, gap := range gapsOf(taken, day.from, day.to) {
			if gap.to-gap.from >= focusStretch {
				total += gap.to - gap.from
			}
		}
	}
	return total
}

func focusTile(c *Ctx) (any, error) {
	zone, loc, err := dashboardZone(c)
	if err != nil {
		return nil, err
	}
	_, _, to, err := thisWeek(c, zone, loc)
	if err != nil {
		return nil, err
	}
	now := c.now().Unix()
	p, err := ownSchedule(c, now, to)
	if err != nil {
		return nil, err
	}
	return object{"minutes": p.focusLeft(now, to) / 60}, nil
}

// firstGap is the first free stretch of `length` inside the working hours, on a quarter.
func (p schedulePerson) firstGap(from, to, length int64) *interval {
	taken := unionOf(append(append(append([]interval{}, p.Busy...), p.Tentative...), p.Focus...))
	for _, day := range p.workingIn(from, to) {
		for _, gap := range gapsOf(taken, day.from, day.to) {
			start := (gap.from + candidateStep - 1) / candidateStep * candidateStep
			if gap.to-start >= length {
				return &interval{start, start + length}
			}
		}
	}
	return nil
}

func nextFreeTile(c *Ctx) (any, error) {
	now := c.now().Unix()
	to := now + lookAheadDays*86400
	p, err := ownSchedule(c, now, to)
	if err != nil {
		return nil, err
	}
	free := p.firstGap(now, to, freeBlock)
	if free == nil {
		return object{"free": nil, "days": lookAheadDays}, nil
	}
	return object{"free": object{"startMs": free.from * 1000, "endMs": free.to * 1000}, "days": lookAheadDays}, nil
}

// meetingUnions are the meetings of each address as joined stretches: what overlaps counts once,
// and all-day events, focus blocks and days away are not meetings.
func meetingUnions(c *Ctx, emails []string, from, to int64) (map[string][]interval, error) {
	blocks, err := busyOf(c.tx, emails, from, to)
	if err != nil {
		return nil, err
	}
	lists := map[string][]interval{}
	for _, b := range blocks {
		if !b.AllDay && b.EventType != "focus" && b.EventType != "outOfOffice" {
			lists[b.Principal] = append(lists[b.Principal], interval{b.StartUTC, b.EndUTC})
		}
	}
	for email, list := range lists {
		lists[email] = unionOf(list)
	}
	return lists, nil
}

func secondsInside(union []interval, from, to int64) int64 {
	total := int64(0)
	for _, iv := range union {
		total += max(0, min(iv.to, to)-max(iv.from, from))
	}
	return total
}

func hoursByWeekTile(c *Ctx) (any, error) {
	zone, loc, err := dashboardZone(c)
	if err != nil {
		return nil, err
	}
	day, _, _, err := thisWeek(c, zone, loc)
	if err != nil {
		return nil, err
	}
	start := day - weeksBack*7
	at := func(week int) int64 { return wallInstant(loc, start+week*7, 0) }
	unions, err := meetingUnions(c, []string{c.user.Email}, at(0), at(dashboardWeeks))
	if err != nil {
		return nil, err
	}
	items := []object{}
	for week := 0; week < dashboardWeeks; week++ {
		items = append(items, object{"date": isoOfDay(start + week*7), "minutes": secondsInside(unions[c.user.Email], at(week), at(week+1)) / 60})
	}
	return object{"items": items, "thisWeek": isoOfDay(day)}, nil
}

// teamHoursTile: the meeting time this week of the people whose manager the caller is, most first.
func teamHoursTile(c *Ctx) (any, error) {
	zone, loc, err := dashboardZone(c)
	if err != nil {
		return nil, err
	}
	_, from, to, err := thisWeek(c, zone, loc)
	if err != nil {
		return nil, err
	}
	rows, err := c.tx.Query("SELECT email,name FROM work_employees WHERE manager_email=? AND active=1 AND has_calendar=1 ORDER BY name LIMIT ?", c.user.Email, maxReports)
	if err != nil {
		return nil, err
	}
	names, emails := map[string]string{}, []string{}
	for rows.Next() {
		var email, name string
		if err = rows.Scan(&email, &name); err != nil {
			rows.Close()
			return nil, err
		}
		names[email], emails = name, append(emails, email)
	}
	rows.Close()
	unions, err := meetingUnions(c, emails, from, to)
	if err != nil {
		return nil, err
	}
	items, over := []object{}, 0
	for _, email := range emails {
		minutes := secondsInside(unions[email], from, to) / 60
		if minutes > fullWeek {
			over++
		}
		items = append(items, object{"email": email, "name": names[email], "minutes": minutes})
	}
	sort.SliceStable(items, func(i, j int) bool { return items[i]["minutes"].(int64) > items[j]["minutes"].(int64) })
	return object{"items": items, "over": over, "limitMinutes": fullWeek}, nil
}

func roomsNowTile(c *Ctx) (any, error) {
	rooms, err := loadRooms(c.tx, "", 0, nil)
	if err != nil {
		return nil, err
	}
	now := c.now().Unix()
	blocks, err := roomBlocks(c.tx, rooms, now, now+1, "", "")
	return object{"inUse": len(blocks), "rooms": len(rooms)}, err
}

// requestsTile: the waiting room requests that still have a date ahead, and the oldest one's age.
func requestsTile(c *Ctx) (any, error) {
	now := c.now()
	var count int
	var oldest string
	err := c.tx.QueryRow(`SELECT COUNT(*),COALESCE(MIN(json_extract(e.record,'$.created')),'') FROM event_attendees a JOIN events e ON e.calendar_id=a.calendar_id AND e.id=a.event_id
WHERE a.is_resource=1 AND a.response='needsAction' AND e.status<>'cancelled'
 AND EXISTS (SELECT 1 FROM occurrences o WHERE o.calendar_id=a.calendar_id AND o.event_id=a.event_id AND o.busy=1 AND o.end_utc>?)`, now.Unix()).Scan(&count, &oldest)
	if err != nil {
		return nil, err
	}
	age, loc := 0, location(accountZone(c))
	if created, err := time.Parse(time.RFC3339, oldest); err == nil {
		age = workingDaysBetween(created.In(loc), now.In(loc))
	}
	return object{"count": count, "oldestDays": age, "late": age > lateAfter}, nil
}

// overCapacityTile counts today's bookings with more people than the room has seats.
func overCapacityTile(c *Ctx) (any, error) {
	zone, loc, err := dashboardZone(c)
	if err != nil {
		return nil, err
	}
	day := localToday(c, zone)
	var count int
	err = c.tx.QueryRow(`SELECT COUNT(*) FROM occurrences o JOIN event_attendees a ON a.calendar_id=o.calendar_id AND a.event_id=o.event_id JOIN resources r ON r.id=a.email
WHERE o.busy=1 AND o.start_utc<? AND o.start_utc>=? AND a.is_resource=1 AND a.response='accepted'
 AND NOT EXISTS (SELECT 1 FROM occurrence_responses d WHERE d.calendar_id=o.calendar_id AND d.event_id=o.event_id AND d.original_start_utc=o.start_utc AND d.email=a.email AND d.response='declined')
 AND (SELECT COUNT(*) FROM event_attendees p WHERE p.calendar_id=o.calendar_id AND p.event_id=o.event_id AND p.is_resource=0 AND p.response<>'declined')>r.capacity`,
		wallInstant(loc, day+1, 0), wallInstant(loc, day, 0)).Scan(&count)
	return object{"count": count}, err
}

// siteDay is when the rooms of a site can be booked on one of its own days: nothing on a weekend
// or a public holiday there.
func siteDay(s siteRow, week map[string][][2]int, loc *time.Location, day int) []interval {
	return schedulePerson{Loc: loc, Country: s.Country, Hours: week}.workingIn(wallInstant(loc, day, 0), wallInstant(loc, day+1, 0))
}

// sitesTodayTile: booked and bookable room minutes of each site on its own today.
func sitesTodayTile(c *Ctx) (any, error) {
	sites, err := readSites(c.tx)
	if err != nil {
		return nil, err
	}
	week, err := c.companyWeek()
	if err != nil {
		return nil, err
	}
	items := []object{}
	for _, s := range sites {
		loc := location(s.Zone)
		day, _ := localDay(loc, c.now().Unix())
		rooms, err := loadRooms(c.tx, s.ID, 0, nil)
		if err != nil {
			return nil, err
		}
		blocks, err := roomBlocks(c.tx, rooms, wallInstant(loc, day, 0), wallInstant(loc, day+1, 0), "", "")
		if err != nil {
			return nil, err
		}
		booked, bookable := int64(0), int64(0)
		for _, open := range siteDay(s, week, loc, day) {
			bookable += int64(len(rooms)) * (open.to - open.from)
			for _, r := range rooms {
				taken := []interval{}
				for _, b := range blocks[r.ID] {
					taken = append(taken, b.inZone(loc))
				}
				booked += secondsInside(unionOf(taken), open.from, open.to)
			}
		}
		items = append(items, object{"id": s.ID, "name": s.Name, "date": isoOfDay(day), "rooms": len(rooms), "bookedMinutes": booked / 60, "bookableMinutes": bookable / 60})
	}
	return object{"items": items}, nil
}
