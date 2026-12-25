package main

import (
	"strings"
	"testing"
	"time"
)

// bookingHost is roomOffice on Monday 8 March 2027, 08:00 in Oslo: Olga is a manager, Gus an employee,
// Rita an auditor, Eve runs the rooms.
func bookingHost(t *testing.T) viewPeople {
	t.Helper()
	return roomOffice(t)
}

func pageBody(extra object) object {
	body := object{"title": "Intro talk", "slug": "olga-intro", "minutes": 30, "zone": "Europe/Oslo", "daysAhead": 14,
		"windows": []object{{"weekday": 3, "from": "09:00", "to": "11:00"}}}
	for k, v := range extra {
		body[k] = v
	}
	return body
}

func (p viewPeople) bookingPage(cookie string, extra object) object {
	p.h.t.Helper()
	return obj(p.write("POST", "/api/booking-pages", cookie, pageBody(extra), 201)["item"])
}

// clocks are the free times of a day in Oslo, as "09:00 09:30".
func (p viewPeople) clocks(slug, day string) string {
	p.h.t.Helper()
	got, _ := p.h.call("GET", "/api/public/booking/"+slug+"/slots?from="+day+"&to="+day+"&zone=Europe/Oslo", "", nil, 200)
	return clockText(got)
}

func clockText(got object) string {
	out := []string{}
	for _, at := range got["items"].([]any) {
		out = append(out, time.UnixMilli(int64(at.(float64))).In(location("Europe/Oslo")).Format("15:04"))
	}
	return strings.Join(out, " ")
}

func TestBookingPagesByRole(t *testing.T) {
	p := bookingHost(t)
	page := p.bookingPage(p.olga, nil)
	path := "/api/booking-pages/" + str(page["id"])
	check(t, page["mine"] == true && page["stepMinutes"] == float64(30) && page["active"] == true && page["version"] == float64(1), "a new page is open, and steps by its length")
	p.write("POST", "/api/booking-pages", p.rita, pageBody(object{"slug": "rita-talk"}), 403)
	p.h.call("GET", "/api/booking-pages", p.rita, nil, 403)
	p.h.call("GET", "/api/booking-pages", "", nil, 401)
	for _, cookie := range []string{p.gus, p.eve} { // each role that may keep pages keeps its own only
		p.h.call("GET", path, cookie, nil, 404)
		p.h.call("GET", path+"/bookings", cookie, nil, 404)
		p.write("PATCH", path, cookie, object{"title": "Mine", "version": 1}, 404)
		p.write("DELETE", path, cookie, object{}, 404)
		got, _ := p.h.call("GET", "/api/booking-pages?owner=all", cookie, nil, 200)
		check(t, got["total"] == float64(0), "nor sees it in a list")
	}
	p.bookingPage(p.gus, object{"slug": "gus-talk"})
	p.bookingPage(p.eve, object{"slug": "eve-talk"})
	p.exec(t, "UPDATE work_employees SET role='admin' WHERE email='eve@example.org'")
	all, _ := p.h.call("GET", "/api/booking-pages", p.eve, nil, 200)
	mine, _ := p.h.call("GET", "/api/booking-pages?owner=me", p.eve, nil, 200)
	check(t, all["total"] == float64(3) && mine["total"] == float64(1), "an administrator sees everybody's, or the own")
	p.exec(t, "UPDATE work_employees SET active=0 WHERE email='olga@example.org'")
	got, _ := p.h.call("GET", path, p.eve, nil, 200)
	check(t, obj(got["item"])["ownerActive"] == false && obj(got["item"])["active"] == true, "the page of somebody who has left says so")
	open, _ := p.h.call("GET", "/api/booking-pages?active=yes", p.eve, nil, 200)
	check(t, open["total"] == float64(2), "and is not among those that are open")
	p.exec(t, "UPDATE work_employees SET active=1 WHERE email='olga@example.org'")
	p.write("PATCH", path, p.eve, object{"active": false, "version": 1}, 200)
	p.write("DELETE", path, p.eve, object{}, 204)
	p.h.call("GET", path, p.olga, nil, 404)
}

func TestSlugUnique(t *testing.T) {
	p := bookingHost(t)
	first := p.bookingPage(p.olga, nil)
	for slug, why := range map[string]string{"olga-intro": "taken", " OLGA-Intro ": "taken whatever the case", "manage": "a word of ours", "ab": "too short", "blå-time": "not a to z", "a b c": "a space", strings.Repeat("a", 41): "too long"} {
		bad := p.write("POST", "/api/booking-pages", p.gus, pageBody(object{"slug": slug}), 422)
		check(t, obj(bad["fields"])["slug"] != nil && len(obj(bad["fields"])) == 1, why)
	}
	second := p.bookingPage(p.gus, object{"slug": "gus-intro"})
	bad := p.write("PATCH", "/api/booking-pages/"+str(second["id"]), p.gus, object{"slug": "olga-intro", "version": 1}, 422)
	check(t, obj(bad["fields"])["slug"] != nil, "nor by a change")
	p.write("PATCH", "/api/booking-pages/"+str(first["id"]), p.olga, object{"slug": "olga-intro", "title": "Hello", "version": 1}, 200)
}

func TestBookingPageFieldsAreChecked(t *testing.T) {
	p := bookingHost(t)
	bad := obj(p.write("POST", "/api/booking-pages", p.olga, object{"title": " ", "slug": "x", "minutes": 4, "stepMinutes": 1, "bufferBefore": -1, "bufferAfter": 999, "noticeMinutes": -5,
		"daysAhead": 0, "dailyCap": 51, "zone": "Mars/Base", "roomId": "nowhere", "windows": []object{{"weekday": 1, "from": "10:00", "to": "09:00"}, {"weekday": 2, "from": "09:00", "to": "11:00"},
			{"weekday": 2, "from": "10:00", "to": "12:00"}, {"weekday": 9, "from": "09:00", "to": "11:00"}}}, 422)["fields"])
	for _, key := range []string{"title", "slug", "minutes", "stepMinutes", "bufferBefore", "bufferAfter", "noticeMinutes", "daysAhead", "dailyCap", "zone", "roomId", "windows.0.to", "windows.2.from", "windows.3.weekday"} {
		check(t, bad[key] != nil, "the field is named: "+key)
	}
	for _, windows := range [][]object{{}, {{"weekday": 1, "from": "09:00", "to": "09:20"}}} {
		bad = obj(p.write("POST", "/api/booking-pages", p.olga, pageBody(object{"windows": windows}), 422)["fields"])
		check(t, bad["windows"] != nil, "a week with a time that is long enough")
	}
	for _, room := range []string{roomAppr, roomRestr} {
		bad = obj(p.write("POST", "/api/booking-pages", p.olga, pageBody(object{"roomId": room}), 422)["fields"])
		check(t, bad["roomId"] != nil, "a room the owner cannot settle: "+room)
	}
	page := p.bookingPage(p.olga, nil)
	path := "/api/booking-pages/" + str(page["id"])
	p.write("PATCH", path, p.olga, object{"title": "New"}, 422)
	p.write("PATCH", path, p.olga, object{"title": "New", "version": 1}, 200)
	stale := p.write("PATCH", path, p.olga, object{"title": "Newer", "version": 1}, 409)
	check(t, stale["code"] == "conflict" && obj(stale["current"])["title"] == "New", "409 with the stored page")
}

func TestBookingSlotsBuffersNoticeAndCap(t *testing.T) {
	p := bookingHost(t)
	page := p.bookingPage(p.olga, nil)
	const day, week = "2027-03-10", "2027-03-17"
	check(t, p.clocks("olga-intro", day) == "09:00 09:30 10:00 10:30", "the window, by its length")
	check(t, p.clocks("olga-intro", "2027-03-11") == "" && p.clocks("olga-intro", "2027-03-24") == "", "no other day, and not beyond the days ahead")
	version := 1
	change := func(body object) {
		t.Helper()
		body["version"] = version
		p.write("PATCH", "/api/booking-pages/"+str(page["id"]), p.olga, body, 200)
		version++
	}
	change(object{"stepMinutes": 15})
	check(t, p.clocks("olga-intro", day) == "09:00 09:15 09:30 09:45 10:00 10:15 10:30", "steps shorter than the talk")
	change(object{"stepMinutes": 30})
	// 09:50-10:00 is taken.
	p.write("POST", "/api/events", p.olga, object{"title": "Call", "start": day + "T09:50", "end": day + "T10:00", "zone": "Europe/Oslo"}, 201)
	check(t, p.clocks("olga-intro", day) == "09:00 10:00 10:30", "the owner's own meeting")
	change(object{"bufferBefore": 5})
	check(t, p.clocks("olga-intro", day) == "09:00 10:30", "five minutes before each talk")
	change(object{"bufferAfter": 25})
	check(t, p.clocks("olga-intro", day) == "10:30", "and twenty-five after")
	change(object{"bufferBefore": 0, "bufferAfter": 0, "noticeMinutes": 50 * 60}) // it is Monday 08:00
	check(t, p.clocks("olga-intro", day) == "10:00 10:30", "fifty hours ahead")
	change(object{"noticeMinutes": 0, "dailyCap": 1})
	at := time.Date(2027, 3, 17, 8, 0, 0, 0, time.UTC).UnixMilli()
	check(t, p.clocks("olga-intro", week) == "09:00 09:30 10:00 10:30", "a day without bookings")
	p.write("POST", "/api/public/booking/olga-intro/book", "", object{"startMs": at, "name": "Kari", "email": "kari@example.net"}, 201)
	check(t, p.clocks("olga-intro", week) == "", "one a day")
	change(object{"dailyCap": 2})
	check(t, p.clocks("olga-intro", week) == "09:30 10:00 10:30", "two a day")
	p.away(p.olga, day, day, "", 201)
	check(t, p.clocks("olga-intro", day) == "", "she is away")
	// Maundy Thursday, 25 March, is a public holiday at her site.
	change(object{"daysAhead": 30, "windows": []object{{"weekday": 4, "from": "09:00", "to": "10:00"}}})
	check(t, p.clocks("olga-intro", "2027-03-18") == "09:00 09:30" && p.clocks("olga-intro", "2027-03-25") == "", "a holiday has no times")
	for _, query := range []string{"", "from=2027-03-10&to=2027-03-09", "from=2027-03-10&to=2027-05-11", "from=2027-03-10&to=2027-03-10&zone=Mars"} {
		p.h.call("GET", "/api/public/booking/olga-intro/slots?"+query, "", nil, 422)
	}
}

// The clock skips 02:00 to 03:00 on 28 March 2027, and has 02:00 to 03:00 twice on 31 October.
func TestOpenSlotsAcrossClockChanges(t *testing.T) {
	oslo := location("Europe/Oslo")
	starts := func(date string) string {
		day, _ := dayOfISO(date)
		in := slotInput{Loc: oslo, Windows: map[string][][2]int{"7": {{60, 240}}}, Minutes: 30, Step: 30, LastDay: day, From: wallInstant(oslo, day, 0), To: wallInstant(oslo, day+1, 0)}
		out, before := []string{}, int64(0)
		for _, at := range openSlots(in) {
			check(t, at > before, "each moment once, in order")
			before = at
			out = append(out, time.Unix(at, 0).In(oslo).Format("15:04"))
		}
		return strings.Join(out, " ")
	}
	check(t, starts("2027-03-21") == "01:00 01:30 02:00 02:30 03:00 03:30", "a plain Sunday")
	check(t, starts("2027-03-28") == "01:00 01:30 03:00 03:30", "the short night: "+starts("2027-03-28"))
	check(t, starts("2027-10-31") == "01:00 01:30 02:00 02:30 03:00 03:30", "the long night")
}

func TestSlotsSubtractRoomBusy(t *testing.T) {
	p := bookingHost(t)
	page := p.bookingPage(p.olga, object{"roomId": roomA})
	check(t, page["roomName"] == "Galdhøpiggen" && page["problem"] == "", "with a room")
	p.write("POST", "/api/events", p.gus, inRoom(roomA, "Theirs", object{"end": "2027-03-10T10:30"}), 201)
	check(t, p.clocks("olga-intro", "2027-03-10") == "09:00 09:30 10:30", "somebody else has the room at ten")
	p.exec(t, "UPDATE resources SET min_notice_minutes=? WHERE id=?", 50*60, roomA)
	check(t, p.clocks("olga-intro", "2027-03-10") == "10:30", "the room asks for its own notice")
	p.write("POST", "/api/rooms/deactivate", p.eve, object{"ids": []string{roomA}}, 200)
	check(t, p.clocks("olga-intro", "2027-03-10") == "", "a room out of use has no times")
	got, _ := p.h.call("GET", "/api/booking-pages/"+str(page["id"]), p.olga, nil, 200)
	check(t, obj(got["item"])["problem"] == "room", "and the owner is told why")
}

func TestDemoBookings(t *testing.T) {
	for _, at := range []time.Time{time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC), time.Date(2026, 12, 23, 9, 0, 0, 0, time.UTC)} {
		_, h := storeAt(t, at)
		bob := h.login("bob@example.com")
		got, _ := h.call("GET", "/api/booking-pages?owner=me&sort=title", bob, nil, 200)
		pages := objects(got["items"])
		check(t, len(pages) == 2 && pages[0]["title"] == "30 min intro" && pages[0]["upcoming"] == float64(8) && pages[1]["active"] == false, "Bob's two pages, eight bookings ahead")
		path := "/api/booking-pages/" + str(pages[0]["id"])
		one, _ := h.call("GET", path, bob, nil, 200)
		check(t, obj(one["numbers"])["cancelled"] == float64(2) && obj(one["numbers"])["upcoming"] == float64(8), "and two that were cancelled")
		list, _ := h.call("GET", path+"/bookings?status=booked", bob, nil, 200)
		check(t, list["total"] == float64(8), "the list agrees")
		h.call("GET", "/api/public/booking/supplier-review", "", nil, 404)
		status, _, _ := h.send("DELETE", path, bob, jsonKey("d"), "{}")
		check(t, status == 409, "a page with bookings ahead is not deleted")
	}
}
