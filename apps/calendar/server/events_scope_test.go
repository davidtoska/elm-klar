package main

import (
	"encoding/json"
	"strconv"
	"testing"
	"time"
)

// keyed sends a new-API write with a given Idempotency-Key.
func (p viewPeople) keyed(method, path, cookie, key string, body any, status int) object {
	p.h.t.Helper()
	raw, _ := json.Marshal(body)
	got, answer, _ := p.h.send(method, path, cookie, jsonKey(key), string(raw))
	if got != status {
		p.h.t.Fatalf("%s %s: got %d, want %d: %v", method, path, got, status, answer)
	}
	return answer
}

// starts are the occurrence starts (Unix seconds) of an event.
func (p viewPeople) starts(id string) []int64 {
	p.h.t.Helper()
	rows, err := p.h.app.store.db.Query("SELECT start_utc FROM occurrences WHERE event_id=? AND busy=1 ORDER BY start_utc", id)
	if err != nil {
		p.h.t.Fatal(err)
	}
	defer rows.Close()
	var found []int64
	for rows.Next() {
		var s int64
		if err = rows.Scan(&s); err != nil {
			p.h.t.Fatal(err)
		}
		found = append(found, s)
	}
	return found
}

func (p viewPeople) version(id string) float64 {
	edit, _ := p.h.call("GET", "/api/events/olga@example.org/"+id+"/edit", p.olga, nil, 200)
	return edit["version"].(float64)
}

// standup is a weekly series of six Wednesdays from 10 March 2027, 10:00 Oslo, with Gus.
func standup(p viewPeople) (string, []int64) {
	ev := obj(p.write("POST", "/api/events", p.olga, meeting("Stand-up", object{"rrule": "FREQ=WEEKLY;COUNT=6", "guests": []object{{"email": "gus@example.org"}}}), 201)["event"])
	id := str(ev["id"])
	starts := p.starts(id)
	if len(starts) != 6 {
		p.h.t.Fatalf("six occurrences, got %d", len(starts))
	}
	return id, starts
}

func ms(s int64) int64 { return s * 1000 }

func TestScopeThisAddsExdateAndException(t *testing.T) {
	p := viewHost(t)
	id, starts := standup(p)
	path := "/api/events/olga@example.org/" + id
	got := obj(p.write("PATCH", path, p.olga, meeting("Stand-up", object{"scope": "this", "originalStartMs": ms(starts[1]), "version": 0,
		"start": "2027-03-17T11:00", "end": "2027-03-17T12:00", "guests": []object{{"email": "gus@example.org"}}}), 200)["event"])
	check(t, got["start"] == "2027-03-17T11:00" && got["rrule"] == "", "the answer is the exception")
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE id=? AND record LIKE '%EXDATE%'", id) == 1, "the master has an EXDATE")
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE series_id=? AND original_start_utc=? AND start_utc=?", id, starts[1], starts[1]+3600) == 1, "one exception, an hour later")
	week := p.occurrences(p.olga, "from=2027-03-15&to=2027-03-21&zone=Europe/Oslo")
	check(t, len(week) == 1 && week[0]["title"] == "Stand-up" && week[0]["startMs"] == float64((starts[1]+3600)*1000), "the occurrence list shows the moved one")
	left := p.starts(id)
	check(t, len(left) == 5 && left[1] == starts[2], "the master no longer has that date; next week is unmoved")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='gus@example.org' AND code='event.timeChanged'") == 1, "the guest is asked again")
}

func TestScopeThisOnExistingException(t *testing.T) {
	p := viewHost(t)
	id, starts := standup(p)
	path := "/api/events/olga@example.org/" + id
	body := func(hour string, version float64) object {
		return meeting("Stand-up", object{"scope": "this", "originalStartMs": ms(starts[1]), "version": version,
			"start": "2027-03-17T" + hour + ":00", "end": "2027-03-17T" + hour + ":30"})
	}
	p.write("PATCH", path, p.olga, body("11", 0), 200)
	p.write("PATCH", path, p.olga, body("13", p.version(id)), 200)
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE series_id=?", id) == 1, "still one exception")
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE series_id=? AND start_utc=? AND version=1", id, starts[1]+3*3600) == 1, "the exception was patched")
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE id=? AND (LENGTH(record)-LENGTH(REPLACE(record,'EXDATE','')))/6=1", id) == 1, "one EXDATE, not two")
	p.write("DELETE", path+"?scope=this&originalStartMs="+strconv.FormatInt(ms(starts[2]), 10), p.olga, nil, 200)
	check(t, len(p.starts(id)) == 4, "delete this: the occurrence is gone, the others stay")
}

func TestScopeFollowingSplitsSeries(t *testing.T) {
	p := viewHost(t)
	id, starts := standup(p)
	path := "/api/events/olga@example.org/" + id
	p.write("PATCH", path, p.olga, meeting("Stand-up", object{"scope": "this", "originalStartMs": ms(starts[4]), "version": 0,
		"start": "2027-04-07T14:00", "end": "2027-04-07T15:00"}), 200)
	got := obj(p.write("PATCH", path, p.olga, meeting("Stand-up", object{"scope": "following", "originalStartMs": ms(starts[2]), "version": p.version(id),
		"start": "2027-03-24T09:00", "end": "2027-03-24T10:00", "rrule": "FREQ=WEEKLY;COUNT=6"}), 200)["event"])
	newID := str(got["id"])
	check(t, newID != id, "a new series")
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE id=? AND rrule LIKE '%UNTIL=20270323%'", id) == 1, "the master ends the day before")
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE calendar_id='olga@example.org' AND rrule<>'' AND status<>'cancelled'") == 2, "two series")
	check(t, len(p.starts(id)) == 2, "the master keeps the first two")
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE series_id=? AND original_start_utc=?", newID, starts[4]) == 1, "the later exception moved to the new series")
	p.write("DELETE", path+"?scope=following&originalStartMs="+strconv.FormatInt(ms(starts[1]), 10), p.olga, nil, 200)
	check(t, len(p.starts(id)) == 1, "delete following: only the UNTIL step")
}

func TestScopeFollowingKeepsCount(t *testing.T) {
	p := viewHost(t)
	id, starts := standup(p)
	got := obj(p.write("PATCH", "/api/events/olga@example.org/"+id, p.olga, meeting("Stand-up", object{"scope": "following", "originalStartMs": ms(starts[2]), "version": 0,
		"start": "2027-03-24T10:00", "end": "2027-03-24T10:30", "rrule": "FREQ=WEEKLY;COUNT=6"}), 200)["event"])
	check(t, got["rrule"] == "FREQ=WEEKLY;COUNT=4", "COUNT is the old count minus the dates before: "+str(got["rrule"]))
	check(t, len(p.starts(id))+len(p.starts(str(got["id"]))) == 6, "six occurrences in all")
}

func TestScopeAllShiftsAndDropsOrphans(t *testing.T) {
	p := viewHost(t)
	id, starts := standup(p)
	path := "/api/events/olga@example.org/" + id
	p.write("PATCH", path, p.olga, meeting("Stand-up", object{"scope": "this", "originalStartMs": ms(starts[1]), "version": 0,
		"start": "2027-03-17T11:00", "end": "2027-03-17T12:00"}), 200)
	// Drag the fourth occurrence (31 March, after the clock change) an hour later, with a
	// rule that now falls on Wednesdays every second week.
	p.write("PATCH", path, p.olga, meeting("Stand-up", object{"scope": "all", "originalStartMs": ms(starts[3]), "version": p.version(id),
		"start": "2027-03-31T11:00", "end": "2027-03-31T12:00", "rrule": "FREQ=WEEKLY;INTERVAL=2;COUNT=3"}), 200)
	after := p.starts(id)
	check(t, len(after) == 3 && after[0] == starts[0]+3600, "the series starts at 11:00 Oslo")
	check(t, len(after) == 3 && after[2]-after[1] == 14*86400-3600, "11:00 stays 11:00 across the clock change")
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE series_id=?", id) == 0, "the exception the rule no longer produces is gone")
	check(t, p.h.count("SELECT COUNT(*) FROM audit_log WHERE action='event.delete' AND json_extract(detail,'$.series')=?", id) == 1, "and audited")
}

func TestDeleteCancelsAndUndoRestores(t *testing.T) {
	p := viewHost(t)
	ev := obj(p.write("POST", "/api/events", p.olga, meeting("Lunch", nil), 201)["event"])
	path := "/api/events/olga@example.org/" + str(ev["id"])
	p.keyed("DELETE", path, p.olga, "del-1", nil, 200)
	check(t, len(p.starts(str(ev["id"]))) == 0, "cancelled")
	p.keyed("PATCH", path, p.gus, "undo-x", object{"undoOf": "del-1"}, 404)
	back := obj(p.keyed("PATCH", path, p.olga, "undo-1", object{"undoOf": "del-1"}, 200)["event"])
	check(t, back["status"] == "confirmed", "Undo restores the status")
	check(t, len(p.starts(str(ev["id"]))) == 1, "and the occurrence is busy again")
	p.keyed("PATCH", path, p.olga, "undo-2", object{"undoOf": "nothing"}, 422)
	created := p.keyed("POST", "/api/events", p.olga, "make-1", meeting("Oops", nil), 201)
	id := str(obj(created["event"])["id"])
	p.keyed("PATCH", "/api/events/olga@example.org/"+id, p.olga, "undo-3", object{"undoOf": "make-1"}, 200)
	check(t, len(p.starts(id)) == 0, "Undo of a quick create cancels it")
}

func TestUndoRestoresRepliesAndRemovesNotifications(t *testing.T) {
	p := viewHost(t)
	guests := []object{{"email": "gus@example.org"}}
	ev := obj(p.write("POST", "/api/events", p.olga, meeting("Sync", object{"guests": guests}), 201)["event"])
	id := str(ev["id"])
	p.h.call("PATCH", primaryEvents()+"/"+id, p.gus, object{"attendees": []object{{"email": "gus@example.org", "responseStatus": "accepted"}}}, 200)
	reply := func() string {
		var r string
		p.h.app.store.db.QueryRow("SELECT response FROM event_attendees WHERE event_id=? AND email='gus@example.org'", id).Scan(&r)
		return r
	}
	path := "/api/events/olga@example.org/" + id
	p.keyed("PATCH", path, p.olga, "move-1", meeting("Sync", object{"guests": guests, "version": p.version(id), "start": "2027-03-10T12:00", "end": "2027-03-10T13:00"}), 200)
	check(t, reply() == "needsAction", "the move asks again")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE cause='move-1'") == 1, "and notifies")
	back := obj(p.keyed("PATCH", path, p.olga, "undo-1", object{"undoOf": "move-1"}, 200)["event"])
	check(t, back["start"] == "2027-03-10T10:00", "Undo restores the time")
	check(t, reply() == "accepted", "and the reply")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE cause='move-1'") == 0, "and removes the unread notification")
}

func TestUndoExpires(t *testing.T) {
	p := viewHost(t)
	ev := obj(p.write("POST", "/api/events", p.olga, meeting("Late", nil), 201)["event"])
	path := "/api/events/olga@example.org/" + str(ev["id"])
	p.keyed("DELETE", path, p.olga, "del-1", nil, 200)
	p.h.app.now = func() time.Time { return time.Now().Add(61 * time.Second) }
	gone := p.keyed("PATCH", path, p.olga, "undo-1", object{"undoOf": "del-1"}, 410)
	check(t, gone["code"] == "undoExpired", "after 60 seconds Undo is refused")
}

// TestOccurrenceSaysMovedFromAndUnsupported: a changed occurrence carries its original start, and a
// series whose rule the expander does not read is flagged with the raw rule (N10, plan 5 B).
func TestOccurrenceSaysMovedFromAndUnsupported(t *testing.T) {
	p := viewHost(t)
	id, starts := standup(p)
	p.write("PATCH", "/api/events/olga@example.org/"+id, p.olga, meeting("Stand-up", object{"scope": "this", "originalStartMs": ms(starts[1]), "version": 0,
		"start": "2027-03-17T11:00", "end": "2027-03-17T12:00", "guests": []object{{"email": "gus@example.org"}}}), 200)
	week := p.occurrences(p.olga, "from=2027-03-15&to=2027-03-21&zone=Europe/Oslo")
	check(t, len(week) == 1 && week[0]["moved"] == true && week[0]["originalStartMs"] == float64(ms(starts[1])), "the moved occurrence says where it was")
	plain := p.occurrences(p.olga, "from=2027-03-22&to=2027-03-28&zone=Europe/Oslo")
	check(t, len(plain) == 1 && plain[0]["originalStartMs"] == nil && plain[0]["unsupported"] == nil, "an ordinary occurrence says neither")

	p.h.call("POST", primaryEvents(), p.olga, timed("Week review", "2027-05-17T09:00:00", "2027-05-17T09:30:00",
		object{"recurrence": []string{"RRULE:FREQ=YEARLY;BYWEEKNO=20;BYDAY=MO"}}), 200)
	odd := p.occurrences(p.olga, "from=2027-05-17&to=2027-05-17&zone=Europe/Oslo")
	check(t, len(odd) == 1 && odd[0]["unsupported"] == true && odd[0]["rule"] == "FREQ=YEARLY;BYWEEKNO=20;BYDAY=MO", "the unread rule is flagged with its text")
}
