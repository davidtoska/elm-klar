package main

import (
	"strings"
	"testing"
)

const eventsWeek = "from=2027-03-08&to=2027-03-14&zone=Europe/Oslo"

func (p viewPeople) events(cookie, query string) object {
	p.h.t.Helper()
	got, _ := p.h.call("GET", "/api/events?"+query, cookie, nil, 200)
	return got
}

func titles(list object) []string {
	out := []string{}
	for _, item := range objects(list["items"]) {
		out = append(out, str(item["title"]))
	}
	return out
}

func TestEventsListContract(t *testing.T) {
	p := viewHost(t)
	days := []string{"2027-03-08", "2027-03-09", "2027-03-10", "2027-03-11"}
	for i, name := range []string{"Budget", "Alpha review", "Standup", "Offsite"} {
		day := days[i]
		p.h.call("POST", primaryEvents(), p.olga, timed(name, day+"T10:00:00", day+"T11:00:00", object{"location": "Hall " + name}), 200)
	}
	all := p.events(p.olga, eventsWeek)
	check(t, all["total"] == float64(4) && all["page"] == float64(1) && all["pageSize"] == float64(25), "total and paging")
	check(t, strings.Join(titles(all), ",") == "Budget,Alpha review,Standup,Offsite", "by start")
	byTitle := p.events(p.olga, eventsWeek+"&sort=title")
	check(t, strings.Join(titles(byTitle), ",") == "Alpha review,Budget,Offsite,Standup", "by title")
	desc := p.events(p.olga, eventsWeek+"&sort=title&dir=desc")
	check(t, titles(desc)[0] == "Standup", "descending")
	second := p.events(p.olga, eventsWeek+"&pageSize=3&page=2")
	check(t, second["total"] == float64(4) && len(titles(second)) == 1, "page 2 holds the fourth row")
	found := p.events(p.olga, eventsWeek+"&q=hall%20stand")
	check(t, found["total"] == float64(1) && titles(found)[0] == "Standup", "search over title and location, any case")
	check(t, p.events(p.olga, eventsWeek+"&q=%25")["total"] == float64(0), "a percent sign matches nothing")
	check(t, p.events(p.olga, eventsWeek+"&hasRoom=yes")["total"] == float64(0) && p.events(p.olga, eventsWeek+"&hasRoom=no")["total"] == float64(4), "room filter")
	check(t, p.events(p.olga, eventsWeek+"&organizer=me")["total"] == float64(4) && p.events(p.olga, eventsWeek+"&organizer=nobody@example.org")["total"] == float64(0), "organiser filter")
	check(t, p.events(p.olga, eventsWeek+"&repeats=yes")["total"] == float64(0), "repeats filter")
	check(t, objects(all["items"])[0]["calendar"] != nil, "the calendar name is a column")
	for query, field := range map[string]string{"sort=nope": "sort", "dir=up": "dir", "page=0": "page", "pageSize=999": "pageSize", "response=maybe": "response", "hasRoom=x": "hasRoom", "period=never": "period", "zone=Mars/Base": "zone"} {
		bad, _ := p.h.call("GET", "/api/events?from=2027-03-08&to=2027-03-14&"+query, p.olga, nil, 422)
		check(t, obj(bad["fields"])[field] != nil, "422 names "+field)
	}
	p.h.call("GET", "/api/events", "", nil, 401)
}

func TestEventsConflictFilter(t *testing.T) {
	p := viewHost(t)
	guest := object{"attendees": []object{{"email": "gus@example.org"}}}
	p.h.call("POST", primaryEvents(), p.olga, timed("First", "2027-03-10T10:00:00", "2027-03-10T11:00:00", guest), 200)
	p.h.call("POST", primaryEvents(), p.olga, timed("Second", "2027-03-10T10:45:00", "2027-03-10T11:30:00", guest), 200)
	p.h.call("POST", primaryEvents(), p.olga, timed("Third", "2027-03-10T13:00:00", "2027-03-10T14:00:00", guest), 200)
	got := p.events(p.gus, eventsWeek+"&conflict=yes")
	check(t, got["total"] == float64(2) && strings.Join(titles(got), ",") == "First,Second", "the two overlapping meetings")
	check(t, p.events(p.gus, eventsWeek+"&conflict=no")["total"] == float64(1), "the rest")
	check(t, p.events(p.gus, eventsWeek)["total"] == float64(3), "no filter, three rows")
}

func TestEventsSearchNeverFindsAPrivateTitle(t *testing.T) {
	p, _ := privateSetup(t)
	for _, query := range []string{"q=Secret", "q=Vault"} {
		got, _ := p.h.call("GET", "/api/events?"+eventsWeek+"&calendar=olga@example.org&"+query, p.rita, nil, 200)
		check(t, got["total"] == float64(0), "a reader cannot find the private words: "+query)
	}
	got, _ := p.h.call("GET", "/api/events?"+eventsWeek+"&calendar=olga@example.org&q=private", p.rita, nil, 200)
	check(t, got["total"] == float64(1) && titles(got)[0] == "Private", "the masked title is what is searched")
	raw, _ := jsonText(got)
	check(t, !strings.Contains(raw, "Secret") && !strings.Contains(raw, "Vault"), "nothing leaks")
	own := p.events(p.olga, eventsWeek+"&q=secret")
	check(t, own["total"] == float64(1), "the owner finds it")
}

func TestEventsCSVGuardsFormulasAndNeedsExport(t *testing.T) {
	p := viewHost(t)
	p.h.call("POST", primaryEvents(), p.olga, timed("=HYPERLINK(\"x\")", "2027-03-10T10:00:00", "2027-03-10T11:00:00", object{"location": "Hall"}), 200)
	p.h.call("POST", primaryEvents(), p.olga, timed("Plain, with comma", "2027-03-11T10:00:00", "2027-03-11T11:00:00", nil), 200)
	status, _, _ := p.h.send("GET", "/api/events/export.csv?"+eventsWeek, p.olga, nil, "")
	check(t, status == 403, "an employee has no export.csv permission")
	if _, err := p.h.app.store.db.Exec("INSERT OR REPLACE INTO work_employees(email,name,role,department) VALUES('olga@example.org','Olga Organiser','manager','Operations')"); err != nil {
		t.Fatal(err)
	}
	status, body, resp := p.h.send("GET", "/api/events/export.csv?"+eventsWeek, p.olga, nil, "")
	text := str(body["csv"])
	check(t, status == 200 && strings.HasPrefix(resp.Header.Get("Content-Type"), "text/csv"), "a manager gets a CSV")
	check(t, strings.Contains(resp.Header.Get("Content-Disposition"), "events.csv"), "as a file")
	check(t, strings.Contains(text, "Start,End,Title,Calendar,Organiser,Room,Attendees,My reply,Repeats"), "the header row")
	check(t, strings.Contains(text, `"'=HYPERLINK(""x"")"`), "a title starting with = is guarded")
	check(t, strings.Contains(text, `"Plain, with comma"`), "a comma is quoted")
	check(t, strings.Count(strings.TrimSpace(text), "\n") == 2, "one line per row")
	_, narrowed, _ := p.h.send("GET", "/api/events/export.csv?"+eventsWeek+"&q=plain", p.olga, nil, "")
	check(t, strings.Count(strings.TrimSpace(str(narrowed["csv"])), "\n") == 1, "the CSV follows the filters")
}

func TestOrganiserHasAName(t *testing.T) {
	p := viewHost(t)
	team, _ := p.h.call("POST", "/calendar/v3/calendars", p.olga, object{"summary": "Loading bay", "timeZone": "Europe/Oslo"}, 200)
	p.h.call("POST", primaryEvents(), p.olga, timed("Own", "2027-03-08T10:00:00", "2027-03-08T11:00:00", object{"attendees": []object{{"email": "gus@example.org"}}}), 200)
	p.h.call("POST", "/calendar/v3/calendars/"+str(team["id"])+"/events", p.olga, timed("Shared", "2027-03-09T10:00:00", "2027-03-09T11:00:00", nil), 200)
	names := func(list []object) string {
		out := []string{}
		for _, item := range list {
			out = append(out, str(item["title"])+"="+str(item["organizerName"]))
		}
		return strings.Join(out, ",")
	}
	check(t, names(objects(p.events(p.olga, eventsWeek)["items"])) == "Own=Olga Organiser,Shared=Loading bay", "a person by name, a shared calendar by its own")
	check(t, names(objects(p.events(p.olga, eventsWeek+"&sort=organizer")["items"])) == "Shared=Loading bay,Own=Olga Organiser", "sorted by what is shown")
	check(t, names(objects(p.events(p.gus, eventsWeek)["items"])) == "Own=Olga Organiser", "the guest reads the name too")
	p.share("olga@example.org", "rita@example.org", "freeBusyReader")
	for _, item := range p.occurrences(p.rita, eventsWeek+"&calendars=olga@example.org") {
		check(t, item["organizerName"] == nil && item["organizer"] == "", "a busy block names nobody")
	}
}

func TestEditorNamesTheGuests(t *testing.T) {
	p := viewHost(t)
	saved := p.write("POST", "/api/events", p.olga, meeting("Names", object{"guests": []object{{"email": "gus@example.org"}, {"email": "kari@partner.example"}}}), 201)
	names := func(ev object) string {
		out := []string{}
		for _, g := range objects(ev["guests"]) {
			out = append(out, str(g["email"])+"="+str(g["name"]))
		}
		return strings.Join(out, ",")
	}
	want := "gus@example.org=Gus Guest,kari@partner.example="
	check(t, names(obj(saved["event"])) == want, "the answer of the save")
	edit, _ := p.h.call("GET", "/api/events/olga@example.org/"+str(obj(saved["event"])["id"])+"/edit", p.olga, nil, 200)
	check(t, names(edit) == want, "the stored event: "+names(edit))
}
