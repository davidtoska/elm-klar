package main

// N14a: GET api/freebusy (who is taken, and why, without titles the caller may not read) and
// GET api/suggestions (times when everybody can). Both stand on busyOf and schedule.go.

import (
	"cmp"
	"encoding/json"
	"math"
	"sort"
	"strconv"
	"strings"
	"time"
)

func init() {
	baseRoutes = append(baseRoutes,
		route{kindRead, "GET", "/api/freebusy", "calendar.read", freeBusyRoute},
		route{kindRead, "GET", "/api/suggestions", "calendar.read", suggestionsRoute})
}

const (
	maxPrincipals = 20
	maxRange      = 14*86400 + 3600 // 14 days, one of them with 25 hours
)

func commaParam(c *Ctx, name string) []string {
	out := []string{}
	for _, part := range strings.Split(c.r.URL.Query().Get(name), ",") {
		if part = strings.TrimSpace(part); part != "" {
			out = append(out, part)
		}
	}
	return out
}

// guestParam reads addresses and groups ("team:Platform") as the guest field sends them.
func guestParam(c *Ctx, name string, optional bool) []guestInput {
	out := []guestInput{}
	for _, text := range commaParam(c, name) {
		g := guestInput{Email: text, Optional: optional}
		if strings.HasPrefix(text, "team:") || strings.HasPrefix(text, "department:") {
			g = guestInput{Group: text, Optional: optional}
		}
		out = append(out, g)
	}
	return out
}

// readRange reads from, to and zone; a problem lands in fields.
func readRange(c *Ctx, fields map[string]string) (from, to int64, zone string, loc *time.Location) {
	zone = first(c.r.URL.Query().Get("zone"), accountZone(c), "UTC")
	loc, known := loadZone(zone)
	if !known {
		fields["zone"] = c.say("fieldInvalid")
		return 0, 0, zone, time.UTC
	}
	from, ok1 := msParam(c, "from")
	to, ok2 := msParam(c, "to")
	switch {
	case !ok1:
		fields["from"] = c.say("dateRequired")
	case !ok2:
		fields["to"] = c.say("dateRequired")
	case to <= from:
		fields["to"] = c.say("rangeOrder")
	case to-from > maxRange && !oneColleague(c):
		fields["to"] = c.say("rangeTooLarge", 14)
	case to-from > 3*maxRange:
		fields["to"] = c.say("rangeTooLarge", 42)
	}
	return from, to, zone, loc
}

// loadPerson reads what the company knows of an address: name, zone, hours, site.
func loadPerson(c *Ctx, email string) (schedulePerson, error) {
	p := schedulePerson{Email: email, Name: email, Self: strings.EqualFold(email, c.user.Email)}
	hours := "{}"
	rows, err := c.tx.Query(`SELECT e.name,e.zone,e.working_hours,e.has_calendar,COALESCE(s.name,''),COALESCE(s.country,''),COALESCE(s.zone,'')
FROM work_employees e LEFT JOIN sites s ON s.id=e.site_id WHERE e.email=? AND e.active=1`, email)
	if err != nil {
		return p, err
	}
	siteZone := ""
	for rows.Next() {
		if err = rows.Scan(&p.Name, &p.Zone, &hours, &p.HasCalendar, &p.Site, &p.Country, &siteZone); err != nil {
			rows.Close()
			return p, err
		}
	}
	rows.Close()
	var raw string
	if c.tx.QueryRow("SELECT record FROM users WHERE email=?", email).Scan(&raw) == nil {
		var account user
		if json.Unmarshal([]byte(raw), &account) == nil {
			p.HasCalendar = true
			p.Zone = first(p.Zone, account.TimeZone)
			if p.Name == email {
				p.Name = first(account.Name, email)
			}
		}
	}
	p.Zone = first(p.Zone, siteZone, "UTC")
	p.Loc = location(p.Zone)
	_ = json.Unmarshal([]byte(hours), &p.Hours)
	if len(p.Hours) == 0 {
		if p.Hours, err = c.companyWeek(); err != nil {
			return p, err
		}
	}
	return p, nil
}

func blockKind(b busyBlock) string {
	switch {
	case b.EventType == "outOfOffice" || b.EventType == "focus":
		return b.EventType
	case b.Response == "tentative":
		return "tentative"
	}
	return "busy"
}

// inZone: an all-day block is a date, not a moment; it covers the day where the person is.
func (b busyBlock) inZone(loc *time.Location) interval {
	if !b.AllDay {
		return interval{b.StartUTC, b.EndUTC}
	}
	return interval{wallInstant(loc, int(b.StartUTC/86400), 0), wallInstant(loc, int(b.EndUTC/86400), 0)}
}

// excludedEvent is the event being edited ("calendar/event"): it does not make its own guests busy.
func excludedEvent(c *Ctx) (string, string) {
	text := c.r.URL.Query().Get("exclude")
	at := strings.LastIndex(text, "/")
	if at < 0 {
		return "", ""
	}
	return text[:at], text[at+1:]
}

// scheduleOf loads people with their blocks inside [from, to).
func scheduleOf(c *Ctx, guests []object, from, to int64) ([]schedulePerson, map[string][]busyBlock, error) {
	people, ids := []schedulePerson{}, []string{}
	for _, g := range guests {
		p, err := loadPerson(c, str(g["email"]))
		if err != nil {
			return nil, nil, err
		}
		p.Optional = g["optional"] == true
		people, ids = append(people, p), append(ids, p.Email)
	}
	blocks, err := busyOf(c.tx, ids, from-86400, to+86400)
	if err != nil {
		return nil, nil, err
	}
	skipCal, skipEvent := excludedEvent(c)
	byPerson := map[string][]busyBlock{}
	for _, b := range blocks {
		if skipEvent == "" || b.CalendarID != skipCal || b.EventID != skipEvent {
			byPerson[b.Principal] = append(byPerson[b.Principal], b)
		}
	}
	for i := range people {
		p := &people[i]
		for _, b := range byPerson[p.Email] {
			iv := b.inZone(p.Loc)
			switch blockKind(b) {
			case "tentative":
				p.Tentative = append(p.Tentative, iv)
			case "focus":
				p.Focus = append(p.Focus, iv)
			default:
				p.Busy = append(p.Busy, iv)
			}
		}
		p.Busy, p.Tentative, p.Focus = unionOf(p.Busy), unionOf(p.Tentative), unionOf(p.Focus)
	}
	return people, byPerson, nil
}

// statusAt is one word for a person and one time, as the guest list of the editor shows it. An
// all-day time asks only for whole days that are taken, on the person's own dates.
func statusAt(p schedulePerson, blocks []busyBlock, from, to int64, allDay bool, viewer *time.Location) string {
	if !p.HasCalendar {
		return "noCalendar"
	}
	if allDay {
		first, _ := localDay(viewer, from)
		last, _ := localDay(viewer, to-1)
		from, to = wallInstant(p.Loc, first, 0), wallInstant(p.Loc, last+1, 0)
	}
	kinds := map[string]bool{}
	for _, b := range blocks {
		if iv := b.inZone(p.Loc); iv.from < to && iv.to > from && (!allDay || b.AllDay) {
			kinds[blockKind(b)] = true
		}
	}
	switch {
	case kinds["outOfOffice"]:
		return "outOfOffice"
	case kinds["busy"]:
		return "busy"
	case kinds["focus"]:
		return "focus"
	case p.onHoliday(from):
		return "holiday"
	case !allDay && !p.works(from, to):
		return "outsideHours"
	case kinds["tentative"]:
		return "tentative"
	}
	return "free"
}

// titlesOf: the titles of the blocks the caller may read, by "calendar/event".
func titlesOf(c *Ctx, blocks []busyBlock) (map[string]string, error) {
	titles, roles, cals := map[string]string{}, map[string]string{}, map[string]*calendar{}
	for _, b := range blocks {
		key := b.CalendarID + "/" + b.EventID
		if _, done := titles[key]; done {
			continue
		}
		cal := cals[b.CalendarID]
		if cal == nil {
			var err error
			if cal, err = calendarByID(c.tx, b.CalendarID); err != nil {
				return nil, err
			}
			cals[b.CalendarID], roles[b.CalendarID] = cal, roleOf(cal, &user{Email: c.user.Email})
		}
		titles[key] = ""
		var raw string
		if err := c.tx.QueryRow(`SELECT e.record FROM events e WHERE e.calendar_id=? AND e.id=? AND (? OR EXISTS
 (SELECT 1 FROM event_attendees a WHERE a.calendar_id=e.calendar_id AND a.event_id=e.id AND a.email=?))`,
			b.CalendarID, b.EventID, roleRank[roles[b.CalendarID]] >= 1, c.user.Email).Scan(&raw); err != nil {
			continue // not readable: no title
		}
		record, err := decodeObject(raw)
		if err != nil {
			return nil, err
		}
		seen, err := viewBookings(c, []boardBooking{{calendarID: b.CalendarID, eventID: b.EventID, start: b.StartUTC, end: b.EndUTC, allDay: b.AllDay, record: record}})
		if err != nil {
			return nil, err
		}
		if seen[0]["masked"] != "busy" {
			titles[key] = str(seen[0]["title"])
		}
	}
	return titles, nil
}

func clock(loc *time.Location, at int64) string { return time.Unix(at, 0).In(loc).Format("15:04") }

// freeBusyRoute: people (addresses and groups) and rooms, at most 20 together. A longer guest
// list is cut and says so with `total`: the editor shows the first ones.
func freeBusyRoute(c *Ctx) (any, error) {
	fields := map[string]string{}
	from, to, zone, loc := readRange(c, fields)
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	guests, fields, err := expandGuests(c, guestParam(c, "people", false), "")
	if err != nil {
		return nil, err
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	roomIDs := commaParam(c, "rooms")
	total := len(guests) + len(roomIDs)
	guests = guests[:min(len(guests), maxPrincipals)]
	roomIDs = roomIDs[:min(len(roomIDs), maxPrincipals-len(guests))]
	people, blocks, err := scheduleOf(c, guests, from, to)
	if err != nil {
		return nil, err
	}
	allDay := c.r.URL.Query().Get("allDay") == "1"
	items := []object{}
	free, known := 0, 0
	view := func(list []busyBlock, zone *time.Location) ([]object, error) {
		inside := []busyBlock{}
		for _, b := range list {
			if iv := b.inZone(zone); iv.from < to && iv.to > from {
				inside = append(inside, b)
			}
		}
		titles, err := titlesOf(c, inside)
		if err != nil {
			return nil, err
		}
		out := []object{}
		for _, b := range inside {
			iv := b.inZone(zone)
			block := object{"startMs": iv.from * 1000, "endMs": iv.to * 1000, "allDay": b.AllDay, "kind": blockKind(b)}
			if title := titles[b.CalendarID+"/"+b.EventID]; title != "" {
				block["title"] = title
			}
			out = append(out, block)
		}
		return out, nil
	}
	for _, p := range people {
		busy, err := view(blocks[p.Email], p.Loc)
		if err != nil {
			return nil, err
		}
		status := statusAt(p, blocks[p.Email], from, to, allDay, loc)
		item := object{"id": p.Email, "kind": "person", "name": p.Name, "me": p.Self, "hasCalendar": p.HasCalendar, "status": status, "busy": busy}
		if p.HasCalendar {
			known++
			item["zone"], item["workingHours"] = p.Zone, p.week()
			item["localStart"], item["localEnd"] = clock(p.Loc, from), clock(p.Loc, to)
			working := []object{}
			for _, iv := range p.workingIn(from, to) {
				working = append(working, object{"startMs": iv.from * 1000, "endMs": iv.to * 1000})
			}
			item["working"], item["holiday"] = working, p.onHoliday((from+to)/2)
		}
		if status == "free" {
			free++
		}
		items = append(items, item)
	}
	for _, id := range roomIDs {
		room, err := roomByID(c.tx, id)
		if err != nil {
			return nil, err
		}
		if room == nil {
			return nil, fieldProblem(c, map[string]string{"rooms": c.say("roomUnknown")})
		}
		taken, err := busyOf(c.tx, []string{id}, from, to)
		if err != nil {
			return nil, err
		}
		busy, err := view(taken, loc)
		if err != nil {
			return nil, err
		}
		status := "free"
		if len(busy) > 0 {
			status = "busy"
		}
		items = append(items, object{"id": id, "kind": "room", "name": room.Name, "me": false, "hasCalendar": true, "status": status, "busy": busy, "capacity": room.Capacity, "features": room.view()["features"]})
	}
	return object{"zone": zone, "items": items, "total": total, "free": free, "withCalendar": known}, nil
}

// suggestRooms are the rooms a proposal of that length may use: at the caller's own site first, then
// where most of the guests work, and the smallest that fits first.
func suggestRooms(c *Ctx, people []schedulePerson, length, from, to int64) ([]scheduleRoom, error) {
	site, seats, features := roomFilters(c)
	rows, err := loadRooms(c.tx, site, max(seats, len(people)), features)
	if err != nil {
		return nil, err
	}
	department := ""
	_ = c.tx.QueryRow("SELECT department FROM work_employees WHERE email=?", c.user.Email).Scan(&department)
	allowed := []roomRow{}
	for _, r := range rows {
		mine := r.Policy != "restricted"
		for _, d := range strings.Split(r.Departments, ",") {
			mine = mine || (d != "" && strings.EqualFold(strings.TrimSpace(d), department))
		}
		if mine && (r.MaxMinutes == 0 || length <= int64(r.MaxMinutes)*60) {
			allowed = append(allowed, r)
		}
	}
	near := map[string]int{}
	for _, p := range people {
		near[p.Site]++
		if p.Self {
			near[p.Site] += len(people)
		}
	}
	sort.SliceStable(allowed, func(i, j int) bool {
		return cmp.Or(near[allowed[j].Site]-near[allowed[i].Site], allowed[i].Capacity-allowed[j].Capacity) < 0
	})
	skipCal, skipEvent := excludedEvent(c)
	blocks, err := roomBlocks(c.tx, allowed, from, to, skipCal, skipEvent)
	if err != nil {
		return nil, err
	}
	out := []scheduleRoom{}
	for _, r := range allowed {
		taken := []interval{}
		if r.MinNotice > 0 { // closed until the notice it asks for has passed
			taken = append(taken, interval{math.MinInt64 / 2, c.now().Unix() + int64(r.MinNotice)*60})
		}
		for _, b := range blocks[r.ID] {
			taken = append(taken, interval{b.StartUTC, b.EndUTC})
		}
		out = append(out, scheduleRoom{r, unionOf(taken)})
	}
	return out, nil
}

// suggestionsRoute: up to ten times when everybody required can meet. The caller is one of them.
func suggestionsRoute(c *Ctx) (any, error) {
	fields := map[string]string{}
	from, to, zone, loc := readRange(c, fields)
	minutes, err := strconv.Atoi(first(c.r.URL.Query().Get("minutes"), "30"))
	if err != nil || minutes < 5 || minutes > 480 {
		fields["minutes"] = c.say("fieldRange", 5, 480)
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	asked := append([]guestInput{{Email: c.user.Email}}, guestParam(c, "people", false)...)
	guests, fields, err := expandGuests(c, append(asked, guestParam(c, "optional", true)...), "")
	if err != nil {
		return nil, err
	}
	if len(guests) > maxPrincipals {
		fields["people"] = c.say("tooManyGuests", maxPrincipals)
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	from = max(from, c.now().Unix())
	people, _, err := scheduleOf(c, guests, from, to)
	if err != nil {
		return nil, err
	}
	in := suggestInput{People: people, From: from, To: to, Length: int64(minutes) * 60, Viewer: loc, NeedRoom: c.r.URL.Query().Get("room") == "1"}
	if in.NeedRoom {
		if in.Rooms, err = suggestRooms(c, people, in.Length, from, to); err != nil {
			return nil, err
		}
	}
	result := suggest(in)
	person := func(email string) object {
		for _, p := range people {
			if p.Email == email {
				return object{"id": p.Email, "name": p.Name}
			}
		}
		return nil
	}
	items, excluded, unknown := []object{}, []object{}, []object{}
	for _, s := range result.Items {
		cannot, rooms := []object{}, []object{}
		for _, email := range s.Cannot {
			cannot = append(cannot, person(email))
		}
		for _, id := range s.Rooms[:min(3, len(s.Rooms))] {
			for _, r := range in.Rooms {
				if r.Room.ID == id {
					rooms = append(rooms, r.Room.view())
				}
			}
		}
		items = append(items, object{"startMs": s.From * 1000, "endMs": s.To * 1000, "score": s.Score, "cannot": cannot, "overFocus": s.Focus, "rooms": rooms, "roomCount": len(s.Rooms)})
	}
	for _, d := range result.Excluded {
		excluded = append(excluded, object{"date": d.Date, "reason": "holiday", "holiday": d.Code, "site": d.Site})
	}
	for _, p := range people {
		if !p.HasCalendar {
			unknown = append(unknown, person(p.Email))
		}
	}
	answer := object{"zone": zone, "items": items, "perDay": result.PerDay, "excluded": excluded, "withoutCalendar": unknown, "blocker": nil}
	if result.Blocker != "" {
		who := person(result.Blocker)
		who["days"] = result.BlockedDays
		answer["blocker"] = who
	}
	return answer, nil
}
