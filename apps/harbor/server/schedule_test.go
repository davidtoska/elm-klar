package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

// The schedule's rules (H29). 11 January 2027 is a Monday, and Oslo is an hour ahead of UTC.

func bookFields(resource, day, from, to string) map[string]string {
	return fields("resource", resource, "start", day+"T"+from+":00+01:00", "end", day+"T"+to+":00+01:00", "zone", "Europe/Oslo")
}

func tryCommand(s *Store, who string, r Record, action string, f map[string]string) error {
	_, e := s.execute(actor(who), r.Kind, r.ID, Command{ID: newID("test"), Action: action, Revision: r.Revision, Fields: f})
	return e
}

func mustConflict(t *testing.T, e error, part string) {
	t.Helper()
	mustError(t, e, "bookingConflict")
	if p := e.(*Problem); p.Status != 422 || !strings.Contains(p.Message, part) || p.Fields["start"] != p.Message {
		t.Fatalf("want a refusal with %q, got %d %q %v", part, p.Status, p.Message, p.Fields)
	}
}

func TestRebookRefusesOverlap(t *testing.T) {
	s, _ := testStore(t)
	first := command(t, s, "alex", record(t, s, "harbor-work-000"), "book", bookFields("installation-a", "2027-01-11", "09:00", "11:00"))
	second := record(t, s, "harbor-work-004")
	mustError(t, tryCommand(s, "alex", second, "rebook", bookFields("installation-a", "2027-01-11", "12:00", "14:00")), "transition")
	second = command(t, s, "alex", second, "book", bookFields("installation-a", "2027-01-11", "11:00", "13:00"))
	mustConflict(t, tryCommand(s, "alex", second, "rebook", bookFields("installation-a", "2027-01-11", "10:30", "12:30")), "is already booked 2027-01-11 09:00-11:00 for "+first.Title)
	if after := record(t, s, second.ID); after.Revision != second.Revision {
		t.Fatal("a refused move changed the work item")
	}
	// Its own booking is not in the way, and the other team has room.
	second = command(t, s, "alex", second, "rebook", bookFields("installation-a", "2027-01-11", "11:30", "13:30"))
	command(t, s, "taylor", second, "rebook", bookFields("installation-b", "2027-01-11", "09:00", "11:00"))
	for _, bad := range []struct{ field, value string }{{"resource", "nobody"}, {"end", "2027-01-11T09:10:00+01:00"}, {"start", "tomorrow"}, {"zone", "Mars/Base"}} {
		f := bookFields("van-1", "2027-01-12", "09:00", "11:00")
		f[bad.field] = bad.value
		mustError(t, tryCommand(s, "alex", first, "rebook", f), "validation")
	}
	for _, who := range []string{"morgan", "sam", "ellis"} {
		mustError(t, tryCommand(s, who, first, "rebook", bookFields("van-1", "2027-01-12", "09:00", "11:00")), "forbidden")
		mustError(t, tryCommand(s, who, first, "unbook", fields("reason", "No")), "forbidden")
	}
}

func TestRebookRefusesOutsideAccessWindow(t *testing.T) {
	s, _ := testStore(t)
	job := record(t, s, "harbor-work-install-000")
	job = command(t, s, "alex", job, "book", bookFields("installation-a", "2027-01-11", "10:00", "12:00"))
	mustConflict(t, tryCommand(s, "alex", job, "rebook", bookFields("installation-a", "2027-01-11", "07:30", "09:30")), "can only be visited Weekdays 09:00")
	// A manager's reason does not open the customer's door.
	f := bookFields("installation-a", "2027-01-11", "15:00", "17:00")
	f["reason"] = "The team stays late"
	mustConflict(t, tryCommand(s, "taylor", job, "rebook", f), "can only be visited")
}

func TestRebookBeforeDeliveryRefused(t *testing.T) {
	s, _ := testStore(t)
	job := record(t, s, "harbor-work-install-000")
	order := record(t, s, str(job.Data, "order"))
	site := str(objects(order.Data, "lines")[0], "site")
	if _, e := s.db.Exec(`UPDATE records SET status='delivered' WHERE kind='shipments' AND parent=?`, order.ID); e != nil {
		t.Fatal(e)
	}
	goods := Record{ID: "harbor-shipment-test", Org: "harbor", Kind: "shipments", Title: "Goods", Status: "planned", Parent: order.ID, Customer: order.Customer, Data: Object{"order": order.ID, "site": site, "due": "2027-01-13"}}
	if e := insertRecord(s.db, &goods); e != nil {
		t.Fatal(e)
	}
	mustConflict(t, tryCommand(s, "alex", job, "book", bookFields("installation-a", "2027-01-12", "10:00", "12:00")), "planned for delivery on 2027-01-13")
	job = command(t, s, "alex", job, "book", bookFields("installation-a", "2027-01-13", "10:00", "12:00"))
	mustConflict(t, tryCommand(s, "alex", job, "rebook", bookFields("installation-a", "2027-01-11", "10:00", "12:00")), "planned for delivery on 2027-01-13")
}

func TestBookingOnHolidayNeedsManagerReason(t *testing.T) {
	s, _ := testStore(t)
	job := record(t, s, "harbor-work-000")
	newYear := bookFields("installation-a", "2027-01-01", "10:00", "12:00")
	mustConflict(t, tryCommand(s, "taylor", job, "book", newYear), "2027-01-01 is a public holiday")
	newYear["reason"] = "The customer moves in on the 2nd"
	mustConflict(t, tryCommand(s, "alex", job, "book", newYear), "public holiday")
	job = command(t, s, "taylor", job, "book", newYear)
	if booking := record(t, s, str(job.Data, "booking")); str(booking.Data, "reason") != newYear["reason"] || !strings.Contains(str(booking.Data, "override"), "holiday") {
		t.Fatalf("the override is not on the booking: %v", booking.Data)
	}
	// Outside the hours: the same rule. Fridays end at 15.
	mustConflict(t, tryCommand(s, "alex", job, "rebook", bookFields("installation-a", "2027-01-15", "14:00", "15:30")), "the hours that day are 07:00-15:00")
	mustConflict(t, tryCommand(s, "alex", job, "rebook", bookFields("installation-a", "2027-01-16", "10:00", "12:00")), "it is a day off")
	saturday := bookFields("installation-a", "2027-01-16", "10:00", "12:00")
	saturday["reason"] = "Agreed with the team"
	command(t, s, "taylor", job, "rebook", saturday)
}

func TestSupersededBookingKept(t *testing.T) {
	s, _ := testStore(t)
	job := command(t, s, "alex", record(t, s, "harbor-work-000"), "book", bookFields("installation-a", "2027-01-11", "09:00", "11:00"))
	old := str(job.Data, "booking")
	// The client writes a moment in UTC; it is the same time on the clock.
	job = command(t, s, "alex", job, "rebook", fields("resource", "van-1", "start", "2027-01-12T08:00:00Z", "end", "2027-01-12T10:00:00.000Z", "zone", "Europe/Oslo"))
	if b := record(t, s, old); b.Status != "superseded" || str(b.Data, "start") != "2027-01-11T08:00:00Z" {
		t.Fatalf("the first booking: %s %v", b.Status, b.Data)
	}
	current := record(t, s, str(job.Data, "booking"))
	if current.Status != "scheduled" || str(current.Data, "resource") != "van-1" || str(current.Data, "start") != "2027-01-12T08:00:00Z" {
		t.Fatalf("the new booking: %s %v", current.Status, current.Data)
	}
	job = command(t, s, "alex", job, "unbook", fields("reason", "The customer asked to wait"))
	if b := record(t, s, current.ID); b.Status != "cancelled" || str(b.Data, "reason") == "" || str(job.Data, "booking") != "" {
		t.Fatalf("after unbook: %s %v %v", b.Status, b.Data, job.Data)
	}
	mustError(t, tryCommand(s, "alex", job, "unbook", fields("reason", "Again")), "transition")
	var n int
	if s.db.QueryRow(`SELECT count(*) FROM booking_slots WHERE work_item=? AND active=1`, job.ID).Scan(&n); n != 0 {
		t.Fatalf("%d active slots left", n)
	}
}

type scheduleAnswer struct {
	Items []struct {
		ID, Resource, WorkItem, Title string
		Start, End                    int64
		Revision                      int
	}
	Resources []resourceRow
	Holidays  []struct{ Date, Name, NameNb string }
}

func TestBacklogListsUnbookedWork(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	client := clientFor(t, server.URL, "alex", "harbor")
	base := server.URL + "/api/v1/scope/harbor/alex/"
	backlog := func() map[string]Object {
		var answer struct {
			Items []Object
			Total int
		}
		if code := getJSON(t, client, base+"schedule/backlog", &answer); code != 200 || answer.Total != len(answer.Items) {
			t.Fatalf("backlog: %d, %d of %d", code, len(answer.Items), answer.Total)
		}
		out := map[string]Object{}
		for _, x := range answer.Items {
			out[str(x, "id")] = x
		}
		return out
	}
	before := backlog()
	job := before["harbor-work-install-000"]
	if job == nil || str(job, "orderNumber") == "" || str(job, "site") == "" || str(job, "city") == "" || !strings.HasPrefix(str(job, "access"), "Weekdays") || num(job, "hours") < 2 {
		t.Fatalf("the first job: %v", job)
	}
	var tile struct{ Total int }
	if getJSON(t, client, base+"work-items?quick=unscheduled", &tile); tile.Total != len(before) {
		t.Fatalf("the home page counts %d, the backlog has %d", tile.Total, len(before))
	}
	booked := command(t, s, "alex", record(t, s, "harbor-work-install-000"), "book", bookFields("installation-b", "2027-01-11", "10:00", "12:00"))
	if after := backlog(); len(after) != len(before)-1 || after[booked.ID] != nil {
		t.Fatalf("after the booking %d of %d are left", len(after), len(before))
	}
	var week scheduleAnswer
	if code := getJSON(t, client, base+"schedule?from=2027-01-11&to=2027-01-15&resources=installation-b", &week); code != 200 || len(week.Items) != 1 {
		t.Fatalf("the week: %d %+v", code, week.Items)
	}
	if x := week.Items[0]; x.WorkItem != booked.ID || x.Revision != booked.Revision || x.End-x.Start != 7200000 {
		t.Fatalf("the slot: %+v", x)
	}
	if len(week.Resources) != 4 || week.Resources[1].Booked != 120 || week.Resources[1].Available != 4*540+480 || week.Resources[0].Booked != 0 {
		t.Fatalf("the utilisation: %+v", week.Resources)
	}
	// New Year's Day is a Friday: no hours, and named.
	if getJSON(t, client, base+"schedule?from=2026-12-28&to=2027-01-03", &week); len(week.Holidays) != 1 || week.Holidays[0].Date != "2027-01-01" || week.Holidays[0].NameNb != "Første nyttårsdag" || week.Resources[0].Available != 4*540 {
		t.Fatalf("the holiday week: %+v %+v", week.Holidays, week.Resources[0])
	}
	// Taken off the plan it waits again, also when it is no installation.
	command(t, s, "alex", booked, "unbook", fields("reason", "Moved"))
	other := command(t, s, "alex", record(t, s, "harbor-work-000"), "book", bookFields("installation-b", "2027-01-12", "10:00", "12:00"))
	command(t, s, "alex", other, "unbook", fields("reason", "Moved"))
	if after := backlog(); len(after) != len(before)+1 || after[other.ID] == nil || after[booked.ID] == nil {
		t.Fatalf("after the cancelled bookings %d wait, before %d", len(after), len(before))
	}
	for _, query := range []string{"", "?from=2027-01-11&to=2027-01-10", "?from=2027-01-01&to=2027-02-12"} {
		if code := getJSON(t, client, base+"schedule"+query, nil); code != 422 {
			t.Fatalf("%q answers %d", query, code)
		}
	}
	for who, want := range map[string]int{"sam": 200, "ellis": 200, "morgan": 200, "taylor": 200, "drew": 403, "riley": 403, "casey": 403} {
		person := clientFor(t, server.URL, who, "harbor")
		for _, path := range []string{"schedule?from=2027-01-11&to=2027-01-15", "schedule/backlog"} {
			if code := getJSON(t, person, server.URL+"/api/v1/scope/harbor/"+who+"/"+path, nil); code != want {
				t.Fatalf("%s %s: %d", who, path, code)
			}
		}
	}
}
