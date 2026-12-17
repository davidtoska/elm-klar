package main

import (
	"encoding/json"
	"strconv"
	"testing"
	"time"
)

const (
	roomA     = "room-oslo-01@rooms.example.test"
	roomB     = "room-oslo-02@rooms.example.test"
	roomAppr  = "room-oslo-03@rooms.example.test"
	roomRestr = "room-oslo-04@rooms.example.test"
	roomSmall = "room-oslo-05@rooms.example.test"
)

// roomHost is viewHost plus one site and five rooms: two open, one on approval, one
// restricted to Finance and one with two seats.
func roomHost(t *testing.T) viewPeople {
	t.Helper()
	p := viewHost(t)
	db := p.h.app.store.db
	if _, err := db.Exec("INSERT INTO sites(id,name,city,zone,country) VALUES('oslo','Oslo','Oslo','Europe/Oslo','NO')"); err != nil {
		t.Fatal(err)
	}
	rooms := []struct {
		id, name, policy, departments string
		capacity, max                 int
	}{{roomA, "Galdhøpiggen", "open", "", 8, 0}, {roomB, "Blåmann", "open", "", 8, 0}, {roomAppr, "Lofoten", "approval", "", 12, 240},
		{roomRestr, "Preikestolen", "restricted", "Finance", 8, 0}, {roomSmall, "Glittertind", "open", "", 2, 0}}
	for i, r := range rooms {
		if _, err := db.Exec("INSERT INTO resources(id,name,site_id,floor,capacity,features,policy,departments,max_minutes) VALUES(?,?,?,?,?,?,?,?,?)",
			r.id, r.name, "oslo", 1+i/4, r.capacity, "video", r.policy, r.departments, r.max); err != nil {
			t.Fatal(err)
		}
	}
	return p
}

func mustJSON(v any) string {
	raw, _ := json.Marshal(v)
	return string(raw)
}

func inRoom(room, title string, extra object) object {
	body := meeting(title, object{"rooms": []string{room}})
	for k, v := range extra {
		body[k] = v
	}
	return body
}

func TestNoRoomDoubleBooked(t *testing.T) {
	p := roomHost(t)
	first := obj(p.write("POST", "/api/events", p.olga, inRoom(roomA, "First", nil), 201)["event"])
	check(t, len(objects(first["rooms"])) == 1, "the editor view lists the room")
	// writer 1: the new API
	busy := p.write("POST", "/api/events", p.gus, inRoom(roomA, "Second", nil), 409)
	check(t, busy["code"] == "roomBusy" && obj(busy["fields"])["rooms.0"] != nil, "the new API answers 409 roomBusy on rooms.0")
	// writer 2: an edit that moves another meeting into the taken hour
	other := obj(p.write("POST", "/api/events", p.gus, inRoom(roomA, "Third", object{"start": "2027-03-10T12:00", "end": "2027-03-10T13:00"}), 201)["event"])
	p.write("PATCH", "/api/events/gus@example.org/"+str(other["id"]), p.gus, inRoom(roomA, "Third", object{"version": other["version"]}), 409)
	// writer 3: the legacy route, in its own shape
	status, answer, _ := p.h.send("POST", primaryEvents(), p.gus, nil, mustJSON(timed("Legacy", "2027-03-10T10:30:00", "2027-03-10T11:30:00",
		object{"attendees": []object{{"email": roomA, "resource": true, "responseStatus": "accepted"}}})))
	check(t, status == 409 && obj(answer["error"])["code"] == float64(409), "the legacy route answers 409 in the Google shape")
	// writer 4: an import stores the room as declined
	tx, err := p.h.app.store.db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback()
	cal, err := calendarByID(tx, "gus@example.org")
	if err != nil || cal == nil {
		t.Fatal("no calendar", err)
	}
	plan := &roomPlan{lenient: true}
	release := planRooms(tx, plan)
	ev := object{"id": "imported1", "summary": "Imported", "status": "confirmed", "organizer": object{"email": "gus@example.org"},
		"start": object{"dateTime": "2027-03-10T10:00:00+01:00", "timeZone": "Europe/Oslo"}, "end": object{"dateTime": "2027-03-10T11:00:00+01:00", "timeZone": "Europe/Oslo"},
		"attendees": []object{{"email": roomA, "resource": true, "responseStatus": "accepted"}}}
	if err = putEvent(tx, cal, ev); err != nil {
		t.Fatal(err)
	}
	release()
	var response string
	_ = tx.QueryRow("SELECT response FROM event_attendees WHERE event_id='imported1' AND email=?", roomA).Scan(&response)
	check(t, response == "declined" && len(plan.declined) == 1, "an import declines the room")
	tx.Rollback()
	clashes := p.h.count(`SELECT COUNT(*) FROM event_attendees a JOIN occurrences o ON o.calendar_id=a.calendar_id AND o.event_id=a.event_id
JOIN event_attendees b ON b.email=a.email AND b.is_resource=1 AND b.response='accepted' AND (b.calendar_id<>a.calendar_id OR b.event_id<>a.event_id)
JOIN occurrences q ON q.calendar_id=b.calendar_id AND q.event_id=b.event_id
WHERE a.is_resource=1 AND a.response='accepted' AND o.busy=1 AND q.busy=1 AND q.start_utc<o.end_utc AND o.start_utc<q.end_utc`)
	check(t, clashes == 0, "no room is busy twice")
}

func TestRoomBusyListsClashesAndAlternatives(t *testing.T) {
	p := roomHost(t)
	p.write("POST", "/api/events", p.olga, inRoom(roomA, "Taken", object{"rrule": "FREQ=WEEKLY;COUNT=3"}), 201)
	busy := p.write("POST", "/api/events", p.gus, inRoom(roomA, "Wants it", object{"rrule": "FREQ=WEEKLY;COUNT=2"}), 409)
	current := obj(busy["current"])
	clashes := objects(current["clashes"])
	check(t, len(clashes) == 2 && clashes[0]["date"] == "2027-03-10" && clashes[1]["date"] == "2027-03-17", "both dates are listed")
	alternatives := objects(current["alternatives"])
	ids := map[string]bool{}
	for _, a := range alternatives {
		ids[str(a["id"])] = true
	}
	check(t, ids[roomB] && !ids[roomA], "Blåmann is offered, the taken room is not")
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE summary='Wants it'") == 0, "a refusal stores nothing")
}

func TestRecurringBookingSkipsListedDates(t *testing.T) {
	p := roomHost(t)
	p.write("POST", "/api/events", p.olga, inRoom(roomA, "One-off", object{"start": "2027-03-17T10:00", "end": "2027-03-17T11:00"}), 201)
	series := inRoom(roomA, "Weekly", object{"rrule": "FREQ=WEEKLY;COUNT=3"})
	p.write("POST", "/api/events", p.gus, series, 409)
	series["skipRoomOn"] = []string{"2027-03-17"}
	ev := obj(p.write("POST", "/api/events", p.gus, series, 201)["event"])
	check(t, p.h.count("SELECT COUNT(*) FROM occurrence_responses WHERE event_id=? AND email=? AND response='declined'", ev["id"], roomA) == 1, "one skipped date has a declined row")
	check(t, len(p.starts(str(ev["id"]))) == 3, "all three dates stay in the series")
}

func TestRoomBeyondHorizonRefused(t *testing.T) {
	p := roomHost(t)
	far := p.write("POST", "/api/events", p.olga, inRoom(roomA, "Far", object{"start": "2031-03-10T10:00", "end": "2031-03-10T11:00"}), 422)
	check(t, far["code"] == "tooFarAhead", "R1 tooFarAhead")
}

func TestHorizonExtensionKeepsNoDoubleBooking(t *testing.T) {
	p := roomHost(t)
	db := p.h.app.store.db
	// two weekly series in one room that were stored when the horizon ended earlier
	a := obj(p.write("POST", "/api/events", p.olga, inRoom(roomA, "Early", object{"rrule": "FREQ=WEEKLY;COUNT=200"}), 201)["event"])
	b := obj(p.write("POST", "/api/events", p.gus, inRoom(roomB, "Later", object{"rrule": "FREQ=WEEKLY;COUNT=200"}), 201)["event"])
	if _, err := db.Exec("UPDATE event_attendees SET email=? WHERE event_id=? AND is_resource=1", roomA, b["id"]); err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec("UPDATE metadata SET value=? WHERE key='occurrence_horizon'", strconv.FormatInt(time.Date(2027, 6, 1, 0, 0, 0, 0, time.UTC).Unix(), 10)); err != nil {
		t.Fatal(err)
	}
	tx, err := db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	if err = resolveHorizonClashes(tx, time.Date(2027, 6, 1, 0, 0, 0, 0, time.UTC).Unix(), time.Now()); err != nil {
		t.Fatal(err)
	}
	if err = tx.Commit(); err != nil {
		t.Fatal(err)
	}
	_ = a
	check(t, p.h.count("SELECT COUNT(*) FROM occurrence_responses WHERE event_id=? AND email=? AND response='declined'", b["id"], roomA) > 0, "the later event loses the room on the clashing dates")
	check(t, p.h.count("SELECT COUNT(*) FROM occurrence_responses WHERE event_id=?", a["id"]) == 0, "the earlier event keeps it")
}

func TestRoomPolicyApprovalAndRestricted(t *testing.T) {
	p := roomHost(t)
	restricted := p.write("POST", "/api/events", p.olga, inRoom(roomRestr, "Closed", nil), 403)
	check(t, restricted["code"] == "roomRestricted", "a restricted room refuses another department")
	long := p.write("POST", "/api/events", p.olga, inRoom(roomAppr, "Long", object{"end": "2027-03-10T16:00"}), 422)
	check(t, obj(long["fields"])["rooms.0"] != nil, "longer than the room allows")
	ev := obj(p.write("POST", "/api/events", p.olga, inRoom(roomAppr, "Request", nil), 201)["event"])
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND email=? AND response='needsAction'", ev["id"], roomAppr) == 1, "an approval room waits")
	unknown := p.write("POST", "/api/events", p.olga, inRoom("room-nowhere", "X", nil), 422)
	check(t, obj(unknown["fields"])["rooms.0"] != nil, "an unknown room is a field problem")
}

func TestRoomCapacityIsAWarning(t *testing.T) {
	p := roomHost(t)
	body := inRoom(roomSmall, "Crowded", object{"guests": []object{{"email": "gus@example.org"}, {"email": "rita@example.org"}}})
	answer := p.write("POST", "/api/events", p.olga, body, 201)
	found := false
	for _, w := range objects(answer["warnings"]) {
		found = found || w["code"] == "roomTooSmall"
	}
	check(t, found, "capacity below the head count is a warning")
}

func TestPendingRequestDoesNotBlock(t *testing.T) {
	p := roomHost(t)
	p.write("POST", "/api/events", p.olga, inRoom(roomAppr, "Request", nil), 201)
	p.write("POST", "/api/events", p.gus, inRoom(roomAppr, "Another request", nil), 201)
	free, _ := p.h.call("GET", "/api/rooms/free?from="+strconv.FormatInt(time.Date(2027, 3, 10, 9, 0, 0, 0, time.UTC).UnixMilli(), 10)+"&to="+strconv.FormatInt(time.Date(2027, 3, 10, 10, 0, 0, 0, time.UTC).UnixMilli(), 10), p.olga, nil, 200)
	ids := map[string]bool{}
	for _, r := range objects(free["items"]) {
		ids[str(r["id"])] = true
	}
	check(t, ids[roomAppr], "a room with only pending requests is free")
	taken, _ := p.h.call("GET", "/api/rooms/free?seats=1&from="+strconv.FormatInt(time.Date(2027, 3, 10, 9, 0, 0, 0, time.UTC).UnixMilli(), 10)+"&to="+strconv.FormatInt(time.Date(2027, 3, 10, 10, 0, 0, 0, time.UTC).UnixMilli(), 10), p.olga, nil, 200)
	check(t, len(objects(taken["items"])) == 5, "five rooms are free")
	p.write("POST", "/api/events", p.olga, inRoom(roomA, "Real", nil), 201)
	tree, _ := p.h.call("GET", "/api/rooms/tree?from="+strconv.FormatInt(time.Date(2027, 3, 10, 9, 0, 0, 0, time.UTC).UnixMilli(), 10)+"&to="+strconv.FormatInt(time.Date(2027, 3, 10, 10, 0, 0, 0, time.UTC).UnixMilli(), 10), p.olga, nil, 200)
	sites := objects(tree["sites"])
	check(t, len(sites) == 1 && len(objects(sites[0]["floors"])) == 2, "the tree has one site and two floors")
	busyUntil := 0
	for _, f := range objects(sites[0]["floors"]) {
		for _, r := range objects(f["rooms"]) {
			if r["busyUntilMs"] != nil {
				busyUntil++
			}
		}
	}
	check(t, busyUntil == 1, "one room is busy in the tree")
}
