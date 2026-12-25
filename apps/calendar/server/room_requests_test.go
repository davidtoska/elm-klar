package main

import (
	"fmt"
	"testing"
	"time"
)

// facilities gives rita@example.org the role that decides room requests.
func facilities(p viewPeople) {
	if _, err := p.h.app.store.db.Exec("INSERT INTO work_employees(email,name,department,role) VALUES('rita@example.org','Rita','Facilities','facilities') ON CONFLICT(email) DO UPDATE SET role='facilities'"); err != nil {
		p.h.t.Fatal(err)
	}
}

func ask(p viewPeople, cookie, title string, extra object) string {
	return str(obj(p.write("POST", "/api/events", cookie, inRoom(roomAppr, title, extra), 201)["event"])["id"])
}

func (p viewPeople) roomReply(id string) string {
	var response string
	if err := p.h.app.store.db.QueryRow("SELECT email||' '||response FROM event_attendees WHERE event_id=? AND is_resource=1", id).Scan(&response); err != nil {
		p.h.t.Fatal(err)
	}
	return response
}

func (p viewPeople) requests(query string) object {
	got, _ := p.h.call("GET", "/api/room-requests"+query, p.rita, nil, 200)
	return got
}

func decidePath(cal, id string) string { return "/api/room-requests/" + cal + "/" + id + "/decide" }

func TestApproveDeclinesOverlappingPending(t *testing.T) {
	p := roomHost(t)
	facilities(p)
	first := ask(p, p.olga, "Board", nil)
	second := ask(p, p.gus, "Overlaps", object{"start": "2027-03-10T10:30", "end": "2027-03-10T11:30"})
	apart := ask(p, p.gus, "Apart", object{"start": "2027-03-10T13:00", "end": "2027-03-10T14:00"})
	series := ask(p, p.gus, "Series", object{"start": "2027-03-03T10:00", "end": "2027-03-03T10:30", "rrule": "FREQ=WEEKLY;COUNT=3"})
	list := p.requests("")
	check(t, list["total"] == float64(4), "four wait")
	row := objects(list["items"])[0]
	check(t, row["room"] == "Lofoten" && row["capacity"] == float64(12) && row["people"] == float64(1), "with the room and the people")
	answer := p.write("POST", decidePath("olga@example.org", first), p.rita, object{"decision": "accept"}, 200)
	check(t, answer["declined"] == float64(2), "two others clash")
	check(t, p.roomReply(first) == roomAppr+" accepted", "approved")
	check(t, p.roomReply(second) == roomAppr+" declined", "the overlapping request is declined")
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND is_resource=1 AND comment<>''", second) == 1, "with the reason")
	page, _ := p.h.call("GET", "/api/events/gus@example.org/"+second, p.gus, nil, 200)
	room, decided := objects(page["rooms"])[0], objects(page["trail"])[0]
	check(t, room["response"] == "declined" && str(room["comment"]) != "", "the event page says why the room is gone")
	check(t, decided["action"] == "room.declined" && decided["room"] == "Lofoten" && str(decided["reason"]) != "", "and its history names the room")
	check(t, p.roomReply(apart) == roomAppr+" needsAction", "another time still waits")
	check(t, p.roomReply(series) == roomAppr+" needsAction" && p.h.count("SELECT COUNT(*) FROM occurrence_responses WHERE event_id=? AND response='declined'", series) == 1, "a series loses only the date that clashes")
	p.write("POST", decidePath("gus@example.org", series), p.rita, object{"decision": "accept"}, 200)
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='olga@example.org' AND code='room.accepted'") == 1, "the organiser is told")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='gus@example.org' AND code='room.declined'") == 2, "and so are the others")
	again := p.write("POST", decidePath("olga@example.org", first), p.rita, object{"decision": "accept"}, 409)
	check(t, again["code"] == "requestDecided", "a request is decided once")

	// a new title keeps the approval; a new time asks again
	body := inRoom(roomAppr, "Board, renamed", object{"version": p.version(first)})
	p.write("PATCH", "/api/events/olga@example.org/"+first, p.olga, body, 200)
	check(t, p.roomReply(first) == roomAppr+" accepted", "a new title keeps the approval")
	body = inRoom(roomAppr, "Board, renamed", object{"version": p.version(first), "start": "2027-03-11T10:00", "end": "2027-03-11T11:00"})
	p.write("PATCH", "/api/events/olga@example.org/"+first, p.olga, body, 200)
	check(t, p.roomReply(first) == roomAppr+" needsAction", "a new time asks again")
}

func TestDecideMoveToAnotherRoom(t *testing.T) {
	p := roomHost(t)
	facilities(p)
	id := ask(p, p.olga, "Board", nil)
	path := decidePath("olga@example.org", id)
	p.write("POST", "/api/events", p.gus, inRoom(roomA, "Taken", nil), 201)
	busy := p.write("POST", path, p.rita, object{"decision": "move", "roomId": roomA}, 409)
	check(t, busy["code"] == "roomBusy" && p.roomReply(id) == roomAppr+" needsAction", "R2 holds for a move, and nothing is stored")
	bad := p.write("POST", path, p.rita, object{"decision": "move", "roomId": "nowhere"}, 422)
	check(t, obj(bad["fields"])["roomId"] != nil, "an unknown room names its field")
	p.write("POST", path, p.rita, object{"decision": "move", "roomId": roomB}, 200)
	check(t, p.roomReply(id) == roomB+" accepted", "booked in the other room")
}

func TestDecideRoomPermissions(t *testing.T) {
	p := roomHost(t)
	facilities(p)
	id := ask(p, p.olga, "Board", nil)
	path := decidePath("olga@example.org", id)
	for _, cookie := range []string{p.olga, p.gus} {
		refused := p.write("POST", path, cookie, object{"decision": "accept"}, 403)
		check(t, refused["code"] == "forbidden", "an employee does not decide, not even the own request")
		p.h.call("GET", "/api/room-requests", cookie, nil, 403)
	}
	bad := p.write("POST", path, p.rita, object{"decision": "decline"}, 422)
	check(t, obj(bad["fields"])["reason"] != nil, "a no needs a reason")
	p.write("POST", decidePath("olga@example.org", "nothing"), p.rita, object{"decision": "accept"}, 404)
	p.write("POST", path, p.rita, object{"decision": "decline", "reason": "Being painted"}, 200)
	check(t, p.roomReply(id) == roomAppr+" declined" && p.requests("")["total"] == float64(0), "declined, and gone from the list")
	private := ask(p, p.olga, "Secret", object{"visibility": "private", "start": "2027-03-12T10:00", "end": "2027-03-12T11:00"})
	check(t, private != "" && objects(p.requests("")["items"])[0]["title"] != "Secret", "a private title stays private")
}

func TestWorkingDaysBetween(t *testing.T) {
	friday := time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC)
	check(t, workingDaysBetween(friday, friday.AddDate(0, 0, 3)) == 1, "a weekend does not count")
	check(t, workingDaysBetween(friday, friday.AddDate(0, 0, 5)) == 3, "Wednesday is the third day")
}

func TestBoardReturnsOnlyDrawnRooms(t *testing.T) {
	p := roomHost(t)
	for i := 0; i < 14; i++ {
		id := fmt.Sprintf("room-oslo-%d@rooms.example.test", 50+i)
		if _, err := p.h.app.store.db.Exec("INSERT INTO resources(id,name,site_id,floor,capacity,features,policy,departments,max_minutes) VALUES(?,?,'oslo',3,4,'','open','',0)", id, fmt.Sprintf("Third %02d", i)); err != nil {
			t.Fatal(err)
		}
		p.write("POST", "/api/events", p.olga, inRoom(id, fmt.Sprintf("In %02d", i), nil), 201)
	}
	p.write("POST", "/api/events", p.olga, inRoom(roomAppr, "Waiting", nil), 201)
	board := func(cookie, query string) object {
		got, _ := p.h.call("GET", "/api/rooms/board?site=oslo&date=2027-03-10&zone=Europe/Oslo"+query, cookie, nil, 200)
		return got
	}
	one := board(p.olga, "&floor=3")
	check(t, len(objects(one["rooms"])) == 12 && len(objects(one["items"])) == 12 && one["total"] == float64(14), "twelve rooms and their bookings only")
	two := board(p.olga, "&floor=3&page=2")
	check(t, len(objects(two["rooms"])) == 2 && len(objects(two["items"])) == 2, "the rest on page two")
	first := objects(board(p.olga, "&floor=1")["items"])
	check(t, len(first) == 1 && first[0]["roomResponse"] == "needsAction" && first[0]["title"] == "Waiting", "a request is on the board as waiting")
	stranger := objects(board(p.eve, "&floor=1")["items"])
	check(t, len(stranger) == 1 && stranger[0]["title"] != "Waiting" && stranger[0]["masked"] == maskBusy, "who may not read the calendar sees busy")
	check(t, len(objects(board(p.olga, "&minSeats=12")["rooms"])) == 1, "seats")
	check(t, len(objects(board(p.olga, "&features=video&floor=1")["rooms"])) == 4, "features")
	check(t, len(objects(board(p.olga, "&room="+roomAppr)["items"])) == 1, "one room by its id")
	p.h.call("GET", "/api/rooms/board?room=nowhere", p.olga, nil, 404)
	p.h.call("GET", "/api/rooms/board?date=yesterday", p.olga, nil, 422)
}
