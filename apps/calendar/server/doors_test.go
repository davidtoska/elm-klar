package main

import (
	"testing"
	"time"
)

// doorHost is five rooms, with Rita from facilities and Olga who books, on Wednesday 10 March 2027
// at nine in Oslo.
func doorHost(t *testing.T) (viewPeople, func(clock string)) {
	p := roomHost(t)
	facilities(p)
	at := func(clock string) {
		moment, err := time.ParseInLocation("2006-01-02T15:04", "2027-03-10T"+clock, location("Europe/Oslo"))
		if err != nil {
			t.Fatal(err)
		}
		p.h.setClock(moment)
	}
	at("09:00")
	return p, at
}

func (p viewPeople) door(room string) object {
	p.h.t.Helper()
	got, _ := p.h.call("GET", "/api/rooms/"+room+"/display", p.rita, nil, 200)
	return got
}

func TestCheckInWindow(t *testing.T) {
	p, at := doorHost(t)
	book := inRoom(roomA, "Planning", object{"start": "2027-03-10T10:00", "end": "2027-03-10T11:00"})
	p.write("POST", "/api/events", p.olga, book, 201)
	path := "/api/rooms/" + roomA + "/checkin"
	booking := objects(p.door(roomA)["bookings"])[0]
	check(t, booking["from"] == "10:00" && booking["to"] == "11:00" && booking["checkedIn"] == false, "the display has the booking on its own clock")
	body := object{"startMs": booking["startMs"]}
	for _, cookie := range []string{p.olga, p.gus} {
		p.write("POST", path, cookie, body, 403)
	}
	p.write("POST", path, p.rita, object{}, 422)
	p.write("POST", path, p.rita, object{"startMs": 1}, 404)
	p.write("POST", "/api/rooms/nowhere/checkin", p.rita, body, 404)
	for _, clock := range []string{"09:54", "10:11"} {
		at(clock)
		check(t, p.write("POST", path, p.rita, body, 409)["code"] == "checkInClosed", clock+" is outside the window")
	}
	at("09:55")
	first := p.write("POST", path, p.rita, body, 200)
	check(t, objects(p.door(roomA)["bookings"])[0]["checkedIn"] == true, "five minutes before the start is in time")
	at("10:30")
	check(t, p.write("POST", path, p.rita, body, 200)["checkedInMs"] == first["checkedInMs"], "a second press changes nothing")
	// The title changes: the people are still there. Another time is another meeting.
	id := str(booking["eventId"])
	changed := p.write("PATCH", "/api/events/olga@example.org/"+id, p.olga, object{"title": "Planning 2", "start": "2027-03-10T10:00", "end": "2027-03-10T11:00", "zone": "Europe/Oslo", "rooms": []string{roomA}, "version": p.version(id)}, 200)
	check(t, changed != nil && objects(p.door(roomA)["bookings"])[0]["checkedIn"] == true, "a new title keeps the check-in")
}

func TestDisplayHidesPrivateTitles(t *testing.T) {
	p, _ := doorHost(t)
	p.write("POST", "/api/events", p.rita, inRoom(roomA, "Salary talk", object{"start": "2027-03-10T10:00", "end": "2027-03-10T11:00", "visibility": "private"}), 201)
	p.write("POST", "/api/events", p.rita, inRoom(roomA, "Open day", object{"start": "2027-03-10T12:00", "end": "2027-03-10T13:00"}), 201)
	p.write("POST", "/api/events", p.rita, inRoom(roomA, "Tomorrow", object{"start": "2027-03-11T12:00", "end": "2027-03-11T13:00"}), 201)
	items := objects(p.door(roomA)["bookings"])
	check(t, len(items) == 2 && items[0]["title"] == "" && items[1]["title"] == "Open day", "today's bookings, a private one without its title even for its organiser")
	p.h.call("GET", "/api/rooms/"+roomA+"/display", "", nil, 401)
	p.h.call("GET", "/api/rooms/nowhere/display", p.rita, nil, 404)
}

func TestBookNow(t *testing.T) {
	p, at := doorHost(t)
	path := "/api/rooms/" + roomA + "/book-now"
	p.write("POST", path, p.olga, object{}, 403)
	p.write("POST", path, p.rita, object{}, 201)
	taken := objects(p.door(roomA)["bookings"])
	check(t, len(taken) == 1 && taken[0]["from"] == "09:00" && taken[0]["to"] == "09:30" && taken[0]["checkedIn"] == true, "half an hour, and the one at the door has checked in")
	check(t, p.write("POST", path, p.rita, object{}, 409)["code"] == "roomNotFree", "not twice")
	p.write("POST", "/api/events", p.olga, inRoom(roomA, "Soon", object{"start": "2027-03-10T10:20", "end": "2027-03-10T11:00"}), 201)
	at("09:55")
	p.write("POST", path, p.rita, object{}, 409) // free for less than half an hour
	at("09:45")
	p.write("POST", path, p.rita, object{}, 201)
	// A room that asks for approval is approved by who may decide, and the requests that clash are declined.
	id := ask(p, p.olga, "Asked", object{"start": "2027-03-10T10:00", "end": "2027-03-10T11:00"})
	p.write("POST", "/api/rooms/"+roomAppr+"/book-now", p.rita, object{}, 201)
	check(t, len(objects(p.door(roomAppr)["bookings"])) == 1 && p.roomReply(id) == roomAppr+" declined", "accepted at once")
}

func TestNoShowReleasesRoom(t *testing.T) {
	p, at := doorHost(t)
	release := func() int {
		n, err := p.h.app.watchDoors(p.h.app.now())
		if err != nil {
			t.Fatal(err)
		}
		return n
	}
	// Bob is a person of the demo: nobody checks in for him.
	bob := p.h.register("Bob Hansen", "bob@example.com")
	p.write("POST", "/api/events", bob, inRoom(roomA, "Empty chairs", object{"start": "2027-03-10T10:00", "end": "2027-03-10T11:00"}), 201)
	p.write("POST", "/api/events", bob, inRoom(roomB, "Full house", object{"start": "2027-03-10T10:00", "end": "2027-03-10T11:00"}), 201)
	p.write("POST", "/api/events", bob, inRoom(roomSmall, "Every week", object{"start": "2027-03-10T10:00", "end": "2027-03-10T11:00", "rrule": "FREQ=WEEKLY"}), 201)
	at("10:00")
	p.write("POST", "/api/rooms/"+roomB+"/checkin", p.rita, object{"startMs": objects(p.door(roomB)["bookings"])[0]["startMs"]}, 200)
	at("10:09")
	check(t, release() == 0, "ten minutes are left for the late")
	at("10:10")
	check(t, release() == 1 && release() == 0, "then the room is given back, once")
	check(t, len(objects(p.door(roomA)["bookings"])) == 0 && len(objects(p.door(roomB)["bookings"])) == 1 && len(objects(p.door(roomSmall)["bookings"])) == 1, "not the room somebody came to, nor a series")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='bob@example.com' AND code='room.released'") == 1, "the organiser is told")
	p.write("POST", "/api/rooms/"+roomA+"/book-now", p.rita, object{}, 201) // free for somebody else
	p.write("POST", "/api/events", p.olga, inRoom(roomA, "Next", object{"start": "2027-03-10T10:45", "end": "2027-03-10T11:00"}), 201)
	if _, err := p.h.app.store.db.Exec("UPDATE work_employees SET role='manager' WHERE email='olga@example.org'"); err != nil {
		t.Fatal(err)
	}
	report, _ := p.h.call("GET", "/api/reports/rooms?from=2027-03-08&to=2027-03-14&site=oslo", p.rita, nil, 200)
	for _, item := range objects(report["items"]) {
		check(t, item["released"] == map[bool]float64{true: 1, false: 0}[item["id"] == roomA], "the report counts it: "+str(item["name"]))
	}
}

func TestSeedArrivals(t *testing.T) {
	_, h, _ := tickerHost(t)
	came := h.count("SELECT COUNT(*) FROM occurrences WHERE checked_in_utc>0")
	empty := h.count("SELECT COUNT(*) FROM occurrences WHERE released=1")
	check(t, came > 0 && empty > 0 && empty*17 <= came+empty+17, "about six in a hundred of the past bookings had nobody come")
}
