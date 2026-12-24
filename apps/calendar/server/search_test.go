package main

import (
	"testing"
	"time"
)

func (p viewPeople) search(cookie, q string) object {
	p.h.t.Helper()
	got, _ := p.h.call("GET", "/api/search?q="+q, cookie, nil, 200)
	return got
}

func TestSearchGroups(t *testing.T) {
	p := viewHost(t)
	p.h.app.now = func() time.Time { return time.Date(2027, 3, 1, 8, 0, 0, 0, time.UTC) }
	p.h.call("POST", primaryEvents(), p.olga, timed("Østre gate", "2027-03-10T10:00:00", "2027-03-10T11:00:00", object{"location": "Ærlig hall"}), 200)
	p.h.call("POST", primaryEvents(), p.olga, timed("Weekly numbers", "2027-03-10T12:00:00", "2027-03-10T13:00:00", object{"recurrence": []string{"RRULE:FREQ=DAILY;COUNT=5"}}), 200)
	check(t, len(objects(p.search(p.olga, "%C3%B8stre")["events"])) == 1, "an event by its title, whatever the case of the letters")
	check(t, len(objects(p.search(p.olga, "%C3%86RLIG")["events"])) == 1, "and by its place")
	weekly := objects(p.search(p.olga, "weekly")["events"])
	check(t, len(weekly) == 1 && weekly[0]["recurring"] == true, "a series is one row")
	check(t, len(objects(p.search(p.eve, "weekly")["events"])) == 0, "a stranger finds nothing")
	people := objects(p.search(p.eve, "gus%20gu")["people"])
	check(t, len(people) == 1 && people[0]["email"] == "gus@example.org", "a person by name")
	check(t, len(objects(p.search(p.eve, "%25%25")["people"])) == 0, "a percent sign is a percent sign")
	for _, q := range []string{"", "a", "%20%20b%20"} {
		bad, _ := p.h.call("GET", "/api/search?q="+q, p.olga, nil, 422)
		check(t, obj(bad["fields"])["q"] != nil, "too short: "+q)
	}
	p.h.call("GET", "/api/search?q=gus", "", nil, 401)
}

func TestSearchKeepsPrivateTitles(t *testing.T) {
	p, _ := privateSetup(t)
	p.h.app.now = func() time.Time { return time.Date(2027, 3, 1, 8, 0, 0, 0, time.UTC) }
	check(t, len(objects(p.search(p.rita, "secret")["events"])) == 0, "a reader does not find a private title")
	check(t, len(objects(p.search(p.rita, "vault")["events"])) == 0, "nor its place")
	check(t, len(objects(p.search(p.olga, "secret")["events"])) == 1, "the owner does")
	check(t, len(objects(p.search(p.gus, "secret")["events"])) == 1, "and a guest")
}

func TestSearchRoomsForEveryRole(t *testing.T) {
	h := apiHost(t)
	for _, email := range []string{"ada@example.com", "bob@example.com", "cleo@example.com", "evan@example.com", "employee5000@example.test"} {
		got, _ := h.call("GET", "/api/search?q=oslo", h.login(email), nil, 200)
		rooms := objects(got["rooms"])
		check(t, len(rooms) > 0 && len(rooms) <= searchLimit && rooms[0]["siteId"] != "", email+" finds the rooms of a site")
	}
}
