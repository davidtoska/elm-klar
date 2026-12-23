package main

import "testing"

func invite(p viewPeople, title string, extra object) object {
	body := meeting(title, object{"guests": []object{{"email": "gus@example.org"}}})
	for k, v := range extra {
		body[k] = v
	}
	return obj(p.write("POST", "/api/events", p.olga, body, 201)["event"])
}

func (p viewPeople) invitations(cookie, query string) object {
	got, _ := p.h.call("GET", "/api/invitations"+query, cookie, nil, 200)
	return got
}

func TestRespondSeriesAndOneOccurrence(t *testing.T) {
	p := viewHost(t)
	ev := invite(p, "Weekly", object{"rrule": "FREQ=WEEKLY;COUNT=3"})
	id := str(ev["id"])
	path := "/api/events/olga@example.org/" + id
	starts := p.starts(id)
	list := p.invitations(p.gus, "")
	check(t, list["total"] == float64(1) && list["waiting"] == float64(1), "a series is one invitation")
	row := objects(list["items"])[0]
	check(t, row["title"] == "Weekly" && row["startMs"] == float64(starts[0]*1000) && row["response"] == "needsAction", "with its next occurrence")

	p.write("POST", path+"/respond", p.gus, object{"response": "tentative", "comment": "Travelling", "scope": "all"}, 200)
	detail, _ := p.h.call("GET", path, p.olga, nil, 200)
	check(t, obj(detail["tally"])["tentative"] == float64(1), "the organiser sees the tally")
	note := ""
	for _, g := range objects(detail["attendees"]) {
		if g["email"] == "gus@example.org" {
			note = str(g["comment"])
		}
	}
	check(t, note == "Travelling", "and the note")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='olga@example.org' AND code='event.replied'") == 1, "and is told")
	edit, _ := p.h.call("GET", path+"/edit", p.olga, nil, 200)
	check(t, edit["version"] == ev["version"], "a reply is not a new version of the event")

	body := meeting("Weekly status", object{"rrule": "FREQ=WEEKLY;COUNT=3", "guests": []object{{"email": "gus@example.org"}}, "version": ev["version"], "scope": "all"})
	p.write("PATCH", path, p.olga, body, 200)
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND response='tentative' AND comment='Travelling'", id) == 1, "a new title keeps the reply and its note")

	p.write("POST", path+"/respond", p.gus, object{"response": "declined", "scope": "this", "originalStartMs": starts[1] * 1000}, 200)
	check(t, p.h.count("SELECT COUNT(*) FROM occurrence_responses WHERE event_id=? AND email='gus@example.org' AND response='declined' AND original_start_utc=?", id, starts[1]) == 1, "one date has its own reply")
	own := map[int64]string{}
	for _, item := range p.occurrences(p.gus, "from=2027-03-01&to=2027-04-01&zone=Europe/Oslo") {
		own[int64(item["startMs"].(float64))/1000] = str(item["response"])
	}
	check(t, own[starts[0]] == "tentative" && own[starts[1]] == "declined" && own[starts[2]] == "tentative", "the other dates keep the series' reply")
	p.write("POST", path+"/respond", p.gus, object{"response": "declined", "scope": "this", "originalStartMs": 1000}, 422)

	p.write("POST", path+"/respond", p.gus, object{"response": "accepted"}, 200)
	check(t, p.h.count("SELECT COUNT(*) FROM occurrence_responses WHERE event_id=? AND email='gus@example.org'", id) == 0, "a reply to the series replaces the single ones")
	check(t, p.invitations(p.gus, "")["waiting"] == float64(0), "nothing waits")
}

func TestRespondRefusals(t *testing.T) {
	p := viewHost(t)
	id := str(invite(p, "One", nil)["id"])
	path := "/api/events/olga@example.org/" + id + "/respond"
	yes := object{"response": "accepted"}
	p.write("POST", path, p.eve, yes, 404)
	organiser := p.write("POST", path, p.olga, yes, 403)
	check(t, organiser["code"] == "notInvited", "the organiser has no invitation to answer")
	p.share("olga@example.org", "rita@example.org", "reader")
	p.write("POST", path, p.rita, yes, 403)
	bad := p.write("POST", path, p.gus, object{"response": "perhaps"}, 422)
	check(t, obj(bad["fields"])["response"] != nil, "an unknown answer names its field")
	p.write("DELETE", "/api/events/olga@example.org/"+id, p.olga, object{}, 200)
	gone := p.write("POST", path, p.gus, yes, 409)
	check(t, gone["code"] == "eventCancelled", "a cancelled event takes no reply")
	check(t, p.invitations(p.gus, "")["total"] == float64(0), "and leaves the inbox")
}

func TestReplyNeedsCalendarWrite(t *testing.T) {
	p := viewHost(t)
	id := str(invite(p, "One", nil)["id"])
	if _, err := p.h.app.store.db.Exec("INSERT INTO work_employees(email,name,department,role) VALUES('gus@example.org','Gus','Finance','auditor') ON CONFLICT(email) DO UPDATE SET role='auditor'"); err != nil {
		t.Fatal(err)
	}
	one := p.write("POST", "/api/events/olga@example.org/"+id+"/respond", p.gus, object{"response": "accepted"}, 403)
	check(t, one["code"] == "forbidden", "an auditor may not reply")
	p.write("POST", "/api/invitations/respond", p.gus, object{"items": []object{{"calendarId": "olga@example.org", "eventId": id, "response": "accepted"}}}, 403)
	check(t, p.invitations(p.gus, "")["total"] == float64(1), "but reads the inbox")
}

func TestBulkRespondAllOrNothing(t *testing.T) {
	p := viewHost(t)
	items := []object{}
	for _, title := range []string{"A", "B", "C"} {
		items = append(items, object{"calendarId": "olga@example.org", "eventId": str(invite(p, title, nil)["id"]), "response": "accepted"})
	}
	bad := append(append([]object{}, items...), object{"calendarId": "olga@example.org", "eventId": "nothing", "response": "accepted"})
	p.write("POST", "/api/invitations/respond", p.gus, object{"items": bad}, 404)
	accepted := func() int {
		return p.h.count("SELECT COUNT(*) FROM event_attendees WHERE email='gus@example.org' AND response='accepted' AND calendar_id='olga@example.org'")
	}
	check(t, accepted() == 0, "one bad item stores none")
	check(t, objects(p.invitations(p.gus, "?response=needsAction")["items"])[0]["clashes"] == float64(2), "three at the same time clash")
	p.write("POST", "/api/invitations/respond", p.gus, object{"items": items}, 200)
	check(t, accepted() == 3, "three accepted rows")
	check(t, p.invitations(p.gus, "?response=needsAction")["total"] == float64(0), "the filter follows")
	p.write("POST", "/api/invitations/respond", p.gus, object{"items": []object{}}, 422)
	p.h.call("GET", "/api/invitations?response=maybe", p.gus, nil, 422)
}
