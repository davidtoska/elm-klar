package main

import (
	"strings"
	"testing"
)

// directoryWithAdmin is the company of people_test.go with Olga as its administrator.
func directoryWithAdmin(t *testing.T) viewPeople {
	t.Helper()
	p := directory(t)
	if _, err := p.h.app.store.db.Exec("UPDATE work_employees SET role='admin' WHERE email='olga@example.org'"); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestOrganisationDefaults(t *testing.T) {
	p := directoryWithAdmin(t)
	early := []hourRow{{1, "06:00", "12:00"}, {3, "06:00", "12:00"}}
	body := func(version any) object {
		return object{"workingHours": early, "speedyMeetings": true, "version": version}
	}
	for name, cookie := range map[string]string{"an employee": p.gus, "an auditor": p.rita, "facilities": p.eve} {
		got, _ := p.h.call("GET", "/api/org", cookie, nil, 200)
		item := obj(got["item"])
		check(t, len(objects(item["workingHours"])) == 5 && item["speedyMeetings"] == false && item["version"] == float64(1), name+" reads the defaults")
		check(t, p.write("PUT", "/api/org", cookie, body(1), 403)["code"] == "forbidden", name+" may not change them")
	}
	p.h.call("GET", "/api/org", "", nil, 401)
	p.write("PUT", "/api/org", "", body(1), 401)

	free := func(from, to string) any {
		return freeBusyItem(p, p.eve, "people=gus@example.org&from=2027-03-10T"+from+"&to=2027-03-10T"+to, "gus@example.org")["status"]
	}
	check(t, free("07:00", "08:00") == "outsideHours" && free("14:00", "15:00") == "free", "08:00 to 16:00 before")
	item := obj(p.write("PUT", "/api/org", p.olga, body(1), 200)["item"])
	check(t, item["version"] == float64(2) && len(objects(item["workingHours"])) == 2, "saved")
	check(t, free("07:00", "08:00") == "free" && free("14:00", "15:00") == "outsideHours", "free/busy follows for a person without hours of their own")
	gus, _ := p.h.call("GET", "/api/people/gus@example.org", p.eve, nil, 200)
	check(t, len(objects(obj(gus["item"])["workingHours"])) == 2 && obj(gus["item"])["hoursSet"] == false, "and so does his page")
	session, _ := p.h.call("GET", "/api/session", p.gus, nil, 200)
	check(t, obj(session["org"])["speedyMeetings"] == true && len(objects(session["workingHours"])) == 2, "and the session")
	p.write("PATCH", "/api/people/gus@example.org/working-hours", p.gus, object{"version": 1, "hours": []hourRow{{3, "13:00", "18:00"}}}, 200)
	check(t, free("07:00", "08:00") == "outsideHours" && free("14:00", "15:00") == "free", "hours of his own win")

	stale := p.write("PUT", "/api/org", p.olga, body(1), 409)
	check(t, stale["code"] == "conflict" && obj(stale["current"])["speedyMeetings"] == true, "an old version is refused with what is stored")
	for field, bad := range map[string]object{
		"workingHours":      {"workingHours": []hourRow{}, "speedyMeetings": true, "version": 2},
		"workingHours.0.to": {"workingHours": []hourRow{{1, "10:00", "09:00"}}, "speedyMeetings": true, "version": 2},
		"speedyMeetings":    {"workingHours": early, "version": 2},
		"version":           {"workingHours": early, "speedyMeetings": true},
	} {
		check(t, obj(p.write("PUT", "/api/org", p.olga, bad, 422)["fields"])[field] != nil, field+" is named")
	}
	check(t, p.h.count("SELECT COUNT(*) FROM audit_log WHERE action='organisation.update'") == 1, "one change in the log")
}

func TestSiteZoneAndHolidayCountry(t *testing.T) {
	p := directoryWithAdmin(t)
	body := object{"zone": "Europe/London", "country": "GB", "version": 1}
	for _, cookie := range []string{p.gus, p.rita, p.eve} {
		p.write("PATCH", "/api/sites/oslo", cookie, body, 403)
	}
	p.write("PATCH", "/api/sites/oslo", "", body, 401)
	p.write("PATCH", "/api/sites/atlantis", p.olga, body, 404)

	// 17 May is a holiday in Norway, 31 May one in Great Britain (2027).
	excluded := func(day string) string {
		got, _ := p.h.call("GET", "/api/suggestions?people=gus@example.org&minutes=30&from="+day+"T00:00&to="+day+"T23:00&zone=Europe/Oslo", p.olga, nil, 200)
		list := []string{}
		for _, item := range objects(got["excluded"]) {
			list = append(list, str(item["holiday"]))
		}
		return strings.Join(list, ",")
	}
	check(t, excluded("2027-05-17") == "constitutionDay" && excluded("2027-05-31") == "", "Norwegian holidays: "+excluded("2027-05-17")+" / "+excluded("2027-05-31"))
	if _, err := p.h.app.store.db.Exec("UPDATE work_employees SET zone='Europe/Oslo' WHERE email='gus@example.org'; UPDATE work_employees SET zone='Asia/Tokyo' WHERE email='eve@example.org'"); err != nil {
		t.Fatal(err)
	}
	item := obj(p.write("PATCH", "/api/sites/oslo", p.olga, body, 200)["item"])
	check(t, item["zone"] == "Europe/London" && item["country"] == "GB" && item["version"] == float64(2), "saved")
	check(t, excluded("2027-05-17") == "" && excluded("2027-05-31") != "", "the suggestions follow the country: "+excluded("2027-05-31"))
	zoneOf := func(email string) any {
		got, _ := p.h.call("GET", "/api/people/"+email, p.gus, nil, 200)
		return obj(got["item"])["zone"]
	}
	check(t, zoneOf("gus@example.org") == "Europe/London" && zoneOf("eve@example.org") == "Asia/Tokyo", "people on the site's clock follow it, others keep theirs")

	stale := p.write("PATCH", "/api/sites/oslo", p.olga, body, 409)
	check(t, obj(stale["current"])["version"] == float64(2), "an old version is refused")
	bad := obj(p.write("PATCH", "/api/sites/oslo", p.olga, object{"zone": "Mars/Base", "country": "XX"}, 422)["fields"])
	check(t, bad["zone"] != nil && bad["country"] != nil && bad["version"] != nil, "the fields are named")
}

func TestChosenZoneAndDevice(t *testing.T) {
	p := viewHost(t)
	settings := func() object {
		got, _ := p.h.call("GET", "/api/session", p.gus, nil, 200)
		return obj(got["settings"])
	}
	check(t, settings()["zoneChosen"] == false, "nobody chose a zone")
	p.write("PUT", "/api/settings", p.gus, object{"version": 1, "showWeekends": false}, 200)
	check(t, settings()["zoneChosen"] == false, "the View menu does not choose one")
	p.write("PUT", "/api/settings", p.gus, object{"version": 2, "zone": "Asia/Tokyo"}, 200)
	check(t, settings()["zoneChosen"] == true && settings()["zone"] == "Asia/Tokyo" && settings()["showWeekends"] == false, "chosen, and the rest is kept")
	p.write("PUT", "/api/settings", p.gus, object{"version": 3, "zone": ""}, 200)
	check(t, settings()["zoneChosen"] == false && settings()["zone"] != "Asia/Tokyo", "back to the clock of the device")
}

func TestCalendarsAndSubscriptions(t *testing.T) {
	p := viewHost(t)
	team, _ := p.h.call("POST", "/calendar/v3/calendars", p.olga, object{"summary": "Team"}, 200)
	id := str(team["id"])
	p.share(id, "gus@example.org", "reader")
	find := func(cookie string) object {
		got, _ := p.h.call("GET", "/api/calendars", cookie, nil, 200)
		for _, item := range objects(got["items"]) {
			if item["id"] == id {
				return item
			}
		}
		return nil
	}
	own := find(p.olga)
	check(t, own["role"] == "owner" && own["kind"] == "team" && own["people"] == float64(2) && own["listed"] == true, "the owner's view")
	theirs := find(p.gus)
	check(t, theirs["role"] == "reader" && obj(theirs["owner"])["name"] == "Olga Organiser" && theirs["people"] == nil, "a reader does not see how many share it")
	check(t, find(p.eve) == nil, "a stranger does not see it")
	p.h.call("GET", "/api/calendars", "", nil, 401)

	path := "/api/calendars/" + id + "/subscribe"
	listed := func() bool {
		got, _ := p.h.call("GET", "/calendar/v3/users/me/calendarList", p.gus, nil, 200)
		for _, item := range objects(got["items"]) {
			if item["id"] == id {
				return true
			}
		}
		return false
	}
	check(t, listed(), "on the list from the start")
	off := obj(p.write("DELETE", path, p.gus, object{}, 200)["item"])
	check(t, off["listed"] == false && !listed() && find(p.gus)["listed"] == false, "taken off, and still to be found")
	on := obj(p.write("POST", path, p.gus, object{}, 200)["item"])
	check(t, on["listed"] == true && listed(), "and back")
	p.write("POST", path, p.eve, object{}, 404)
	p.write("POST", path, "", object{}, 401)
	check(t, p.write("DELETE", "/api/calendars/primary/subscribe", p.gus, object{}, 409)["code"] == "ownCalendar", "the own calendar stays")
	if _, err := p.h.app.store.db.Exec("INSERT OR REPLACE INTO work_employees(email,name,role,department) VALUES('gus@example.org','Gus Guest','auditor','Finance')"); err != nil {
		t.Fatal(err)
	}
	p.write("DELETE", path, p.gus, object{}, 403)
}
