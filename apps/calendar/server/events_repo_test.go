package main

import (
	"context"
	"database/sql"
	"database/sql/driver"
	"net/http/httptest"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"testing"
	"time"
)

// register signs up a person on a host without the demo seed and returns the cookie.
func (h *testHost) register(name, email string) string {
	h.t.Helper()
	_, r := h.call("POST", "/auth/register", "", object{"name": name, "email": email, "password": "correct horse 1", "timeZone": "Europe/Oslo"}, 200)
	return strings.Split(r.Header.Get("Set-Cookie"), ";")[0]
}

// occurrenceStarts are the stored occurrence starts of one event, in order.
func (h *testHost) occurrenceStarts(calID, eventID string) []int64 {
	h.t.Helper()
	rows, err := h.app.store.db.Query("SELECT start_utc FROM occurrences WHERE calendar_id=? AND event_id=? ORDER BY start_utc", calID, eventID)
	if err != nil {
		h.t.Fatal(err)
	}
	defer rows.Close()
	var starts []int64
	for rows.Next() {
		var s int64
		if err = rows.Scan(&s); err != nil {
			h.t.Fatal(err)
		}
		starts = append(starts, s)
	}
	return starts
}

// expectedStarts expands the stored record of an event inside the stored horizon.
func (h *testHost) expectedStarts(calID, eventID string) []int64 {
	h.t.Helper()
	tx, err := h.app.store.db.Begin()
	if err != nil {
		h.t.Fatal(err)
	}
	defer tx.Rollback()
	c, err := calendarByID(tx, calID)
	if err != nil {
		h.t.Fatal(err)
	}
	ev, err := eventByID(tx, calID, eventID)
	if err != nil || ev == nil {
		h.t.Fatalf("event %s: %v", eventID, err)
	}
	from, to, err := horizonOf(tx)
	if err != nil {
		h.t.Fatal(err)
	}
	se, ok := seriesOf(c, eventID, ev)
	if !ok {
		return nil
	}
	rows, _ := expandEvent(se, from, to)
	var starts []int64
	for _, r := range rows {
		starts = append(starts, r.StartUTC)
	}
	return starts
}

func sameStarts(a, b []int64) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

func TestOccurrencesFollowEveryEventWrite(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "rows.sqlite"), "", false, "")
	org := h.register("Olga Organiser", "olga@example.org")
	guest := h.register("Gus Guest", "gus@example.org")
	cal := "olga@example.org"
	agree := func(id, step string) {
		t.Helper()
		got, want := h.occurrenceStarts(cal, id), h.expectedStarts(cal, id)
		check(t, len(want) > 0 && sameStarts(got, want), step+": occurrences equal the expansion of the record")
	}
	// a weekly series across the autumn clock change, with a guest
	series, _ := h.call("POST", primaryEvents(), org, object{"summary": "Weekly sync",
		"start": object{"dateTime": "2026-10-19T09:00:00", "timeZone": "Europe/Oslo"}, "end": object{"dateTime": "2026-10-19T09:30:00", "timeZone": "Europe/Oslo"},
		"recurrence": []string{"RRULE:FREQ=WEEKLY;COUNT=4"}, "attendees": []object{{"email": "gus@example.org"}}}, 200)
	id := str(series["id"])
	agree(id, "create")
	starts := h.occurrenceStarts(cal, id)
	check(t, len(starts) == 4, "four weekly occurrences")
	check(t, time.Unix(starts[0], 0).In(location("Europe/Oslo")).Hour() == 9 && time.Unix(starts[3], 0).In(location("Europe/Oslo")).Hour() == 9, "09:00 stays 09:00 across the clock change")
	check(t, h.count("SELECT COUNT(*) FROM event_attendees WHERE calendar_id=? AND event_id=?", cal, id) == 2, "organiser and guest rows")
	check(t, h.count("SELECT COUNT(*) FROM events WHERE calendar_id=? AND id=? AND rrule='FREQ=WEEKLY;COUNT=4' AND until_utc=? AND summary='Weekly sync' AND organizer=? AND attendee_count=2", cal, id, endlessUntil, cal) == 1, "columns follow the record")

	// the guest sees it in the primary calendar, reads it and replies
	list, _ := h.call("GET", primaryEvents()+"?timeMin=2026-10-01T00:00:00Z&timeMax=2026-11-30T00:00:00Z", guest, nil, 200)
	seen := false
	for _, ev := range objects(list["items"]) {
		seen = seen || str(ev["id"]) == id
	}
	check(t, seen, "the attendee sees the event in the primary calendar")
	h.call("GET", primaryEvents()+"/"+id, guest, nil, 200)
	h.call("PATCH", primaryEvents()+"/"+id, guest, object{"attendees": []object{{"email": "gus@example.org", "responseStatus": "accepted"}}}, 200)
	check(t, h.count("SELECT COUNT(*) FROM event_attendees WHERE calendar_id=? AND event_id=? AND email='gus@example.org' AND response='accepted'", cal, id) == 1, "reply reaches the attendee row")

	// the organiser moves the series an hour later
	h.call("PATCH", primaryEvents()+"/"+id, org, object{"start": object{"dateTime": "2026-10-19T10:00:00", "timeZone": "Europe/Oslo"}, "end": object{"dateTime": "2026-10-19T10:30:00", "timeZone": "Europe/Oslo"}}, 200)
	agree(id, "patch")
	check(t, h.occurrenceStarts(cal, id)[0] == starts[0]+3600, "occurrences moved with the event")

	// PUT without the rule: one occurrence
	h.call("PUT", primaryEvents()+"/"+id, org, object{"summary": "Once", "start": object{"dateTime": "2026-10-20T08:00:00", "timeZone": "Europe/Oslo"}, "end": object{"dateTime": "2026-10-20T09:00:00", "timeZone": "Europe/Oslo"}}, 200)
	agree(id, "put")
	check(t, len(h.occurrenceStarts(cal, id)) == 1, "a single event has one occurrence")
	check(t, h.count("SELECT COUNT(*) FROM event_attendees WHERE calendar_id=? AND event_id=?", cal, id) == 1, "only the owner row remains")

	// import by iCalUID, twice: one event
	body := object{"iCalUID": "imported-1@example.org", "summary": "Imported", "start": object{"date": "2026-11-02"}, "end": object{"date": "2026-11-04"}}
	imported, _ := h.call("POST", primaryEvents()+"/import", org, body, 200)
	h.call("POST", primaryEvents()+"/import", org, body, 200)
	check(t, h.count("SELECT COUNT(*) FROM events WHERE calendar_id=? AND ical_uid='imported-1@example.org' AND all_day=1", cal) == 1, "import upserts by iCalUID")
	agree(str(imported["id"]), "import")

	// a Google file import with a moved instance stores the master's EXDATE
	h.call("POST", "/api/import/google", org, object{"calendarId": "primary", "items": []object{
		{"id": "m", "iCalUID": "m@google", "summary": "Daily", "start": object{"dateTime": "2026-11-09T12:00:00", "timeZone": "Europe/Oslo"}, "end": object{"dateTime": "2026-11-09T12:15:00", "timeZone": "Europe/Oslo"}, "recurrence": []string{"RRULE:FREQ=DAILY;COUNT=3"}},
		{"id": "x", "recurringEventId": "m", "summary": "Daily (moved)", "originalStartTime": object{"dateTime": "2026-11-10T12:00:00", "timeZone": "Europe/Oslo"}, "start": object{"dateTime": "2026-11-10T15:00:00", "timeZone": "Europe/Oslo"}, "end": object{"dateTime": "2026-11-10T15:15:00", "timeZone": "Europe/Oslo"}},
	}}, 200)
	var master string
	if err := h.app.store.db.QueryRow("SELECT id FROM events WHERE calendar_id=? AND ical_uid='m@google'", cal).Scan(&master); err != nil {
		t.Fatal(err)
	}
	agree(master, "google import")
	check(t, len(h.occurrenceStarts(cal, master)) == 2, "the moved instance's original date is excluded from the master")

	// the guest declines by deleting; the organiser deletes
	team, _ := h.call("POST", "/calendar/v3/calendars", org, object{"summary": "Team"}, 200)
	teamEvents := "/calendar/v3/calendars/" + str(team["id"]) + "/events"
	meeting, _ := h.call("POST", teamEvents, org, object{"summary": "Team meeting", "start": object{"dateTime": "2026-11-03T13:00:00"}, "end": object{"dateTime": "2026-11-03T14:00:00"}, "attendees": []object{{"email": "gus@example.org"}}}, 200)
	h.call("DELETE", primaryEvents()+"/"+str(meeting["id"]), guest, nil, 204)
	check(t, h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND email='gus@example.org' AND response='declined'", str(meeting["id"])) == 1, "an attendee's delete is a decline")
	h.call("DELETE", teamEvents+"/"+str(meeting["id"]), org, nil, 204)
	check(t, h.count("SELECT COUNT(*) FROM occurrences WHERE event_id=?", str(meeting["id"]))+h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=?", str(meeting["id"])) == 0, "delete removes occurrences and attendees")

	// a calendar's deletion takes its events along; a zone change re-reads floating times
	h.call("POST", teamEvents, org, object{"summary": "Floating", "start": object{"dateTime": "2026-11-05T13:00:00"}, "end": object{"dateTime": "2026-11-05T14:00:00"}}, 200)
	before := h.count("SELECT start_utc FROM occurrences WHERE calendar_id=?", str(team["id"]))
	h.call("PATCH", "/calendar/v3/calendars/"+str(team["id"]), org, object{"timeZone": "America/New_York"}, 200)
	check(t, h.count("SELECT start_utc FROM occurrences WHERE calendar_id=?", str(team["id"])) == before, "a time stored with its offset keeps its instant when the calendar's zone changes")
	h.call("DELETE", "/calendar/v3/calendars/"+str(team["id"]), org, nil, 204)
	check(t, h.count("SELECT COUNT(*) FROM events WHERE calendar_id=?", str(team["id"]))+h.count("SELECT COUNT(*) FROM occurrences WHERE calendar_id=?", str(team["id"])) == 0, "a deleted calendar leaves no rows")
}

func TestBackfillFromLegacyRecords(t *testing.T) {
	file := filepath.Join(t.TempDir(), "legacy.sqlite")
	raw, err := sql.Open("sqlite", file)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = raw.Exec(legacyV1SQL + `
INSERT INTO users(email,record) VALUES('ola@example.org','{"name":"Ola","email":"ola@example.org","salt":"","hash":"","timeZone":"Europe/Oslo"}');
INSERT INTO calendars(id,record) VALUES('ola@example.org','{"id":"ola@example.org","summary":"Ola","acl":[],"timeZone":"Europe/Oslo"}');
INSERT INTO events(calendar_id,id,record) VALUES('ola@example.org','s1','{"id":"s1","summary":"Stand-up","status":"confirmed","iCalUID":"s1@calendar.local","start":{"dateTime":"2026-10-19T09:00:00+02:00","timeZone":"Europe/Oslo"},"end":{"dateTime":"2026-10-19T09:15:00+02:00","timeZone":"Europe/Oslo"},"recurrence":["RRULE:FREQ=DAILY;COUNT=10","EXDATE;TZID=Europe/Oslo:20261021T090000"],"organizer":{"email":"ola@example.org"},"attendees":[{"email":"ola@example.org","organizer":true,"responseStatus":"accepted"},{"email":"kari@example.org","responseStatus":"tentative"}]}');
INSERT INTO events(calendar_id,id,record) VALUES('ola@example.org','a1','{"id":"a1","summary":"Away","start":{"date":"2026-11-02"},"end":{"date":"2026-11-05"},"transparency":"transparent"}');`); err != nil {
		t.Fatal(err)
	}
	raw.Close()
	h := host(t, file, "", false, "")
	check(t, h.count("SELECT COUNT(*) FROM events WHERE id='e1' AND start_utc=0 AND rrule=''") == 1, "a record without times keeps zero columns")
	check(t, h.count("SELECT COUNT(*) FROM occurrences WHERE event_id='e1'") == 0, "and has no occurrences")
	start, _ := time.Parse(time.RFC3339, "2026-10-19T09:00:00+02:00")
	check(t, h.count("SELECT COUNT(*) FROM events WHERE id='s1' AND start_utc=? AND rrule='FREQ=DAILY;COUNT=10' AND zone='Europe/Oslo' AND ical_uid='s1@calendar.local' AND attendee_count=2", start.Unix()) == 1, "series columns backfilled")
	check(t, h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id='s1'") == 2 && h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id='s1' AND email='kari@example.org' AND response='tentative' AND external=1") == 1, "attendee rows backfilled")
	got := h.occurrenceStarts("ola@example.org", "s1")
	check(t, len(got) == 9 && sameStarts(got, h.expectedStarts("ola@example.org", "s1")), "nine occurrences (ten less the EXDATE)")
	check(t, h.count("SELECT COUNT(*) FROM occurrences WHERE event_id='a1' AND all_day=1 AND busy=0 AND local_date='2026-11-02' AND end_utc-start_utc=3*86400") == 1, "an all-day transparent event: one free three-day row")
	check(t, h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id='a1' AND email='ola@example.org'") == 1, "the owner of a personal calendar has a row for its events")
}

func TestMirrorCalendarUsesProjection(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "mirror.sqlite"), "", false, "")
	h.register("Mia Mirror", "mia@example.org")
	db := h.app.store.db
	if _, err := db.Exec(`INSERT INTO calendars(id,record) VALUES('google-1','{"external":true,"id":"google-1","summary":"Google · Demo","acl":[{"id":"user:mia@example.org","role":"reader","scope":{"type":"user","value":"mia@example.org"}}],"timeZone":"Europe/Oslo"}')`); err != nil {
		t.Fatal(err)
	}
	tx, err := db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	for _, ev := range []object{
		{"id": "series", "status": "confirmed", "start": object{"dateTime": "2026-10-25T09:00:00+01:00", "timeZone": "Europe/Oslo"}, "end": object{"dateTime": "2026-10-25T10:00:00+01:00", "timeZone": "Europe/Oslo"}, "recurrence": []string{"RRULE:FREQ=DAILY;COUNT=4"}, "attendees": []object{{"email": "mia@example.org"}}},
		{"id": "moved", "status": "confirmed", "recurringEventId": "series", "originalStartTime": object{"dateTime": "2026-10-26T09:00:00+01:00"}, "start": object{"dateTime": "2026-10-26T11:00:00+01:00"}, "end": object{"dateTime": "2026-10-26T12:00:00+01:00"}},
		{"id": "gone", "status": "cancelled", "recurringEventId": "series", "originalStartTime": object{"dateTime": "2026-10-27T09:00:00+01:00"}},
	} {
		if err = putMirrorRecord(tx, "google-1", str(ev["id"]), ev); err != nil {
			t.Fatal(err)
		}
	}
	if err = putMirror(tx, "google-1"); err != nil {
		t.Fatal(err)
	}
	if err = tx.Commit(); err != nil {
		t.Fatal(err)
	}
	oslo := location("Europe/Oslo")
	at := func(day, hour int) int64 { return time.Date(2026, 10, day, hour, 0, 0, 0, oslo).Unix() }
	check(t, sameStarts(h.occurrenceStarts("google-1", "series"), []int64{at(25, 9), at(28, 9)}), "the series without the moved and the cancelled date")
	check(t, sameStarts(h.occurrenceStarts("google-1", "moved"), []int64{at(26, 11)}), "the moved instance is its own row")
	check(t, h.count("SELECT COUNT(*) FROM occurrences WHERE event_id='gone'") == 0, "a cancelled instance has no row")
	check(t, h.count("SELECT COUNT(*) FROM event_attendees WHERE calendar_id='google-1'") == 0, "a mirror has no attendee rows")
	check(t, h.count("SELECT COUNT(*) FROM events WHERE calendar_id='google-1' AND id='series' AND start_utc=?", at(25, 9)) == 1, "mirror columns come from the projection")
	check(t, h.count("SELECT COUNT(*) FROM events WHERE id='series' AND json_array_length(record,'$.recurrence')=1") == 1, "the stored record is not changed by the projection")
}

func TestHorizonIsExtended(t *testing.T) {
	h := hostSized(t, filepath.Join(t.TempDir(), "horizon.sqlite"), "", false, "", "standard") // no demo data: only the 18-month horizon of the standard size
	org := h.register("Hal Horizon", "hal@example.org")
	ev, _ := h.call("POST", primaryEvents(), org, object{"summary": "Endless", "start": object{"dateTime": "2026-12-14T09:00:00", "timeZone": "Europe/Oslo"}, "end": object{"dateTime": "2026-12-14T09:30:00", "timeZone": "Europe/Oslo"}, "recurrence": []string{"RRULE:FREQ=WEEKLY"}}, 200)
	id := str(ev["id"])
	now := time.Now()
	maxStart := func() int64 { return int64(h.count("SELECT MAX(start_utc) FROM occurrences WHERE event_id=?", id)) }
	check(t, maxStart() > now.AddDate(0, 17, 0).Unix(), "a new series reaches 18 months ahead")
	extended, err := h.app.store.extendHorizon(now)
	check(t, err == nil && !extended, "nothing to extend while 12 months remain")
	// pretend the horizon was set long ago: it ends next month
	tx, err := h.app.store.db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	from, _, err := horizonOf(tx)
	if err == nil {
		err = setHorizon(tx, from, now.AddDate(0, 1, 0).Unix())
	}
	if err == nil {
		err = writeAllOccurrences(tx)
	}
	if err == nil {
		err = tx.Commit()
	}
	if err != nil {
		t.Fatal(err)
	}
	check(t, maxStart() < now.AddDate(0, 1, 0).Unix(), "the short horizon cuts the series")
	extended, err = h.app.store.extendHorizon(now)
	check(t, err == nil && extended, "startup extends a horizon with less than 12 months left")
	check(t, maxStart() > now.AddDate(0, 17, 0).Unix(), "the series reaches the new end")
	check(t, sameStarts(h.occurrenceStarts("hal@example.org", id), h.expectedStarts("hal@example.org", id)), "occurrences equal the expansion after the extension")
}

// countingDriver wraps the SQLite driver and records every statement's text.
type countingDriver struct {
	base driver.Driver
	mu   sync.Mutex
	sql  []string
}

func (d *countingDriver) record(query string) {
	d.mu.Lock()
	d.sql = append(d.sql, query)
	d.mu.Unlock()
}
func (d *countingDriver) reset() []string {
	d.mu.Lock()
	defer d.mu.Unlock()
	seen := d.sql
	d.sql = nil
	return seen
}
func (d *countingDriver) Open(name string) (driver.Conn, error) {
	c, err := d.base.Open(name)
	if err != nil {
		return nil, err
	}
	return &countingConn{c, d}, nil
}

type countingConn struct {
	driver.Conn
	d *countingDriver
}

func (c *countingConn) Prepare(query string) (driver.Stmt, error) {
	c.d.record(query)
	return c.Conn.Prepare(query)
}
func (c *countingConn) PrepareContext(ctx context.Context, query string) (driver.Stmt, error) {
	c.d.record(query)
	if p, ok := c.Conn.(driver.ConnPrepareContext); ok {
		return p.PrepareContext(ctx, query)
	}
	return c.Conn.Prepare(query)
}
func (c *countingConn) ExecContext(ctx context.Context, query string, args []driver.NamedValue) (driver.Result, error) {
	e, ok := c.Conn.(driver.ExecerContext)
	if !ok {
		return nil, driver.ErrSkip
	}
	c.d.record(query)
	return e.ExecContext(ctx, query, args)
}
func (c *countingConn) QueryContext(ctx context.Context, query string, args []driver.NamedValue) (driver.Rows, error) {
	q, ok := c.Conn.(driver.QueryerContext)
	if !ok {
		return nil, driver.ErrSkip
	}
	c.d.record(query)
	return q.QueryContext(ctx, query, args)
}
func (c *countingConn) BeginTx(ctx context.Context, opts driver.TxOptions) (driver.Tx, error) {
	if b, ok := c.Conn.(driver.ConnBeginTx); ok {
		return b.BeginTx(ctx, opts)
	}
	return c.Conn.Begin()
}

var registerCounting sync.Once
var counting = &countingDriver{}

func TestLegacyRequestDoesNotLoadEvents(t *testing.T) {
	registerCounting.Do(func() {
		probe, err := sql.Open("sqlite", ":memory:")
		if err != nil {
			t.Fatal(err)
		}
		counting.base = probe.Driver()
		probe.Close()
		sql.Register("sqlite-counting", counting)
	})
	s, err := openStoreWith("sqlite-counting", filepath.Join(t.TempDir(), "count.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.db.Close() })
	if err = s.initialize("", false); err != nil {
		t.Fatal(err)
	}
	h := &testHost{t: t, app: &application{store: s, assets: t.TempDir()}}
	h.server = httptest.NewServer(h.app)
	t.Cleanup(h.server.Close)
	cookie := h.register("Cora Count", "cora@example.org")
	// 20 000 events in Cora's calendar, written as rows with their columns
	if _, err = s.db.Exec(`WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM n WHERE i < 19999)
INSERT INTO events(calendar_id,id,record,start_utc,end_utc,until_utc,summary)
SELECT 'cora@example.org', 'bulk'||i, json_object('id','bulk'||i,'summary','Bulk '||i,'status','confirmed',
 'start',json_object('dateTime',strftime('%Y-%m-%dT%H:%M:%SZ',1790035200+i*3600,'unixepoch')),
 'end',json_object('dateTime',strftime('%Y-%m-%dT%H:%M:%SZ',1790037000+i*3600,'unixepoch'))),
 1790035200+i*3600, 1790037000+i*3600, 1790037000+i*3600, 'Bulk '||i FROM n`); err != nil {
		t.Fatal(err)
	}
	check(t, h.count("SELECT COUNT(*) FROM events WHERE calendar_id='cora@example.org'") == 20000, "20 000 events")
	touchesEvents := regexp.MustCompile(`(?i)\b(from|join|into|update)\s+events\b`)
	readers := func(statements []string) []string {
		var hits []string
		for _, q := range statements {
			if touchesEvents.MatchString(q) {
				hits = append(hits, q)
			}
		}
		return hits
	}
	counting.reset()
	list, _ := h.call("GET", "/calendar/v3/users/me/calendarList", cookie, nil, 200)
	check(t, len(objects(list["items"])) == 1, "the calendar list answers")
	statements := counting.reset()
	check(t, len(statements) > 0, "the wrapped driver sees the request's statements")
	if hits := readers(statements); len(hits) > 0 {
		t.Fatalf("a calendar-list request read the events table: %v", hits)
	}
	// a one-day range reads only that day's rows, and the counter sees the events query
	day, _ := h.call("GET", primaryEvents()+"?timeMin=2026-09-22T00:00:00Z&timeMax=2026-09-23T00:00:00Z", cookie, nil, 200)
	check(t, len(readers(counting.reset())) > 0, "an event list does read events")
	check(t, len(objects(day["items"])) == 24, "a day of hourly events")
}
