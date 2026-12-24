package main

// N13b: cancelling with a note. POST api/events/cancel takes up to a hundred meetings the caller
// organises, all or nothing. cancelWhole is also what DELETE does, and cancelRest is how an
// offboarding ends the meetings of a person: what has already taken place stays.

import (
	"database/sql"
	"errors"
	"strings"
	"unicode/utf8"
)

func init() {
	r := route{kindWrite, "POST", "/api/events/cancel", "calendar.write", cancelManyRoute}
	if err := validateRoute(r); err != nil {
		panic(err)
	}
	baseRoutes = append(baseRoutes, r)
}

// cancelWhole cancels an event, and with a series its moved occurrences: status cancelled, no
// longer busy, rooms free, the guests told.
func cancelWhole(c *Ctx, cal *calendar, existing object) (object, error) {
	ev := copyObject(existing)
	ev["status"] = "cancelled"
	bump(c, ev)
	if err := putEvent(c.tx, cal, ev); err != nil {
		return nil, err
	}
	col := columnsOf(cal, ev)
	detail := object{"before": existing}
	if c.note != "" {
		detail["note"] = c.note
	}
	if col.rrule != "" {
		exceptions, err := laterExceptions(c, cal.ID, str(ev["id"]), 0)
		if err != nil {
			return nil, err
		}
		before := []object{}
		for _, exc := range exceptions {
			if str(exc["status"]) == "cancelled" {
				continue
			}
			before = append(before, exc)
			gone := copyObject(exc)
			gone["status"] = "cancelled"
			bump(c, gone)
			if err = putEvent(c.tx, cal, gone); err != nil {
				return nil, err
			}
		}
		detail["exceptionsBefore"] = before
	}
	if err := c.audit("event.cancel", "event", str(ev["id"]), "Cancelled "+col.summary, detail); err != nil {
		return nil, err
	}
	return ev, notifyGuests(c, cal, ev, "event.cancelled", col.start)
}

// cancelRest cancels what is left of an event from now on. Of a series that has begun, the coming
// occurrences go and the past ones stay where they were.
func cancelRest(c *Ctx, cal *calendar, ev object) error {
	col := columnsOf(cal, ev)
	now := c.now().Unix()
	if col.rrule == "" || col.start >= now {
		_, err := cancelWhole(c, cal, ev)
		return err
	}
	var next int64
	err := c.tx.QueryRow("SELECT start_utc FROM occurrences WHERE calendar_id=? AND event_id=? AND start_utc>=? ORDER BY start_utc LIMIT 1", cal.ID, str(ev["id"]), now).Scan(&next)
	if err == nil {
		answer, err := deleteScoped(c, cal, ev, "following", next*1000)
		if answer == nil && err == nil {
			_, err = cancelWhole(c, cal, ev)
		}
		return err
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	// Only moved occurrences are left.
	later, err := scanEvents(c.tx.Query("SELECT calendar_id,record FROM events WHERE calendar_id=? AND series_id=? AND end_utc>? AND status<>'cancelled'", cal.ID, str(ev["id"]), now))
	for _, exc := range later {
		if _, err = cancelWhole(c, cal, exc); err != nil {
			return err
		}
	}
	return err
}

func scanEvents(rows *sql.Rows, err error) ([]object, error) {
	records, _, err := scanRecords(rows, err)
	return records, err
}

func cancelManyRoute(c *Ctx) (any, error) {
	var in struct {
		Items []struct {
			CalendarID      string `json:"calendarId"`
			EventID         string `json:"eventId"`
			OriginalStartMs int64  `json:"originalStartMs"`
		} `json:"items"`
		Note string `json:"note"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	if len(in.Items) < 1 || len(in.Items) > bulkLimit {
		fields["items"] = c.say("tooManyItems", bulkLimit)
	}
	c.note = strings.TrimSpace(in.Note)
	if utf8.RuneCountInString(c.note) > commentLimit {
		fields["note"] = c.say("fieldTooLong", commentLimit)
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	done := map[string]bool{}
	for _, item := range in.Items {
		cal, role, err := writeTarget(c, item.CalendarID)
		if err != nil {
			return nil, err
		}
		if cal == nil {
			return nil, newProblem(404, "notFound", c.say("notFound"))
		}
		ev, err := eventByID(c.tx, cal.ID, item.EventID)
		if err != nil {
			return nil, err
		}
		if ev == nil || roleRank[role] < 1 && myAttendee(ev, c.user.Email) == nil {
			return nil, newProblem(404, "notFound", c.say("notFound"))
		}
		if cal.External || !organizes(ev, c.user.Email) || roleRank[role] < roleRank["writer"] {
			return nil, newProblem(403, "notOrganizer", c.say("notOrganizer"))
		}
		if str(ev["status"]) == "cancelled" {
			return nil, newProblem(409, "eventCancelled", c.say("eventCancelled"))
		}
		key := cal.ID + "/" + item.EventID
		scope := ""
		if item.OriginalStartMs != 0 && columnsOf(cal, ev).rrule != "" {
			scope, key = "this", key+"@"+isoOfDay(int(item.OriginalStartMs/86400000))
		}
		if done[key] {
			continue
		}
		done[key] = true
		answer, err := deleteScoped(c, cal, ev, scope, item.OriginalStartMs)
		if err != nil {
			return nil, err
		}
		if answer == nil {
			if _, err = cancelWhole(c, cal, ev); err != nil {
				return nil, err
			}
		}
	}
	return object{"cancelled": len(done)}, nil
}
