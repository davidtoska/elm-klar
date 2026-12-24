package main

import (
	"context"
	"testing"
	"time"
)

func (p viewPeople) replyOf(id, email string) (string, string) {
	p.h.t.Helper()
	var response, note string
	if err := p.h.app.store.db.QueryRow("SELECT response,comment FROM event_attendees WHERE event_id=? AND email=?", id, email).Scan(&response, &note); err != nil {
		p.h.t.Fatal(err)
	}
	return response, note
}

func (p viewPeople) away(cookie, from, to, note string, status int) object {
	return p.write("POST", "/api/out-of-office", cookie, object{"from": from, "to": to, "note": note}, status)
}

func TestOutOfOfficeAutoDeclines(t *testing.T) {
	p := viewHost(t)
	single := str(invite(p, "Budget", nil)["id"])
	outside := str(invite(p, "Later", object{"start": "2027-03-12T10:00", "end": "2027-03-12T11:00"})["id"])
	night := str(invite(p, "Night shift", object{"start": "2027-03-10T23:00", "end": "2027-03-11T01:00"})["id"])
	series, starts := standup(p) // Wednesdays from 10 March
	p.write("POST", "/api/events/olga@example.org/"+single+"/respond", p.gus, object{"response": "accepted"}, 200)

	set := p.away(p.gus, "2027-03-10", "2027-03-10", "On a mountain", 201)
	check(t, set["declined"] == float64(2), "the meeting and one date of the series are declined")
	response, note := p.replyOf(single, "gus@example.org")
	check(t, response == "declined" && note == "On a mountain", "with the note, also when he had said yes")
	response, _ = p.replyOf(outside, "gus@example.org")
	check(t, response == "needsAction", "another day is left alone")
	response, _ = p.replyOf(night, "gus@example.org")
	check(t, response == "needsAction", "and so is a meeting that is only partly covered")
	response, _ = p.replyOf(series, "gus@example.org")
	check(t, response == "needsAction" && p.h.count("SELECT COUNT(*) FROM occurrence_responses WHERE event_id=? AND email='gus@example.org' AND response='declined' AND comment='On a mountain' AND original_start_utc=?", series, starts[0]) == 1 &&
		p.h.count("SELECT COUNT(*) FROM occurrence_responses WHERE event_id=?", series) == 1, "a series only on the date away")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='olga@example.org' AND code='event.replied' AND entity_id=? AND json_extract(data,'$.comment')='On a mountain'", single) == 1, "the organiser is told")

	// Later invitations.
	made := p.write("POST", "/api/events", p.olga, meeting("New", object{"guests": []object{{"email": "gus@example.org"}, {"email": "rita@example.org"}}}), 201)
	response, note = p.replyOf(str(obj(made["event"])["id"]), "gus@example.org")
	check(t, response == "declined" && note == "On a mountain", "a new invitation is declined at once")
	warnings := objects(made["warnings"])
	check(t, len(warnings) == 1 && warnings[0]["code"] == "attendeeAway" && warnings[0]["message"] == "Gus Guest is out of office then and has declined.", "the organiser reads why")
	response, _ = p.replyOf(str(obj(made["event"])["id"]), "rita@example.org")
	check(t, response == "needsAction", "the other guest is asked as always")
	weekly := obj(p.write("POST", "/api/events", p.olga, meeting("Course", object{"rrule": "FREQ=WEEKLY;COUNT=3", "guests": []object{{"email": "gus@example.org"}}}), 201)["event"])
	check(t, p.h.count("SELECT COUNT(*) FROM occurrence_responses WHERE event_id=? AND response='declined'", str(weekly["id"])) == 1, "a new series on that date only")
	ev, _ := p.h.call("POST", "/calendar/v3/calendars/primary/events", p.olga, timed("Quick", "2027-03-10T12:00:00+01:00", "2027-03-10T12:30:00+01:00", object{"attendees": []object{{"email": "gus@example.org"}}}), 200)
	response, note = p.replyOf(str(ev["id"]), "gus@example.org")
	check(t, response == "declined" && note == "On a mountain", "the quick dialog's route follows the same rule")

	// He may say yes in spite of it, and a change of the title does not decline again.
	id := str(obj(made["event"])["id"])
	p.write("POST", "/api/events/olga@example.org/"+id+"/respond", p.gus, object{"response": "accepted"}, 200)
	p.write("PATCH", "/api/events/olga@example.org/"+id, p.olga, meeting("New name", object{"guests": []object{{"email": "gus@example.org"}, {"email": "rita@example.org"}}, "version": p.version(id), "scope": "all"}), 200)
	response, _ = p.replyOf(id, "gus@example.org")
	check(t, response == "accepted", "a yes stands")
	moved := p.write("PATCH", "/api/events/olga@example.org/"+outside, p.olga, meeting("Later", object{"guests": []object{{"email": "gus@example.org"}}, "version": p.version(outside), "scope": "all"}), 200)
	response, _ = p.replyOf(outside, "gus@example.org")
	check(t, response == "declined" && objects(obj(moved["event"])["guests"])[0]["response"] == "declined", "a meeting moved onto the day is declined")

	check(t, freeBusyItem(p, p.eve, "people=gus@example.org&allDay=1&from=2027-03-10T00:00&to=2027-03-11T00:00", "gus@example.org")["status"] == "outOfOffice", "free/busy names the kind")
}

func TestOutOfOfficeRules(t *testing.T) {
	p := viewHost(t)
	p.h.setClock(time.Date(2027, 3, 1, 12, 0, 0, 0, time.UTC))
	for _, bad := range [][3]string{{"", "2027-03-10", "from"}, {"2027-03-10", "x", "to"}, {"2027-03-10", "2027-03-09", "to"}, {"2027-02-28", "2027-03-02", "from"}, {"2027-03-10", "2028-03-10", "to"}} {
		fields := obj(p.away(p.gus, bad[0], bad[1], "", 422)["fields"])
		check(t, fields[bad[2]] != nil, "the field is named: "+bad[0]+" "+bad[1])
	}
	made := obj(p.away(p.gus, "2027-03-10", "2027-03-12", "Skiing", 201)["item"])
	id := str(made["id"])
	check(t, obj(p.away(p.gus, "2027-03-12", "2027-03-14", "", 422)["fields"])["from"] != nil, "days away do not overlap")
	mine, _ := p.h.call("GET", "/api/out-of-office", p.gus, nil, 200)
	item := objects(mine["items"])[0]
	check(t, item["from"] == "2027-03-10" && item["to"] == "2027-03-12" && item["note"] == "Skiing", "the own list has the note")
	theirs, _ := p.h.call("GET", "/api/out-of-office?person=gus@example.org", p.olga, nil, 200)
	item = objects(theirs["items"])[0]
	check(t, item["from"] == "2027-03-10" && item["note"] == nil && theirs["name"] == "Gus Guest", "a colleague reads the days, not the note")
	p.h.call("GET", "/api/out-of-office?person=nobody@example.org", p.olga, nil, 404)

	p.write("DELETE", "/api/out-of-office/"+id, p.olga, nil, 404)
	other := str(invite(p, "Meeting", nil)["id"])
	p.write("DELETE", "/api/out-of-office/"+other, p.olga, nil, 404) // an ordinary event is not removed here
	p.write("DELETE", "/api/out-of-office/"+id, p.gus, nil, 200)
	p.write("DELETE", "/api/out-of-office/"+id, p.gus, nil, 404)
	mine, _ = p.h.call("GET", "/api/out-of-office", p.gus, nil, 200)
	check(t, len(objects(mine["items"])) == 0, "and is gone")
}

func TestOutOfOfficePermissions(t *testing.T) {
	p := viewHost(t)
	setRole := func(role string) {
		if _, err := p.h.app.store.db.Exec("INSERT INTO work_employees(email,name,department,role) VALUES('gus@example.org','Gus','Finance',?) ON CONFLICT(email) DO UPDATE SET role=excluded.role", role); err != nil {
			t.Fatal(err)
		}
	}
	for i, role := range []string{"admin", "manager", "employee", "facilities"} {
		setRole(role)
		day := isoOfDay(int(time.Now().Unix()/86400) + 100 + i)
		id := str(obj(p.away(p.gus, day, day, "", 201)["item"])["id"])
		p.write("DELETE", "/api/out-of-office/"+id, p.gus, nil, 200)
	}
	setRole("auditor")
	check(t, p.away(p.gus, "2099-03-10", "2099-03-10", "", 403)["code"] == "forbidden", "an auditor has no days to set")
	p.write("DELETE", "/api/out-of-office/x", p.gus, nil, 403)
	p.h.call("GET", "/api/out-of-office?person=olga@example.org", p.gus, nil, 200)
	p.h.call("GET", "/api/out-of-office", "", nil, 401)
}

func TestReminderFiresOnce(t *testing.T) {
	p := viewHost(t)
	start := time.Date(2027, 3, 10, 9, 0, 0, 0, time.UTC) // 10:00 in Oslo
	at := start.Add(-11 * time.Minute)
	p.h.setClock(at)
	p.h.app.now = func() time.Time { return at } // and it follows at from here
	id := str(invite(p, "Budget", nil)["id"])
	remind := func(want int, about string) {
		t.Helper()
		n, err := p.h.app.remindOnce(context.Background())
		check(t, err == nil && n == want, about)
	}
	remind(0, "eleven minutes before is too early")
	at = start.Add(-10 * time.Minute)
	remind(1, "ten minutes before the organiser is reminded; who has not answered is not")
	remind(0, "once")
	p.write("POST", "/api/events/olga@example.org/"+id+"/respond", p.gus, object{"response": "tentative"}, 200)
	at = start.Add(-5 * time.Minute)
	remind(1, "a Maybe is reminded too")
	at = start.Add(time.Minute)
	remind(0, "a meeting that has started is not announced")

	list, _ := p.h.call("GET", "/api/notifications?code=event.reminder", p.gus, nil, 200)
	row := objects(list["items"])[0]
	check(t, list["total"] == float64(1) && row["unread"] == true && obj(row["data"])["title"] == "Budget" && row["startMs"] == float64(start.UnixMilli()), "the reminder is a notification with its data")

	at = start.Add(time.Hour)
	remind(0, "over")
	list, _ = p.h.call("GET", "/api/notifications?code=event.reminder&seen=0", p.gus, nil, 200)
	check(t, list["total"] == float64(0), "a reminder of a meeting that is over counts as read")

	// The event's own time wins over the person's, and the person's over ten minutes.
	at = start.Add(-3 * time.Hour)
	p.write("POST", "/api/events", p.olga, meeting("Long notice", object{"reminderMinutes": 180}), 201)
	remind(1, "three hours before")
	if _, err := p.h.app.store.db.Exec(`INSERT INTO user_settings(email,json,preferences,version) VALUES('eve@example.org','{"reminderMinutes":60}','{}',1) ON CONFLICT(email) DO UPDATE SET json=excluded.json`); err != nil {
		t.Fatal(err)
	}
	p.write("POST", "/api/events", p.eve, meeting("Hour notice", nil), 201)
	at = start.Add(-time.Hour)
	remind(1, "an hour before for who chose an hour")
	all := str(obj(p.write("POST", "/api/events", p.olga, object{"title": "Day", "allDay": true, "from": "2027-03-10", "to": "2027-03-10"}, 201)["event"])["id"])
	remind(0, "an all-day event has no reminder")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE entity_id=? AND code='event.reminder'", all) == 0, "none")
}

func TestNotificationsAreTheCallersOwn(t *testing.T) {
	p := viewHost(t)
	invite(p, "One", nil)
	invite(p, "Two", object{"start": "2027-03-11T10:00", "end": "2027-03-11T11:00"})
	list, _ := p.h.call("GET", "/api/notifications?pageSize=1", p.gus, nil, 200)
	check(t, list["total"] == float64(2) && list["unread"] == float64(2) && len(objects(list["items"])) == 1, "paged, with the number unread")
	row := objects(list["items"])[0]
	check(t, row["code"] == "event.invited" && obj(row["data"])["by"] == "Olga Organiser", "code and data")
	p.write("POST", "/api/notifications/read", p.eve, object{"ids": []string{str(row["id"])}}, 200)
	list, _ = p.h.call("GET", "/api/notifications", p.gus, nil, 200)
	check(t, list["unread"] == float64(2), "somebody else cannot read them away")
	read := p.write("POST", "/api/notifications/read", p.gus, object{"ids": []string{str(row["id"])}}, 200)
	check(t, read["unread"] == float64(1), "he can")
	p.write("POST", "/api/notifications/read", p.gus, object{"ids": []string{}}, 422)
	p.h.call("GET", "/api/notifications", "", nil, 401)
}
