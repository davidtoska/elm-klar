package main

// The deadline of a task in a calendar, in words a person reads (f3-8): the stored task has only
// the two ids.

import (
	"database/sql"
	"encoding/json"
)

// taskView is a task as it is sent; the event is looked up for each answer and never stored.
type taskView struct {
	*workTask
	Event *taskEvent `json:"event,omitempty"`
}

// taskEvent: Open says whether the reader may open the event; only then are its calendar and date
// told. Gone is an event, or a calendar, that was removed.
type taskEvent struct {
	Calendar string `json:"calendar"`
	Date     string `json:"date"`
	Open     bool   `json:"open"`
	Gone     bool   `json:"gone"`
}

func viewTask(tx *sql.Tx, u *user, t *workTask) (taskView, error) {
	view := taskView{workTask: t}
	if t.EventID == "" {
		return view, nil
	}
	event, err := eventOfTask(tx, t)
	if err != nil {
		return view, err
	}
	view.Event = &taskEvent{Gone: event == nil}
	if event == nil {
		return view, nil
	}
	var raw string
	var c calendar
	if err = tx.QueryRow("SELECT record FROM calendars WHERE id=?", t.CalendarID).Scan(&raw); err != nil {
		return view, err
	}
	if err = json.Unmarshal([]byte(raw), &c); err != nil {
		return view, err
	}
	// The same rule as the page of the event: a role on the calendar, or an invitation.
	open := roleRank[roleOf(&c, u)] > 0
	if !open && !c.External {
		var invited int
		if err = tx.QueryRow("SELECT COUNT(*) FROM event_attendees WHERE calendar_id=? AND event_id=? AND email=?", t.CalendarID, t.EventID, u.Email).Scan(&invited); err != nil {
			return view, err
		}
		open = invited > 0
	}
	if open {
		start := obj(event["start"])
		date := first(str(start["date"]), str(start["dateTime"]))
		if len(date) > 10 {
			date = date[:10]
		}
		view.Event.Open, view.Event.Calendar, view.Event.Date = true, c.Summary, date
	}
	return view, nil
}

// eventOfTask is nil when the event, or its calendar, was removed.
func eventOfTask(tx *sql.Tx, t *workTask) (object, error) {
	event, err := eventByID(tx, t.CalendarID, t.EventID)
	if err != nil || event == nil || str(event["status"]) == "cancelled" {
		return nil, err
	}
	return event, nil
}
