package main

import (
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

const olgaFeeds = "/api/calendars/olga@example.org/feeds"

func (p viewPeople) feed(cookie, calendar, detail string) (items []object, path string) {
	p.h.t.Helper()
	got := p.write("POST", "/api/calendars/"+calendar+"/feeds", cookie, object{"name": "Phone", "detail": detail}, 201)
	return objects(got["items"]), str(got["path"])
}

// read asks as a calendar program does: without a session.
func (p viewPeople) read(path string, status int) string {
	p.h.t.Helper()
	answer, err := http.Get(p.h.server.URL + p.h.prefix + "/" + path)
	if err != nil {
		p.h.t.Fatal(err)
	}
	defer answer.Body.Close()
	raw, _ := io.ReadAll(answer.Body)
	check(p.h.t, answer.StatusCode == status, "the status of "+path+": "+answer.Status)
	if status == 200 {
		check(p.h.t, strings.HasPrefix(answer.Header.Get("Content-Type"), "text/calendar"), "a calendar file")
	}
	return strings.ReplaceAll(string(raw), "\r\n ", "")
}

func TestFeedsByRole(t *testing.T) {
	p := roomOffice(t) // Olga is a manager, Gus an employee, Rita an auditor, Eve runs the rooms.
	body := object{"name": "Phone", "detail": "full"}
	p.write("POST", "/api/calendars/rita@example.org/feeds", p.rita, body, 403)
	p.h.call("GET", olgaFeeds, "", nil, 401)
	p.h.call("GET", olgaFeeds, p.eve, nil, 404)
	p.write("POST", olgaFeeds, p.eve, body, 404)
	p.share("olga@example.org", "gus@example.org", "writer")
	p.h.call("GET", olgaFeeds, p.gus, nil, 403)
	p.write("POST", olgaFeeds, p.gus, body, 403)
	items, _ := p.feed(p.olga, "olga@example.org", "full")
	one := olgaFeeds + "/" + str(items[0]["id"])
	p.write("DELETE", one, p.gus, object{}, 403)
	p.write("DELETE", one, p.eve, object{}, 404)
	p.write("DELETE", olgaFeeds+"/nothing", p.olga, object{}, 404)
	for _, cookie := range []string{p.gus, p.eve} { // everybody who writes has one for their own
		p.feed(cookie, "primary", "busy")
	}
	bad := obj(p.write("POST", olgaFeeds, p.olga, object{"name": " ", "detail": "all"}, 422)["fields"])
	check(t, bad["name"] != nil && bad["detail"] != nil, "the fields are named")
	for i := 1; i < feedLimit; i++ {
		p.feed(p.olga, "olga@example.org", "busy")
	}
	bad = obj(p.write("POST", olgaFeeds, p.olga, body, 422)["fields"])
	check(t, bad["name"] != nil, "ten at most")
	p.write("DELETE", one, p.olga, object{}, 200)
	check(t, p.h.count("SELECT COUNT(*) FROM audit_log WHERE action='feed.remove'") == 1, "and it is written down")
}

func TestFeedTellsWhatItMay(t *testing.T) {
	p := roomOffice(t)
	p.write("POST", "/api/events", p.olga, meeting("Budget; round, one", object{"location": "Oslo", "description": "Line one\nEND:VCALENDAR", "rrule": "FREQ=WEEKLY;COUNT=4"}), 201)
	p.write("POST", "/api/events", p.olga, meeting("Dentist", object{"visibility": "private", "location": "Storgata"}), 201)
	p.write("POST", "/api/events", p.olga, object{"title": "Fair", "allDay": true, "from": "2027-03-15", "to": "2027-03-16", "zone": "Europe/Oslo"}, 201)
	secret := obj(p.write("POST", "/api/events", p.eve, meeting("Layoffs", object{"visibility": "private", "guests": []object{{"email": "olga@example.org"}}}), 201)["event"])
	p.write("POST", "/api/events", p.eve, meeting("Only Eve", nil), 201)
	_, full := p.feed(p.olga, "olga@example.org", "full")
	_, busy := p.feed(p.olga, "olga@example.org", "busy")

	text := p.read(full, 200)
	check(t, strings.HasPrefix(text, "BEGIN:VCALENDAR\r\n") && strings.HasSuffix(text, "END:VCALENDAR\r\n") && strings.Count(text, "\r\nEND:VCALENDAR") == 1, "one calendar, and no text can end it")
	check(t, strings.Count(text, "SUMMARY:Budget\\; round\\, one\r\n") == 4, "each date of the series")
	check(t, strings.Contains(text, "DTSTART:20270310T090000Z") && strings.Contains(text, "DTSTART:20270331T080000Z"), "10:00 in Oslo before and after the clock change")
	check(t, strings.Contains(text, "DTSTART;VALUE=DATE:20270315\r\nDTEND;VALUE=DATE:20270317"), "whole days, the end not included")
	check(t, strings.Count(text, "SUMMARY:Private") == 2 && !strings.Contains(text, "Dentist") && !strings.Contains(text, "Storgata") && !strings.Contains(text, "Layoffs") && !strings.Contains(text, "Only Eve"), "private events say when only")

	text = p.read(busy, 200)
	check(t, strings.Count(text, "SUMMARY:Busy") == strings.Count(text, "BEGIN:VEVENT") && !strings.Contains(text, "Oslo") && !strings.Contains(text, "Line one"), "nothing but the times")

	before := strings.Count(p.read(full, 200), "BEGIN:VEVENT")
	p.write("POST", "/api/events/eve@example.org/"+str(secret["id"])+"/respond", p.olga, object{"response": "declined"}, 200)
	check(t, strings.Count(p.read(full, 200), "BEGIN:VEVENT") == before-1, "what she declined is not in it")
}

func TestFeedAddressIsASecretThatEnds(t *testing.T) {
	p := roomOffice(t)
	key := map[string]string{"Idempotency-Key": "feed-1", "Content-Type": "application/json"}
	_, first, _ := p.h.send("POST", olgaFeeds, p.olga, key, `{"name":"Phone","detail":"full"}`)
	_, again, _ := p.h.send("POST", olgaFeeds, p.olga, key, `{"name":"Phone","detail":"full"}`)
	path := str(first["path"])
	token := strings.TrimSuffix(strings.TrimPrefix(path, "api/feed/"), ".ics")
	check(t, len(token) == 48 && again["path"] == "" && len(objects(again["items"])) == 1, "a repeat makes no second one and does not tell the address")
	check(t, p.h.count("SELECT COUNT(*) FROM api_idempotency WHERE body LIKE '%'||?||'%'", token) == 0 && p.h.count("SELECT COUNT(*) FROM calendar_feeds WHERE token_hash=?", token) == 0, "the database does not hold it")
	p.read("api/feed/"+token, 404)
	p.read("api/feed/"+token[1:]+".ics", 404)

	list := func() object { got, _ := p.h.call("GET", olgaFeeds, p.olga, nil, 200); return objects(got["items"])[0] }
	check(t, list()["readMs"] == float64(0), "nobody has read it")
	p.read(path, 200)
	check(t, list()["readMs"].(float64) > 0, "now somebody has")

	p.exec(t, "UPDATE work_employees SET active=0 WHERE email='olga@example.org'")
	p.read(path, 404)
	p.exec(t, "UPDATE work_employees SET active=1 WHERE email='olga@example.org'")
	p.read(path, 200)
	p.write("DELETE", olgaFeeds+"/"+str(list()["id"]), p.olga, object{}, 200)
	p.read(path, 404)
}

func TestFeedGoesWithItsCalendar(t *testing.T) {
	p := roomOffice(t)
	made, _ := p.h.call("POST", "/calendar/v3/calendars", p.olga, object{"summary": "Team"}, 200)
	id := str(made["id"])
	_, path := p.feed(p.olga, id, "full")
	check(t, strings.Contains(p.read(path, 200), "X-WR-CALNAME:Team"), "a team calendar has one too")
	p.exec(t, "INSERT INTO user_settings(email,json,preferences,version) VALUES('olga@example.org','{}','{\"locale\":\"nb\"}',1) ON CONFLICT(email) DO UPDATE SET preferences=excluded.preferences")
	_, busy := p.feed(p.olga, "olga@example.org", "busy")
	p.write("POST", "/api/events", p.olga, meeting("Tale", nil), 201)
	check(t, strings.Contains(p.read(busy, 200), "SUMMARY:Opptatt"), "in the owner's language")
	p.h.call("DELETE", "/calendar/v3/calendars/"+id, p.olga, nil, 204)
	p.read(path, 404)
	check(t, p.h.count("SELECT COUNT(*) FROM calendar_feeds WHERE calendar_id=?", id) == 0, "nothing is left of it")
}

func TestIcsLinesAreFolded(t *testing.T) {
	w := &icsWriter{}
	w.line("SUMMARY:" + strings.Repeat("å", 100))
	for _, line := range strings.Split(strings.TrimSuffix(w.String(), "\r\n"), "\r\n") {
		check(t, len(line) <= 75 && strings.ToValidUTF8(line, "?") == line, "at most 75 octets, and whole letters")
	}
	check(t, strings.ReplaceAll(w.String(), "\r\n ", "") == "SUMMARY:"+strings.Repeat("å", 100)+"\r\n", "nothing is lost")
	uid := func(r occurrenceRecord, item object) string {
		w := &icsWriter{}
		w.event(r, item, "x")
		return strings.Split(w.String(), "\r\n")[1]
	}
	at := time.Date(2027, 3, 10, 9, 0, 0, 0, time.UTC).Unix()
	whole := uid(occurrenceRecord{eventID: "a", start: at, end: at + 60}, object{"masked": maskNone})
	moved := uid(occurrenceRecord{eventID: "b", start: at + 3600, end: at + 7200}, object{"masked": maskNone, "seriesId": "a", "originalStartMs": at * 1000})
	check(t, whole == moved, "a moved date keeps its name")
}
