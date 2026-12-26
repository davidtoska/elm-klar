package main

import (
	"encoding/json"
	"strconv"
	"sync/atomic"
	"testing"
)

var writeKeys atomic.Int64

// write sends one new-API write with a fresh Idempotency-Key and checks the status.
func (p viewPeople) write(method, path, cookie string, body any, status int) object {
	p.h.t.Helper()
	raw, _ := json.Marshal(body)
	got, answer, _ := p.h.send(method, path, cookie, jsonKey("k"+strconv.FormatInt(writeKeys.Add(1), 10)), string(raw))
	if got != status {
		p.h.t.Fatalf("%s %s: got %d, want %d: %v", method, path, got, status, answer)
	}
	return answer
}

func meeting(title string, extra object) object {
	body := object{"title": title, "start": "2027-03-10T10:00", "end": "2027-03-10T11:00", "zone": "Europe/Oslo"}
	for k, v := range extra {
		body[k] = v
	}
	return body
}

func TestCreateEventValidation(t *testing.T) {
	p := viewHost(t)
	bad := p.write("POST", "/api/events", p.olga, object{"title": " ", "start": "2027-03-10T10:00", "end": "2027-03-10T10:02", "zone": "Europe/Oslo",
		"rrule": "FREQ=DAILY;COUNT=800", "guests": []object{{"email": "not an address"}, {"group": "team:Nobody"}}}, 422)
	fields := obj(bad["fields"])
	for _, key := range []string{"title", "end", "rrule", "guests.0", "guests.1"} {
		check(t, fields[key] != nil, "the field is named: "+key)
	}
	zone := p.write("POST", "/api/events", p.olga, meeting("Z", object{"zone": "Mars/Base"}), 422)
	check(t, obj(zone["fields"])["zone"] != nil, "an unknown zone")
	rule := p.write("POST", "/api/events", p.olga, meeting("R", object{"rrule": "FREQ=SOMETIMES"}), 422)
	check(t, obj(rule["fields"])["rrule"] != nil, "a rule that does not parse")
	foreign := p.write("POST", "/api/events", p.eve, meeting("F", object{"calendarId": "olga@example.org"}), 422)
	check(t, obj(foreign["fields"])["calendarId"] != nil, "a calendar without write access")
	allDay := p.write("POST", "/api/events", p.olga, object{"title": "Away", "allDay": true, "from": "2027-03-12", "to": "2027-03-10"}, 422)
	check(t, obj(allDay["fields"])["to"] != nil, "an all-day range that ends before it starts")
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE summary IN ('Z','R','F','Away')") == 0, "nothing stored")
	ok := p.write("POST", "/api/events", p.olga, object{"title": "Away", "allDay": true, "from": "2027-03-10", "to": "2027-03-12", "eventType": "outOfOffice"}, 201)
	ev := obj(ok["event"])
	check(t, ev["from"] == "2027-03-10" && ev["to"] == "2027-03-12" && ev["allDay"] == true && ev["eventType"] == "outOfOffice", "inclusive dates round-trip")
	check(t, ok["warnings"] != nil, "the answer has warnings")
}

func TestWallClockToUtcInEventZone(t *testing.T) {
	p := viewHost(t)
	got := p.write("POST", "/api/events", p.olga, meeting("Call", object{"zone": "America/New_York"}), 201)
	ev := obj(got["event"])
	check(t, ev["start"] == "2027-03-10T10:00" && ev["zone"] == "America/New_York" && ev["version"] == float64(0), "the editor reads its own wall clock")
	// 10:00 in New York on 10 March 2027 is EST (UTC-5): 15:00 UTC.
	check(t, p.h.count("SELECT start_utc FROM events WHERE id=?", str(ev["id"])) == 1804690800, "stored as 15:00 UTC")
	summer := p.write("POST", "/api/events", p.olga, meeting("Late", object{"zone": "America/New_York", "start": "2027-03-15T10:00", "end": "2027-03-15T10:30"}), 201)
	check(t, p.h.count("SELECT start_utc FROM events WHERE id=?", str(obj(summer["event"])["id"])) == 1805119200, "after the change to EDT: 14:00 UTC")
	edit, _ := p.h.call("GET", "/api/events/olga@example.org/"+str(ev["id"])+"/edit", p.olga, nil, 200)
	check(t, edit["start"] == "2027-03-10T10:00" && edit["end"] == "2027-03-10T11:00", "the edit read gives the wall clock back")
}

func TestPatchConflictReturnsCurrent(t *testing.T) {
	p := viewHost(t)
	ev := obj(p.write("POST", "/api/events", p.olga, meeting("Plan", nil), 201)["event"])
	path := "/api/events/olga@example.org/" + str(ev["id"])
	first := obj(p.write("PATCH", path, p.olga, meeting("Plan v2", object{"version": 0}), 200)["event"])
	check(t, first["version"] == float64(1) && first["title"] == "Plan v2", "the first save wins")
	conflict := p.write("PATCH", path, p.olga, meeting("Plan stale", object{"version": 0}), 409)
	check(t, conflict["code"] == "conflict" && obj(conflict["current"])["title"] == "Plan v2" && obj(conflict["current"])["version"] == float64(1), "409 with the stored version")
	missing := p.write("PATCH", path, p.olga, meeting("No version", nil), 422)
	check(t, obj(missing["fields"])["version"] != nil, "a PATCH needs its version")
	p.write("DELETE", path+"?version=0", p.olga, nil, 409)
	gone := obj(p.write("DELETE", path+"?version=1", p.olga, nil, 200)["event"])
	check(t, gone["status"] == "cancelled", "DELETE cancels")
	check(t, p.h.count("SELECT COUNT(*) FROM occurrences WHERE event_id=? AND busy=1", str(ev["id"])) == 0, "a cancelled event is not busy")
}

func TestTimeChangeResetsRepliesAndNotifies(t *testing.T) {
	p := viewHost(t)
	guests := []object{{"email": "gus@example.org"}}
	ev := obj(p.write("POST", "/api/events", p.olga, meeting("Sync", object{"guests": guests}), 201)["event"])
	id := str(ev["id"])
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='gus@example.org' AND code='event.invited' AND entity_id=?", id) == 1, "the guest is invited")
	p.h.call("PATCH", primaryEvents()+"/"+id, p.gus, object{"attendees": []object{{"email": "gus@example.org", "responseStatus": "accepted"}}}, 200)
	reply := func() int {
		return p.h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND email='gus@example.org' AND response='accepted'", id)
	}
	check(t, reply() == 1, "Gus accepted")
	version := func() float64 {
		edit, _ := p.h.call("GET", "/api/events/olga@example.org/"+id+"/edit", p.olga, nil, 200)
		return edit["version"].(float64)
	}
	p.write("PATCH", "/api/events/olga@example.org/"+id, p.olga, meeting("Sync renamed", object{"guests": guests, "version": version()}), 200)
	check(t, reply() == 1, "a new title keeps the reply")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='gus@example.org' AND entity_id=?", id) == 1, "and tells no one")
	p.write("PATCH", "/api/events/olga@example.org/"+id, p.olga, meeting("Sync renamed", object{"guests": guests, "version": version(), "start": "2027-03-10T12:00", "end": "2027-03-10T13:00"}), 200)
	check(t, reply() == 0, "a new time resets the reply")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='gus@example.org' AND code='event.timeChanged' AND entity_id=? AND cause<>''", id) == 1, "the guest is told, with the cause")
	check(t, p.h.count("SELECT COUNT(*) FROM audit_log WHERE action='event.update' AND entity_id=? AND json_extract(detail,'$.replies.\"gus@example.org\"')='accepted'", id) == 2, "the reply snapshot is in the audit detail")
}

func TestAttendeeMayOnlyReply(t *testing.T) {
	p := viewHost(t)
	ev := obj(p.write("POST", "/api/events", p.olga, meeting("Review", object{"guests": []object{{"email": "gus@example.org"}}}), 201)["event"])
	path := "/api/events/olga@example.org/" + str(ev["id"])
	guest := p.write("PATCH", path, p.gus, meeting("Hijack", object{"version": 0}), 403)
	check(t, guest["code"] == "attendeeOnly", "an attendee may only reply")
	p.write("PATCH", path, p.eve, meeting("Hijack", object{"version": 0}), 404)
	p.write("DELETE", path, p.gus, nil, 403)
	p.h.call("GET", path+"/edit", p.eve, nil, 404)
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE summary='Hijack'") == 0, "nothing changed")
}

func TestTeamGuestExpandsToMembers(t *testing.T) {
	p := viewHost(t)
	for i, email := range []string{"ann@example.org", "ben@example.org", "gone@example.org"} {
		active := 1
		if i == 2 {
			active = 0
		}
		if _, err := p.h.app.store.db.Exec(`INSERT INTO work_employees(email,name,role,department,team,active) VALUES(?,?,'employee','Ops','Platform',?)`, email, email, active); err != nil {
			t.Fatal(err)
		}
	}
	people, _ := p.h.call("GET", "/api/people?q=plat&groups=1", p.olga, nil, 200)
	groups := objects(people["groups"])
	check(t, len(groups) == 1 && groups[0]["id"] == "team:Platform" && groups[0]["members"] == float64(2), "the picker finds the team")
	ev := obj(p.write("POST", "/api/events", p.olga, meeting("Team", object{"guests": []object{{"group": "team:Platform"}, {"email": "ann@example.org"}}}), 201)["event"])
	check(t, len(objects(ev["guests"])) == 2, "two active members, once each")
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND email IN ('ann@example.org','ben@example.org')", str(ev["id"])) == 2, "stored as attendees")
}

func TestExternalGuest(t *testing.T) {
	p := viewHost(t)
	ev := obj(p.write("POST", "/api/events", p.olga, meeting("Vendor", object{"guests": []object{{"email": "sam@partner.example", "optional": true}}}), 201)["event"])
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND email='sam@partner.example' AND external=1 AND optional=1", str(ev["id"])) == 1, "an outside address is an external, optional guest")
	guests := objects(ev["guests"])
	check(t, len(guests) == 1 && guests[0]["optional"] == true, "the editor reads it back")
}

// The colour of an event: chosen in the editor, kept by a body that does not name it, taken away by an
// empty one, and told to those who read the calendar, not to a guest.
func TestEventColor(t *testing.T) {
	p := viewHost(t)
	bad := p.write("POST", "/api/events", p.olga, meeting("Odd", object{"colorId": "12"}), 422)
	check(t, obj(bad["fields"])["colorId"] != nil, "a colour that does not exist")
	ev := obj(p.write("POST", "/api/events", p.olga, meeting("Red", object{"colorId": "11", "guests": []object{{"email": "gus@example.org"}}}), 201)["event"])
	path := "/api/events/olga@example.org/" + str(ev["id"])
	shown := func(cookie string) any {
		answer, _ := p.h.call("GET", "/api/occurrences?from=2027-03-10&to=2027-03-10&zone=Europe/Oslo", cookie, nil, 200)
		for _, item := range objects(answer["items"]) {
			if item["eventId"] == ev["id"] {
				return item["colorId"]
			}
		}
		return "not there"
	}
	check(t, ev["colorId"] == "11" && shown(p.olga) == "11", "the colour is on the grid")
	check(t, shown(p.gus) == nil, "a guest sees the colour of the own calendar")
	kept := obj(p.write("PATCH", path, p.olga, meeting("Red", object{"version": 0}), 200)["event"])
	check(t, kept["colorId"] == "11", "a body without a colour keeps it")
	plain := obj(p.write("PATCH", path, p.olga, meeting("Red", object{"version": 1, "colorId": ""}), 200)["event"])
	check(t, plain["colorId"] == "" && shown(p.olga) == "", "and an empty one takes it away")
}
