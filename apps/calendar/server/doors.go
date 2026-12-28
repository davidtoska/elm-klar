package main

// E3: the display at the door of a room. GET api/rooms/<id>/display is what it shows, POST
// api/rooms/<id>/checkin says that the people of a booking came, POST api/rooms/<id>/book-now takes
// a free room for half an hour. A single booking nobody checked in to gives its room back ten
// minutes after its start: the room declines that date with the comment "noShow", so every reader
// of rooms sees it free, and the organiser is told. The release belongs to the simulated company
// (ticker.go), because nobody checks in where no display hangs.

import (
	"database/sql"
	"encoding/json"
	"hash/fnv"
	"slices"
	"time"
)

const (
	checkInBefore = 5 * 60  // seconds before the start from which one may check in
	checkInAfter  = 10 * 60 // and after it; then the room is free again
	walkUpMinutes = 30
	noShow        = "noShow" // the comment of a room's answer for a date on which nobody came
	noShowPercent = 6
)

func init() {
	baseRoutes = append(baseRoutes,
		route{kindRead, "GET", "/api/rooms/{id}/display", "room.read", roomDisplayRoute},
		route{kindWrite, "POST", "/api/rooms/{id}/checkin", "room.decide", checkInRoute},
		route{kindWrite, "POST", "/api/rooms/{id}/book-now", "room.decide", bookNowRoute})
}

// occurrenceMark is what happened at the door on one date of an event.
type occurrenceMark struct{ start, checkedIn, released int64 }

// rewriteOccurrences is writeOccurrences for a table that may hold marks: a date that is still a
// date of the event keeps its check-in and its release.
func rewriteOccurrences(tx *sql.Tx, cal *calendar, id string, ev object) error {
	st, err := txStmt(tx, "SELECT start_utc,checked_in_utc,released FROM occurrences WHERE calendar_id=? AND event_id=? AND (checked_in_utc>0 OR released>0)")
	if err != nil {
		return err
	}
	rows, err := st.Query(cal.ID, id)
	if err != nil {
		return err
	}
	var marks []occurrenceMark
	for rows.Next() {
		var m occurrenceMark
		if err = rows.Scan(&m.start, &m.checkedIn, &m.released); err != nil {
			rows.Close()
			return err
		}
		marks = append(marks, m)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	if err = writeOccurrences(tx, cal, id, ev); err != nil {
		return err
	}
	for _, m := range marks {
		if _, err = tx.Exec("UPDATE occurrences SET checked_in_utc=?,released=? WHERE calendar_id=? AND event_id=? AND start_utc=?", m.checkedIn, m.released, cal.ID, id, m.start); err != nil {
			return err
		}
	}
	return nil
}

// doorRoom is the room of the address and the clock on its wall.
func doorRoom(c *Ctx) (*roomRow, string, error) {
	room, err := roomByID(c.tx, c.params["id"])
	if err != nil {
		return nil, "", err
	}
	if room == nil {
		return nil, "", newProblem(404, "notFound", c.say("roomUnknown"))
	}
	var zone string
	err = c.tx.QueryRow("SELECT zone FROM sites WHERE id=?", room.SiteID).Scan(&zone)
	return room, zone, err
}

// acceptedBookings are the bookings the room said yes to inside [from, to).
func acceptedBookings(c *Ctx, room string, from, to int64) ([]boardBooking, error) {
	all, err := bookingsIn(c.tx, []string{room}, from, to)
	return slices.DeleteFunc(all, func(b boardBooking) bool { return b.response != "accepted" }), err
}

// roomDisplayRoute: the room, the moment by the server's clock, and what is left of today's bookings.
// The title of a private meeting is never on a door, whoever signed the display in.
func roomDisplayRoute(c *Ctx) (any, error) {
	room, zone, err := doorRoom(c)
	if err != nil {
		return nil, err
	}
	loc, now := location(zone), c.now().Unix()
	day, _ := localDay(loc, now)
	bookings, err := acceptedBookings(c, room.ID, now, wallInstant(loc, day+1, 0))
	if err != nil {
		return nil, err
	}
	seen, err := viewBookings(c, bookings)
	if err != nil {
		return nil, err
	}
	items := []object{}
	for i, b := range bookings {
		title := str(seen[i]["title"])
		if oneOf(str(b.record["visibility"]), []string{"private", "confidential"}) || seen[i]["masked"] != maskNone {
			title = ""
		}
		clock := func(at int64) string {
			_, second := localDay(loc, at)
			return minuteText(second / 60)
		}
		var checkedIn int64
		if err = c.tx.QueryRow("SELECT checked_in_utc FROM occurrences WHERE calendar_id=? AND event_id=? AND start_utc=?", b.calendarID, b.eventID, b.start).Scan(&checkedIn); err != nil {
			return nil, err
		}
		items = append(items, object{"eventId": b.eventID, "startMs": b.start * 1000, "endMs": b.end * 1000, "from": clock(b.start), "to": clock(b.end), "title": title, "checkedIn": checkedIn > 0})
	}
	return object{"room": room.view(), "zone": zone, "nowMs": now * 1000, "bookings": items}, nil
}

// checkInRoute: the people of the booking that starts at `startMs` are here, from five minutes before
// its start to ten minutes after it. A second press changes nothing.
func checkInRoute(c *Ctx) (any, error) {
	var in struct {
		StartMs int64 `json:"startMs"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if in.StartMs <= 0 {
		return nil, fieldProblem(c, map[string]string{"startMs": c.say("fieldRequired")})
	}
	room, _, err := doorRoom(c)
	if err != nil {
		return nil, err
	}
	start, now := in.StartMs/1000, c.now().Unix()
	bookings, err := acceptedBookings(c, room.ID, start, start+1)
	if err != nil {
		return nil, err
	}
	for _, b := range bookings {
		if b.start != start {
			continue
		}
		var before int64
		if err = c.tx.QueryRow("SELECT checked_in_utc FROM occurrences WHERE calendar_id=? AND event_id=? AND start_utc=?", b.calendarID, b.eventID, start).Scan(&before); err != nil {
			return nil, err
		}
		if before == 0 {
			if now < start-checkInBefore || now > start+checkInAfter {
				return nil, newProblem(409, "checkInClosed", c.say("checkInClosed"))
			}
			before = now
			if err = arrive(c, b.calendarID, b.eventID, start, room); err != nil {
				return nil, err
			}
		} else {
			c.unchanged()
		}
		return object{"eventId": b.eventID, "startMs": start * 1000, "checkedInMs": before * 1000}, nil
	}
	return nil, newProblem(404, "notFound", c.say("notFound"))
}

// arrive marks one date of an event as one somebody came to.
func arrive(c *Ctx, calID, eventID string, start int64, room *roomRow) error {
	if _, err := c.tx.Exec("UPDATE occurrences SET checked_in_utc=? WHERE calendar_id=? AND event_id=? AND start_utc=?", c.now().Unix(), calID, eventID, start); err != nil {
		return err
	}
	return c.audit("room.checkIn", "event", eventID, "Checked in: "+room.Name, object{"calendarId": calID, "roomId": room.ID, "startMs": start * 1000})
}

// bookNowRoute takes the room for the next half hour in the calendar of who signed the display in,
// through the route a person books with. Whoever stands at the door has checked in.
func bookNowRoute(c *Ctx) (any, error) {
	room, zone, err := doorRoom(c)
	if err != nil {
		return nil, err
	}
	from := c.now().Truncate(time.Minute)
	to := from.Add(walkUpMinutes * time.Minute)
	taken, err := acceptedBookings(c, room.ID, from.Unix(), to.Unix())
	if err != nil {
		return nil, err
	}
	if len(taken) > 0 {
		return nil, newProblem(409, "roomNotFree", c.say("roomNotFree", walkUpMinutes))
	}
	const wall = "2006-01-02T15:04"
	loc, asked := location(zone), *c
	if asked.body, err = json.Marshal(object{"title": c.say("walkUpTitle"), "start": from.In(loc).Format(wall), "end": to.In(loc).Format(wall), "zone": zone, "rooms": []string{room.ID}}); err != nil {
		return nil, err
	}
	made, err := createEventRoute(&asked)
	if err != nil {
		return nil, err
	}
	id := str(obj(made.(object)["event"])["id"])
	cal, err := calendarByID(c.tx, c.user.Email)
	if err != nil {
		return nil, err
	}
	ev, err := eventByID(c.tx, c.user.Email, id)
	if err != nil {
		return nil, err
	}
	setRoom(ev, room.ID, "accepted", "", nil) // who may decide has decided
	if err = putEvent(c.tx, cal, ev); err != nil {
		return nil, err
	}
	if _, err = declineOverlapping(c, cal.ID, id, room.ID, room.Name); err != nil {
		return nil, err
	}
	if err = arrive(c, cal.ID, id, from.Unix(), room); err != nil {
		return nil, err
	}
	c.status = 201
	return object{"eventId": id, "startMs": from.UnixMilli(), "endMs": to.UnixMilli()}, nil
}

// watchDoors is one look at the doors of the simulated company: colleagues check in to their single
// bookings (all but six in a hundred; the people of the demo do it themselves), and a booking nobody
// came to loses its room ten minutes after its start. What started long before the server is left
// alone, as are the meetings of the demo script. It answers how many rooms were given back.
func (a *application) watchDoors(now time.Time) (int, error) {
	tx, err := a.store.db.Begin()
	if err != nil {
		return 0, err
	}
	defer tx.Rollback()
	c := &Ctx{a: a, tx: tx, user: &principal{Email: systemActor, Name: "System", Role: rAdmin}, lang: "en", key: newID()}
	at := now.Unix()
	args := append(personaArgs(), at, at-2*checkInAfter, at, now.UnixMilli()-restMillis)
	rows, err := tx.Query(`SELECT o.calendar_id,o.event_id,o.start_utc,a.email,e.organizer IN (`+personaMarks+`)
FROM occurrences o JOIN events e ON e.calendar_id=o.calendar_id AND e.id=o.event_id
JOIN event_attendees a ON a.calendar_id=o.calendar_id AND a.event_id=o.event_id AND a.is_resource=1 AND a.response='accepted'
WHERE o.start_utc<=? AND o.start_utc>? AND o.end_utc>? AND o.busy=1 AND o.all_day=0 AND o.checked_in_utc=0 AND o.released=0 AND e.rrule='' AND e.series_id=''
 AND `+untouchedRows+` ORDER BY o.start_utc,o.event_id,a.email`, args...)
	if err != nil {
		return 0, err
	}
	type visit struct {
		cal, event, room string
		start            int64
		persona          bool
	}
	var visits []visit
	for rows.Next() {
		var v visit
		if err = rows.Scan(&v.cal, &v.event, &v.start, &v.room, &v.persona); err != nil {
			rows.Close()
			return 0, err
		}
		visits = append(visits, v)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return 0, err
	}
	released := 0
	for _, v := range visits {
		room, err := anyRoomByID(tx, v.room)
		if err != nil || room == nil {
			return 0, err
		}
		switch {
		case !v.persona && !staysAway(v.event):
			err = arrive(c, v.cal, v.event, v.start, room)
		case at >= v.start+checkInAfter:
			released++
			err = releaseRoom(c, v.cal, v.event, v.start, room)
		}
		if err != nil {
			return 0, err
		}
	}
	return released, tx.Commit()
}

// staysAway says of a few meetings, always the same ones, that nobody comes.
func staysAway(eventID string) bool {
	h := fnv.New32a()
	_, _ = h.Write([]byte(eventID))
	return h.Sum32()%100 < noShowPercent
}

// releaseRoom gives the room back for one date and tells the organiser.
func releaseRoom(c *Ctx, calID, eventID string, start int64, room *roomRow) error {
	if err := markReleased(c.tx, calID, eventID, start, room.ID); err != nil {
		return err
	}
	cal, err := calendarByID(c.tx, calID)
	if err != nil {
		return err
	}
	ev, err := eventByID(c.tx, calID, eventID)
	if err != nil || cal == nil || ev == nil {
		return err
	}
	return roomDecided(c, cal, ev, "room.released", room.ID, room.Name, "")
}

func markReleased(tx *sql.Tx, calID, eventID string, start int64, room string) error {
	if _, err := tx.Exec("INSERT OR REPLACE INTO occurrence_responses(calendar_id,event_id,original_start_utc,email,response,comment) VALUES(?,?,?,?,'declined',?)", calID, eventID, start, room, noShow); err != nil {
		return err
	}
	_, err := tx.Exec("UPDATE occurrences SET released=1 WHERE calendar_id=? AND event_id=? AND start_utc=?", calID, eventID, start)
	return err
}

// arrivals is the seed of the doors (gate checkin-v1): one in seventeen of the single bookings of the
// past had nobody come, and the others were checked in to.
func (m *meetingSeeder) arrivals(seedSpec) error {
	const past = `FROM occurrences o JOIN events e ON e.calendar_id=o.calendar_id AND e.id=o.event_id
JOIN event_attendees a ON a.calendar_id=o.calendar_id AND a.event_id=o.event_id AND a.is_resource=1 AND a.response='accepted'
WHERE o.end_utc<=? AND o.busy=1 AND o.all_day=0 AND e.rrule='' AND e.series_id='' AND json_extract(e.record,'$.extendedProperties.private.seedTag') IS NULL`
	rows, err := m.tx.Query("SELECT o.calendar_id,o.event_id,o.start_utc,a.email "+past+" ORDER BY o.start_utc,o.event_id,a.email", m.now.Unix())
	if err != nil {
		return err
	}
	type visit struct {
		cal, event, room string
		start            int64
	}
	var visits []visit
	for rows.Next() {
		var v visit
		if err = rows.Scan(&v.cal, &v.event, &v.start, &v.room); err != nil {
			rows.Close()
			return err
		}
		visits = append(visits, v)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	for i, v := range visits {
		if i%17 == 8 {
			err = markReleased(m.tx, v.cal, v.event, v.start, v.room)
		} else {
			_, err = txExec(m.tx, "UPDATE occurrences SET checked_in_utc=start_utc WHERE calendar_id=? AND event_id=? AND start_utc=?", v.cal, v.event, v.start)
		}
		if err != nil {
			return err
		}
	}
	return nil
}
