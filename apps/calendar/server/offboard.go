package main

// N13b: rule R13, leaving the company. A held meeting is one the person organises for others (it has
// a guest or a room) and that has not ended; what somebody planned only for themselves stays in
// their calendar. The manager takes the meetings over, replies kept, or they are cancelled with a
// note; the person is deactivated and signed out in the same transaction, with one audit row.

import (
	"database/sql"
	"strings"
	"unicode/utf8"
)

type heldMeeting struct {
	cal, id      string
	series, room bool
}

type holdings struct {
	meetings      []heldMeeting
	series, rooms int
}

func heldBy(c *Ctx, email string) (holdings, error) {
	var h holdings
	rows, err := c.tx.Query(`WITH coming AS (
 SELECT DISTINCT e.calendar_id AS cal, COALESCE(NULLIF(e.series_id,''),e.id) AS id
 FROM events e JOIN occurrences o ON o.calendar_id=e.calendar_id AND o.event_id=e.id
 WHERE e.organizer=? AND e.status<>'cancelled' AND e.event_type='default' AND o.end_utc>?
  AND EXISTS(SELECT 1 FROM event_attendees a WHERE a.calendar_id=e.calendar_id AND a.event_id=e.id AND a.email<>e.organizer))
SELECT m.cal,m.id,e.rrule<>'',EXISTS(SELECT 1 FROM event_attendees a WHERE a.calendar_id=m.cal AND a.event_id=m.id AND a.is_resource=1)
FROM coming m JOIN events e ON e.calendar_id=m.cal AND e.id=m.id JOIN calendars k ON k.id=m.cal WHERE k.kind<>'external' ORDER BY e.start_utc,m.id`,
		email, c.now().Unix())
	if err != nil {
		return h, err
	}
	defer rows.Close()
	for rows.Next() {
		var m heldMeeting
		if err = rows.Scan(&m.cal, &m.id, &m.series, &m.room); err != nil {
			return h, err
		}
		h.meetings = append(h.meetings, m)
		h.series += boolInt(m.series)
		h.rooms += boolInt(m.room)
	}
	return h, rows.Err()
}

func (h holdings) counts() object {
	return object{"meetings": len(h.meetings), "series": h.series, "rooms": h.rooms}
}

// successorOf is the person's manager, when they are active and have a calendar to take over with.
func successorOf(c *Ctx, p *person) (*person, *calendar, error) {
	if p.Manager == "" {
		return nil, nil, nil
	}
	m, err := scanPerson(c.tx.QueryRow("SELECT "+personColumns+" FROM "+personTables+" WHERE e.email=? AND e.active=1", p.Manager))
	if err == sql.ErrNoRows {
		return nil, nil, nil
	}
	if err != nil {
		return nil, nil, err
	}
	cal, err := calendarByID(c.tx, m.Email)
	if err == sql.ErrNoRows {
		return nil, nil, nil
	}
	return &m, cal, err
}

func offboardPlanRoute(c *Ctx) (any, error) {
	p, err := personByEmail(c, c.params["email"])
	if err != nil {
		return nil, err
	}
	held, err := heldBy(c, p.Email)
	if err != nil {
		return nil, err
	}
	plan := held.counts()
	plan["person"], plan["manager"] = p.detail(c), nil
	successor, _, err := successorOf(c, p)
	if err != nil {
		return nil, err
	}
	if successor != nil {
		plan["manager"] = object{"email": successor.Email, "name": successor.Name}
	}
	return object{"item": plan}, nil
}

func offboardRoute(c *Ctx) (any, error) {
	var in struct {
		Meetings string `json:"meetings"`
		Note     string `json:"note"`
		Version  *int   `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	p, err := otherPerson(c)
	if err != nil {
		return nil, err
	}
	held, err := heldBy(c, p.Email)
	if err != nil {
		return nil, err
	}
	fields := map[string]string{}
	if !oneOf(in.Meetings, []string{"transfer", "cancel"}) && (in.Meetings != "" || len(held.meetings) > 0) {
		fields["meetings"] = c.say("fieldRequired")
	}
	c.note = strings.TrimSpace(in.Note)
	if utf8.RuneCountInString(c.note) > commentLimit {
		fields["note"] = c.say("fieldTooLong", commentLimit)
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	if err = personVersion(c, p, in.Version); err != nil {
		return nil, err
	}
	if !p.Active {
		return nil, newProblem(409, "alreadyInactive", c.say("alreadyInactive"))
	}
	if len(held.meetings) > 0 {
		if in.Meetings == "transfer" {
			err = transferMeetings(c, p, held)
		} else {
			err = cancelHeld(c, held)
		}
		if err != nil {
			return nil, err
		}
	}
	if err = setPerson(c, p, p.Role, p.Manager, false); err != nil {
		return nil, err
	}
	detail := held.counts()
	detail["how"], detail["note"], detail["manager"] = in.Meetings, c.note, p.Manager
	detail["changes"] = []object{{"field": "active", "from": true, "to": false}, {"field": "meetings", "from": len(held.meetings), "to": 0}}
	if err = c.audit("person.offboard", "person", p.Email, "Deactivated "+p.Name, detail); err != nil {
		return nil, err
	}
	if p, err = personByEmail(c, p.Email); err != nil {
		return nil, err
	}
	return object{"item": p.detail(c), "held": held.counts()}, nil
}

func cancelHeld(c *Ctx, held holdings) error {
	for _, m := range held.meetings {
		cal, err := calendarByID(c.tx, m.cal)
		if err != nil {
			return err
		}
		ev, err := eventByID(c.tx, m.cal, m.id)
		if err != nil {
			return err
		}
		if err = cancelRest(c, cal, ev); err != nil {
			return err
		}
	}
	return nil
}

// transferMeetings makes the manager the organiser. An event of a calendar the manager may not
// change (as the person's own calendar) moves to the manager's, a series with its moved dates.
func transferMeetings(c *Ctx, p *person, held holdings) error {
	manager, own, err := successorOf(c, p)
	if err != nil {
		return err
	}
	if manager == nil {
		return newProblem(409, "noManager", c.say("noManager"))
	}
	for _, m := range held.meetings {
		from, err := calendarByID(c.tx, m.cal)
		if err != nil {
			return err
		}
		to := own
		if roleRank[roleOf(from, &user{Email: manager.Email})] >= roleRank["writer"] {
			to = from
		}
		if err = transferEvent(c, from, to, m.id, p, manager); err != nil {
			return err
		}
	}
	return notifyCode(c, manager.Email, "meetings.received", "", 0, object{"title": p.Name, "by": c.user.Name, "count": len(held.meetings), "reason": c.note})
}

func transferEvent(c *Ctx, from, to *calendar, id string, p, manager *person) error {
	records, err := scanEvents(c.tx.Query("SELECT calendar_id,record FROM events WHERE calendar_id=? AND (id=? OR series_id=?) ORDER BY id<>?", from.ID, id, id, id))
	if err != nil {
		return err
	}
	if from.ID != to.ID {
		// The replies to single dates follow; the rows of the old calendar go before the new ones
		// come, or the event would clash with itself over its room.
		if _, err = c.tx.Exec("UPDATE OR REPLACE occurrence_responses SET calendar_id=? WHERE calendar_id=? AND event_id=?", to.ID, from.ID, id); err != nil {
			return err
		}
		for _, ev := range records {
			if err = deleteEvent(c.tx, from.ID, str(ev["id"])); err != nil {
				return err
			}
		}
		if _, err = c.tx.Exec("UPDATE bookings SET calendar_id=? WHERE calendar_id=? AND event_id=?", to.ID, from.ID, id); err != nil {
			return err
		}
		if _, err = c.tx.Exec("UPDATE notifications SET data=json_set(data,'$.calendarId',?) WHERE entity='event' AND entity_id=? AND json_extract(data,'$.calendarId')=?", to.ID, id, from.ID); err != nil {
			return err
		}
	}
	for i, old := range records {
		ev := copyObject(old)
		ev["organizer"] = object{"email": manager.Email, "displayName": manager.Name}
		people := []object{{"email": manager.Email, "displayName": manager.Name, "responseStatus": "accepted", "organizer": true}}
		for _, a := range objects(ev["attendees"]) {
			if email := str(a["email"]); !strings.EqualFold(email, manager.Email) && !strings.EqualFold(email, p.Email) {
				people = append(people, a)
			}
		}
		ev["attendees"] = people
		bump(c, ev)
		if err = putEvent(c.tx, to, ev); err != nil {
			return err
		}
		if i > 0 || str(ev["status"]) == "cancelled" {
			continue // the guests are told once
		}
		if err = notifyTransfer(c, to, ev, p, manager); err != nil {
			return err
		}
	}
	return nil
}

func notifyTransfer(c *Ctx, cal *calendar, ev object, p, manager *person) error {
	col := columnsOf(cal, ev)
	for _, a := range objects(ev["attendees"]) {
		email := str(a["email"])
		if a["resource"] == true || email == manager.Email {
			continue
		}
		if err := notifyCode(c, email, "event.transferred", str(ev["id"]), col.start,
			object{"title": col.summary, "calendarId": cal.ID, "by": manager.Name, "from": p.Name, "reason": c.note}); err != nil {
			return err
		}
	}
	return nil
}
