package main

// Events, row by row (N6a). Every statement that reads or writes the events table lives in
// this file (and in the migrations). putEvent is the only writer of events, event_attendees
// and occurrences for local calendars: it stores the Google-shaped record, its queryable
// columns, one attendee row per person (plus the owner of a personal calendar) and the
// event's occurrences inside the horizon, in the caller's transaction. A Google mirror
// calendar keeps its raw records; putMirror indexes it as a whole from googleProjection.

import (
	"database/sql"
	"encoding/json"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// endlessUntil is until_utc of a series without an end (and, for now, of every series: a
// legacy range question keeps a recurring event whenever it starts before the range ends).
const endlessUntil int64 = 9e12

// rangeSlack widens SQL range bounds: the columns are computed in the calendar's zone at
// write time and Go filters to the exact legacy rule afterwards.
const rangeSlack int64 = 2 * 86400

// eventHooks run inside putEvent after the rows are written (N11a adds the room rules).
var eventHooks []func(tx *sql.Tx, c *calendar, ev object) error

// Horizon: occurrences are stored from 24 months back to 18 months ahead; startup extends
// the end when less than 12 months remain.
const (
	horizonBackMonths    = 24
	horizonAheadMonths   = 18
	horizonMinimumMonths = 12
)

// txStmts holds the prepared statements of the transaction that last wrote through putEvent.
// The seed writes 200 000 rows in a few transactions; preparing every statement again was a
// fifth of its time. A statement of a finished transaction is never used again: the cache
// starts over when the transaction changes, and keeps that transaction alive until then.
var txStmts struct {
	sync.Mutex
	tx *sql.Tx
	m  map[string]*sql.Stmt
}

func txStmt(tx *sql.Tx, query string) (*sql.Stmt, error) {
	txStmts.Lock()
	defer txStmts.Unlock()
	if txStmts.tx != tx {
		txStmts.tx, txStmts.m = tx, map[string]*sql.Stmt{}
	}
	if st := txStmts.m[query]; st != nil {
		return st, nil
	}
	st, err := tx.Prepare(query)
	if err != nil {
		return nil, err
	}
	txStmts.m[query] = st
	return st, nil
}

func txExec(tx *sql.Tx, query string, args ...any) (sql.Result, error) {
	st, err := txStmt(tx, query)
	if err != nil {
		return nil, err
	}
	return st.Exec(args...)
}

func horizonOf(tx *sql.Tx) (from, to int64, err error) {
	read := func(key string) (int64, bool, error) {
		var value string
		st, err := txStmt(tx, "SELECT value FROM metadata WHERE key=?")
		if err != nil {
			return 0, false, err
		}
		err = st.QueryRow(key).Scan(&value)
		if err == sql.ErrNoRows {
			return 0, false, nil
		}
		if err != nil {
			return 0, false, err
		}
		n, err := strconv.ParseInt(value, 10, 64)
		return n, err == nil, err
	}
	from, okFrom, err := read("occurrence_horizon_start")
	if err != nil {
		return 0, 0, err
	}
	to, okTo, err := read("occurrence_horizon")
	if err != nil {
		return 0, 0, err
	}
	if okFrom && okTo {
		return from, to, nil
	}
	now := time.Now()
	from, to = now.AddDate(0, -horizonBackMonths, 0).Unix(), now.AddDate(0, horizonAheadMonths, 0).Unix()
	return from, to, setHorizon(tx, from, to)
}

func setHorizon(tx *sql.Tx, from, to int64) error {
	for key, value := range map[string]int64{"occurrence_horizon_start": from, "occurrence_horizon": to} {
		if _, err := tx.Exec("INSERT INTO metadata(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", key, strconv.FormatInt(value, 10)); err != nil {
			return err
		}
	}
	return nil
}

// extendHorizon moves the end of the horizon to 18 months after now when less than 12
// months remain, and rewrites every event's occurrences. It reports whether it extended.
func (s *store) extendHorizon(now time.Time) (bool, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return false, err
	}
	defer tx.Rollback()
	from, to, err := horizonOf(tx)
	if err != nil {
		return false, err
	}
	spec := seedSpecOf(s.seedSize)
	if to >= now.AddDate(0, spec.minMonths, 0).Unix() {
		return false, nil
	}
	if err = setHorizon(tx, from, now.AddDate(0, spec.aheadMonths, 0).Unix()); err != nil {
		return false, err
	}
	if err = writeAllOccurrences(tx); err != nil {
		return false, err
	}
	if err = resolveHorizonClashes(tx, to, now); err != nil {
		return false, err
	}
	return true, tx.Commit()
}

// eventColumns are the queryable columns of one event record.
type eventColumns struct {
	start, end, until, originalStart, updated    int64
	allDay, transparent                          bool
	zone, rrule, seriesID, status, visibility    string
	eventType, summary, location, organizer, uid string
	attendees, version                           int
}

func columnsOf(c *calendar, ev object) eventColumns {
	start, end := obj(ev["start"]), obj(ev["end"])
	col := eventColumns{
		zone:       first(zoneOrEmpty(str(start["timeZone"])), zoneOrEmpty(c.TimeZone), "UTC"),
		seriesID:   str(ev["recurringEventId"]),
		status:     first(str(ev["status"]), "confirmed"),
		visibility: first(str(ev["visibility"]), "default"),
		eventType:  first(str(ev["eventType"]), "default"),
		summary:    str(ev["summary"]),
		location:   str(ev["location"]),
		organizer:  strings.ToLower(str(obj(ev["organizer"])["email"])),
		uid:        str(ev["iCalUID"]),
		attendees:  len(objects(ev["attendees"])),
		version:    number(ev["sequence"]),
	}
	col.transparent = str(ev["transparency"]) == "transparent"
	if date := str(start["date"]); date != "" {
		col.allDay = true
		if day, ok := dayOfISO(date); ok {
			col.start = int64(day) * 86400
		}
		if day, ok := dayOfISO(str(end["date"])); ok {
			col.end = int64(day) * 86400
		}
	} else {
		if s, ok := moment(start, c.TimeZone); ok {
			col.start = s.Unix()
		}
		if e, ok := moment(end, c.TimeZone); ok {
			col.end = e.Unix()
		}
	}
	for _, line := range stringsOf(ev["recurrence"]) {
		if strings.HasPrefix(line, "RRULE:") {
			col.rrule = line[len("RRULE:"):]
			break
		}
	}
	col.until = col.end
	if col.rrule != "" {
		col.until = endlessUntil
	}
	if original := obj(ev["originalStartTime"]); len(original) > 0 {
		if o, ok := moment(original, c.TimeZone); ok {
			col.originalStart = o.Unix()
		}
	}
	if updated, err := time.Parse(time.RFC3339, str(ev["updated"])); err == nil {
		col.updated = updated.Unix()
	}
	return col
}

func writeColumns(tx *sql.Tx, c *calendar, id string, ev object) error {
	col := columnsOf(c, ev)
	_, err := txExec(tx, `UPDATE events SET start_utc=?,end_utc=?,all_day=?,zone=?,rrule=?,until_utc=?,series_id=?,original_start_utc=?,status=?,visibility=?,transparent=?,event_type=?,summary=?,location=?,organizer=?,attendee_count=?,ical_uid=?,updated_utc=?,version=? WHERE calendar_id=? AND id=?`,
		col.start, col.end, boolInt(col.allDay), col.zone, col.rrule, col.until, col.seriesID, col.originalStart, col.status, col.visibility, boolInt(col.transparent), col.eventType, col.summary, col.location, col.organizer, col.attendees, col.uid, col.updated, col.version, c.ID, id)
	return err
}

func boolInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

// personalCalendar says a calendar belongs to one person: its id is that person's address.
func personalCalendar(id string) bool {
	return strings.Contains(id, "@") && !strings.HasSuffix(id, ".calendar.local")
}

func writeAttendees(tx *sql.Tx, c *calendar, id string, ev object) error {
	if _, err := txExec(tx, "DELETE FROM event_attendees WHERE calendar_id=? AND event_id=?", c.ID, id); err != nil {
		return err
	}
	organizer := strings.ToLower(str(obj(ev["organizer"])["email"]))
	seen := map[string]bool{}
	for _, p := range objects(ev["attendees"]) {
		email := str(p["email"])
		if email == "" || seen[email] {
			continue
		}
		seen[email] = true
		_, err := txExec(tx, `INSERT INTO event_attendees(calendar_id,event_id,email,response,is_resource,is_organizer,optional,external,comment)
VALUES(?,?,?,?,?,?,?,CASE WHEN ? THEN 0 ELSE NOT EXISTS(SELECT 1 FROM users WHERE email=?) END,?)`,
			c.ID, id, email, first(str(p["responseStatus"]), "needsAction"), boolInt(p["resource"] == true), boolInt(p["organizer"] == true || strings.ToLower(email) == organizer), boolInt(p["optional"] == true), p["resource"] == true, email, str(p["comment"]))
		if err != nil {
			return err
		}
	}
	if personalCalendar(c.ID) && !seen[c.ID] {
		_, err := txExec(tx, `INSERT INTO event_attendees(calendar_id,event_id,email,response,is_organizer) VALUES(?,?,?,'accepted',?)`, c.ID, id, c.ID, boolInt(organizer == c.ID))
		if err != nil {
			return err
		}
	}
	return nil
}

// seriesOf is the part of a record that expansion reads.
func seriesOf(c *calendar, id string, ev object) (seriesEvent, bool) {
	col := columnsOf(c, ev)
	se := seriesEvent{ID: id, Zone: col.zone, Recurrence: stringsOf(ev["recurrence"])}
	if col.allDay {
		from := str(obj(ev["start"])["date"])
		to, ok := allDayEndInclusive(str(obj(ev["end"])["date"]))
		if !ok {
			return se, false
		}
		se.AllDay, se.FromDate, se.ToDate = true, from, to
		return se, true
	}
	if col.start == 0 || col.end < col.start {
		return se, false
	}
	se.StartUTC, se.EndUTC = col.start, col.end
	return se, true
}

// occurrenceBatch is the number of rows one INSERT of writeOccurrences carries.
const occurrenceBatch = 64

const occurrenceInsert = "INSERT OR IGNORE INTO occurrences(calendar_id,event_id,start_utc,end_utc,all_day,local_date,busy) VALUES"

var occurrenceInsertBatch = occurrenceInsert + strings.TrimSuffix(strings.Repeat("(?,?,?,?,?,?,?),", occurrenceBatch), ",")

func writeOccurrences(tx *sql.Tx, c *calendar, id string, ev object) error {
	if _, err := txExec(tx, "DELETE FROM occurrences WHERE calendar_id=? AND event_id=?", c.ID, id); err != nil {
		return err
	}
	se, ok := seriesOf(c, id, ev)
	if !ok {
		return nil
	}
	from, to, err := horizonOf(tx)
	if err != nil {
		return err
	}
	col := columnsOf(c, ev)
	busy := boolInt(col.status != "cancelled" && !col.transparent)
	rows, _ := expandEvent(se, from, to)
	args := make([]any, 0, 7*occurrenceBatch)
	for len(rows) > 0 {
		query, n := occurrenceInsertBatch, occurrenceBatch
		if len(rows) < occurrenceBatch {
			query, n = occurrenceInsert+"(?,?,?,?,?,?,?)", 1
		}
		args = args[:0]
		for _, row := range rows[:n] {
			args = append(args, c.ID, id, row.StartUTC, row.EndUTC, boolInt(row.AllDay), row.LocalDate, busy)
		}
		if _, err = txExec(tx, query, args...); err != nil {
			return err
		}
		rows = rows[n:]
	}
	return nil
}

// putEvent stores one event of a local calendar with its columns, attendees and occurrences.
func putEvent(tx *sql.Tx, c *calendar, ev object) error {
	id := str(ev["id"])
	raw, err := json.Marshal(ev)
	if err != nil {
		return err
	}
	// the record and its columns in one statement: a row written once fills its page
	col := columnsOf(c, ev)
	if _, err = txExec(tx, `INSERT INTO events(calendar_id,id,record,start_utc,end_utc,all_day,zone,rrule,until_utc,series_id,original_start_utc,status,visibility,transparent,event_type,summary,location,organizer,attendee_count,ical_uid,updated_utc,version)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(calendar_id,id) DO UPDATE SET record=excluded.record,start_utc=excluded.start_utc,end_utc=excluded.end_utc,
all_day=excluded.all_day,zone=excluded.zone,rrule=excluded.rrule,until_utc=excluded.until_utc,series_id=excluded.series_id,original_start_utc=excluded.original_start_utc,
status=excluded.status,visibility=excluded.visibility,transparent=excluded.transparent,event_type=excluded.event_type,summary=excluded.summary,location=excluded.location,
organizer=excluded.organizer,attendee_count=excluded.attendee_count,ical_uid=excluded.ical_uid,updated_utc=excluded.updated_utc,version=excluded.version`,
		c.ID, id, string(raw), col.start, col.end, boolInt(col.allDay), col.zone, col.rrule, col.until, col.seriesID, col.originalStart, col.status, col.visibility,
		boolInt(col.transparent), col.eventType, col.summary, col.location, col.organizer, col.attendees, col.uid, col.updated, col.version); err != nil {
		return err
	}
	for _, write := range []func(*sql.Tx, *calendar, string, object) error{writeAttendees, rewriteOccurrences} {
		if err = write(tx, c, id, ev); err != nil {
			return err
		}
	}
	for _, hook := range eventHooks {
		if err = hook(tx, c, ev); err != nil {
			return err
		}
	}
	return nil
}

// putStagedEvents writes the events a seed or a legacy JSON import left in calendar.Events,
// then empties those maps. The calendars must be saved first.
func putStagedEvents(tx *sql.Tx, d *state) error {
	for _, c := range sortedCalendars(d) {
		ids := make([]string, 0, len(c.Events))
		for id := range c.Events {
			ids = append(ids, id)
		}
		sort.Strings(ids)
		for _, id := range ids {
			ev := c.Events[id]
			if str(ev["id"]) == "" {
				ev["id"] = id
			}
			var err error
			if c.External {
				err = putMirrorRecord(tx, c.ID, id, ev)
			} else {
				err = putEvent(tx, c, ev)
			}
			if err != nil {
				return err
			}
		}
		if c.External && len(c.Events) > 0 {
			if err := putMirror(tx, c.ID); err != nil {
				return err
			}
		}
		c.Events = map[string]object{}
	}
	return nil
}

func deleteEvent(tx *sql.Tx, calID, id string) error {
	for _, table := range []string{"events WHERE calendar_id=? AND id=?", "event_attendees WHERE calendar_id=? AND event_id=?", "occurrences WHERE calendar_id=? AND event_id=?", "occurrence_responses WHERE calendar_id=? AND event_id=?"} {
		if _, err := tx.Exec("DELETE FROM "+table, calID, id); err != nil {
			return err
		}
	}
	return nil
}

func deleteCalendarEvents(tx *sql.Tx, calID string) error {
	for _, table := range []string{"events", "event_attendees", "occurrences", "occurrence_responses"} {
		if _, err := tx.Exec("DELETE FROM "+table+" WHERE calendar_id=?", calID); err != nil {
			return err
		}
	}
	return nil
}

func scanRecords(rows *sql.Rows, err error) ([]object, []string, error) {
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	var events []object
	var calendars []string
	for rows.Next() {
		var cal, raw string
		if err := rows.Scan(&cal, &raw); err != nil {
			return nil, nil, err
		}
		var ev object
		if err := json.Unmarshal([]byte(raw), &ev); err != nil {
			return nil, nil, err
		}
		events = append(events, ev)
		calendars = append(calendars, cal)
	}
	return events, calendars, rows.Err()
}

// rangeWhere adds the widened SQL bounds of a legacy range question (nil = open side).
func rangeWhere(prefix string, min, max *time.Time) (string, []any) {
	where, args := "", []any{}
	if max != nil {
		where += " AND " + prefix + "start_utc < ?"
		args = append(args, max.Unix()+rangeSlack)
	}
	if min != nil {
		where += " AND (" + prefix + "rrule <> '' OR " + prefix + "until_utc > ? OR " + prefix + "end_utc = 0)"
		args = append(args, min.Unix()-rangeSlack)
	}
	return where, args
}

func eventByID(tx *sql.Tx, calID, id string) (object, error) {
	events, _, err := scanRecords(tx.Query("SELECT calendar_id,record FROM events WHERE calendar_id=? AND id=?", calID, id))
	if err != nil || len(events) == 0 {
		return nil, err
	}
	return events[0], nil
}

func eventByUID(tx *sql.Tx, calID, uid string) (object, error) {
	events, _, err := scanRecords(tx.Query("SELECT calendar_id,record FROM events WHERE calendar_id=? AND ical_uid=? ORDER BY rowid LIMIT 1", calID, uid))
	if err != nil || len(events) == 0 {
		return nil, err
	}
	return events[0], nil
}

// eventsInRange are a calendar's events that may touch [min, max); the caller applies the
// exact legacy rule. Without bounds it is every event of the calendar.
func eventsInRange(tx *sql.Tx, calID string, min, max *time.Time) ([]object, error) {
	where, args := rangeWhere("", min, max)
	events, _, err := scanRecords(tx.Query("SELECT calendar_id,record FROM events WHERE calendar_id=?"+where, append([]any{calID}, args...)...))
	return events, err
}

// eventRecords are the raw records of one calendar by id (a mirror's source data).
func eventRecords(tx *sql.Tx, calID string) (map[string]object, error) {
	events, _, err := scanRecords(tx.Query("SELECT calendar_id,record FROM events WHERE calendar_id=?", calID))
	result := map[string]object{}
	for _, ev := range events {
		result[str(ev["id"])] = ev
	}
	return result, err
}

// attendedEvent is an event of another calendar that names a person as attendee.
type attendedEvent struct {
	calendarID string
	event      object
}

// eventsForAttendee are the events of calendars other than the person's own primary one in
// which the person has an attendee row, ordered by calendar id. eventID narrows to one event.
func eventsForAttendee(tx *sql.Tx, email, eventID string, min, max *time.Time) ([]attendedEvent, error) {
	where, args := rangeWhere("e.", min, max)
	if eventID != "" {
		where += " AND a.event_id = ?"
		args = append(args, eventID)
	}
	events, cals, err := scanRecords(tx.Query(`SELECT e.calendar_id,e.record FROM event_attendees a JOIN events e ON e.calendar_id=a.calendar_id AND e.id=a.event_id
WHERE a.email=? AND a.calendar_id<>?`+where+" ORDER BY e.calendar_id", append([]any{email, email}, args...)...))
	result := make([]attendedEvent, len(events))
	for i := range events {
		result[i] = attendedEvent{cals[i], events[i]}
	}
	return result, err
}

// Mirror (Google) calendars: raw records, written by the sync, indexed by putMirror.

func putMirrorRecord(tx *sql.Tx, calID, id string, ev object) error {
	raw, err := json.Marshal(ev)
	if err != nil {
		return err
	}
	_, err = tx.Exec("INSERT INTO events(calendar_id,id,record) VALUES(?,?,?) ON CONFLICT(calendar_id,id) DO UPDATE SET record=excluded.record", calID, id, string(raw))
	return err
}

func deleteMirrorExceptions(tx *sql.Tx, calID, masterID string) error {
	_, err := tx.Exec("DELETE FROM events WHERE calendar_id=? AND json_extract(record,'$.recurringEventId')=?", calID, masterID)
	return err
}

func calendarByID(tx *sql.Tx, id string) (*calendar, error) {
	var raw string
	if err := tx.QueryRow("SELECT record FROM calendars WHERE id=?", id).Scan(&raw); err != nil {
		return nil, err
	}
	var c calendar
	if err := json.Unmarshal([]byte(raw), &c); err != nil {
		return nil, err
	}
	return &c, nil
}

// putMirror rewrites the columns and occurrences of an external calendar from its projection
// (exceptions become EXDATEs of the master and rows of their own).
func putMirror(tx *sql.Tx, calID string) error {
	c, err := calendarByID(tx, calID)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	if c.Events, err = eventRecords(tx, calID); err != nil {
		return err
	}
	if _, err = tx.Exec("DELETE FROM occurrences WHERE calendar_id=?", calID); err != nil {
		return err
	}
	projected := googleProjection(c)
	ids := make([]string, 0, len(projected))
	for id := range projected {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	for _, id := range ids {
		ev := projected[id]
		if err = writeColumns(tx, c, id, ev); err != nil {
			return err
		}
		if str(ev["status"]) == "cancelled" {
			continue
		}
		if err = writeOccurrences(tx, c, id, ev); err != nil {
			return err
		}
	}
	return nil
}

// eachLocalEvent calls fn for every event of a local calendar; external calendars are
// listed in mirrors. Records are read fully before fn runs (fn writes).
func eachLocalEvent(tx *sql.Tx, fn func(c *calendar, id string, ev object) error) (mirrors []string, err error) {
	rows, err := tx.Query("SELECT id,record FROM calendars ORDER BY id")
	if err != nil {
		return nil, err
	}
	cals := map[string]*calendar{}
	for rows.Next() {
		var id, raw string
		if err = rows.Scan(&id, &raw); err != nil {
			rows.Close()
			return nil, err
		}
		var c calendar
		if err = json.Unmarshal([]byte(raw), &c); err != nil {
			rows.Close()
			return nil, err
		}
		cals[id] = &c
		if c.External {
			mirrors = append(mirrors, id)
		}
	}
	rows.Close()
	type row struct {
		cal, id string
		ev      object
	}
	var all []row
	if rows, err = tx.Query("SELECT calendar_id,id,record FROM events ORDER BY calendar_id,id"); err != nil {
		return nil, err
	}
	for rows.Next() {
		var r row
		var raw string
		if err = rows.Scan(&r.cal, &r.id, &raw); err == nil {
			err = json.Unmarshal([]byte(raw), &r.ev)
		}
		if err != nil {
			rows.Close()
			return nil, err
		}
		all = append(all, r)
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()
	for _, r := range all {
		c := cals[r.cal]
		if c == nil || c.External {
			continue
		}
		if err = fn(c, r.id, r.ev); err != nil {
			return nil, err
		}
	}
	return mirrors, nil
}

// reindexCalendar rewrites the columns and occurrences of one calendar's events (after its
// zone changed: floating times are read in that zone).
func reindexCalendar(tx *sql.Tx, c *calendar) error {
	if c.External {
		return putMirror(tx, c.ID)
	}
	records, err := eventRecords(tx, c.ID)
	if err != nil {
		return err
	}
	ids := make([]string, 0, len(records))
	for id := range records {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	for _, id := range ids {
		if err = writeColumns(tx, c, id, records[id]); err == nil {
			err = rewriteOccurrences(tx, c, id, records[id])
		}
		if err != nil {
			return err
		}
	}
	return nil
}

// The backfills of the three N6a migrations.

func backfillEventColumns(tx *sql.Tx) error {
	_, err := eachLocalEvent(tx, func(c *calendar, id string, ev object) error { return writeColumns(tx, c, id, ev) })
	return err
}

func backfillAttendees(tx *sql.Tx) error {
	_, err := eachLocalEvent(tx, func(c *calendar, id string, ev object) error { return writeAttendees(tx, c, id, ev) })
	return err
}

func writeAllOccurrences(tx *sql.Tx) error {
	mirrors, err := eachLocalEvent(tx, func(c *calendar, id string, ev object) error { return writeOccurrences(tx, c, id, ev) })
	if err != nil {
		return err
	}
	for _, id := range mirrors {
		if err = putMirror(tx, id); err != nil {
			return err
		}
	}
	return nil
}
