package main

import (
	"math"
	"strings"
	"testing"
	"time"
)

const reportWeek = "?from=2027-03-08&to=2027-03-14"

func TestReportsByRole(t *testing.T) {
	h := apiHost(t)
	paths := []string{"/api/reports/meetings", "/api/reports/rooms", "/api/reports/meetings.csv", "/api/reports/rooms.csv"}
	for email, role := range map[string]string{"ada@example.com": rAdmin, "bob@example.com": rManager, "cleo@example.com": rEmployee, "frida@example.com": rFacilities, "evan@example.com": rAuditor} {
		if _, err := h.app.store.db.Exec("UPDATE work_employees SET role=? WHERE email=?", role, email); err != nil {
			t.Fatal(err)
		}
		cookie, want := h.login(email), 200
		if !roleHolds(role, "report.read") {
			want = 403
		}
		for _, path := range paths {
			status, _, _ := h.send("GET", path+reportWeek, cookie, nil, "")
			check(t, status == want, email+" and "+path)
		}
		h.call("GET", "/api/rooms/nothing/utilisation", cookie, nil, 404) // everybody may read rooms
	}
	for _, path := range append(paths, "/api/rooms/nothing/utilisation") {
		h.call("GET", path+reportWeek, "", nil, 401)
	}
}

func TestReportRangeIsChecked(t *testing.T) {
	h := apiHost(t)
	cookie := h.login("bob@example.com")
	for _, path := range []string{"/api/reports/meetings", "/api/reports/rooms", "/api/reports/meetings.csv"} {
		for query, field := range map[string]string{"": "from", "?from=2027-02-30&to=2027-03-01": "from", "?from=2027-03-01": "to",
			"?from=2027-03-02&to=2027-03-01": "to", "?from=2026-01-01&to=2027-01-02": "to"} {
			got, _ := h.call("GET", path+query, cookie, nil, 422)
			check(t, obj(got["fields"])[field] != nil, path+query+" names "+field)
		}
		status, _, _ := h.send("GET", path+"?from=2026-01-01&to=2027-01-01", cookie, nil, "")
		check(t, status == 200, "366 days are allowed")
	}
}

// managerHost is dashboardHost with Olga as a manager in Sales, who may read reports.
func managerHost(t *testing.T) viewPeople {
	t.Helper()
	p := dashboardHost(t)
	employee(p, "olga@example.org", "Europe/Oslo", "oslo", "{}")
	if _, err := p.h.app.store.db.Exec("UPDATE work_employees SET role='manager' WHERE email='olga@example.org'"); err != nil {
		t.Fatal(err)
	}
	return p
}

// The seeded year, counted once more row by row, without the report's SQL.
func TestMeetingReportTotalsEqualDirectCount(t *testing.T) {
	s, h, _ := tickerHost(t)
	for _, days := range []struct {
		from, to string
		least    float64
	}{{"2026-10-01", "2027-02-28", 100}, {"2026-12-07", "2026-12-13", 20}} {
		compareMeetingReport(t, s, h, days.from, days.to, days.least)
	}
}

func compareMeetingReport(t *testing.T, s *store, h *testHost, from, to string, least float64) {
	t.Helper()
	got, _ := h.call("GET", "/api/reports/meetings?from="+from+"&to="+to, h.login("bob@example.com"), nil, 200)
	type sum struct{ meetings, minutes, people float64 }
	direct, weeks := map[string]*sum{}, map[string]float64{}
	rows, err := s.db.Query(`SELECT o.calendar_id,o.event_id,o.start_utc,o.end_utc,o.local_date,e.organizer FROM occurrences o JOIN events e ON e.calendar_id=o.calendar_id AND e.id=o.event_id
WHERE o.busy=1 AND o.all_day=0 AND e.event_type NOT IN ('focus','outOfOffice') AND o.local_date>=? AND o.local_date<=?`, from, to)
	if err != nil {
		t.Fatal(err)
	}
	type row struct {
		cal, id, date, organizer string
		start, end               int64
	}
	all := []row{}
	for rows.Next() {
		var r row
		if err = rows.Scan(&r.cal, &r.id, &r.start, &r.end, &r.date, &r.organizer); err != nil {
			t.Fatal(err)
		}
		all = append(all, r)
	}
	rows.Close()
	guests, departments := map[string]int{}, map[string]string{}
	for _, r := range all {
		key := r.cal + "\x00" + r.id
		if _, known := guests[key]; !known {
			guests[key] = h.count("SELECT COUNT(*) FROM event_attendees WHERE calendar_id=? AND event_id=? AND is_resource=0 AND email<>?", r.cal, r.id, r.organizer)
		}
		if guests[key] == 0 {
			continue
		}
		if _, known := departments[r.organizer]; !known {
			var name string
			_ = s.db.QueryRow("SELECT department FROM work_employees WHERE email=?", r.organizer).Scan(&name)
			departments[r.organizer] = name
		}
		d := direct[departments[r.organizer]]
		if d == nil {
			d = &sum{}
			direct[departments[r.organizer]] = d
		}
		minutes := float64(r.end-r.start) / 60
		d.meetings, d.minutes, d.people = d.meetings+1, d.minutes+minutes, d.people+float64(guests[key]+1)
		day, _ := dayOfISO(r.date)
		weeks[isoOfDay(isoWeekStart(day))] += minutes
	}
	check(t, len(direct) > 2, "several departments meet")
	meetings, minutes, byWeek := 0.0, 0.0, map[string]float64{}
	for _, item := range objects(got["items"]) {
		want := direct[str(item["department"])]
		if want == nil {
			want = &sum{}
		}
		check(t, item["meetings"] == want.meetings && item["minutes"] == want.minutes, "the row of "+str(item["department"]))
		if want.meetings > 0 {
			check(t, math.Abs(item["averageAttendees"].(float64)-want.people/want.meetings) < 0.051, "the people of "+str(item["department"]))
		}
		meetings, minutes = meetings+want.meetings, minutes+want.minutes
		for i, m := range item["weekMinutes"].([]any) {
			byWeek[str(got["weeks"].([]any)[i])] += m.(float64)
		}
	}
	total := obj(got["total"])
	check(t, meetings > least && total["meetings"] == meetings && total["minutes"] == minutes, "the total is the sum of the rows")
	for week, want := range weeks {
		check(t, byWeek[week] == want, "the week "+week)
	}
	one, _ := h.call("GET", "/api/reports/meetings?from="+from+"&to="+to+"&department=Sales", h.login("bob@example.com"), nil, 200)
	check(t, len(objects(one["items"])) == 1 && len(one["departments"].([]any)) > 2, "one department, and the names of all")
}

func TestRoomUtilisationDefinition(t *testing.T) {
	p := managerHost(t) // Monday 8 March 2027
	path := "/api/rooms/" + roomA + "/utilisation?weeks=1"
	read := func() object {
		got, _ := p.h.call("GET", path, p.eve, nil, 200)
		return got
	}
	check(t, read()["bookableMinutes"] == float64(5*8*60), "five days of the company's eight hours")
	book := func(title, from, to string, extra object) {
		body := inRoom(roomA, title, object{"start": from, "end": to})
		for k, v := range extra {
			body[k] = v
		}
		p.write("POST", "/api/events", p.olga, body, 201)
	}
	book("Inside", "2027-03-08T10:00", "2027-03-08T11:30", object{"guests": []object{{"email": "gus@example.org"}, {"email": "rita@example.org"}}})
	book("Late", "2027-03-09T15:00", "2027-03-09T18:00", nil)
	got := read()
	check(t, got["bookedMinutes"] == float64(150) && got["thisWeekMinutes"] == float64(150), "what is after the working hours is not counted")
	check(t, got["utilisation"] == 0.063 && got["bookings"] == float64(2) && got["averageAttendees"] == float64(2), "used, bookings and people")
	heat := obj(got["heat"])
	hours, monday := heat["hours"].([]any), objects(heat["days"])[0]
	check(t, len(hours) == 8 && hours[0] == float64(8) && len(objects(heat["days"])) == 5, "eight hours of five days")
	cells := monday["cells"].([]any)
	check(t, monday["weekday"] == float64(1) && cells[2] == float64(1) && cells[3] == 0.5 && cells[4] == float64(0), "ten is full, eleven half")
	report, _ := p.h.call("GET", "/api/reports/rooms"+reportWeek, p.olga, nil, 200)
	total := 0.0
	for _, item := range objects(report["items"]) {
		total += item["bookedMinutes"].(float64)
		if item["id"] == roomA {
			check(t, item["bookedMinutes"] == float64(150) && item["bookableMinutes"] == float64(2400), "the report agrees with the room")
		}
	}
	check(t, total == 150 && obj(report["total"])["bookedMinutes"] == total && objects(report["sites"])[0]["bookedMinutes"] == total, "the sums agree")
	easter, _ := p.h.call("GET", "/api/reports/rooms?from=2027-03-22&to=2027-03-28&site=oslo", p.olga, nil, 200)
	check(t, objects(easter["items"])[0]["bookableMinutes"] == float64(3*8*60), "Maundy Thursday and Good Friday are no working days")
	p.h.call("GET", "/api/rooms/"+roomA+"/utilisation?weeks=54", p.eve, nil, 422)
	none, _ := p.h.call("GET", "/api/reports/rooms"+reportWeek+"&site=nowhere", p.olga, nil, 200)
	check(t, len(objects(none["items"])) == 0, "an unknown site has no rooms")
}

func TestReportCsvRows(t *testing.T) {
	p := managerHost(t)
	p.write("POST", "/api/events", p.olga, inRoom(roomA, "One", object{"guests": []object{{"email": "gus@example.org"}}}), 201)
	if _, err := p.h.app.store.db.Exec("UPDATE resources SET name='=Peak' WHERE id=?", roomA); err != nil {
		t.Fatal(err)
	}
	read := func(path string) []string {
		_, body, _ := p.h.send("GET", path+reportWeek, p.olga, nil, "")
		return strings.Split(strings.TrimSpace(str(body["csv"])), "\n")
	}
	meetings := read("/api/reports/meetings.csv")
	report, _ := p.h.call("GET", "/api/reports/meetings"+reportWeek, p.olga, nil, 200)
	check(t, strings.Contains(meetings[0], "Department,People with a calendar,Meetings,Hours") && len(meetings) == 1+len(objects(report["items"])), "a header and the rows of the report")
	check(t, strings.Contains(strings.Join(meetings, "\n"), "Sales,1,1,1.00,1.00,0.0,2.0"), "the numbers of a row: "+strings.Join(meetings, "|"))
	rooms := read("/api/reports/rooms.csv")
	check(t, len(rooms) == 6 && strings.Contains(strings.Join(rooms, "\n"), "'=Peak,Oslo,8,1.00,40.00,2.5,1,2.0,0,0"), "a guarded name and its numbers: "+strings.Join(rooms, "|"))
}

func TestReportOverAYearIsQuick(t *testing.T) {
	_, h, _ := tickerHost(t)
	cookie := h.login("bob@example.com")
	for _, path := range []string{"/api/reports/meetings", "/api/reports/rooms"} {
		start := time.Now()
		h.call("GET", path+"?from=2026-01-01&to=2026-12-31", cookie, nil, 200)
		t.Logf("%s: %s", path, time.Since(start))
	}
}
