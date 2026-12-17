package main

// N11a: rule R2 (a room is never busy twice) as a putEvent hook, so every writer meets it:
// the new API, the legacy calendar/v3 routes, imports, the workplace deadline event and the
// horizon extension. Plan section 5 D.

import (
	"database/sql"
	"errors"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// roomPlan is what a writer tells the hook about the transaction it runs: dates on which
// the room is not wanted (skipRoomOn), and whether a clash declines the room instead of
// refusing the write (imports).
type roomPlan struct {
	skip     map[string]bool
	lenient  bool
	declined []string
}

var roomPlans sync.Map // *sql.Tx -> *roomPlan

// planRooms registers a plan for the transaction; the returned function removes it.
func planRooms(tx *sql.Tx, p *roomPlan) func() {
	roomPlans.Store(tx, p)
	return func() { roomPlans.Delete(tx) }
}

// roomBusyErr is the refusal of R2: the room, and the dates (and starts) on which it is taken.
type roomBusyErr struct {
	Room       string
	CalendarID string
	EventID    string
	Dates      []string
	Starts     []int64
}

func (e *roomBusyErr) Error() string {
	return "room " + e.Room + " is busy on " + strings.Join(e.Dates, ", ")
}

func init() {
	eventHooks = append(eventHooks, roomRule)
}

const maxClashes = 50

// roomRule is R2 for the rooms of one event that are accepted.
func roomRule(tx *sql.Tx, c *calendar, ev object) error {
	id := str(ev["id"])
	rows, err := tx.Query("SELECT email FROM event_attendees WHERE calendar_id=? AND event_id=? AND is_resource=1 AND response='accepted'", c.ID, id)
	if err != nil {
		return err
	}
	var rooms []string
	for rows.Next() {
		var room string
		if err = rows.Scan(&room); err != nil {
			rows.Close()
			return err
		}
		rooms = append(rooms, room)
	}
	rows.Close()
	if len(rooms) == 0 {
		return nil
	}
	var plan *roomPlan
	if v, ok := roomPlans.Load(tx); ok {
		plan = v.(*roomPlan)
	}
	for _, room := range rooms {
		if plan != nil {
			for date := range plan.skip {
				if _, err = tx.Exec(`INSERT OR REPLACE INTO occurrence_responses(calendar_id,event_id,original_start_utc,email,response,comment)
SELECT calendar_id,event_id,start_utc,?,'declined','roomBusy' FROM occurrences WHERE calendar_id=? AND event_id=? AND local_date=?`, room, c.ID, id, date); err != nil {
					return err
				}
			}
		}
		starts, dates, err := roomClashes(tx, room, c.ID, id)
		if err != nil {
			return err
		}
		if len(starts) == 0 {
			continue
		}
		if plan != nil && plan.lenient {
			if _, err = tx.Exec("UPDATE event_attendees SET response='declined' WHERE calendar_id=? AND event_id=? AND email=?", c.ID, id, room); err != nil {
				return err
			}
			plan.declined = append(plan.declined, room)
			continue
		}
		return &roomBusyErr{Room: room, CalendarID: c.ID, EventID: id, Dates: dates, Starts: starts}
	}
	return nil
}

// roomClashes lists the occurrences of one event on which the room is already taken by
// another accepted booking (the SQL of section 5 D, for all occurrences at once).
func roomClashes(tx *sql.Tx, room, calID, eventID string) (starts []int64, dates []string, err error) {
	rows, err := tx.Query(`SELECT DISTINCT o1.start_utc, o1.local_date FROM occurrences o1
JOIN occurrences o2 ON o2.start_utc < o1.end_utc AND o2.end_utc > o1.start_utc AND o2.start_utc > o1.start_utc - 2764800
JOIN event_attendees a ON a.calendar_id=o2.calendar_id AND a.event_id=o2.event_id
WHERE o1.calendar_id=? AND o1.event_id=? AND o1.busy=1 AND o2.busy=1
 AND a.email=? AND a.is_resource=1 AND a.response='accepted'
 AND NOT (o2.calendar_id=o1.calendar_id AND o2.event_id=o1.event_id)
 AND NOT EXISTS (SELECT 1 FROM occurrence_responses r WHERE r.calendar_id=o1.calendar_id AND r.event_id=o1.event_id
   AND r.original_start_utc=o1.start_utc AND r.email=a.email AND r.response='declined')
 AND NOT EXISTS (SELECT 1 FROM occurrence_responses r WHERE r.calendar_id=o2.calendar_id AND r.event_id=o2.event_id
   AND r.original_start_utc=o2.start_utc AND r.email=a.email AND r.response='declined')
ORDER BY o1.start_utc LIMIT ?`, calID, eventID, room, maxClashes)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var start int64
		var date string
		if err = rows.Scan(&start, &date); err != nil {
			return nil, nil, err
		}
		starts, dates = append(starts, start), append(dates, date)
	}
	return starts, dates, rows.Err()
}

// roomProblem turns the refusal into the 409 of the new API: the field rooms.<i>, the
// clashing dates and the rooms free on every date of the series (in `current`).
func roomProblem(c *Ctx, e *roomBusyErr) *Problem {
	index := 0
	var in eventInput
	if c.decode(&in) == nil {
		for i, r := range in.Rooms {
			if r == e.Room {
				index = i
			}
		}
	}
	p := newProblem(409, "roomBusy", c.say("roomBusy", strings.Join(e.Dates[:min(3, len(e.Dates))], ", ")))
	p.Fields["rooms."+strconv.Itoa(index)] = p.Message
	clashes := []object{}
	for i, start := range e.Starts {
		clashes = append(clashes, object{"date": e.Dates[i], "startMs": start * 1000})
	}
	alternatives := []object{}
	if free, err := alternativesFor(c.tx, e); err == nil {
		alternatives = free
	}
	p.Current = object{"room": e.Room, "clashes": clashes, "alternatives": alternatives}
	return p
}

// legacyRoomError is the answer of a legacy route: 409 in the Google shape.
func legacyRoomError(e *roomBusyErr) error {
	return apiError(409, "roomBusy", "The room is already booked on "+strings.Join(e.Dates[:min(3, len(e.Dates))], ", ")+".")
}

func asRoomBusy(err error) (*roomBusyErr, bool) {
	var e *roomBusyErr
	return e, errors.As(err, &e)
}

// alternativesFor lists up to five rooms of the same site with enough seats that are free on
// every busy occurrence of the event.
func alternativesFor(tx *sql.Tx, e *roomBusyErr) ([]object, error) {
	intervals, err := eventIntervals(tx, e.CalendarID, e.EventID)
	if err != nil || len(intervals) == 0 {
		return []object{}, err
	}
	var site string
	var capacity int
	if err = tx.QueryRow("SELECT site_id,capacity FROM resources WHERE id=?", e.Room).Scan(&site, &capacity); err != nil {
		return []object{}, nil
	}
	var heads int
	if err = tx.QueryRow("SELECT COUNT(*) FROM event_attendees WHERE calendar_id=? AND event_id=? AND is_resource=0 AND response<>'declined'", e.CalendarID, e.EventID).Scan(&heads); err != nil {
		return nil, err
	}
	candidates, err := loadRooms(tx, site, heads, nil)
	if err != nil {
		return nil, err
	}
	free, err := freeRooms(tx, candidates, intervals, e.CalendarID, e.EventID)
	if err != nil {
		return nil, err
	}
	sort.SliceStable(free, func(i, j int) bool { return free[i].Capacity < free[j].Capacity })
	out := []object{}
	for _, r := range free {
		if r.ID != e.Room && len(out) < 5 {
			out = append(out, r.view())
		}
	}
	return out, nil
}

// eventIntervals are the busy occurrences of one event as [start, end) in UTC seconds.
func eventIntervals(tx *sql.Tx, calID, eventID string) ([][2]int64, error) {
	rows, err := tx.Query("SELECT start_utc,end_utc FROM occurrences WHERE calendar_id=? AND event_id=? AND busy=1 ORDER BY start_utc", calID, eventID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out [][2]int64
	for rows.Next() {
		var iv [2]int64
		if err = rows.Scan(&iv[0], &iv[1]); err != nil {
			return nil, err
		}
		out = append(out, iv)
	}
	return out, rows.Err()
}

// resolveHorizonClashes runs R2 for the occurrences added when the horizon moved from oldTo:
// the later-created event of a clashing pair has its room declined for that start, and its
// organiser is told (room.lost).
func resolveHorizonClashes(tx *sql.Tx, oldTo int64, now time.Time) error {
	rows, err := tx.Query(`SELECT o2.calendar_id,o2.event_id,o2.start_utc,a2.email,e2.organizer
FROM occurrences o1
JOIN event_attendees a1 ON a1.calendar_id=o1.calendar_id AND a1.event_id=o1.event_id AND a1.is_resource=1 AND a1.response='accepted'
JOIN event_attendees a2 ON a2.email=a1.email AND a2.is_resource=1 AND a2.response='accepted'
JOIN occurrences o2 ON o2.calendar_id=a2.calendar_id AND o2.event_id=a2.event_id
 AND o2.start_utc < o1.end_utc AND o2.end_utc > o1.start_utc
JOIN events e2 ON e2.calendar_id=o2.calendar_id AND e2.id=o2.event_id
JOIN events e1 ON e1.calendar_id=o1.calendar_id AND e1.id=o1.event_id
WHERE o1.start_utc >= ? AND o1.busy=1 AND o2.busy=1 AND e2.rowid > e1.rowid
 AND NOT (o1.calendar_id=o2.calendar_id AND o1.event_id=o2.event_id)
 AND NOT EXISTS (SELECT 1 FROM occurrence_responses r WHERE r.calendar_id=o1.calendar_id AND r.event_id=o1.event_id AND r.original_start_utc=o1.start_utc AND r.email=a1.email AND r.response='declined')
 AND NOT EXISTS (SELECT 1 FROM occurrence_responses r WHERE r.calendar_id=o2.calendar_id AND r.event_id=o2.event_id AND r.original_start_utc=o2.start_utc AND r.email=a2.email AND r.response='declined')`, oldTo-2764800)
	if err != nil {
		return err
	}
	type lost struct {
		cal, event, room, organizer string
		start                       int64
	}
	var all []lost
	for rows.Next() {
		var l lost
		if err = rows.Scan(&l.cal, &l.event, &l.start, &l.room, &l.organizer); err != nil {
			rows.Close()
			return err
		}
		all = append(all, l)
	}
	rows.Close()
	for _, l := range all {
		if _, err = tx.Exec(`INSERT OR REPLACE INTO occurrence_responses(calendar_id,event_id,original_start_utc,email,response,comment) VALUES(?,?,?,?,'declined','roomBusy')`,
			l.cal, l.event, l.start, l.room); err != nil {
			return err
		}
		if l.organizer != "" {
			// a notification is never worth failing the extension
			_, _ = tx.Exec(`INSERT INTO notifications(id,recipient,kind,message,share_id,created,code,entity,entity_id,occurrence_start,data,cause)
VALUES(?,?,?,?,'',?,?,'event',?,?,?,'')`, newID(), l.organizer, "room.lost", "Your room booking was lost", now.UTC().Format("2006-01-02T15:04:05.000Z"), "room.lost", l.event, l.start, `{"room":"`+l.room+`"}`)
		}
	}
	return nil
}
