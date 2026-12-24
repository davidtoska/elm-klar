package main

import (
	"strconv"
	"strings"
	"testing"
	"time"
)

func (p viewPeople) exec(t *testing.T, query string, args ...any) {
	t.Helper()
	if _, err := p.h.app.store.db.Exec(query, args...); err != nil {
		t.Fatal(err)
	}
}

func personPath(email string) string { return "/api/people/" + email }

func (p viewPeople) versionOf(email string) any {
	got, _ := p.h.call("GET", personPath(email), p.olga, nil, 200)
	return obj(got["item"])["version"]
}

func TestAuditListAndDiff(t *testing.T) {
	p := adminHost(t)
	p.write("PATCH", personPath("gus@example.org"), p.olga, object{"role": "facilities", "version": p.versionOf("gus@example.org")}, 200)
	ev := invite(p, "Secret plan", nil)
	p.exec(t, "UPDATE work_employees SET role='employee' WHERE email='gus@example.org'")
	p.h.call("GET", "/api/audit", p.gus, nil, 403)
	p.h.call("GET", "/api/audit/export.csv", p.gus, nil, 403)
	p.exec(t, "UPDATE work_employees SET role='manager' WHERE email='gus@example.org'")
	p.h.call("GET", "/api/audit", p.gus, nil, 403)
	p.h.call("GET", "/api/audit", p.eve, nil, 403)
	p.h.call("GET", "/api/audit", "", nil, 401)

	got, _ := p.h.call("GET", "/api/audit?entity=person", p.rita, nil, 200)
	check(t, got["total"] == float64(1), "one change of a person")
	row := objects(got["items"])[0]
	change := objects(row["changes"])
	check(t, row["userName"] == "Olga Organiser" && row["entityId"] == "gus@example.org" && row["masked"] == false, "who and whom")
	check(t, len(change) == 1 && change[0]["field"] == "role" && change[0]["before"] == "employee" && change[0]["after"] == "facilities", "with its diff")

	got, _ = p.h.call("GET", "/api/audit?entity=event", p.rita, nil, 200)
	row = objects(got["items"])[0]
	check(t, row["entityId"] == ev["id"] && row["masked"] == true && row["summary"] == "", "an event nobody shared stays closed")
	got, _ = p.h.call("GET", "/api/audit?entity=event", p.olga, nil, 200)
	check(t, strings.Contains(str(objects(got["items"])[0]["summary"]), "Secret plan"), "its owner reads it")
	got, _ = p.h.call("GET", "/api/audit?q=secret", p.rita, nil, 200)
	check(t, got["total"] == float64(0), "nor can it be searched for")
	got, _ = p.h.call("GET", "/api/audit?q=olga&sort=action&dir=asc", p.rita, nil, 200)
	check(t, got["total"] == float64(2), "a search on the name")

	day := p.h.app.now().UTC().Format("2006-01-02")
	got, _ = p.h.call("GET", "/api/audit?zone=UTC&from="+day+"&to="+day, p.rita, nil, 200)
	check(t, got["total"] == float64(2), "the day itself counts")
	got, _ = p.h.call("GET", "/api/audit?zone=UTC&to=2020-01-01", p.rita, nil, 200)
	check(t, got["total"] == float64(0), "nothing before")
	bad, _ := p.h.call("GET", "/api/audit?from=2027-02-02&to=2027-02-01", p.rita, nil, 422)
	check(t, obj(bad["fields"])["to"] != nil, "turned dates name the field")
	p.h.call("GET", "/api/audit?from=soon", p.rita, nil, 422)

	_, answer, _ := p.h.send("GET", "/api/audit/export.csv", p.rita, nil, "")
	csv := str(answer["csv"])
	check(t, strings.HasPrefix(csv, "\xef\xbb\xbfTime,Name") && strings.Count(csv, "\n") == 3 && !strings.Contains(csv, "Secret"), "the file holds the same rows: "+csv)
}

func TestCannotChangeOwnRole(t *testing.T) {
	p := adminHost(t)
	own := p.versionOf("olga@example.org")
	check(t, p.write("PATCH", personPath("olga@example.org"), p.olga, object{"role": "employee", "version": own}, 403)["code"] == "ownRole", "the own role")
	p.write("PATCH", personPath("olga@example.org"), p.olga, object{"active": false, "version": own}, 403)
	p.write("POST", personPath("olga@example.org")+"/offboard", p.olga, object{"meetings": "cancel", "version": own}, 403)

	path, version := personPath("gus@example.org"), p.versionOf("gus@example.org")
	for _, cookie := range []string{p.gus, p.rita, p.eve} {
		p.write("PATCH", path, cookie, object{"role": "admin", "version": version}, 403)
		p.h.call("GET", path+"/offboard", cookie, nil, 403)
		p.write("POST", path+"/offboard", cookie, object{"meetings": "cancel", "version": version}, 403)
	}
	p.write("PATCH", path, p.olga, object{"role": "king", "version": version}, 422)
	p.write("PATCH", path, p.olga, object{"role": "manager"}, 422)
	p.write("PATCH", path, p.olga, object{"manager": "gus@example.org", "version": version}, 422)
	p.write("PATCH", path, p.olga, object{"manager": "ase@example.org", "version": version}, 422)
	got := p.write("PATCH", path, p.olga, object{"role": "manager", "manager": "eve@example.org", "version": version}, 200)
	check(t, obj(got["item"])["role"] == "manager", "another person's role")
	stale := p.write("PATCH", path, p.olga, object{"role": "employee", "version": version}, 409)
	check(t, stale["code"] == "conflict" && obj(stale["current"])["role"] == "manager", "a stale version shows what is stored")
	p.write("PATCH", personPath("nobody@example.org"), p.olga, object{"role": "employee", "version": 1}, 404)
}

func TestCreatePerson(t *testing.T) {
	p := adminHost(t)
	body := func(extra object) object {
		b := object{"name": "Nina Ny", "email": "Nina@Example.org", "department": "Sales", "site": "newyork", "role": "employee", "manager": "gus@example.org"}
		for k, v := range extra {
			b[k] = v
		}
		return b
	}
	for _, cookie := range []string{p.gus, p.rita, p.eve} {
		p.write("POST", "/api/people", cookie, body(nil), 403)
	}
	bad := obj(p.write("POST", "/api/people", p.olga, body(object{"name": " ", "email": "nina", "department": "", "site": "mars", "role": "", "manager": "ase@example.org"}), 422)["fields"])
	for _, field := range []string{"name", "email", "department", "site", "role", "manager"} {
		check(t, bad[field] != nil, field+" is named")
	}
	check(t, obj(p.write("POST", "/api/people", p.olga, body(object{"email": "gus@example.org"}), 422)["fields"])["email"] != nil, "an address is used once")
	item := obj(p.write("POST", "/api/people", p.olga, body(nil), 201)["item"])
	check(t, item["email"] == "nina@example.org" && item["active"] == true && item["hasAccount"] == false && item["zone"] == "America/New_York", "a person without an account, in the zone of the site")
	check(t, p.h.count("SELECT COUNT(*) FROM audit_log WHERE action='person.create' AND entity_id='nina@example.org'") == 1, "with an audit row")
}

func TestDeactivateRefusedWhileHoldingMeetings(t *testing.T) {
	p := adminHost(t)
	path := personPath("gus@example.org")
	alone := obj(p.write("POST", "/api/events", p.gus, meeting("Focus", nil), 201)["event"])
	p.write("POST", "/api/events", p.gus, meeting("Handover", object{"guests": []object{{"email": "eve@example.org"}}}), 201)
	plan, _ := p.h.call("GET", path+"/offboard", p.olga, nil, 200)
	check(t, obj(plan["item"])["meetings"] == float64(1) && obj(obj(plan["item"])["manager"])["email"] == "olga@example.org", "one meeting is held, the manager may take it")
	refused := p.write("PATCH", path, p.olga, object{"active": false, "version": p.versionOf("gus@example.org")}, 409)
	check(t, refused["code"] == "holdsMeetings" && strings.Contains(str(refused["message"]), "1"), "refused with the number")
	check(t, p.h.count("SELECT active FROM work_employees WHERE email='gus@example.org'") == 1, "still active")
	p.write("POST", path+"/offboard", p.olga, object{"version": p.versionOf("gus@example.org")}, 422)
	p.write("POST", path+"/offboard", p.olga, object{"meetings": "transfer", "version": 77}, 409)

	p.exec(t, "UPDATE events SET status='cancelled' WHERE summary='Handover'")
	p.write("PATCH", path, p.olga, object{"active": false, "version": p.versionOf("gus@example.org")}, 200)
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE id=? AND status='confirmed'", str(alone["id"])) == 1, "what was planned alone stays")
	p.write("PATCH", path, p.olga, object{"active": true, "version": p.versionOf("gus@example.org")}, 200)
}

func TestOffboardTransfersSeries(t *testing.T) {
	p := adminHost(t)
	ev := obj(p.write("POST", "/api/events", p.gus, meeting("Weekly", object{"rrule": "FREQ=WEEKLY;COUNT=4", "guests": []object{{"email": "eve@example.org"}, {"email": "olga@example.org"}}}), 201)["event"])
	id := str(ev["id"])
	starts := p.starts(id)
	p.write("POST", "/api/events/gus@example.org/"+id+"/respond", p.eve, object{"response": "accepted"}, 200)
	p.write("POST", "/api/events/gus@example.org/"+id+"/respond", p.eve, object{"response": "declined", "scope": "this", "originalStartMs": starts[1] * 1000}, 200)
	p.write("DELETE", "/api/events/gus@example.org/"+id+"?scope=this&originalStartMs="+strconv.FormatInt(starts[3]*1000, 10), p.gus, nil, 200)

	p.exec(t, "UPDATE work_employees SET manager_email='' WHERE email='gus@example.org'")
	none := p.write("POST", personPath("gus@example.org")+"/offboard", p.olga, object{"meetings": "transfer", "version": p.versionOf("gus@example.org")}, 409)
	check(t, none["code"] == "noManager", "nobody to take over")
	p.exec(t, "UPDATE work_employees SET manager_email='olga@example.org' WHERE email='gus@example.org'")

	got := p.write("POST", personPath("gus@example.org")+"/offboard", p.olga, object{"meetings": "transfer", "note": "Gus leaves", "version": p.versionOf("gus@example.org")}, 200)
	check(t, obj(got["item"])["active"] == false && obj(got["held"])["series"] == float64(1), "deactivated")
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE id=? AND calendar_id='olga@example.org' AND organizer='olga@example.org'", id) == 1, "the series is the manager's")
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE calendar_id='gus@example.org' AND (id=? OR series_id=?)", id, id) == 0, "and gone from the old calendar")
	check(t, len(p.starts(id)) == 3, "the removed date stays removed")
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND calendar_id='olga@example.org' AND email='eve@example.org' AND response='accepted'", id) == 1, "replies are kept")
	check(t, p.h.count("SELECT COUNT(*) FROM occurrence_responses WHERE event_id=? AND calendar_id='olga@example.org' AND email='eve@example.org' AND response='declined'", id) == 1, "also to one date")
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND email='olga@example.org'", id) == 1, "the manager is there once")
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND email='gus@example.org'", id) == 0, "and the person not at all")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='eve@example.org' AND code='event.transferred'") == 1, "the guest is told once")
	check(t, p.h.count("SELECT COUNT(*) FROM audit_log WHERE action='person.offboard'") == 1, "one audit row")
	p.h.call("GET", "/api/events/olga@example.org/"+id, p.eve, nil, 200)
	p.write("POST", personPath("gus@example.org")+"/offboard", p.olga, object{"meetings": "cancel", "version": p.versionOf("gus@example.org")}, 409)
}

func TestOffboardCancelsAndReleasesRooms(t *testing.T) {
	p := adminHost(t)
	room := "room-oslo-01@rooms.example.test"
	p.exec(t, "INSERT INTO resources(id,name,site_id,floor,capacity,features,policy) VALUES(?,'Galdhøpiggen','oslo',1,8,'','open')", room)
	once := str(obj(p.write("POST", "/api/events", p.gus, meeting("Review", object{"rooms": []string{room}, "guests": []object{{"email": "eve@example.org"}}}), 201)["event"])["id"])
	past := meeting("Standup", object{"rrule": "FREQ=WEEKLY", "guests": []object{{"email": "eve@example.org"}}})
	past["start"], past["end"] = "2026-01-05T09:00", "2026-01-05T09:15"
	series := str(obj(p.write("POST", "/api/events", p.gus, past, 201)["event"])["id"])
	now := p.h.app.now().Unix()
	before := p.h.count("SELECT COUNT(*) FROM occurrences WHERE event_id=? AND start_utc<?", series, now)
	check(t, before > 0, "the series has begun")

	p.write("POST", personPath("gus@example.org")+"/offboard", p.olga, object{"meetings": "cancel", "note": "Gus has left", "version": p.versionOf("gus@example.org")}, 200)
	check(t, p.h.count("SELECT COUNT(*) FROM events WHERE id=? AND status='cancelled'", once) == 1, "the meeting is cancelled")
	check(t, p.h.count("SELECT COUNT(*) FROM occurrences WHERE event_id=? AND start_utc<?", series, now) == before, "what took place stays")
	check(t, p.h.count("SELECT COUNT(*) FROM occurrences o JOIN events e ON e.id=o.event_id AND e.calendar_id=o.calendar_id WHERE e.calendar_id='gus@example.org' AND e.status<>'cancelled' AND o.start_utc>=?", now) == 0, "nothing is left ahead")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='eve@example.org' AND code='event.cancelled' AND json_extract(data,'$.reason')='Gus has left'") == 2, "the guest reads the note")
	p.write("POST", "/api/events", p.olga, meeting("Takes the room", object{"rooms": []string{room}}), 201)
}

func TestDeactivatedUserSessionsEnd(t *testing.T) {
	p := adminHost(t)
	p.h.call("GET", "/api/session", p.gus, nil, 200)
	p.write("PATCH", personPath("gus@example.org"), p.olga, object{"active": false, "version": p.versionOf("gus@example.org")}, 200)
	p.h.call("GET", "/api/session", p.gus, nil, 401)
	refused, _ := p.h.call("POST", "/auth/login", "", object{"email": "gus@example.org", "password": "correct horse 1"}, 403)
	check(t, objects(obj(refused["error"])["errors"])[0]["reason"] == "accountInactive", "nor can they sign in again")
	p.write("PATCH", personPath("gus@example.org"), p.olga, object{"active": true, "version": p.versionOf("gus@example.org")}, 200)
	p.h.call("POST", "/auth/login", "", object{"email": "gus@example.org", "password": "correct horse 1"}, 200)
}

func TestBulkCancelOnlyOwn(t *testing.T) {
	p := viewHost(t)
	own := []object{}
	for _, title := range []string{"A", "B"} {
		own = append(own, object{"calendarId": "olga@example.org", "eventId": invite(p, title, nil)["id"]})
	}
	series := str(invite(p, "Weekly", object{"rrule": "FREQ=WEEKLY;COUNT=3"})["id"])
	starts := p.starts(series)
	theirs := str(obj(p.write("POST", "/api/events", p.gus, meeting("Theirs", object{"guests": []object{{"email": "olga@example.org"}}}), 201)["event"])["id"])
	p.h.call("POST", "/calendar/v3/calendars/gus@example.org/acl", p.gus, object{"role": "writer", "scope": object{"type": "user", "value": "olga@example.org"}}, 200)
	cancelled := func() int { return p.h.count("SELECT COUNT(*) FROM events WHERE status='cancelled'") }
	mixed := append(append([]object{}, own...), object{"calendarId": "gus@example.org", "eventId": theirs})
	check(t, p.write("POST", "/api/events/cancel", p.olga, object{"items": mixed}, 403)["code"] == "notOrganizer", "a meeting of somebody else")
	check(t, cancelled() == 0, "cancels none of them")
	p.write("POST", "/api/events/cancel", p.eve, object{"items": own}, 404)
	check(t, p.write("POST", "/api/events/cancel", p.gus, object{"items": own}, 403)["code"] == "notOrganizer", "a guest is told why")
	p.write("POST", "/api/events/cancel", p.olga, object{"items": []object{}}, 422)
	p.write("POST", "/api/events/cancel", p.olga, object{"items": own, "note": strings.Repeat("x", 501)}, 422)

	one := object{"calendarId": "olga@example.org", "eventId": series, "originalStartMs": starts[1] * 1000}
	got := p.write("POST", "/api/events/cancel", p.olga, object{"items": append(own, one), "note": "Snow"}, 200)
	check(t, got["cancelled"] == float64(3), "two meetings and a date")
	check(t, len(p.starts(series)) == 2, "the series goes on without the date")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='gus@example.org' AND code='event.cancelled' AND json_extract(data,'$.reason')='Snow'") == 3, "the guest reads why")
	p.write("POST", "/api/events/cancel", p.olga, object{"items": own}, 409)
	p.exec(t, "INSERT INTO work_employees(email,name,department,role) VALUES('olga@example.org','Olga','Finance','auditor') ON CONFLICT(email) DO UPDATE SET role='auditor'")
	p.write("POST", "/api/events/cancel", p.olga, object{"items": []object{one}}, 403)
}

// adminHost is the directory with Olga as administrator, on 14 December 2026.
func adminHost(t *testing.T) viewPeople {
	t.Helper()
	p := directoryWithAdmin(t)
	p.h.app.now = func() time.Time { return time.Date(2026, 12, 14, 7, 0, 0, 0, time.UTC) }
	return p
}
