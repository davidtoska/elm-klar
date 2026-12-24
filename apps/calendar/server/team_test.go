package main

import (
	"fmt"
	"testing"
)

func (p viewPeople) teamDay(cookie, query string) object {
	p.h.t.Helper()
	got, _ := p.h.call("GET", "/api/team-day?date=2027-03-10&zone=Europe/Oslo"+query, cookie, nil, 200)
	return got
}

// TestTeamDayShowsWhatTheReaderMay: a writer gets the meeting and may move it, a reader and a guest
// get it to read, everybody else gets only the hours, and a private one keeps even its id.
func TestTeamDayShowsWhatTheReaderMay(t *testing.T) {
	p := roomHost(t)
	employee(p, "olga@example.org", "Europe/Oslo", "oslo", "{}")
	p.share("olga@example.org", "rita@example.org", "reader")
	id := str(obj(p.write("POST", "/api/events", p.olga, meeting("Budget", object{"guests": []object{{"email": "gus@example.org"}}}), 201)["event"])["id"])
	block := func(cookie string) object {
		t.Helper()
		row := objects(p.teamDay(cookie, "&people=olga@example.org")["items"])[0]
		busy := objects(row["busy"])
		check(t, len(busy) == 1 && busy[0]["kind"] == "busy", "one block")
		return obj(busy[0]["occurrence"])
	}
	own := block(p.olga)
	check(t, own["title"] == "Budget" && own["role"] == "owner" && own["eventId"] == id && own["attendeeCount"] == float64(2), "her own meeting, to move")
	check(t, block(p.rita)["role"] == "reader" && block(p.gus)["role"] == "attendee", "a reader and a guest may read it")
	check(t, len(block(p.eve)) == 0, "a stranger sees an hour and nothing else")

	p.h.call("PATCH", "/calendar/v3/calendars/olga@example.org/events/"+id, p.olga, object{"visibility": "private"}, 200)
	check(t, len(block(p.rita)) == 0, "a private meeting has no id for a reader either")
	check(t, block(p.olga)["title"] == "Budget", "its owner still has it")
	p.h.call("GET", "/api/team-day?date=2027-03-10", "", nil, 401)
}

// TestTeamDayPagesTheTeam: without names it is the caller first and then their team, eight at a time.
func TestTeamDayPagesTheTeam(t *testing.T) {
	p := viewHost(t)
	alone := p.teamDay(p.eve, "")
	check(t, alone["total"] == float64(1) && alone["team"] == "" && objects(alone["items"])[0]["me"] == true, "without a team: only oneself")
	db := p.h.app.store.db
	for i := 0; i < 10; i++ {
		if _, err := db.Exec("INSERT INTO work_employees(email,name,department,team,role,has_calendar) VALUES(?,?,'Sales','North','employee',1)", fmt.Sprintf("n%d@example.org", i), fmt.Sprintf("N %d", i)); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := db.Exec("INSERT INTO work_employees(email,name,department,team,role,has_calendar) VALUES('olga@example.org','Olga','Sales','North','employee',1)"); err != nil {
		t.Fatal(err)
	}
	mine := p.teamDay(p.olga, "")
	check(t, mine["total"] == float64(11) && mine["team"] == "North" && mine["own"] == true && len(objects(mine["items"])) == 8, "eight columns at most")
	check(t, objects(mine["items"])[0]["me"] == true, "the caller comes first")
	last := p.teamDay(p.olga, "&page=9")
	check(t, last["page"] == float64(2) && len(objects(last["items"])) == 3, "a page past the end is the last one")
	check(t, p.teamDay(p.eve, "&people=team:North")["total"] == float64(11), "a team by its name")

	if _, err := db.Exec("INSERT INTO work_employees(email,name,department,team,role,manager_email,has_calendar) VALUES('gus@example.org','Gus','Sales','','employee','n3@example.org',1),('rita@example.org','Rita','Sales','','employee','gus@example.org',1),('eve@example.org','Eve','Sales','','employee','n3@example.org',1)"); err != nil {
		t.Fatal(err)
	}
	names := ""
	for _, item := range objects(p.teamDay(p.gus, "")["items"]) {
		names += str(item["name"]) + ","
	}
	check(t, names == "Gus,Rita,Eve,N 3,", "without a team: who reports to him, then his manager's people: "+names)

	for _, bad := range []string{"date=x", "date=2027-03-10&zone=Mars", "date=2027-03-10&page=0", "date=2027-03-10&people=nobody", "date=2027-03-10&people=team:Nobody"} {
		answer, _ := p.h.call("GET", "/api/team-day?"+bad, p.olga, nil, 422)
		check(t, len(obj(answer["fields"])) == 1, bad)
	}
}

// TestOneColleagueForAMonth: the calendar lays one colleague over a whole month.
func TestOneColleagueForAMonth(t *testing.T) {
	p := viewHost(t)
	month := "/api/freebusy?overlay=1&zone=Europe/Oslo&from=2027-03-01T00:00&to=2027-04-12T00:00&people="
	p.h.call("GET", month+"olga@example.org", p.gus, nil, 200)
	p.h.call("GET", month+"olga@example.org,gus@example.org", p.gus, nil, 422)
	p.h.call("GET", month+"team:North", p.gus, nil, 422)
	p.h.call("GET", "/api/freebusy?overlay=1&zone=Europe/Oslo&from=2027-03-01T00:00&to=2027-06-01T00:00&people=olga@example.org", p.gus, nil, 422)
}
