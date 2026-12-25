package main

// GET api/events/<cal>/<id>[?at=<startMs>] (N8c): one event as the page of one occurrence
// needs it: the occurrence through viewOccurrence (so a private event is masked here too),
// the attendees with the time at their own place and their reply, the tally, the rooms and
// the trail. Nothing but the masked occurrence leaves for a viewer who may not read more.

import (
	"database/sql"
	"encoding/json"
	"sort"
	"strconv"
	"strings"
	"time"
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/events/{cal}/{id}", "calendar.read", eventDetailRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

// trailLimit is the most audit rows one detail answer carries.
const trailLimit = 100

var replyOrder = map[string]int{"accepted": 0, "tentative": 1, "declined": 2, "needsAction": 3}

// pickOccurrence finds the occurrence the page shows: the one at `at` (milliseconds), else the
// next one that has not ended, else the last one. A single event without rows (an unsupported
// rule keeps one) falls back to the columns of the event.
func pickOccurrence(c *Ctx, cal *calendar, id string, ev object) (start, end int64, allDay bool, err error) {
	query := c.r.URL.Query()
	var allDayInt int
	if raw := query.Get("at"); raw != "" {
		ms, perr := strconv.ParseInt(raw, 10, 64)
		if perr != nil {
			p := newProblem(422, "validation", c.say("validation"))
			p.Fields["at"] = c.say("fieldInvalid")
			return 0, 0, false, p
		}
		err = c.tx.QueryRow("SELECT start_utc,end_utc,all_day FROM occurrences WHERE calendar_id=? AND event_id=? AND start_utc=?", cal.ID, id, ms/1000).
			Scan(&start, &end, &allDayInt)
		if err == sql.ErrNoRows {
			return 0, 0, false, newProblem(404, "notFound", c.say("notFound"))
		}
		return start, end, allDayInt == 1, err
	}
	err = c.tx.QueryRow("SELECT start_utc,end_utc,all_day FROM occurrences WHERE calendar_id=? AND event_id=? AND end_utc>=? ORDER BY start_utc LIMIT 1", cal.ID, id, c.now().Unix()).
		Scan(&start, &end, &allDayInt)
	if err == sql.ErrNoRows {
		err = c.tx.QueryRow("SELECT start_utc,end_utc,all_day FROM occurrences WHERE calendar_id=? AND event_id=? ORDER BY start_utc DESC LIMIT 1", cal.ID, id).
			Scan(&start, &end, &allDayInt)
	}
	if err == sql.ErrNoRows {
		col := columnsOf(cal, ev)
		return col.start, col.end, col.allDay, nil
	}
	return start, end, allDayInt == 1, err
}

// wallTimesIn is an occurrence on the wall clock of a zone: the two times of day and how many
// days that date lies from the date in the event's own zone.
func wallTimesIn(zone string, startUTC, endUTC int64, eventDay int) object {
	loc := location(zone)
	day, _ := localDay(loc, startUTC)
	return object{"zone": zone, "start": time.Unix(startUTC, 0).In(loc).Format("15:04"),
		"end": time.Unix(endUTC, 0).In(loc).Format("15:04"), "dayShift": day - eventDay}
}

type guestRow struct {
	object
	group int
	name  string
}

func eventDetailRoute(c *Ctx) (any, error) {
	calID, id := c.params["cal"], c.params["id"]
	if calID == "primary" {
		calID = c.user.Email
	}
	missing := newProblem(404, "notFound", c.say("notFound"))
	cals, err := readCalendars(c.tx, c.user.Email, calID)
	if err != nil {
		return nil, err
	}
	cal := cals[calID]
	if cal == nil {
		return nil, missing
	}
	ev, err := eventByID(c.tx, calID, id)
	if err != nil {
		return nil, err
	}
	if ev == nil {
		return nil, missing
	}
	me := &user{Email: c.user.Email}
	role := roleOf(cal, me)
	var own string
	err = c.tx.QueryRow("SELECT response FROM event_attendees WHERE calendar_id=? AND event_id=? AND email=?", calID, id, me.Email).Scan(&own)
	attends := err == nil
	if err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	invited := false
	if roleRank[role] < roleRank["writer"] && attends && !cal.External && calID != me.Email {
		role, invited = "attendee", true
	}
	if roleRank[role] < 1 && !invited {
		return nil, missing
	}
	start, end, allDay, err := pickOccurrence(c, cal, id, ev)
	if err != nil {
		return nil, err
	}
	var reply string
	err = c.tx.QueryRow("SELECT response FROM occurrence_responses WHERE calendar_id=? AND event_id=? AND original_start_utc=? AND email=?", calID, id, start, me.Email).Scan(&reply)
	if err == sql.ErrNoRows {
		reply, err = own, nil
	}
	if err != nil {
		return nil, err
	}
	item := viewOccurrence(cal, ev, occurrenceFacts{calendarID: calID, eventID: id, startUTC: start, endUTC: end,
		allDay: allDay, invited: invited, ownResponse: reply}, role, func(key string) string { return c.say(key) })
	if err = nameOrganisers(c.tx, []object{item}, cals); err != nil {
		return nil, err
	}
	item["calendar"] = cal.Summary
	answer := object{"occurrence": item, "description": "", "recurrence": []string{}, "seriesStart": "", "visibility": "default",
		"version": 0, "canReply": false, "comment": "", "tally": object{"accepted": 0, "tentative": 0, "declined": 0, "needsAction": 0}, "attendees": []object{}, "rooms": []object{}, "trail": []object{}}
	if item["masked"] != maskNone {
		return answer, nil
	}
	col := columnsOf(cal, ev)
	answer["description"] = str(ev["description"])
	answer["visibility"] = col.visibility
	answer["version"] = col.version
	answer["recurrence"] = stringsOf(ev["recurrence"])
	if !allDay {
		answer["when"] = wallTimesIn(col.zone, start, end, zoneDayOf(col.zone, start))
		answer["seriesStart"] = time.Unix(col.start, 0).In(location(col.zone)).Format("2006-01-02")
		// the occurrence as the editor's wall clock in the event's zone (N10: Edit of one date)
		answer["wallStart"] = time.Unix(start, 0).In(location(col.zone)).Format("2006-01-02T15:04")
		answer["wallEnd"] = time.Unix(end, 0).In(location(col.zone)).Format("2006-01-02T15:04")
	} else {
		answer["seriesStart"] = isoOfDay(int(col.start / 86400))
	}
	if parent := str(ev["recurringEventId"]); parent != "" {
		if err = fillSeries(c, answer, cal, parent, role); err != nil {
			return nil, err
		}
	}
	if mine := myAttendee(ev, me.Email); mine != nil && !cal.External && !organizes(ev, me.Email) {
		answer["canReply"] = col.status != "cancelled" && c.user.can("calendar.write")
		answer["comment"] = str(mine["comment"])
		var note string
		if err = c.tx.QueryRow("SELECT comment FROM occurrence_responses WHERE calendar_id=? AND event_id=? AND original_start_utc=? AND email=?", calID, id, start, me.Email).Scan(&note); err == nil {
			answer["comment"] = note
		} else if err != sql.ErrNoRows {
			return nil, err
		}
	}
	if err = fillAttendees(c, answer, calID, id, start, end, allDay, col, ev); err != nil {
		return nil, err
	}
	trail, err := trailOf(c, calID, id)
	if err != nil {
		return nil, err
	}
	answer["trail"] = trail
	return answer, nil
}

// fillSeries writes the rule of the series a changed date belongs to, for a viewer who may read the
// series itself: the changed date carries no rule of its own.
func fillSeries(c *Ctx, answer object, cal *calendar, parent, role string) error {
	series, err := eventByID(c.tx, cal.ID, parent)
	if err != nil || series == nil {
		return err
	}
	col := columnsOf(cal, series)
	if maskLevelOf(role, col.visibility) != maskNone || role == "attendee" && myAttendee(series, c.user.Email) == nil {
		return nil
	}
	start := time.Unix(col.start, 0).In(location(col.zone)).Format("2006-01-02")
	if col.allDay {
		start = isoOfDay(int(col.start / 86400))
	}
	answer["series"] = object{"recurrence": stringsOf(series["recurrence"]), "start": start}
	return nil
}

func zoneDayOf(zone string, unix int64) int {
	day, _ := localDay(location(zone), unix)
	return day
}

// fillAttendees writes the people, the rooms and the tally of one occurrence into the answer:
// the reply of an occurrence (a person's own row for that start) wins over the series reply.
func fillAttendees(c *Ctx, answer object, calID, id string, start, end int64, allDay bool, col eventColumns, ev object) error {
	names := map[string]string{}
	for _, p := range objects(ev["attendees"]) {
		names[str(p["email"])] = str(p["displayName"])
	}
	rows, err := c.tx.Query(`SELECT a.email,a.is_resource,a.is_organizer,a.optional,a.external,COALESCE(r.response,a.response),COALESCE(r.comment,a.comment),
 COALESCE(e.name,json_extract(u.record,'$.name'),''),COALESCE(NULLIF(e.zone,''),NULLIF(s.zone,''),''),COALESCE(e.title,''),COALESCE(rs.name,''),COALESCE(rs.capacity,0)
FROM event_attendees a
LEFT JOIN occurrence_responses r ON r.calendar_id=a.calendar_id AND r.event_id=a.event_id AND r.original_start_utc=? AND r.email=a.email
LEFT JOIN work_employees e ON e.email=a.email
LEFT JOIN sites s ON s.id=e.site_id
LEFT JOIN users u ON u.email=a.email
LEFT JOIN resources rs ON rs.id=a.email
WHERE a.calendar_id=? AND a.event_id=?`, start, calID, id)
	if err != nil {
		return err
	}
	defer rows.Close()
	tally := object{"accepted": 0, "tentative": 0, "declined": 0, "needsAction": 0}
	var guests []guestRow
	var rooms []object
	eventDay := zoneDayOf(col.zone, start)
	for rows.Next() {
		var email, response, comment, name, zone, title, roomName string
		var resource, organizer, optional, external, capacity int
		if err = rows.Scan(&email, &resource, &organizer, &optional, &external, &response, &comment, &name, &zone, &title, &roomName, &capacity); err != nil {
			return err
		}
		if resource == 1 {
			rooms = append(rooms, object{"id": email, "name": first(roomName, names[email], email), "capacity": capacity, "response": response, "comment": comment})
			continue
		}
		if n, ok := tally[response].(int); ok {
			tally[response] = n + 1
		}
		guest := object{"email": email, "name": first(name, names[email]), "title": title, "response": response, "comment": comment,
			"organizer": organizer == 1, "optional": optional == 1, "external": external == 1, "zone": zone}
		if zone != "" && !allDay {
			guest["local"] = wallTimesIn(zone, start, end, eventDay)
		}
		guests = append(guests, guestRow{object: guest, group: replyOrder[response], name: first(name, names[email], email)})
	}
	if err = rows.Err(); err != nil {
		return err
	}
	sort.SliceStable(guests, func(i, j int) bool {
		a, b := guests[i], guests[j]
		if a.group != b.group {
			return a.group < b.group
		}
		if ao, bo := a.object["organizer"] == true, b.object["organizer"] == true; ao != bo {
			return ao
		}
		if a.name != b.name {
			return a.name < b.name
		}
		return str(a.object["email"]) < str(b.object["email"])
	})
	list := make([]object, 0, len(guests))
	for _, g := range guests {
		list = append(list, g.object)
	}
	sort.SliceStable(rooms, func(i, j int) bool { return str(rooms[i]["name"]) < str(rooms[j]["name"]) })
	answer["attendees"], answer["rooms"], answer["tally"] = list, append([]object{}, rooms...), tally
	return nil
}

// trailOf is the audit rows of one event, newest first. The seed and the new writes name the
// event by its id, a legacy write may name it with its calendar.
func trailOf(c *Ctx, calID, id string) ([]object, error) {
	rows, err := c.tx.Query(`SELECT id,at,user_name,action,summary,detail FROM audit_log WHERE entity='event' AND entity_id IN (?,?) ORDER BY at DESC,id DESC LIMIT ?`,
		id, calID+"/"+id, trailLimit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	trail := []object{}
	for rows.Next() {
		var rowID, at int64
		var actor, action, summary, detail string
		if err = rows.Scan(&rowID, &at, &actor, &action, &summary, &detail); err != nil {
			return nil, err
		}
		room, reason := "", ""
		if strings.HasPrefix(action, "room.") {
			// roomDecided writes "<title>: <room>"; a title may hold a colon, a room's name is last.
			room = summary[strings.LastIndex(summary, ": ")+1:]
			var decided struct{ Reason string }
			_ = json.Unmarshal([]byte(detail), &decided)
			reason = decided.Reason
		}
		trail = append(trail, object{"id": rowID, "atMs": at, "actor": actorOf(actor, detail), "action": action, "summary": summary, "changes": changesOf(detail),
			"room": strings.TrimSpace(room), "reason": reason})
	}
	return trail, rows.Err()
}

func diffText(v any) string {
	switch x := v.(type) {
	case nil:
		return ""
	case string:
		return x
	}
	raw, _ := json.Marshal(v)
	return string(raw)
}
