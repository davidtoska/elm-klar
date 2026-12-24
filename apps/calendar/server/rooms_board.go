package main

// N12: the rooms board. GET api/rooms/board gives one day of up to twelve rooms of a site as
// they are booked or asked for. A booking the caller may not read is "Busy".

import (
	"database/sql"
	"strconv"
)

func init() {
	baseRoutes = append(baseRoutes, route{kindRead, "GET", "/api/rooms/board", "room.read", roomsBoardRoute})
}

const boardRooms = 12

// boardBooking is one occurrence in one room.
type boardBooking struct {
	calendarID, eventID, room, response string
	start, end                          int64
	allDay                              bool
	record                              object
}

// bookingsIn are the accepted bookings and the waiting requests of the rooms inside [from, to).
func bookingsIn(tx *sql.Tx, rooms []string, from, to int64) ([]boardBooking, error) {
	if len(rooms) == 0 {
		return nil, nil
	}
	args := []any{to, from}
	for _, id := range rooms {
		args = append(args, id)
	}
	rows, err := tx.Query(`SELECT o.calendar_id,o.event_id,a.email,a.response,o.start_utc,o.end_utc,o.all_day,e.record
FROM event_attendees a JOIN occurrences o ON o.calendar_id=a.calendar_id AND o.event_id=a.event_id
JOIN events e ON e.calendar_id=o.calendar_id AND e.id=o.event_id
WHERE a.is_resource=1 AND a.response IN ('accepted','needsAction') AND o.busy=1 AND o.start_utc<? AND o.end_utc>?
 AND a.email IN (`+placeholders(len(rooms))+`)
 AND NOT EXISTS (SELECT 1 FROM occurrence_responses r WHERE r.calendar_id=o.calendar_id AND r.event_id=o.event_id
   AND r.original_start_utc=o.start_utc AND r.email=a.email AND r.response='declined')
ORDER BY o.start_utc,a.email,o.event_id`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []boardBooking
	for rows.Next() {
		var b boardBooking
		var raw string
		if err = rows.Scan(&b.calendarID, &b.eventID, &b.room, &b.response, &b.start, &b.end, &b.allDay, &raw); err != nil {
			return nil, err
		}
		if b.record, err = decodeObject(raw); err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	return out, rows.Err()
}

// viewBookings are the bookings as the caller may see them: the occurrence shape with the room.
func viewBookings(c *Ctx, bookings []boardBooking) ([]object, error) {
	cals := map[string]*calendar{}
	items := []object{}
	for _, b := range bookings {
		cal := cals[b.calendarID]
		if cal == nil {
			var err error
			if cal, err = calendarByID(c.tx, b.calendarID); err != nil {
				return nil, err
			}
			cals[b.calendarID] = cal
		}
		role := roleOf(cal, &user{Email: c.user.Email})
		mine := myAttendee(b.record, c.user.Email)
		if mine != nil && roleRank[role] < roleRank["writer"] {
			role = "attendee"
		}
		if roleRank[role] < 1 && role != "attendee" {
			role = "freeBusyReader"
		}
		response := ""
		if mine != nil {
			response = first(str(mine["responseStatus"]), "needsAction")
		}
		item := viewOccurrence(cal, b.record, occurrenceFacts{calendarID: b.calendarID, eventID: b.eventID, startUTC: b.start, endUTC: b.end,
			allDay: b.allDay, invited: mine != nil, ownResponse: response}, role, func(key string) string { return c.say(key) })
		item["roomId"], item["roomResponse"] = b.room, b.response
		items = append(items, item)
	}
	return items, nil
}

// roomsBoardRoute: the rooms of a site (the caller's own without `site`), of one floor or all,
// with minSeats and features, twelve at a time, and the day `date` in `zone` for those rooms only.
func roomsBoardRoute(c *Ctx) (any, error) {
	q := c.r.URL.Query()
	zone := first(q.Get("zone"), accountZone(c))
	loc, known := loadZone(zone)
	fields := map[string]string{}
	if !known {
		fields["zone"] = c.say("fieldInvalid")
		loc = location("UTC")
	}
	day, ok := dayOfISO(q.Get("date"))
	if q.Get("date") == "" {
		day, _ = localDay(loc, c.now().Unix())
		ok = true
	}
	if !ok {
		fields["date"] = c.say("dateRequired")
	}
	number := func(name string, fallback, least int) int {
		text := q.Get(name)
		if text == "" {
			return fallback
		}
		n, err := strconv.Atoi(text)
		if err != nil || n < least {
			fields[name] = c.say("fieldInvalid")
		}
		return n
	}
	seats, page := number("minSeats", 0, 0), number("page", 1, 1)
	floor := number("floor", -1000, -999)
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	sites, err := readSites(c.tx)
	if err != nil {
		return nil, err
	}
	site := q.Get("site")
	if site == "" {
		_ = c.tx.QueryRow("SELECT site_id FROM work_employees WHERE email=?", c.user.Email).Scan(&site)
		if site == "" && len(sites) > 0 {
			site = sites[0].ID
		}
	}
	_, _, features := roomFilters(c)
	all, err := loadRooms(c.tx, site, 0, nil)
	if err != nil {
		return nil, err
	}
	found, err := loadRooms(c.tx, site, seats, features)
	if err != nil {
		return nil, err
	}
	floors, seen := []int{}, map[int]bool{}
	for _, r := range all {
		if !seen[r.Floor] {
			seen[r.Floor] = true
			floors = append(floors, r.Floor)
		}
	}
	rooms := []roomRow{}
	for _, r := range found {
		if floor == -1000 || r.Floor == floor {
			rooms = append(rooms, r)
		}
	}
	if id := q.Get("room"); id != "" { // the day of one room, whatever its site
		one, err := roomByID(c.tx, id)
		if err != nil {
			return nil, err
		}
		if one == nil {
			return nil, newProblem(404, "notFound", c.say("roomUnknown"))
		}
		site, rooms, page = one.SiteID, []roomRow{*one}, 1
	}
	total := len(rooms)
	rooms = rooms[min(total, (page-1)*boardRooms):min(total, page*boardRooms)]
	ids, views := []string{}, []object{}
	for _, r := range rooms {
		ids, views = append(ids, r.ID), append(views, r.view())
	}
	bookings, err := bookingsIn(c.tx, ids, wallInstant(loc, day, 0), wallInstant(loc, day+1, 0))
	if err != nil {
		return nil, err
	}
	items, err := viewBookings(c, bookings)
	if err != nil {
		return nil, err
	}
	siteViews := []object{} // the choices of the site filter
	for _, s := range sites {
		siteViews = append(siteViews, object{"id": s.ID, "name": s.Name})
	}
	return object{"date": isoOfDay(day), "zone": zone, "site": site, "sites": siteViews, "floors": floors, "rooms": views, "items": items,
		"total": total, "page": page, "pageSize": boardRooms}, nil
}
