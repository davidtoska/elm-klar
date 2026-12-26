package main

import (
	"net/url"
	"strconv"
	"strings"
	"testing"
	"time"
)

// roomOffice is roomHost with roles: Eve runs the rooms, Rita audits, Olga and Gus work here.
func roomOffice(t *testing.T) viewPeople {
	t.Helper()
	p := roomHost(t)
	p.h.setClock(time.Date(2027, 3, 8, 7, 0, 0, 0, time.UTC))
	db := p.h.app.store.db
	if _, err := db.Exec("INSERT INTO sites(id,name,city,zone,country) VALUES('bergen','Bergen','Bergen','Europe/Oslo','NO')"); err != nil {
		t.Fatal(err)
	}
	for email, role := range map[string]string{"olga@example.org": "manager", "gus@example.org": "employee", "rita@example.org": "auditor", "eve@example.org": "facilities"} {
		employee(p, email, "Europe/Oslo", "oslo", "{}")
		if _, err := db.Exec("UPDATE work_employees SET role=? WHERE email=?", role, email); err != nil {
			t.Fatal(err)
		}
	}
	return p
}

func newRoom(extra object) object {
	body := object{"name": "Stetind", "siteId": "oslo", "floor": 3, "capacity": 6, "features": []string{"video"}, "policy": "open"}
	for k, v := range extra {
		body[k] = v
	}
	return body
}

func TestRoomAdministrationByRole(t *testing.T) {
	p := roomOffice(t)
	for _, cookie := range []string{p.olga, p.gus, p.rita} {
		p.write("POST", "/api/rooms", cookie, newRoom(nil), 403)
		p.write("PATCH", "/api/rooms/"+roomA, cookie, object{"capacity": 3, "version": 1}, 403)
		p.write("POST", "/api/rooms/deactivate", cookie, object{"ids": []string{roomA}}, 403)
	}
	for _, cookie := range []string{p.olga, p.gus, p.rita, p.eve} {
		p.h.call("GET", "/api/rooms", cookie, nil, 200)
		got, _ := p.h.call("GET", "/api/rooms/"+roomA, cookie, nil, 200)
		check(t, obj(got["item"])["version"] == float64(1), "everybody reads a room")
	}
	for cookie, want := range map[string]int{p.olga: 200, p.rita: 200, p.eve: 200, p.gus: 403, "": 401} {
		status, body, _ := p.h.send("GET", "/api/rooms/export.csv?policy=open", cookie, nil, "")
		check(t, status == want, "the file by role")
		if want == 200 {
			check(t, strings.Count(strings.TrimSpace(str(body["csv"])), "\n") == 3, "a header and the open rooms")
		}
	}
	p.h.call("GET", "/api/rooms", "", nil, 401)
	p.write("PATCH", "/api/rooms/"+roomA, p.eve, object{"capacity": 9, "version": 1}, 200)
	history := func(cookie string) int {
		got, _ := p.h.call("GET", "/api/rooms/"+roomA, cookie, nil, 200)
		return len(objects(got["history"]))
	}
	check(t, history(p.eve) == 1 && history(p.rita) == 1 && history(p.olga) == 0 && history(p.gus) == 0, "what was changed is for those who run the rooms or read the log")
}

func TestRoomNameUniquePerSite(t *testing.T) {
	p := roomOffice(t)
	bad := p.write("POST", "/api/rooms", p.eve, newRoom(object{"name": " blåMANN "}), 422)
	check(t, strings.Contains(str(obj(bad["fields"])["name"]), "Oslo"), "taken on this site, whatever the case and the floor")
	there := obj(p.write("POST", "/api/rooms", p.eve, newRoom(object{"name": "Blåmann", "siteId": "bergen"}), 201)["item"])
	check(t, there["site"] == "Bergen" && there["active"] == true, "free on another site")
	bad = p.write("PATCH", "/api/rooms/"+str(there["id"]), p.eve, object{"siteId": "oslo", "version": 1}, 422)
	check(t, obj(bad["fields"])["name"] != nil, "moving a room there is refused too")
	p.write("PATCH", "/api/rooms/"+roomB, p.eve, object{"name": "BLÅMANN", "version": 1}, 200)
}

func TestRoomFieldsAreChecked(t *testing.T) {
	p := roomOffice(t)
	for floor, status := range map[int]int{-5: 201, -1: 201, 0: 201, 3: 201, 200: 201, -6: 422, 201: 422} {
		answer := p.write("POST", "/api/rooms", p.eve, newRoom(object{"name": "Floor " + strconv.Itoa(floor), "siteId": "bergen", "floor": floor}), status)
		check(t, status == 201 || obj(answer["fields"])["floor"] != nil, "floor "+strconv.Itoa(floor)+" of a site without rooms")
	}
	bad := obj(p.write("POST", "/api/rooms", p.eve, object{"name": "", "siteId": "mars", "capacity": 0, "features": []string{"pool"}, "policy": "none", "maxMinutes": -1, "minNoticeMinutes": 999999}, 422)["fields"])
	for _, key := range []string{"name", "siteId", "floor", "capacity", "features", "policy", "maxMinutes", "minNoticeMinutes"} {
		check(t, bad[key] != nil, "the field is named: "+key)
	}
	bad = obj(p.write("POST", "/api/rooms", p.eve, newRoom(object{"policy": "restricted"}), 422)["fields"])
	check(t, bad["departments"] != nil, "a restricted room names its departments")
	bad = obj(p.write("POST", "/api/rooms", p.eve, newRoom(object{"policy": "restricted", "departments": []string{"Nobody"}}), 422)["fields"])
	check(t, bad["departments"] != nil, "that exist")
	made := obj(p.write("POST", "/api/rooms", p.eve, newRoom(object{"policy": "restricted", "departments": []string{"Sales"}, "features": []string{"screen", "video"}}), 201)["item"])
	check(t, mustJSON(made["departments"]) == `["Sales"]` && mustJSON(made["features"]) == `["video","screen"]`, "stored as chosen")
	open := obj(p.write("PATCH", "/api/rooms/"+str(made["id"]), p.eve, object{"policy": "open", "version": 1}, 200)["item"])
	check(t, len(open["departments"].([]any)) == 0 && open["version"] == float64(2), "an open room has none")
	p.write("PATCH", "/api/rooms/"+str(made["id"]), p.eve, object{"capacity": 4}, 422)
	stale := p.write("PATCH", "/api/rooms/"+str(made["id"]), p.eve, object{"capacity": 4, "version": 1}, 409)
	check(t, stale["code"] == "conflict" && obj(stale["current"])["version"] == float64(2), "409 with the stored room")
	p.write("PATCH", "/api/rooms/nothing", p.eve, object{"capacity": 4, "version": 1}, 404)
}

func TestRoomsListFilters(t *testing.T) {
	p := roomOffice(t)
	list := func(query string) (string, float64) {
		got, _ := p.h.call("GET", "/api/rooms?"+query, p.gus, nil, 200)
		found := []string{}
		for _, item := range objects(got["items"]) {
			found = append(found, str(item["name"]))
		}
		return strings.Join(found, ","), got["total"].(float64)
	}
	for query, want := range map[string]string{"minSeats=9": "Lofoten", "policy=restricted": "Preikestolen", "q=TIND": "Glittertind", "features=video,phone": "",
		"site=bergen": "", "sort=capacity&dir=asc&pageSize=1": "Glittertind", "active=no": ""} {
		names, _ := list(query)
		check(t, names == want, query+": "+names)
	}
	_, total := list("pageSize=2")
	check(t, total == 5, "the count is of all pages")
	p.h.call("GET", "/api/rooms?minSeats=many", p.gus, nil, 422)
	p.h.call("GET", "/api/rooms?features=pool", p.gus, nil, 422)
	p.write("POST", "/api/events", p.olga, inRoom(roomA, "Soon", nil), 201)
	got, _ := p.h.call("GET", "/api/rooms?q="+url.QueryEscape("galdhø"), p.gus, nil, 200)
	check(t, objects(got["items"])[0]["bookingsNextDays"] == float64(1), "the bookings of the next seven days")
}

func TestDeactivatedRoomKeepsItsBookings(t *testing.T) {
	p := roomOffice(t)
	p.write("POST", "/api/events", p.olga, inRoom(roomA, "Booked before", nil), 201)
	there := func(path string) bool {
		got, _ := p.h.call("GET", path, p.olga, nil, 200)
		return strings.Contains(mustJSON(got), roomA)
	}
	const window = "from=2027-03-11T10:00&to=2027-03-11T11:00&zone=Europe/Oslo"
	for _, path := range []string{"/api/rooms/tree?" + window, "/api/rooms/board?site=oslo&date=2027-03-10"} {
		check(t, there(path), "in use it is there: "+path)
	}
	check(t, p.write("POST", "/api/rooms/deactivate", p.eve, object{"ids": []string{roomA, roomA}}, 200)["count"] == float64(1), "one room, once")
	check(t, p.write("POST", "/api/rooms/deactivate", p.eve, object{"ids": []string{roomA}}, 200)["count"] == float64(0), "nothing left to do")
	for _, path := range []string{"/api/rooms/tree?" + window, "/api/rooms/board?site=oslo&date=2027-03-10"} {
		check(t, !there(path), "out of use it is gone: "+path)
	}
	p.write("POST", "/api/events", p.olga, inRoom(roomA, "Too late", object{"start": "2027-03-12T10:00", "end": "2027-03-12T11:00"}), 422)
	got, _ := p.h.call("GET", "/api/rooms/"+roomA+"?date=2027-03-10", p.olga, nil, 200)
	check(t, obj(got["item"])["active"] == false && len(objects(got["bookings"])) == 1, "its page and its booking stay")
	check(t, objects(got["bookings"])[0]["localStart"] == "10:00" && objects(got["bookings"])[0]["localEnd"] == "11:00", "in the time of its site")
	got, _ = p.h.call("GET", "/api/rooms/"+roomA+"?date=2027-03-10", p.rita, nil, 200)
	check(t, !strings.Contains(mustJSON(got["bookings"]), "Booked before") || len(objects(got["bookings"])) == 1, "the booking as the reader may see it")
	p.write("POST", "/api/rooms/deactivate", p.eve, object{"ids": []string{}}, 422)
	p.write("POST", "/api/rooms/deactivate", p.eve, object{"ids": []string{"nothing"}}, 404)
	left := p.write("POST", "/api/rooms/deactivate", p.eve, object{"query": "policy=open&active=yes", "except": []string{roomSmall}}, 200)
	check(t, left["count"] == float64(1), "all that match but the one taken away")
	back := p.write("PATCH", "/api/rooms/"+roomA, p.eve, object{"active": true, "version": 2}, 200)
	check(t, obj(back["item"])["active"] == true && there("/api/rooms/board?site=oslo&date=2027-03-10"), "in use again")
}

func TestRoomDetailMasksBookings(t *testing.T) {
	p := roomOffice(t)
	p.write("POST", "/api/events", p.olga, inRoom(roomA, "Secret plan", object{"visibility": "private"}), 201)
	got, _ := p.h.call("GET", "/api/rooms/"+roomA+"?date=2027-03-10", p.gus, nil, 200)
	check(t, len(objects(got["bookings"])) == 1 && !strings.Contains(mustJSON(got), "Secret plan"), "taken, without its title")
	own, _ := p.h.call("GET", "/api/rooms/"+roomA+"?date=2027-03-10", p.olga, nil, 200)
	check(t, objects(own["bookings"])[0]["private"] == true && strings.Contains(mustJSON(own), "Secret plan"), "its owner reads it, marked private for the door sign")
	p.h.call("GET", "/api/rooms/"+roomA+"?date=soon", p.gus, nil, 422)
	p.h.call("GET", "/api/rooms/nothing", p.gus, nil, 404)
}
