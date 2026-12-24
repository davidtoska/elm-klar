package main

import "database/sql"

// busyBlock is one stretch of time in which a principal (a person's address or a room id)
// is taken.
type busyBlock struct {
	Principal, CalendarID, EventID string
	StartUTC, EndUTC               int64
	AllDay                         bool
	Response, EventType            string // the reply for this date, and the kind of the event
}

// busyOf answers "who is busy when" for free/busy, suggestions, the rooms board and rule R2
// (plan section 3). A principal is busy at an occurrence when it has an attendee row for the
// event with a response other than declined (a room: exactly accepted), no
// occurrence_responses row of it declines that start, and the occurrence has busy = 1.
// Blocks touch [fromUTC, toUTC).
func busyOf(tx *sql.Tx, principals []string, fromUTC, toUTC int64) ([]busyBlock, error) {
	if len(principals) == 0 {
		return nil, nil
	}
	args := []any{toUTC, fromUTC}
	for _, p := range principals {
		args = append(args, p)
	}
	rows, err := tx.Query(`SELECT a.email,o.calendar_id,o.event_id,o.start_utc,o.end_utc,o.all_day,e.event_type,
 COALESCE((SELECT r.response FROM occurrence_responses r WHERE r.calendar_id=o.calendar_id AND r.event_id=o.event_id
   AND r.original_start_utc=o.start_utc AND r.email=a.email),a.response)
FROM event_attendees a JOIN occurrences o ON o.calendar_id=a.calendar_id AND o.event_id=a.event_id
JOIN events e ON e.calendar_id=o.calendar_id AND e.id=o.event_id
WHERE o.busy=1 AND o.start_utc < ? AND o.end_utc > ?
 AND a.email IN (`+placeholders(len(principals))+`)
 AND ((a.is_resource=1 AND a.response='accepted') OR (a.is_resource=0 AND a.response<>'declined'))
 AND NOT EXISTS (SELECT 1 FROM occurrence_responses r WHERE r.calendar_id=o.calendar_id AND r.event_id=o.event_id
   AND r.original_start_utc=o.start_utc AND r.email=a.email AND r.response='declined')
ORDER BY o.start_utc,a.email,o.event_id`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var blocks []busyBlock
	for rows.Next() {
		var b busyBlock
		var allDay int
		if err = rows.Scan(&b.Principal, &b.CalendarID, &b.EventID, &b.StartUTC, &b.EndUTC, &allDay, &b.EventType, &b.Response); err != nil {
			return nil, err
		}
		b.AllDay = allDay == 1
		blocks = append(blocks, b)
	}
	return blocks, rows.Err()
}
