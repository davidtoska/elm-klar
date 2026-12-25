package main

import (
	"net/http"
	"strings"
	"testing"
)

// directory is a company of five with every role, and accounts for four of them.
func directory(t *testing.T) viewPeople {
	t.Helper()
	p := viewHost(t)
	if _, err := p.h.app.store.db.Exec(`DELETE FROM work_employees;
INSERT OR IGNORE INTO sites(id,name,city,zone,country,address) VALUES('oslo','Oslo head office','Oslo','Europe/Oslo','NO',''),('newyork','New York','New York','America/New_York','US','');
INSERT INTO work_employees(email,name,role,department,title,site_id,manager_email,has_calendar,active) VALUES
('olga@example.org','Olga Organiser','manager','Sales','Head of sales','oslo','',1,1),
('gus@example.org','Gus Guest','employee','Sales','Seller','oslo','olga@example.org',1,1),
('rita@example.org','Rita Reader','auditor','Finance','Auditor','newyork','olga@example.org',1,1),
('eve@example.org','Eve Outsider','facilities','Operations','Caretaker','oslo','olga@example.org',1,1),
('ase@example.org','=Åse Østby','employee','Finance','Clerk','oslo','olga@example.org',0,0)`); err != nil {
		t.Fatal(err)
	}
	return p
}

func names(got object) string {
	list := []string{}
	for _, item := range objects(got["items"]) {
		list = append(list, strings.Fields(strings.TrimPrefix(str(item["name"]), "="))[0])
	}
	return strings.Join(list, ",")
}

func TestPeopleDirectory(t *testing.T) {
	p := directory(t)
	list := func(query string) object {
		got, _ := p.h.call("GET", "/api/people?"+query, p.gus, nil, 200)
		return got
	}
	all := list("")
	check(t, all["total"] == float64(5) && all["page"] == float64(1) && all["pageSize"] == float64(25), "the list contract")
	check(t, names(list("sort=name&dir=desc&pageSize=2&page=2")) == "Gus,Eve", "sorted and paged: "+names(list("sort=name&dir=desc&pageSize=2&page=2")))
	for query, want := range map[string]string{
		"q=østby": "Åse", "q=auditor": "Rita", "q=gus@": "Gus", "q=100%25": "",
		"department=Finance&active=yes": "Rita", "site=newyork": "Rita", "role=facilities,auditor": "Eve,Rita",
		"active=no": "Åse", "hasCalendar=no": "Åse", "hasAccount=no": "Åse", "hasAccount=yes&department=Sales": "Gus,Olga",
	} {
		check(t, names(list(query)) == want, query+" gives "+names(list(query)))
	}
	rita := objects(list("q=rita")["items"])[0]
	check(t, rita["zone"] == "America/New_York" && obj(rita["site"])["name"] == "New York" && obj(rita["manager"])["name"] == "Olga Organiser" && rita["hasAccount"] == true, "a row has the zone of the site and the manager's name")
	check(t, rita["offsetMinutes"] == float64(-300) || rita["offsetMinutes"] == float64(-240), "and the clock there")
	check(t, rita["workingHours"] == nil, "the hours are not in the list")
	for query, field := range map[string]string{"sort=salary": "sort", "role=king": "role", "active=perhaps": "active", "pageSize=900": "pageSize"} {
		bad, _ := p.h.call("GET", "/api/people?"+query, p.gus, nil, 422)
		check(t, obj(bad["fields"])[field] != nil, query+" is refused by name")
	}
	picker, _ := p.h.call("GET", "/api/people?q=sal&groups=1", p.gus, nil, 200)
	check(t, len(objects(picker["groups"])) == 1 && picker["total"] == nil, "the guest picker is as it was")
	p.h.call("GET", "/api/people", "", nil, 401)
}

func TestPeopleCSVByRole(t *testing.T) {
	p := directory(t)
	for cookie, want := range map[string]int{p.olga: 200, p.rita: 200, p.eve: 200, p.gus: 403, "": 401} {
		status, body, _ := p.h.send("GET", "/api/people/export.csv?department=Finance", cookie, nil, "")
		check(t, status == want, "the file by role")
		if want == 200 {
			text := str(body["csv"])
			check(t, strings.Contains(text, "Name,Email,Job title,Department,Site,Time zone,Manager,Active") && strings.Count(strings.TrimSpace(text), "\n") == 2, "a header and the rows of the filter")
			check(t, strings.Contains(text, "'=Åse Østby"), "a name that starts with = is guarded")
		}
	}
}

func TestPersonDetail(t *testing.T) {
	p := directory(t)
	for _, cookie := range []string{p.olga, p.gus, p.rita, p.eve} {
		got, _ := p.h.call("GET", "/api/people/rita@example.org", cookie, nil, 200)
		item := obj(got["item"])
		check(t, item["title"] == "Auditor" && item["me"] == (cookie == p.rita), "everybody may read a person")
		check(t, len(objects(item["workingHours"])) == 5 && item["hoursSet"] == false, "without hours of their own: the company's five days")
	}
	p.h.call("GET", "/api/people/nobody@example.org", p.gus, nil, 404)
	p.h.call("GET", "/api/people/rita@example.org", "", nil, 401)
}

func TestWorkingHoursOnlySelf(t *testing.T) {
	p := directory(t)
	db := p.h.app.store.db
	path := "/api/people/gus@example.org/working-hours"
	hours := func(version any, rows ...hourRow) object { return object{"hours": rows, "version": version} }
	late := hourRow{3, "12:00", "24:00"}
	for name, cookie := range map[string]string{"his manager": p.olga, "an auditor": p.rita, "facilities": p.eve} {
		got := p.write("PATCH", path, cookie, hours(1, late), http.StatusForbidden)
		check(t, got["code"] == "ownOnly", name+" may not change them")
	}
	if _, err := db.Exec("UPDATE work_employees SET role='admin' WHERE email='olga@example.org'"); err != nil {
		t.Fatal(err)
	}
	p.write("PATCH", path, p.olga, hours(1, late), 403)
	p.write("PATCH", path, "", hours(1, late), 401)
	turned := p.write("PATCH", path, p.gus, hours(1, hourRow{3, "17:00", "16:00"}), 422)
	check(t, obj(turned["fields"])["hours.0.to"] == "The end time is before the start time.", "times are spoken of as times")
	p.write("PATCH", "/api/people/nobody@example.org/working-hours", p.gus, hours(1, late), 403)
	check(t, p.h.count("SELECT version FROM work_employees WHERE email='gus@example.org'") == 1, "nothing was written")

	free := func(from, to string) any {
		return freeBusyItem(p, p.olga, "people=gus@example.org&from=2027-03-10T"+from+"&to=2027-03-10T"+to, "gus@example.org")["status"]
	}
	check(t, free("09:00", "10:00") == "free" && free("18:00", "19:00") == "outsideHours", "the company's hours")
	item := obj(p.write("PATCH", path, p.gus, hours(1, late, hourRow{3, "07:00", "08:30"}), 200)["item"])
	check(t, item["version"] == float64(2) && item["hoursSet"] == true && len(objects(item["workingHours"])) == 2, "his own are saved")
	first := objects(item["workingHours"])[0]
	check(t, first["from"] == "07:00" && objects(item["workingHours"])[1]["to"] == "24:00", "in the order of the day")
	check(t, free("09:00", "10:00") == "outsideHours" && free("18:00", "19:00") == "free" && free("07:00", "08:00") == "free", "and free/busy follows")
	check(t, p.h.count("SELECT COUNT(*) FROM audit_log WHERE action='person.workingHours' AND entity_id='gus@example.org'") == 1, "the change is in the log")

	stale := p.write("PATCH", path, p.gus, hours(1, late), 409)
	check(t, stale["code"] == "conflict" && obj(stale["current"])["version"] == float64(2), "an old version is refused with the current hours")
	for field, body := range map[string]object{
		"hours.1.from":    hours(2, late, hourRow{3, "20:00", "21:00"}),
		"hours.0.to":      hours(2, hourRow{1, "16:00", "08:00"}),
		"hours.0.from":    hours(2, hourRow{1, "8", "16:00"}),
		"hours.0.weekday": hours(2, hourRow{8, "08:00", "16:00"}),
		"version":         {"hours": []hourRow{late}},
	} {
		bad := p.write("PATCH", path, p.gus, body, 422)
		check(t, obj(bad["fields"])[field] != nil, field+" is named")
	}
	p.write("PATCH", path, p.gus, hours(2, make([]hourRow, maxHourRows+1)...), 422)
	p.write("PATCH", path, p.gus, hours(2), 200)
	check(t, free("09:00", "10:00") == "outsideHours", "a week without hours is a choice, not the company's hours")
}

func TestFreeBusyWeekHidesTitles(t *testing.T) {
	p := directory(t)
	p.h.call("POST", primaryEvents(), p.gus, timed("Salary talk", "2027-03-10T10:00:00", "2027-03-10T11:00:00", nil), 200)
	week := "people=gus@example.org&from=2027-03-08T00:00&to=2027-03-15T00:00"
	theirs := objects(freeBusyItem(p, p.eve, week, "gus@example.org")["busy"])
	check(t, len(theirs) == 1 && theirs[0]["title"] == nil, "a colleague sees that he is busy, not with what")
	own := objects(freeBusyItem(p, p.gus, week, "gus@example.org")["busy"])
	check(t, len(own) == 1 && own[0]["title"] == "Salary talk", "he reads his own")
}
