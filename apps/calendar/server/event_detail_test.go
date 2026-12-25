package main

import (
	"strings"
	"testing"
)

func detailPath(cal, id string) string { return "/api/events/" + cal + "/" + id }

func TestEventDetailTallyGuestsAndTrail(t *testing.T) {
	p := viewHost(t)
	ev, _ := p.h.call("POST", primaryEvents(), p.olga, timed("Review", "2027-03-10T10:00:00", "2027-03-10T11:00:00", object{
		"description": "Agenda in **bold**",
		"attendees":   []object{{"email": "gus@example.org", "displayName": "Gus Guest"}, {"email": "rita@example.org", "optional": true}, {"email": "eve@example.org"}},
	}), 200)
	id := str(ev["id"])
	p.h.call("PATCH", primaryEvents()+"/"+id, p.gus, object{"attendees": []object{{"email": "gus@example.org", "responseStatus": "accepted"}}}, 200)
	if _, err := p.h.app.store.db.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES(1000,'olga@example.org','Olga Organiser','event.update','event',?,'Moved Review',?,'')`,
		id, `{"changes":[{"field":"start","from":"09:00","to":"10:00"}]}`); err != nil {
		t.Fatal(err)
	}
	got, _ := p.h.call("GET", detailPath("olga@example.org", id), p.olga, nil, 200)
	occ := obj(got["occurrence"])
	check(t, occ["title"] == "Review" && occ["calendar"] != "" && occ["masked"] == "none" && occ["role"] == "owner", "the occurrence and its calendar")
	check(t, got["description"] == "Agenda in **bold**" && got["seriesStart"] == "2027-03-10", "the text and the date the rule starts on")
	tally := obj(got["tally"])
	check(t, tally["accepted"] == float64(2) && tally["needsAction"] == float64(2), "the organiser and Gus accepted, two wait")
	guests := objects(got["attendees"])
	check(t, len(guests) == 4, "four people")
	check(t, guests[0]["response"] == "accepted" && guests[0]["organizer"] == true, "grouped by reply, the organiser first")
	check(t, obj(guests[0]["local"])["start"] == "10:00" || guests[0]["local"] == nil, "a person with no place has no local time")
	trail := objects(got["trail"])
	check(t, len(trail) == 3 && trail[0]["action"] == "event.respond" && trail[1]["summary"] == "Created Review", "the trail names the creation and the reply")
	check(t, trail[2]["summary"] == "Moved Review" && len(objects(trail[2]["changes"])) == 1, "and a change, the oldest last")
	at := occ["startMs"].(float64)
	again, _ := p.h.call("GET", detailPath("olga@example.org", id)+"?at="+strings.TrimSuffix(jsonNumber(at), ".0"), p.gus, nil, 200)
	check(t, obj(again["occurrence"])["response"] == "accepted" && obj(again["occurrence"])["invited"] == true, "an attendee reads it with the own reply")
	p.h.call("GET", detailPath("olga@example.org", id)+"?at=1", p.olga, nil, 404)
	bad, _ := p.h.call("GET", detailPath("olga@example.org", id)+"?at=soon", p.olga, nil, 422)
	check(t, obj(bad["fields"])["at"] != nil, "a bad time names its field")
}

func jsonNumber(f float64) string {
	raw, _ := jsonText(f)
	return strings.TrimSpace(raw)
}

func TestEventDetailNotFoundAndNoRole(t *testing.T) {
	p := viewHost(t)
	ev, _ := p.h.call("POST", primaryEvents(), p.olga, timed("Closed", "2027-03-10T10:00:00", "2027-03-10T11:00:00", nil), 200)
	id := str(ev["id"])
	p.h.call("GET", detailPath("olga@example.org", id), p.eve, nil, 404)
	p.h.call("GET", detailPath("olga@example.org", "nothing"), p.olga, nil, 404)
	p.h.call("GET", detailPath("nobody@example.org", id), p.olga, nil, 404)
	p.h.call("GET", detailPath("primary", id), p.olga, nil, 200)
	p.h.call("GET", detailPath("olga@example.org", id), "", nil, 401)
}

func TestEventDetailMasksPrivate(t *testing.T) {
	p, id := privateSetup(t)
	got, _ := p.h.call("GET", detailPath("olga@example.org", id), p.rita, nil, 200)
	occ := obj(got["occurrence"])
	check(t, occ["title"] == "Private" && occ["masked"] == "private" && occ["startMs"] != nil, "time and Private")
	raw, _ := jsonText(got)
	check(t, !strings.Contains(raw, "Secret plan") && !strings.Contains(raw, "Vault 7") && !strings.Contains(raw, "gus@example.org"), "nothing leaks")
	check(t, len(objects(got["attendees"])) == 0 && got["description"] == "", "no guests, no text")
	guest, _ := p.h.call("GET", detailPath("olga@example.org", id), p.gus, nil, 200)
	check(t, obj(guest["occurrence"])["title"] == "Secret plan", "an invited attendee reads the event")
}

func TestEventDetailSeriesOccurrenceAndZones(t *testing.T) {
	p := viewHost(t)
	ev, _ := p.h.call("POST", primaryEvents(), p.olga, timed("Daily", "2027-03-10T10:00:00", "2027-03-10T11:00:00", object{
		"recurrence": []string{"RRULE:FREQ=DAILY;COUNT=3"}, "attendees": []object{{"email": "gus@example.org"}}}), 200)
	id := str(ev["id"])
	if _, err := p.h.app.store.db.Exec(`INSERT INTO work_employees(email,name,role,department,zone) VALUES('gus@example.org','Gus Guest','employee','Ops','America/New_York') ON CONFLICT(email) DO UPDATE SET zone='America/New_York'`); err != nil {
		t.Fatal(err)
	}
	starts := p.h.occurrenceStarts("olga@example.org", id)
	got, _ := p.h.call("GET", detailPath("olga@example.org", id)+"?at="+jsonNumber(float64(starts[1]*1000)), p.olga, nil, 200)
	occ := obj(got["occurrence"])
	check(t, occ["startMs"] == float64(starts[1]*1000) && occ["recurring"] == true, "the second occurrence")
	check(t, len(got["recurrence"].([]any)) == 1, "the rule lines")
	var gus object
	for _, g := range objects(got["attendees"]) {
		if g["email"] == "gus@example.org" {
			gus = g
		}
	}
	local := obj(gus["local"])
	check(t, local["zone"] == "America/New_York" && local["start"] == "04:00" && local["dayShift"] == float64(0), "Gus is five hours behind: 04:00 in New York")
	check(t, obj(got["when"])["zone"] == "Europe/Oslo" && obj(got["when"])["start"] == "10:00", "the time where the event is")
}

// One changed date has no rule of its own: the page is given the rule of its series.
func TestEventDetailOfAChangedDateHasTheRuleOfItsSeries(t *testing.T) {
	p := viewHost(t)
	id, starts := standup(p)
	got := obj(p.write("PATCH", "/api/events/olga@example.org/"+id, p.olga, meeting("Stand-up", object{"scope": "this", "originalStartMs": ms(starts[1]), "version": 0,
		"start": "2027-03-17T11:00", "end": "2027-03-17T12:00", "guests": []object{{"email": "gus@example.org"}, {"email": "eve@example.org"}}}), 200)["event"])
	path := detailPath("olga@example.org", str(got["id"]))
	detail, _ := p.h.call("GET", path, p.olga, nil, 200)
	series := obj(detail["series"])
	check(t, len(stringsOf(series["recurrence"])) > 0 && strings.HasPrefix(stringsOf(series["recurrence"])[0], "RRULE:FREQ=WEEKLY"), "the rule of the series")
	check(t, series["start"] == "2027-03-10", "the first day of the series: "+str(series["start"]))
	detail, _ = p.h.call("GET", path, p.gus, nil, 200)
	check(t, detail["series"] != nil, "a guest of the series reads its rule")
	detail, _ = p.h.call("GET", path, p.eve, nil, 200)
	check(t, detail["series"] == nil, "a guest of the one date does not")
	detail, _ = p.h.call("GET", detailPath("olga@example.org", id), p.olga, nil, 200)
	check(t, detail["series"] == nil, "the series itself has its own rule")
}
