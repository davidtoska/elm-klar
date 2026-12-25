package main

import (
	"testing"
	"time"
)

func TestBusyUnionAndGaps(t *testing.T) {
	union := unionOf([]interval{{50, 60}, {10, 20}, {15, 30}, {30, 35}, {40, 40}})
	check(t, len(union) == 2 && union[0] == interval{10, 35} && union[1] == interval{50, 60}, "overlapping and touching blocks join, an empty one goes")
	gaps := gapsOf(union, 0, 100)
	check(t, len(gaps) == 3 && gaps[0] == interval{0, 10} && gaps[1] == interval{35, 50} && gaps[2] == interval{60, 100}, "the gaps between")
	gaps = gapsOf(union, 20, 55)
	check(t, len(gaps) == 1 && gaps[0] == interval{35, 50}, "cut to the window")
	check(t, len(gapsOf([]interval{{0, 100}}, 10, 20)) == 0 && len(gapsOf(nil, 10, 20)) == 1, "all taken, and nothing taken")
	check(t, takenIn(union, 34, 40) && !takenIn(union, 35, 50) && !takenIn(union, 60, 70), "an end is free")
}

// employee gives a registered account the company facts scheduling reads.
func employee(p viewPeople, email, zone, site, hours string) {
	p.h.t.Helper()
	if _, err := p.h.app.store.db.Exec(`INSERT INTO work_employees(email,name,department,role,zone,site_id,working_hours,has_calendar) VALUES(?,?,'Sales','employee',?,?,?,1)
ON CONFLICT(email) DO UPDATE SET zone=excluded.zone,site_id=excluded.site_id,working_hours=excluded.working_hours`, email, email, zone, site, hours); err != nil {
		p.h.t.Fatal(err)
	}
}

func freeBusyItem(p viewPeople, cookie, query, id string) object {
	p.h.t.Helper()
	got, _ := p.h.call("GET", "/api/freebusy?zone=Europe/Oslo&"+query, cookie, nil, 200)
	for _, item := range objects(got["items"]) {
		if item["id"] == id {
			return item
		}
	}
	p.h.t.Fatalf("%s is missing in %v", id, got)
	return nil
}

const at10 = "from=2027-03-10T10:00&to=2027-03-10T11:00"

func TestFreeBusyKindsAndMasking(t *testing.T) {
	p := roomHost(t)
	p.share("olga@example.org", "rita@example.org", "reader")
	made := p.write("POST", "/api/events", p.olga, meeting("Budget", object{"guests": []object{{"email": "gus@example.org"}}, "rooms": []string{roomA}}), 201)
	id := str(obj(made["event"])["id"])
	who := "people=olga@example.org,gus@example.org,someone@else.example&rooms=" + roomA + "&" + at10

	readable := freeBusyItem(p, p.rita, who, "olga@example.org")
	check(t, readable["status"] == "busy" && objects(readable["busy"])[0]["title"] == "Budget", "a reader of the calendar sees the title")
	masked := freeBusyItem(p, p.eve, who, "olga@example.org")
	check(t, masked["status"] == "busy" && len(objects(masked["busy"])) == 1 && objects(masked["busy"])[0]["title"] == nil, "others see only that she is taken")
	invited := freeBusyItem(p, p.gus, who, "olga@example.org")
	check(t, objects(invited["busy"])[0]["title"] == "Budget", "a guest of the meeting knows it")
	check(t, freeBusyItem(p, p.eve, who, "someone@else.example")["status"] == "noCalendar", "an outside address has no calendar")
	check(t, freeBusyItem(p, p.eve, who, roomA)["status"] == "busy", "the room is taken")
	check(t, freeBusyItem(p, p.olga, who+"&exclude=olga@example.org/"+id, "gus@example.org")["status"] == "free", "the event being edited does not count")

	p.write("POST", "/api/events", p.gus, object{"title": "Away", "allDay": true, "from": "2027-03-11", "to": "2027-03-11", "eventType": "outOfOffice"}, 201)
	away := freeBusyItem(p, p.eve, "people=gus@example.org&from=2027-03-11T10:00&to=2027-03-11T11:00", "gus@example.org")
	check(t, away["status"] == "outOfOffice" && objects(away["busy"])[0]["kind"] == "outOfOffice" && objects(away["busy"])[0]["title"] == nil, "the kind is told, the title is not")
	check(t, freeBusyItem(p, p.eve, "people=gus@example.org&allDay=1&from=2027-03-11T00:00&to=2027-03-12T00:00", "gus@example.org")["status"] == "outOfOffice", "for a whole day too")
	check(t, freeBusyItem(p, p.eve, "people=gus@example.org&allDay=1&from=2027-03-10T00:00&to=2027-03-11T00:00", "gus@example.org")["status"] == "free", "an hour's meeting does not take the day")

	p.h.call("GET", "/api/freebusy?"+at10, "", nil, 401)
	long, _ := p.h.call("GET", "/api/freebusy?people=gus@example.org&zone=UTC&from=2027-03-01T00:00&to=2027-03-20T00:00", p.eve, nil, 422)
	check(t, obj(long["fields"])["to"] != nil, "at most 14 days")
}

// TestFreeBusyByRole: every signed-in role may ask, and nobody gets a title by the role alone.
func TestFreeBusyByRole(t *testing.T) {
	h := apiHost(t)
	ada, _ := h.call("GET", "/api/freebusy?zone=Europe/Oslo&people=bob@example.com&from=2026-12-14T00:00&to=2026-12-19T00:00", h.login("ada@example.com"), nil, 200)
	check(t, len(objects(ada["items"])) == 1, "one person")
	for _, email := range []string{"ada@example.com", "bob@example.com", "cleo@example.com", "evan@example.com"} {
		h.call("GET", "/api/suggestions?people=bob@example.com&minutes=30&zone=Europe/Oslo&from=2026-12-14T00:00&to=2026-12-19T00:00", h.login(email), nil, 200)
	}
}

func suggestionsFor(p viewPeople, query string) object {
	got, _ := p.h.call("GET", "/api/suggestions?zone=Europe/Oslo&minutes=60&"+query, p.olga, nil, 200)
	return got
}

func osloWall(ms any) string {
	return time.UnixMilli(int64(ms.(float64))).In(location("Europe/Oslo")).Format("2006-01-02T15:04")
}

const osloHours = `{"1":[[480,960]],"2":[[480,960]],"3":[[480,960]],"4":[[480,960]],"5":[[480,960]]}`
const newYorkHours = `{"1":[[540,1020]],"2":[[540,1020]],"3":[[540,1020]],"4":[[540,1020]],"5":[[540,1020]]}`

func TestSuggestionsRespectWorkingHoursPerZone(t *testing.T) {
	p := roomHost(t)
	employee(p, "olga@example.org", "Europe/Oslo", "oslo", osloHours)
	employee(p, "gus@example.org", "America/New_York", "", newYorkHours)
	// before the American clock change: 09:00 in New York is 15:00 in Oslo
	got := suggestionsFor(p, "people=gus@example.org&from=2027-03-10T00:00&to=2027-03-11T00:00")
	items := objects(got["items"])
	check(t, len(items) == 1 && osloWall(items[0]["startMs"]) == "2027-03-10T15:00", "the one hour both work")
	check(t, obj(got["perDay"])["2027-03-10"] == float64(1), "counted for the day")
	status := freeBusyItem(p, p.olga, "people=gus@example.org&from=2027-03-10T09:00&to=2027-03-10T10:00", "gus@example.org")
	check(t, status["status"] == "outsideHours" && status["localStart"] == "03:00" && status["zone"] == "America/New_York", "with the local time")

	p.write("POST", "/api/events", p.gus, object{"title": "Taken", "start": "2027-03-10T09:00", "end": "2027-03-10T09:30", "zone": "America/New_York"}, 201)
	none := suggestionsFor(p, "people=gus@example.org&from=2027-03-10T00:00&to=2027-03-11T00:00")
	check(t, len(objects(none["items"])) == 0, "nothing passes")
	day := freeBusyItem(p, p.eve, "people=gus@example.org&from=2027-03-10T00:00&to=2027-03-11T00:00", "gus@example.org")
	working := objects(day["working"])
	check(t, len(working) == 1 && osloWall(working[0]["startMs"]) == "2027-03-10T15:00" && osloWall(working[0]["endMs"]) == "2027-03-10T23:00", "the working day as moments, for the columns of Find a time")
	who := suggestionsFor(p, "people=gus@example.org&from=2027-03-13T00:00&to=2027-03-14T00:00")
	check(t, len(objects(who["items"])) == 0 && obj(who["blocker"])["id"] != nil, "an empty answer names who blocks most days")
}

func TestSuggestionsRankOptionalClashesLower(t *testing.T) {
	p := roomHost(t)
	employee(p, "olga@example.org", "Europe/Oslo", "oslo", osloHours)
	employee(p, "gus@example.org", "Europe/Oslo", "oslo", osloHours)
	p.write("POST", "/api/events", p.gus, meeting("Taken", object{"start": "2027-03-10T09:00", "end": "2027-03-10T11:00"}), 201)
	got := suggestionsFor(p, "optional=gus@example.org&from=2027-03-10T00:00&to=2027-03-11T00:00")
	items := objects(got["items"])
	check(t, len(items) >= 5 && osloWall(items[0]["startMs"]) >= "2027-03-10T11:00" && len(objects(items[0]["cannot"])) == 0, "a time everybody can comes first")
	clash := false
	for i, item := range items {
		if len(objects(item["cannot"])) > 0 {
			clash = true
			check(t, objects(item["cannot"])[0]["id"] == "gus@example.org", "and says who cannot")
		} else {
			check(t, !clash, "no clash is ranked above a full fit at place "+osloWall(items[i]["startMs"]))
		}
		for _, other := range items[:i] {
			check(t, item["startMs"].(float64) >= other["endMs"].(float64) || item["endMs"].(float64) <= other["startMs"].(float64), "ten answers are ten times")
		}
	}
	check(t, clash, "a time without the optional person is still offered")
	required := suggestionsFor(p, "people=gus@example.org&from=2027-03-10T00:00&to=2027-03-11T00:00")
	for _, item := range objects(required["items"]) {
		check(t, osloWall(item["startMs"]) >= "2027-03-10T11:00" || osloWall(item["endMs"]) <= "2027-03-10T09:00", "never over a required person's meeting")
	}
}

func TestSuggestionsExcludeHolidaysWithReason(t *testing.T) {
	p := roomHost(t)
	employee(p, "olga@example.org", "Europe/Oslo", "oslo", osloHours)
	got := suggestionsFor(p, "from=2027-05-17T00:00&to=2027-05-19T00:00")
	out := objects(got["excluded"])
	check(t, len(out) == 1 && out[0]["date"] == "2027-05-17" && out[0]["reason"] == "holiday" && out[0]["site"] == "Oslo", "17 May is out, with the reason")
	for _, item := range objects(got["items"]) {
		check(t, osloWall(item["startMs"]) >= "2027-05-18", "and has no proposal")
	}
	check(t, len(objects(got["items"])) > 0, "the day after has")
}

func TestFocusBlockIsBusyForOthers(t *testing.T) {
	p := roomHost(t)
	employee(p, "olga@example.org", "Europe/Oslo", "oslo", osloHours)
	employee(p, "gus@example.org", "Europe/Oslo", "oslo", osloHours)
	focus := object{"title": "Deep work", "start": "2027-03-10T08:00", "end": "2027-03-10T16:00", "zone": "Europe/Oslo", "eventType": "focus"}
	p.write("POST", "/api/events", p.gus, focus, 201)
	item := freeBusyItem(p, p.eve, "people=gus@example.org&"+at10, "gus@example.org")
	check(t, item["status"] == "focus" && objects(item["busy"])[0]["title"] == nil, "others see focus time")
	got := suggestionsFor(p, "people=gus@example.org&from=2027-03-10T00:00&to=2027-03-11T00:00")
	check(t, len(objects(got["items"])) == 0, "and cannot book over it")
	p.write("POST", "/api/events", p.olga, focus, 201)
	own := suggestionsFor(p, "from=2027-03-10T00:00&to=2027-03-11T00:00")
	check(t, len(objects(own["items"])) > 0 && objects(own["items"])[0]["overFocus"] == true, "the owner may give up the own block")
}

func TestSuggestionsWithARoom(t *testing.T) {
	p := roomHost(t)
	employee(p, "olga@example.org", "Europe/Oslo", "oslo", osloHours)
	query := "room=1&seats=8&from=2027-03-10T00:00&to=2027-03-11T00:00"
	rooms := objects(objects(suggestionsFor(p, query)["items"])[0]["rooms"])
	check(t, len(rooms) == 3 && rooms[0]["capacity"] == float64(8), "the smallest room that fits first")
	for _, r := range rooms {
		check(t, r["id"] != roomRestr && r["id"] != roomSmall, "a room closed to the caller, or too small, is not offered")
	}
	none, _ := p.h.call("GET", "/api/suggestions?zone=Europe/Oslo&minutes=60&room=1&seats=500&from=2027-03-10T00:00&to=2027-03-11T00:00", p.olga, nil, 200)
	check(t, len(objects(none["items"])) == 0, "no room is large enough")
	bad, _ := p.h.call("GET", "/api/suggestions?minutes=1&zone=UTC&"+at10, p.olga, nil, 422)
	check(t, obj(bad["fields"])["minutes"] != nil, "a length out of range names its field")
}

// TestSuggestedRoomIsNear: a room at the caller's own site comes before a smaller one elsewhere, and
// after it the site where most of the guests are.
func TestSuggestedRoomIsNear(t *testing.T) {
	p := roomHost(t)
	db := p.h.app.store.db
	if _, err := db.Exec(`INSERT INTO sites(id,name,city,zone,country) VALUES('bergen','Bergen','Bergen','Europe/Oslo','NO'),('bodo','Bodø','Bodø','Europe/Oslo','NO');
INSERT INTO resources(id,name,site_id,floor,capacity,features,policy,departments,max_minutes) VALUES
('room-bodo@resource.example','Andøya','bodo',1,3,'','open','',0),('room-bergen@resource.example','Fløyen','bergen',1,4,'','open','',0)`); err != nil {
		t.Fatal(err)
	}
	employee(p, "olga@example.org", "Europe/Oslo", "oslo", osloHours)
	employee(p, "gus@example.org", "Europe/Oslo", "bergen", osloHours)
	first := func(query string) any {
		return objects(objects(suggestionsFor(p, "room=1&from=2027-03-10T00:00&to=2027-03-11T00:00"+query)["items"])[0]["rooms"])[0]["id"]
	}
	check(t, first("&seats=3&people=gus@example.org") == roomA || first("&seats=3&people=gus@example.org") == roomB, "Oslo first, where Olga works, though both others are smaller")
	if _, err := db.Exec("UPDATE resources SET active=0 WHERE site_id='oslo'"); err != nil {
		t.Fatal(err)
	}
	check(t, first("&seats=3&people=gus@example.org") == "room-bergen@resource.example", "then the site of the guest")
	check(t, first("&seats=3") == "room-bodo@resource.example", "and else the smallest")
}
