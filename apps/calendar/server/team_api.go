package main

// E4: GET api/team-day, the day of a team side by side, eight people at a time. It stands on the
// parts of api/freebusy; a block of a meeting the caller may read is the whole occurrence, masked
// by the same rule as everywhere (viewBookings), so the page can open it, and move it when the
// caller is a writer of its calendar.

import (
	"strconv"
	"strings"
)

func init() {
	baseRoutes = append(baseRoutes, route{kindRead, "GET", "/api/team-day", "calendar.read", teamDayRoute})
}

const teamPage = 8 // the most columns a day is readable with

// teamOf is the caller's own team as a group, or nothing when they have none.
func teamOf(c *Ctx) string {
	team := ""
	_ = c.tx.QueryRow("SELECT team FROM work_employees WHERE email=? AND active=1", c.user.Email).Scan(&team)
	return team
}

// nearest are the people around somebody without a team: who reports to them, their manager, and
// who has the same manager; those who use the calendar themselves come first.
func nearest(c *Ctx) ([]guestInput, error) {
	rows, err := c.tx.Query(`SELECT e.email FROM work_employees e, (SELECT email,manager_email AS boss FROM work_employees WHERE email=?) me
WHERE e.active=1 AND e.has_calendar=1 AND e.email<>me.email AND (e.manager_email=me.email OR (me.boss<>'' AND (e.email=me.boss OR e.manager_email=me.boss)))
ORDER BY NOT EXISTS(SELECT 1 FROM users u WHERE u.email=e.email),e.manager_email<>me.email,e.name,e.email LIMIT ?`, c.user.Email, guestLimit-1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	near := []guestInput{}
	for rows.Next() {
		var g guestInput
		if err = rows.Scan(&g.Email); err != nil {
			return nil, err
		}
		near = append(near, g)
	}
	return near, rows.Err()
}

func teamDayRoute(c *Ctx) (any, error) {
	query, fields := c.r.URL.Query(), map[string]string{}
	day, known := dayOfISO(query.Get("date"))
	if !known {
		fields["date"] = c.say("dateRequired")
	}
	zone := first(query.Get("zone"), accountZone(c), "UTC")
	loc, known := loadZone(zone)
	if !known {
		fields["zone"] = c.say("unknownZone")
	}
	page := 1
	if text := query.Get("page"); text != "" {
		n, err := strconv.Atoi(text)
		if err != nil || n < 1 {
			fields["page"] = c.say("fieldInvalid")
		}
		page = n
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	team, asked := teamOf(c), guestParam(c, "people", false)
	own := len(asked) == 0
	if own {
		asked = []guestInput{{Email: c.user.Email}}
		if team != "" {
			asked = append(asked, guestInput{Group: "team:" + team})
		} else {
			near, err := nearest(c)
			if err != nil {
				return nil, err
			}
			asked = append(asked, near...)
		}
	}
	guests, problems, err := expandGuests(c, asked, "")
	if err != nil {
		return nil, err
	}
	if len(problems) > 0 {
		p := newProblem(422, "validation", c.say("validation"))
		for _, text := range problems {
			p.Fields["people"] = text
		}
		return nil, p
	}
	total := len(guests)
	page = min(page, max(1, (total+teamPage-1)/teamPage))
	at := (page - 1) * teamPage
	guests = guests[at:min(total, at+teamPage)]
	from, to := wallInstant(loc, day, 0), wallInstant(loc, day+1, 0)
	people, blocks, err := scheduleOf(c, guests, from, to)
	if err != nil {
		return nil, err
	}
	items := []object{}
	for _, p := range people {
		busy, err := teamBlocks(c, p, blocks[p.Email], from, to)
		if err != nil {
			return nil, err
		}
		item := object{"id": p.Email, "name": p.Name, "me": p.Self, "hasCalendar": p.HasCalendar, "zone": p.Zone, "busy": busy, "working": []object{}, "holiday": false}
		if p.HasCalendar {
			working := []object{}
			for _, iv := range p.workingIn(from, to) {
				working = append(working, object{"startMs": iv.from * 1000, "endMs": iv.to * 1000})
			}
			item["working"], item["holiday"] = working, p.onHoliday((from+to)/2)
		}
		items = append(items, item)
	}
	return object{"date": isoOfDay(day), "team": team, "own": own, "items": items, "total": total, "page": page, "pageSize": teamPage}, nil
}

// teamBlocks are the taken hours of one person that day, each with its occurrence when the caller
// may read it.
func teamBlocks(c *Ctx, p schedulePerson, all []busyBlock, from, to int64) ([]object, error) {
	out := []object{}
	for _, b := range all {
		iv := b.inZone(p.Loc)
		if iv.from >= to || iv.to <= from {
			continue
		}
		block := object{"startMs": iv.from * 1000, "endMs": iv.to * 1000, "allDay": b.AllDay, "kind": blockKind(b)}
		ev, err := eventByID(c.tx, b.CalendarID, b.EventID)
		if err != nil {
			return nil, err
		}
		if ev != nil {
			seen, err := viewBookings(c, []boardBooking{{calendarID: b.CalendarID, eventID: b.EventID, start: b.StartUTC, end: b.EndUTC, allDay: b.AllDay, record: ev}})
			if err != nil {
				return nil, err
			}
			// Nothing of a masked meeting leaves the server, not even its id.
			if masked := str(seen[0]["masked"]); masked != maskBusy && masked != maskPrivate {
				block["occurrence"] = seen[0]
			}
		}
		out = append(out, block)
	}
	return out, nil
}

// oneColleague: with overlay=1 api/freebusy gives a month (six weeks of the grid) for one person,
// where a guest list gets two weeks.
func oneColleague(c *Ctx) bool {
	people := commaParam(c, "people")
	return c.r.URL.Query().Get("overlay") == "1" && len(people) == 1 && !strings.Contains(people[0], ":") && len(commaParam(c, "rooms")) == 0
}
