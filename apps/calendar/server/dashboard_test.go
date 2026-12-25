package main

import (
	"testing"
	"time"
)

// dash is a tile's answer at the clock of the test: Monday 8 March 2027, 08:00 in Oslo.
func (p viewPeople) dash(cookie, tile string) object {
	p.h.t.Helper()
	got, _ := p.h.call("GET", "/api/dashboard/"+tile+"?zone=Europe/Oslo", cookie, nil, 200)
	return got
}

func dashboardHost(t *testing.T) viewPeople {
	t.Helper()
	p := roomHost(t)
	p.h.setClock(time.Date(2027, 3, 8, 7, 0, 0, 0, time.UTC))
	return p
}

func TestDashboardTilesByRole(t *testing.T) {
	h := apiHost(t)
	everyone := []string{"conflicts", "unanswered", "no-room", "focus", "next-free", "next", "hours-by-week", "rooms-now", "requests", "over-capacity", "sites-today"}
	accounts := map[string]string{"ada@example.com": rAdmin, "bob@example.com": rManager, "cleo@example.com": rEmployee, "evan@example.com": rAuditor}
	for email, role := range accounts {
		cookie := h.login(email)
		for _, tile := range everyone {
			h.call("GET", "/api/dashboard/"+tile, cookie, nil, 200)
		}
		want := 200
		if !roleHolds(role, "report.read") {
			want = 403
		}
		got, _ := h.call("GET", "/api/dashboard/team-hours", cookie, nil, want)
		check(t, (want == 403) == (got["code"] == "forbidden"), email+" and the hours of a team")
	}
	for _, tile := range append(everyone, "team-hours") {
		h.call("GET", "/api/dashboard/"+tile, "", nil, 401)
	}
	bad, _ := h.call("GET", "/api/dashboard/conflicts?zone=Mars/Olympus", h.login("cleo@example.com"), nil, 422)
	check(t, obj(bad["fields"])["zone"] != nil, "an unknown zone names its field")
}

func TestFocusTimeDefinition(t *testing.T) {
	p := dashboardHost(t)
	employee(p, "olga@example.org", "Europe/Oslo", "oslo", `{"1":[[480,960]],"2":[[480,960]]}`)
	check(t, p.dash(p.olga, "focus")["minutes"] == float64(960), "two free days of eight hours")
	add := func(title, from, to string, extra object) {
		body := object{"title": title, "start": from, "end": to}
		for k, v := range extra {
			body[k] = v
		}
		p.write("POST", "/api/events", p.olga, body, 201)
	}
	add("Early", "2027-03-08T08:30", "2027-03-08T09:00", nil)
	check(t, p.dash(p.olga, "focus")["minutes"] == float64(900), "half an hour before a meeting is no focus time, nor is the meeting")
	add("Late", "2027-03-08T15:00", "2027-03-08T16:00", nil)
	check(t, p.dash(p.olga, "focus")["minutes"] == float64(840), "the six hours between them count")
	add("Block", "2027-03-09T08:00", "2027-03-09T12:00", object{"eventType": "focus"})
	check(t, p.dash(p.olga, "focus")["minutes"] == float64(840), "a focus block is focus time")
	add("Evening", "2027-03-09T18:00", "2027-03-09T20:00", nil)
	check(t, p.dash(p.olga, "focus")["minutes"] == float64(840), "outside the working hours nothing changes")
	free := obj(p.dash(p.olga, "next-free")["free"])
	check(t, free["startMs"] == float64(time.Date(2027, 3, 8, 8, 0, 0, 0, time.UTC).UnixMilli()), "the first two free hours start at nine")
	p.h.setClock(time.Date(2027, 3, 8, 13, 10, 0, 0, time.UTC))
	free = obj(p.dash(p.olga, "next-free")["free"])
	check(t, free["startMs"] == float64(time.Date(2027, 3, 9, 11, 0, 0, 0, time.UTC).UnixMilli()), "in the afternoon it is tomorrow, after the focus block")
	check(t, p.dash(p.olga, "focus")["minutes"] == float64(480), "what is past is gone: 50 minutes today are too short")
}

func TestDashboardOwnTiles(t *testing.T) {
	p := dashboardHost(t)
	for _, email := range []string{"olga@example.org", "gus@example.org", "rita@example.org", "eve@example.org"} {
		employee(p, email, "Europe/Oslo", "oslo", "{}")
	}
	guests := []object{{"email": "gus@example.org"}, {"email": "rita@example.org"}}
	p.write("POST", "/api/events", p.olga, object{"title": "Alone", "start": "2027-03-10T10:00", "end": "2027-03-10T11:00", "guests": guests, "rrule": "FREQ=DAILY;COUNT=3"}, 201)
	p.write("POST", "/api/events", p.olga, object{"title": "Across", "start": "2027-03-10T10:30", "end": "2027-03-10T11:30"}, 201)
	list, _ := p.h.call("GET", "/api/events?conflict=yes&period=week&zone=Europe/Oslo", p.olga, nil, 200)
	check(t, list["total"] == float64(2) && p.dash(p.olga, "conflicts")["count"] == list["total"], "the tile counts what the saved view shows")
	check(t, p.dash(p.eve, "conflicts")["count"] == float64(0), "somebody else's conflicts are not mine")

	check(t, p.dash(p.gus, "unanswered")["count"] == float64(1) && p.dash(p.olga, "unanswered")["count"] == float64(0), "a series waits for one reply; the organiser has none to give")
	inbox, _ := p.h.call("GET", "/api/invitations?response=needsAction", p.gus, nil, 200)
	check(t, inbox["total"] == float64(1), "as in the inbox")

	room := p.dash(p.olga, "no-room")
	check(t, room["count"] == float64(1) && objects(room["items"])[0]["title"] == "Alone", "three people at one site and no room, a series once")
	check(t, p.dash(p.gus, "no-room")["count"] == float64(0), "a guest does not book the room")
	list, _ = p.h.call("GET", "/api/events?hasRoom=needed&zone=Europe/Oslo", p.olga, nil, 200)
	check(t, list["total"] == room["count"] && objects(list["items"])[0]["startMs"] == objects(room["items"])[0]["startMs"], "the list behind the tile shows what it counts")
	list, _ = p.h.call("GET", "/api/events?hasRoom=no&zone=Europe/Oslo", p.olga, nil, 200)
	check(t, list["total"] == float64(4), "everything without a room is another question")

	next := objects(p.dash(p.gus, "next")["items"])
	check(t, len(next) == 3 && next[0]["title"] == "Alone", "the next three dates")
	weeks := p.dash(p.olga, "hours-by-week")
	items := objects(weeks["items"])
	check(t, len(items) == 26 && weeks["thisWeek"] == "2027-03-08" && items[13]["date"] == "2027-03-08", "26 weeks with this one in the middle")
	check(t, items[13]["minutes"] == float64(210) && items[12]["minutes"] == float64(0), "what overlaps counts once")
}

func TestDashboardTeamHours(t *testing.T) {
	p := dashboardHost(t)
	employee(p, "gus@example.org", "Europe/Oslo", "oslo", "{}")
	employee(p, "eve@example.org", "Europe/Oslo", "oslo", "{}")
	db := p.h.app.store.db
	if _, err := db.Exec("UPDATE work_employees SET manager_email='olga@example.org' WHERE email IN ('gus@example.org','eve@example.org')"); err != nil {
		t.Fatal(err)
	}
	employee(p, "olga@example.org", "Europe/Oslo", "oslo", "{}")
	if _, err := db.Exec("UPDATE work_employees SET role='manager' WHERE email IN ('olga@example.org','rita@example.org')"); err != nil {
		t.Fatal(err)
	}
	p.write("POST", "/api/events", p.gus, object{"title": "Long", "start": "2027-03-08T06:00", "end": "2027-03-08T19:00", "rrule": "FREQ=DAILY;COUNT=2"}, 201)
	team := p.dash(p.olga, "team-hours")
	items := objects(team["items"])
	check(t, len(items) == 2 && items[0]["email"] == "gus@example.org" && items[0]["minutes"] == float64(26*60) && items[1]["minutes"] == float64(0), "most first, and those without meetings too")
	check(t, team["over"] == float64(1) && items[0]["title"] == nil, "one over 25 hours; numbers only")
	p.h.call("GET", "/api/dashboard/team-hours", p.eve, nil, 403)
}

func TestDashboardRoomTiles(t *testing.T) {
	p := dashboardHost(t)
	facilities(p)
	employee(p, "gus@example.org", "Europe/Oslo", "oslo", "{}")
	at := func(from, to string) object { return object{"start": "2027-03-08T" + from, "end": "2027-03-08T" + to} }
	p.write("POST", "/api/events", p.olga, inRoom(roomA, "Now", at("07:00", "10:00")), 201)
	p.write("POST", "/api/events", p.olga, inRoom(roomSmall, "Full", object{"start": "2027-03-08T12:00", "end": "2027-03-08T13:00", "guests": []object{{"email": "gus@example.org"}, {"email": "rita@example.org"}}}), 201)
	ask(p, p.gus, "Board", nil)
	now := p.dash(p.rita, "rooms-now")
	check(t, now["inUse"] == float64(1) && now["rooms"] == float64(5), "one of five rooms is in use")
	check(t, p.dash(p.rita, "over-capacity")["count"] == float64(1), "three people in a room for two")
	check(t, p.dash(p.rita, "requests")["count"] == p.requests("")["total"], "the queue's own number")
	site := objects(p.dash(p.rita, "sites-today")["items"])[0]
	check(t, site["bookedMinutes"] == float64(120+60) && site["bookableMinutes"] == float64(5*480), "inside the working hours only")
	p.h.setClock(time.Date(2027, 3, 14, 7, 0, 0, 0, time.UTC))
	site = objects(p.dash(p.rita, "sites-today")["items"])[0]
	check(t, site["bookableMinutes"] == float64(0), "a Sunday has no bookable hours")
}
