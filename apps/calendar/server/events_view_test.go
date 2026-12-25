package main

import (
	"path/filepath"
	"strings"
	"testing"
)

type viewPeople struct {
	h                    *testHost
	olga, gus, rita, eve string
}

// viewHost is a host without the demo seed and four registered people: Olga organises, Gus
// is invited, Rita reads Olga's calendar, Eve has no access.
func viewHost(t *testing.T) viewPeople {
	t.Helper()
	h := host(t, filepath.Join(t.TempDir(), "view.sqlite"), "", false, "")
	p := viewPeople{h, h.register("Olga Organiser", "olga@example.org"), h.register("Gus Guest", "gus@example.org"),
		h.register("Rita Reader", "rita@example.org"), h.register("Eve Outsider", "eve@example.org")}
	// Four plain employees: the first account of a company is its administrator (org_test.go has that),
	// and a test that wants a role or a department writes the row itself.
	if _, err := h.app.store.db.Exec("DELETE FROM work_employees"); err != nil {
		t.Fatal(err)
	}
	return p
}

func (p viewPeople) share(calendar, email, role string) {
	p.h.call("POST", "/calendar/v3/calendars/"+calendar+"/acl", p.olga, object{"role": role, "scope": object{"type": "user", "value": email}}, 200)
}

func timed(summary, from, to string, extra object) object {
	ev := object{"summary": summary,
		"start": object{"dateTime": from, "timeZone": "Europe/Oslo"}, "end": object{"dateTime": to, "timeZone": "Europe/Oslo"}}
	for k, v := range extra {
		ev[k] = v
	}
	return ev
}

func (p viewPeople) occurrences(cookie, query string) []object {
	p.h.t.Helper()
	got, _ := p.h.call("GET", "/api/occurrences?"+query, cookie, nil, 200)
	return objects(got["items"])
}

func TestOccurrenceRangeAndZoneWidening(t *testing.T) {
	p := viewHost(t)
	p.h.call("POST", primaryEvents(), p.olga, timed("Late", "2027-03-10T23:30:00", "2027-03-11T00:30:00", nil), 200)
	count := func(query string) int { return len(p.occurrences(p.olga, query)) }
	check(t, count("from=2027-03-11&to=2027-03-11&zone=Europe/Oslo") == 1, "Oslo: the event reaches the 11th")
	check(t, count("from=2027-03-10&to=2027-03-10&zone=Europe/Oslo") == 1, "Oslo: and starts on the 10th")
	check(t, count("from=2027-03-11&to=2027-03-11&zone=America/New_York") == 0, "New York: nothing on the 11th")
	check(t, count("from=2027-03-10&to=2027-03-10&zone=America/New_York") == 1, "New York: 17:30 on the 10th")
	check(t, count("from=2027-03-12&to=2027-03-20&zone=Europe/Oslo") == 0, "a later range holds nothing")
	items := p.occurrences(p.olga, "from=2027-03-10&to=2027-03-10&zone=Europe/Oslo")
	check(t, items[0]["startMs"].(float64)-items[0]["endMs"].(float64) == -3600*1000, "milliseconds, one hour long")
	days, _ := p.h.call("GET", "/api/occurrences/days?from=2027-03-09&to=2027-03-12&zone=Europe/Oslo", p.olga, nil, 200)
	counts := obj(days["days"])
	check(t, len(counts) == 2 && counts["2027-03-10"] == float64(1) && counts["2027-03-11"] == float64(1), "per-day counts follow the viewer's zone")
	days, _ = p.h.call("GET", "/api/occurrences/days?from=2027-03-09&to=2027-03-12&zone=America/New_York", p.olga, nil, 200)
	check(t, len(obj(days["days"])) == 1 && obj(days["days"])["2027-03-10"] == float64(1), "New York counts the 10th only")

	// an all-day event keeps its dates in every zone
	p.h.call("POST", primaryEvents(), p.olga, object{"summary": "Offsite", "start": object{"date": "2027-03-15"}, "end": object{"date": "2027-03-17"}}, 200)
	for _, zone := range []string{"Europe/Oslo", "America/New_York", "Asia/Tokyo"} {
		got := p.occurrences(p.olga, "from=2027-03-16&to=2027-03-16&zone="+zone)
		check(t, len(got) == 1 && got[0]["from"] == "2027-03-15" && got[0]["to"] == "2027-03-16", "all-day dates in "+zone)
		check(t, len(p.occurrences(p.olga, "from=2027-03-17&to=2027-03-17&zone="+zone)) == 0, "the exclusive end date is not in the event")
	}

	// limits and errors
	status := func(query string) object {
		got, _ := p.h.call("GET", "/api/occurrences?"+query, p.olga, nil, 422)
		return got
	}
	check(t, status("from=2027-01-01&to=2027-03-04&zone=UTC")["code"] == "rangeTooLarge", "63 days is rangeTooLarge")
	check(t, count("from=2027-01-01&to=2027-03-03&zone=UTC") == 0, "62 days is fine")
	check(t, obj(status("from=nope&to=2027-03-04")["fields"])["from"] != nil, "a bad date names its field")
	check(t, obj(status("from=2027-03-04&to=2027-03-01")["fields"])["to"] != nil, "an end before the start")
	check(t, obj(status("from=2027-03-01&to=2027-03-04&zone=Mars/Base")["fields"])["zone"] != nil, "an unknown zone")
	p.h.call("GET", "/api/occurrences?from=2027-03-01&to=2027-03-04", "", nil, 401)
}

func TestInvitedEventShowsInAttendeesPrimary(t *testing.T) {
	p := viewHost(t)
	team, _ := p.h.call("POST", "/calendar/v3/calendars", p.olga, object{"summary": "Team"}, 200)
	teamID := str(team["id"])
	p.h.call("POST", "/calendar/v3/calendars/"+teamID+"/events", p.olga,
		timed("Planning", "2027-03-10T10:00:00", "2027-03-10T11:00:00", object{"attendees": []object{{"email": "gus@example.org"}}}), 200)
	const range1 = "from=2027-03-08&to=2027-03-14&zone=Europe/Oslo"
	for _, query := range []string{range1, range1 + "&calendars=primary", range1 + "&calendars=gus@example.org"} {
		items := p.occurrences(p.gus, query)
		check(t, len(items) == 1, "Gus sees the invitation: "+query)
		check(t, items[0]["invited"] == true && items[0]["role"] == "attendee" && items[0]["calendarId"] == teamID && items[0]["title"] == "Planning", "marked invited")
		check(t, items[0]["response"] == "needsAction", "with his own reply")
	}
	check(t, len(p.occurrences(p.gus, range1+"&calendars="+teamID)) == 0, "asking for the team calendar alone gives no invitation: Gus has no role there")
	check(t, len(p.occurrences(p.eve, range1)) == 0, "a stranger sees nothing")
	p.h.call("PATCH", primaryEvents()+"/"+str(p.occurrences(p.gus, range1)[0]["eventId"]), p.gus,
		object{"attendees": []object{{"email": "gus@example.org", "responseStatus": "accepted"}}}, 200)
	check(t, p.occurrences(p.gus, range1)[0]["response"] == "accepted", "the reply shows")
	// a declined occurrence of a series is the person's own row
	check(t, len(p.occurrences(p.olga, range1+"&calendars="+teamID)) == 1, "the organiser reads it as owner")
	own := p.occurrences(p.olga, range1)
	check(t, len(own) == 1 && own[0]["invited"] == false && own[0]["role"] == "owner", "no duplicate for the organiser")
}

func privateSetup(t *testing.T) (viewPeople, string) {
	p := viewHost(t)
	p.share("olga@example.org", "rita@example.org", "reader")
	ev, _ := p.h.call("POST", primaryEvents(), p.olga, timed("Secret plan", "2027-03-10T10:00:00", "2027-03-10T11:00:00",
		object{"visibility": "private", "location": "Vault 7", "attendees": []object{{"email": "gus@example.org"}}}), 200)
	return p, str(ev["id"])
}

func TestPrivateEventIsMasked(t *testing.T) {
	p, id := privateSetup(t)
	const query = "from=2027-03-10&to=2027-03-10&zone=Europe/Oslo"
	got, _ := p.h.call("GET", "/api/occurrences?"+query+"&calendars=olga@example.org", p.rita, nil, 200)
	items := objects(got["items"])
	check(t, len(items) == 1 && items[0]["title"] == "Private" && items[0]["masked"] == "private" && items[0]["location"] == "", "a reader reads Private")
	check(t, items[0]["eventId"] == id && items[0]["startMs"] != nil, "the time stays")
	check(t, items[0]["attendeeCount"] == float64(0) && items[0]["organizer"] == "", "no details")
	raw, _ := jsonText(got)
	check(t, !strings.Contains(raw, "Secret plan") && !strings.Contains(raw, "Vault 7") && !strings.Contains(raw, "gus@example.org"), "nothing leaks in the body")
	own := p.occurrences(p.olga, query)
	check(t, own[0]["title"] == "Secret plan" && own[0]["masked"] == "none", "the owner reads everything")
	guest := p.occurrences(p.gus, query)
	check(t, len(guest) == 1 && guest[0]["title"] == "Secret plan", "an invited attendee reads the invitation")
	nb, _, _ := p.h.send("GET", "/api/occurrences?"+query+"&calendars=olga@example.org", p.rita, map[string]string{"Accept-Language": "nb"}, "")
	check(t, nb == 200, "norwegian request")
}

func TestFreeBusyReaderSeesBusyOnly(t *testing.T) {
	p, _ := privateSetup(t)
	p.h.call("POST", primaryEvents(), p.olga, timed("Open meeting", "2027-03-10T13:00:00", "2027-03-10T14:00:00", object{"location": "Room 1"}), 200)
	p.share("olga@example.org", "eve@example.org", "freeBusyReader")
	got, _ := p.h.call("GET", "/api/occurrences?from=2027-03-10&to=2027-03-10&zone=Europe/Oslo", p.eve, nil, 200)
	items := objects(got["items"])
	check(t, len(items) == 2, "both events draw as blocks")
	for _, item := range items {
		check(t, item["title"] == "Busy" && item["masked"] == "busy" && item["location"] == "" && item["organizer"] == "" && item["role"] == "freeBusyReader", "grey Busy block")
	}
	raw, _ := jsonText(got)
	check(t, !strings.Contains(raw, "Open meeting") && !strings.Contains(raw, "Room 1") && !strings.Contains(raw, "Secret"), "no title or place")
}

// TestNoRouteLeaksPrivateTitle walks the route table as a reader of the calendar. Every
// slice that adds a read route extends the table, so it is walked here too.
func TestNoRouteLeaksPrivateTitle(t *testing.T) {
	p, _ := privateSetup(t)
	walked := 0
	for _, rt := range p.h.app.routes() {
		if rt.method != "GET" || strings.Contains(rt.pattern, "{") {
			continue
		}
		path := rt.pattern
		if strings.Contains(path, "/occurrences") || strings.Contains(path, "/api/events") {
			path += "?from=2027-03-08&to=2027-03-14&zone=Europe/Oslo"
		}
		if path == "/api/search" {
			path += "?q=secret"
		}
		status, body, _ := p.h.send("GET", path, p.rita, nil, "")
		raw, _ := jsonText(body)
		if status >= 500 || strings.Contains(raw, "Secret plan") || strings.Contains(raw, "Vault 7") {
			t.Errorf("%s: status %d leaks %s", rt.pattern, status, raw)
		}
		walked++
	}
	check(t, walked >= 5, "the walk covers the read routes")
}

func TestLegacyAndNewApiSeeTheSameEvent(t *testing.T) {
	p := viewHost(t)
	ev, _ := p.h.call("POST", primaryEvents(), p.olga, timed("Same thing", "2027-03-10T10:00:00", "2027-03-10T11:30:00", object{"location": "Hall"}), 200)
	legacy, _ := p.h.call("GET", primaryEvents()+"?timeMin=2027-03-10T00:00:00Z&timeMax=2027-03-11T00:00:00Z", p.olga, nil, 200)
	old := objects(legacy["items"])
	items := p.occurrences(p.olga, "from=2027-03-10&to=2027-03-10&zone=Europe/Oslo")
	check(t, len(old) == 1 && len(items) == 1, "one event each")
	check(t, items[0]["eventId"] == old[0]["id"] && items[0]["eventId"] == ev["id"], "same id")
	check(t, items[0]["title"] == old[0]["summary"] && items[0]["location"] == old[0]["location"], "same words")
	start, _ := parseDateTime(str(obj(old[0]["start"])["dateTime"]), "Europe/Oslo")
	end, _ := parseDateTime(str(obj(old[0]["end"])["dateTime"]), "Europe/Oslo")
	check(t, int64(items[0]["startMs"].(float64)) == start.UnixMilli() && int64(items[0]["endMs"].(float64)) == end.UnixMilli(), "same instants")
}

func TestBusyOf(t *testing.T) {
	p := viewHost(t)
	ev, _ := p.h.call("POST", primaryEvents(), p.olga, timed("Daily", "2027-03-10T10:00:00", "2027-03-10T11:00:00",
		object{"recurrence": []string{"RRULE:FREQ=DAILY;COUNT=3"}, "attendees": []object{{"email": "gus@example.org"}, {"email": "room1", "resource": true}}}), 200)
	id := str(ev["id"])
	starts := p.h.occurrenceStarts("olga@example.org", id)
	tx, err := p.h.app.store.db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback()
	blocks := func(who ...string) []busyBlock {
		got, err := busyOf(tx, who, starts[0]-3600, starts[2]+7200)
		if err != nil {
			t.Fatal(err)
		}
		return got
	}
	check(t, len(blocks("gus@example.org")) == 3 && len(blocks("olga@example.org")) == 3, "guest and organiser are busy on three days")
	check(t, len(blocks("room1")) == 0, "a room that has not accepted is not busy")
	check(t, len(blocks("eve@example.org")) == 0 && len(blocks()) == 0, "others are free")
	if _, err = tx.Exec("UPDATE event_attendees SET response='accepted' WHERE email='room1'"); err != nil {
		t.Fatal(err)
	}
	check(t, len(blocks("room1")) == 3, "an accepted room is busy")
	if _, err = tx.Exec("INSERT INTO occurrence_responses(calendar_id,event_id,original_start_utc,email,response) VALUES('olga@example.org',?,?,'gus@example.org','declined')", id, starts[1]); err != nil {
		t.Fatal(err)
	}
	got := blocks("gus@example.org")
	check(t, len(got) == 2 && got[0].StartUTC == starts[0] && got[1].StartUTC == starts[2], "a declined occurrence frees the person")
	if _, err = tx.Exec("UPDATE event_attendees SET response='declined' WHERE email='gus@example.org'"); err != nil {
		t.Fatal(err)
	}
	check(t, len(blocks("gus@example.org")) == 0, "a declining attendee is free")
	if _, err = tx.Exec("UPDATE occurrences SET busy=0 WHERE start_utc=?", starts[0]); err != nil {
		t.Fatal(err)
	}
	check(t, len(blocks("olga@example.org")) == 2, "a transparent or cancelled occurrence blocks nobody")
	after, err := busyOf(tx, []string{"olga@example.org"}, starts[0]+3600, starts[0]+7200)
	check(t, err == nil && len(after) == 0, "a range that starts when the meeting ends is free")
}
