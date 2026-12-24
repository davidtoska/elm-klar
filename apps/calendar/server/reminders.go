package main

// N15b, rule R9: a reminder before a meeting is written once per person and date (a unique index),
// by a timer that runs with and without --simulate. Everybody with an account who accepted the
// meeting or answered Maybe is reminded, as long before as the event says or else the person's own
// setting.

import (
	"context"
	"database/sql"
	"encoding/json"
	"log"
	"time"
)

const (
	remindEvery    = time.Minute
	remindersAhead = 10080 // minutes: the longest reminder an event or a setting may ask for
)

type dueReminder struct {
	email, calendarID, eventID, title, location string
	start, end                                  int64
}

func (a *application) runReminders(ctx context.Context) {
	ticker := time.NewTicker(remindEvery)
	defer ticker.Stop()
	maintained := time.Now() // the start of the server has just done it
	for {
		if _, err := a.remindOnce(ctx); err != nil && ctx.Err() == nil {
			log.Print("reminders: ", err)
		}
		if time.Since(maintained) > maintainEvery {
			maintained = time.Now()
			if err := a.maintain(); err != nil {
				log.Print("maintenance: ", err)
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

// remindOnce writes the reminders that are due on the server clock and answers how many are new.
func (a *application) remindOnce(ctx context.Context) (int, error) {
	tx, err := a.store.db.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback()
	at := a.clock()
	// A meeting that is over needs no reminder any more.
	if _, err = tx.ExecContext(ctx, "UPDATE notifications SET seen=1 WHERE code='event.reminder' AND seen=0 AND json_extract(data,'$.endMs')<=?", at.UnixMilli()); err != nil {
		return 0, err
	}
	due, err := dueReminders(tx, at.Unix())
	if err != nil {
		return 0, err
	}
	written := 0
	for _, d := range due {
		raw, err := json.Marshal(object{"title": d.title, "calendarId": d.calendarID, "startMs": d.start * 1000, "endMs": d.end * 1000, "location": d.location})
		if err != nil {
			return 0, err
		}
		result, err := tx.Exec(`INSERT OR IGNORE INTO notifications(id,recipient,kind,message,share_id,created,code,entity,entity_id,occurrence_start,data,cause)
VALUES(?,?,'event.reminder',?,'',?,'event.reminder','event',?,?,?,'')`, newID(), d.email, "Soon: "+d.title,
			at.UTC().Format("2006-01-02T15:04:05.000Z"), d.eventID, d.start, string(raw))
		if err != nil {
			return 0, err
		}
		n, _ := result.RowsAffected()
		written += int(n)
	}
	return written, tx.Commit()
}

// dueReminders reads the meetings that have not started and whose reminder time has come. A
// meeting without a guest list has its owner as the one attendee.
func dueReminders(tx *sql.Tx, now int64) ([]dueReminder, error) {
	rows, err := tx.Query(`SELECT a.email,o.calendar_id,o.event_id,e.summary,e.location,o.start_utc,o.end_utc
FROM occurrences o JOIN event_attendees a ON a.calendar_id=o.calendar_id AND a.event_id=o.event_id
JOIN events e ON e.calendar_id=o.calendar_id AND e.id=o.event_id
JOIN users u ON u.email=a.email LEFT JOIN user_settings s ON s.email=a.email
WHERE o.busy=1 AND o.all_day=0 AND a.is_resource=0 AND e.event_type<>'outOfOffice' AND o.start_utc>=? AND o.start_utc<=?
 AND COALESCE((SELECT r.response FROM occurrence_responses r WHERE r.calendar_id=o.calendar_id AND r.event_id=o.event_id
   AND r.original_start_utc=o.start_utc AND r.email=a.email),a.response) IN ('accepted','tentative')
 AND o.start_utc-60*COALESCE(json_extract(e.record,'$.reminders.overrides[0].minutes'),json_extract(s.json,'$.reminderMinutes'),?)<=?
 AND NOT EXISTS (SELECT 1 FROM notifications n WHERE n.recipient=a.email AND n.code='event.reminder' AND n.entity_id=o.event_id AND n.occurrence_start=o.start_utc)
ORDER BY o.start_utc,a.email,o.event_id`, now, now+remindersAhead*60, defaultSettings("").ReminderMinutes, now)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var due []dueReminder
	for rows.Next() {
		var d dueReminder
		if err = rows.Scan(&d.email, &d.calendarID, &d.eventID, &d.title, &d.location, &d.start, &d.end); err != nil {
			return nil, err
		}
		due = append(due, d)
	}
	return due, rows.Err()
}
