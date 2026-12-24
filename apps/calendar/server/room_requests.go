package main

// N12: requests for a room under the policy "approval". GET api/room-requests lists what waits,
// oldest first; POST api/room-requests/<cal>/<id>/decide approves, declines with a reason, or
// approves in another room. Approving runs R2 again and declines what overlaps.

import (
	"database/sql"
	"strconv"
	"strings"
	"time"
)

func init() {
	baseRoutes = append(baseRoutes,
		route{kindRead, "GET", "/api/room-requests", "room.decide", roomRequestsRoute},
		route{kindWrite, "POST", "/api/room-requests/{cal}/{id}/decide", "room.decide", decideRoomRoute})
}

const lateAfter = 2 // working days a request may wait before its age is a warning

// workingDaysBetween counts Monday to Friday after the day of `from`, up to the day of `to`.
func workingDaysBetween(from, to time.Time) int {
	n := 0
	for day := from.AddDate(0, 0, 1); !day.After(to) && n < 1000; day = day.AddDate(0, 0, 1) {
		if day.Weekday() != time.Saturday && day.Weekday() != time.Sunday {
			n++
		}
	}
	return n
}

type requestRow struct {
	calendarID, eventID, room, roomName, siteID, site, organizer, organizerName, created, rrule, visibility, title string
	capacity, people, dates                                                                                        int
	start, end                                                                                                     int64
	allDay                                                                                                         bool
}

func roomRequestsRoute(c *Ctx) (any, error) {
	now := strconv.FormatInt(c.now().Unix(), 10)
	l := &listSpec{
		columns: `i.calendar_id,i.event_id,i.email,r.name,r.site_id,s.name,r.capacity,e.organizer,
COALESCE((SELECT name FROM work_employees WHERE email=e.organizer),json_extract(e.record,'$.organizer.displayName'),e.organizer),
COALESCE(json_extract(e.record,'$.created'),''),e.rrule,e.visibility,e.summary,e.all_day,
(SELECT COUNT(*) FROM event_attendees p WHERE p.calendar_id=i.calendar_id AND p.event_id=i.event_id AND p.is_resource=0 AND p.response<>'declined'),
(SELECT COUNT(*) FROM occurrences o WHERE o.calendar_id=i.calendar_id AND o.event_id=i.event_id AND o.end_utc>` + now + `),
i.next_start,(SELECT o.end_utc FROM occurrences o WHERE o.calendar_id=i.calendar_id AND o.event_id=i.event_id AND o.start_utc=i.next_start)`,
		from: `(SELECT a.calendar_id,a.event_id,a.email,a.response,
(SELECT MIN(o.start_utc) FROM occurrences o WHERE o.calendar_id=a.calendar_id AND o.event_id=a.event_id AND o.busy=1 AND o.end_utc>` + now + `) AS next_start
FROM event_attendees a WHERE a.is_resource=1 AND a.response='needsAction') i
JOIN events e ON e.calendar_id=i.calendar_id AND e.id=i.event_id JOIN resources r ON r.id=i.email JOIN sites s ON s.id=r.site_id`,
		sorts:         map[string]string{"created": "json_extract(e.record,'$.created')", "start": "i.next_start", "room": "r.name"},
		defaultSort:   "created",
		pk:            "i.calendar_id||'/'||i.event_id||'/'||i.email",
		searchColumns: []string{"e.summary", "r.name", "e.organizer"},
		filters:       map[string]filterSpec{"site": {column: "r.site_id"}, "room": {column: "i.email"}},
	}
	l.and("i.next_start IS NOT NULL AND e.status<>'cancelled'")
	var found []requestRow
	page, err := c.paged(l, func(rows *sql.Rows) (any, error) {
		var r requestRow
		err := rows.Scan(&r.calendarID, &r.eventID, &r.room, &r.roomName, &r.siteID, &r.site, &r.capacity, &r.organizer, &r.organizerName,
			&r.created, &r.rrule, &r.visibility, &r.title, &r.allDay, &r.people, &r.dates, &r.start, &r.end)
		found = append(found, r)
		return nil, err
	})
	if err != nil {
		return nil, err
	}
	loc := location(accountZone(c))
	page.Items = []any{}
	for _, r := range found {
		if r.visibility == "private" {
			r.title = c.say("private")
		}
		created, _ := time.Parse(time.RFC3339, r.created)
		age := 0
		if !created.IsZero() {
			age = workingDaysBetween(created.In(loc), c.now().In(loc))
		}
		starts, _, err := roomClashes(c.tx, r.room, r.calendarID, r.eventID)
		if err != nil {
			return nil, err
		}
		page.Items = append(page.Items, object{"calendarId": r.calendarID, "eventId": r.eventID, "roomId": r.room, "room": r.roomName,
			"siteId": r.siteID, "site": r.site, "capacity": r.capacity, "people": r.people, "organizer": r.organizer, "organizerName": r.organizerName,
			"title": r.title, "startMs": r.start * 1000, "endMs": r.end * 1000, "allDay": r.allDay, "dates": r.dates, "recurring": r.rrule != "",
			"createdMs": max(0, created.UnixMilli()), "ageDays": age, "late": age > lateAfter, "clashes": len(starts)})
	}
	return page, nil
}

// setRoom writes a room's answer (and, for a move, the room itself) into the record.
func setRoom(ev object, room, response, comment string, to *roomRow) {
	people := []object{}
	for _, p := range objects(ev["attendees"]) {
		q := copyObject(p)
		if q["resource"] == true && str(q["email"]) == room {
			if to != nil {
				q["email"], q["displayName"] = to.ID, to.Name
			}
			q["responseStatus"] = response
			delete(q, "comment")
			if comment != "" {
				q["comment"] = comment
			}
		}
		people = append(people, q)
	}
	ev["attendees"] = people
}

func decideRoomRoute(c *Ctx) (any, error) {
	var in struct {
		Decision string `json:"decision"`
		Room     string `json:"room"`
		RoomID   string `json:"roomId"`
		Reason   string `json:"reason"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in.Reason = strings.TrimSpace(in.Reason)
	fields := map[string]string{}
	if !oneOf(in.Decision, []string{"accept", "decline", "move"}) {
		fields["decision"] = c.say("fieldInvalid")
	}
	if in.Decision == "decline" && in.Reason == "" {
		fields["reason"] = c.say("reasonRequired")
	}
	if len([]rune(in.Reason)) > commentLimit {
		fields["reason"] = c.say("fieldTooLong", commentLimit)
	}
	if in.Decision == "move" && in.RoomID == "" {
		fields["roomId"] = c.say("fieldRequired")
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	missing := newProblem(404, "notFound", c.say("notFound"))
	cal, err := calendarByID(c.tx, c.params["cal"])
	if err != nil {
		return nil, err
	}
	if cal == nil {
		return nil, missing
	}
	ev, err := eventByID(c.tx, cal.ID, c.params["id"])
	if err != nil {
		return nil, err
	}
	if ev == nil || str(ev["status"]) == "cancelled" {
		return nil, missing
	}
	var asked object
	for _, room := range existingRooms(ev) {
		if in.Room == "" && (asked == nil || str(asked["responseStatus"]) != "needsAction") || in.Room == str(room["email"]) {
			asked = room
		}
	}
	if asked == nil {
		return nil, missing
	}
	if str(asked["responseStatus"]) != "needsAction" {
		return nil, newProblem(409, "requestDecided", c.say("requestDecided"))
	}
	room := str(asked["email"])
	name := first(str(asked["displayName"]), room)
	var to *roomRow
	response, code := "accepted", "room.accepted"
	switch in.Decision {
	case "decline":
		response, code = "declined", "room.declined"
	case "move":
		if to, err = roomByID(c.tx, in.RoomID); err != nil {
			return nil, err
		}
		if to == nil || to.ID == room {
			return nil, fieldProblem(c, map[string]string{"roomId": c.say("roomUnknown")})
		}
		for _, other := range existingRooms(ev) {
			if str(other["email"]) == to.ID {
				return nil, fieldProblem(c, map[string]string{"roomId": c.say("roomUnknown")})
			}
		}
	}
	setRoom(ev, room, response, in.Reason, to)
	if err = putEvent(c.tx, cal, ev); err != nil {
		return nil, err // R2: 409 roomBusy with the clashing dates and the free rooms
	}
	if to != nil {
		room, name = to.ID, to.Name
	}
	if err = roomDecided(c, cal, ev, code, room, name, in.Reason); err != nil {
		return nil, err
	}
	declined := 0
	if response == "accepted" {
		if declined, err = declineOverlapping(c, cal.ID, str(ev["id"]), room, name); err != nil {
			return nil, err
		}
	}
	return object{"calendarId": cal.ID, "eventId": str(ev["id"]), "roomId": room, "room": name, "response": response, "declined": declined}, nil
}

// roomDecided writes the audit row and tells the organiser.
func roomDecided(c *Ctx, cal *calendar, ev object, code, room, name, reason string) error {
	col := columnsOf(cal, ev)
	id := str(ev["id"])
	if err := c.audit(code, "event", id, col.summary+": "+name, object{"calendarId": cal.ID, "roomId": room, "reason": reason}); err != nil {
		return err
	}
	to := col.organizer
	if !personalCalendar(to) {
		to = str(obj(ev["creator"])["email"])
	}
	if to == "" || strings.EqualFold(to, c.user.Email) {
		return nil
	}
	return notifyCode(c, to, code, id, col.start, object{"title": col.summary, "calendarId": cal.ID, "by": c.user.Name, "room": name, "reason": reason})
}

// declineOverlapping declines the other waiting requests for the room that overlap the event just
// approved: a single meeting as a whole, a series only on the dates that clash.
func declineOverlapping(c *Ctx, calID, eventID, room, name string) (int, error) {
	rows, err := c.tx.Query(`SELECT DISTINCT o2.calendar_id,o2.event_id,o2.start_utc FROM occurrences o1
JOIN occurrences o2 ON o2.start_utc<o1.end_utc AND o2.end_utc>o1.start_utc AND o2.start_utc>o1.start_utc-2764800
JOIN event_attendees a ON a.calendar_id=o2.calendar_id AND a.event_id=o2.event_id
WHERE o1.calendar_id=? AND o1.event_id=? AND o1.busy=1 AND o2.busy=1 AND a.email=? AND a.is_resource=1 AND a.response='needsAction'
 AND NOT (o2.calendar_id=o1.calendar_id AND o2.event_id=o1.event_id)
 AND NOT EXISTS (SELECT 1 FROM occurrence_responses r WHERE r.calendar_id=o1.calendar_id AND r.event_id=o1.event_id
   AND r.original_start_utc=o1.start_utc AND r.email=a.email AND r.response='declined')
ORDER BY o2.calendar_id,o2.event_id,o2.start_utc`, calID, eventID, room)
	if err != nil {
		return 0, err
	}
	type other struct {
		cal, event string
		starts     []int64
	}
	var others []other
	for rows.Next() {
		var o other
		var start int64
		if err = rows.Scan(&o.cal, &o.event, &start); err != nil {
			rows.Close()
			return 0, err
		}
		if n := len(others); n > 0 && others[n-1].cal == o.cal && others[n-1].event == o.event {
			others[n-1].starts = append(others[n-1].starts, start)
			continue
		}
		o.starts = []int64{start}
		others = append(others, o)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return 0, err
	}
	reason := c.say("roomGivenAway")
	for _, o := range others {
		cal, err := calendarByID(c.tx, o.cal)
		if err != nil {
			return 0, err
		}
		ev, err := eventByID(c.tx, o.cal, o.event)
		if err != nil {
			return 0, err
		}
		if cal == nil || ev == nil {
			continue
		}
		if columnsOf(cal, ev).rrule == "" {
			setRoom(ev, room, "declined", reason, nil)
			err = putEvent(c.tx, cal, ev)
		} else {
			for _, start := range o.starts {
				if err == nil {
					_, err = c.tx.Exec("INSERT OR REPLACE INTO occurrence_responses(calendar_id,event_id,original_start_utc,email,response,comment) VALUES(?,?,?,?,'declined',?)", o.cal, o.event, start, room, reason)
				}
			}
		}
		if err != nil {
			return 0, err
		}
		if err = roomDecided(c, cal, ev, "room.declined", room, name, reason); err != nil {
			return 0, err
		}
	}
	return len(others), nil
}
