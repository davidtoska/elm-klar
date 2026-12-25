package main

import (
	"net/url"
	"strings"
	"testing"
)

func (p viewPeople) delegate(cookie, email string, status int) object {
	p.h.t.Helper()
	return p.write("POST", "/api/delegates", cookie, object{"email": email}, status)
}

func TestDelegatesByRole(t *testing.T) {
	p := roomOffice(t) // Olga is a manager, Gus an employee, Rita an auditor, Eve runs the rooms.
	p.delegate(p.rita, "gus@example.org", 403)
	p.h.call("GET", "/api/delegates", "", nil, 401)
	for email, why := range map[string]string{"": "nobody", "olga@example.org": "herself", "nobody@example.org": "no such account", "rita@example.org": "an auditor may not write"} {
		bad := p.delegate(p.olga, email, 422)
		check(t, obj(bad["fields"])["email"] != nil, why)
	}
	made := p.delegate(p.olga, " Gus@example.org ", 201)
	check(t, len(objects(made["items"])) == 1 && objects(made["items"])[0]["name"] == "Gus Guest", "the list has the delegate")
	p.delegate(p.olga, "gus@example.org", 422)
	acts, _ := p.h.call("GET", "/api/delegates", p.gus, nil, 200)
	check(t, len(objects(acts["items"])) == 0 && objects(acts["actsFor"])[0]["email"] == "olga@example.org", "the delegate sees whom they act for")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='gus@example.org' AND code='delegate.added'") == 1, "and is told")
	for _, cookie := range []string{p.gus, p.eve} { // the others may name one too, and end only their own
		p.write("DELETE", "/api/delegates/rita@example.org", cookie, object{}, 404)
	}
	p.write("DELETE", "/api/delegates/olga@example.org", p.eve, object{}, 404)
	p.write("DELETE", "/api/delegates/olga@example.org", p.rita, object{}, 403)
	p.delegate(p.eve, "gus@example.org", 201)
	p.write("DELETE", "/api/delegates/eve@example.org", p.gus, object{}, 200) // a delegate steps down
	p.write("DELETE", "/api/delegates/gus@example.org", p.olga, object{}, 200)
	check(t, p.h.count("SELECT COUNT(*) FROM delegates") == 0 && p.h.count("SELECT COUNT(*) FROM calendar_acl WHERE scope_value='gus@example.org' AND calendar_id<>'gus@example.org'") == 0, "nothing is left of either")
}

// Two people may keep each other's calendar: the side says whose delegation ends.
func TestDelegatesOfEachOther(t *testing.T) {
	p := roomOffice(t)
	left := func() [2]int {
		return [2]int{p.h.count("SELECT COUNT(*) FROM delegates WHERE owner_email='olga@example.org'"), p.h.count("SELECT COUNT(*) FROM delegates WHERE owner_email='eve@example.org'")}
	}
	p.delegate(p.olga, "eve@example.org", 201)
	p.delegate(p.eve, "olga@example.org", 201)
	p.write("DELETE", "/api/delegates/eve@example.org?side=others", p.olga, object{}, 200)
	check(t, left() == [2]int{1, 0}, "Olga stops acting for Eve, and Eve still acts for Olga")
	p.write("DELETE", "/api/delegates/eve@example.org?side=others", p.olga, object{}, 404)
	p.write("DELETE", "/api/delegates/eve@example.org?side=own", p.olga, object{}, 200)
	check(t, left() == [2]int{0, 0}, "and now neither")
}

func TestDelegateEndsAsItWasShared(t *testing.T) {
	p := roomOffice(t)
	role := func() string {
		var role string
		_ = p.h.app.store.db.QueryRow("SELECT role FROM calendar_acl WHERE calendar_id='olga@example.org' AND scope_value='gus@example.org'").Scan(&role)
		return role
	}
	p.share("olga@example.org", "gus@example.org", "reader")
	p.delegate(p.olga, "gus@example.org", 201)
	check(t, role() == "writer", "a delegate writes")
	p.write("DELETE", "/api/delegates/gus@example.org", p.olga, object{}, 200)
	check(t, role() == "reader", "and reads again afterwards")
	// Who takes the calendar away in the sharing dialog has ended the delegation.
	p.delegate(p.olga, "gus@example.org", 201)
	p.share("olga@example.org", "gus@example.org", "reader")
	got, _ := p.h.call("GET", "/api/delegates", p.olga, nil, 200)
	check(t, len(objects(got["items"])) == 0, "no delegate without the calendar")
	p.h.call("GET", "/api/invitations?for=olga@example.org", p.gus, nil, 403)
	p.delegate(p.olga, "gus@example.org", 201) // and can be named again
	p.exec(t, "UPDATE work_employees SET active=0 WHERE email='olga@example.org'")
	p.h.call("GET", "/api/invitations?for=olga@example.org", p.gus, nil, 403)
}

func TestDelegatePlansInTheOwnersName(t *testing.T) {
	p := roomOffice(t)
	p.write("POST", "/api/events", p.gus, meeting("Too early", object{"calendarId": "olga@example.org"}), 422)
	p.delegate(p.olga, "gus@example.org", 201)
	ev := obj(p.write("POST", "/api/events", p.gus, meeting("Budget", object{"calendarId": "olga@example.org", "visibility": "private", "guests": []object{{"email": "eve@example.org"}}}), 201)["event"])
	path := "/api/events/olga@example.org/" + str(ev["id"])
	detail, _ := p.h.call("GET", path, p.olga, nil, 200)
	check(t, obj(detail["occurrence"])["organizer"] == "olga@example.org", "Olga organises it")
	check(t, objects(detail["trail"])[0]["actor"] == "Gus Guest for Olga Organiser", "the history says who, for whom")
	check(t, p.h.count(`SELECT COUNT(*) FROM notifications WHERE recipient='eve@example.org' AND code='event.invited' AND json_extract(data,'$.by')='Gus Guest for Olga Organiser'`) == 1, "and so does the invitation")
	p.write("PATCH", path, p.gus, meeting("Budget 2028", object{"visibility": "private", "guests": []object{{"email": "eve@example.org"}}, "version": ev["version"]}), 200)
	p.write("DELETE", path, p.gus, object{}, 200)
	check(t, p.h.count(`SELECT COUNT(*) FROM audit_log WHERE entity_id=? AND user_id='gus@example.org' AND json_extract(detail,'$.onBehalfOf.email')='olga@example.org'`, str(ev["id"])) == 3, "all three writes are on the record")
	audit, _ := p.h.call("GET", "/api/audit?entity=event", p.rita, nil, 200)
	check(t, objects(audit["items"])[0]["userName"] == "Gus Guest for Olga Organiser", "in the audit log as well")
	own := obj(p.write("POST", "/api/events", p.gus, meeting("Mine", nil), 201)["event"])
	detail, _ = p.h.call("GET", "/api/events/gus@example.org/"+str(own["id"]), p.gus, nil, 200)
	check(t, objects(detail["trail"])[0]["actor"] == "Gus Guest", "in the own calendar nobody stands behind")
}

func TestDelegateRepliesOnBehalf(t *testing.T) {
	p := roomOffice(t)
	ev := obj(p.write("POST", "/api/events", p.eve, meeting("Review", object{"visibility": "private", "guests": []object{{"email": "olga@example.org"}}}), 201)["event"])
	path := "/api/events/eve@example.org/" + str(ev["id"])
	const forOlga = "for=olga@example.org"
	p.h.call("GET", "/api/invitations?"+forOlga, p.gus, nil, 403)
	p.write("POST", path+"/respond", p.gus, object{"response": "accepted", "for": "olga@example.org"}, 403)
	p.write("POST", "/api/invitations/respond", p.gus, object{"items": []object{{"calendarId": "eve@example.org", "eventId": ev["id"], "response": "accepted"}}, "for": "olga@example.org"}, 403)
	day := "/api/occurrences?from=2027-03-10&to=2027-03-10&zone=Europe/Oslo&"
	p.h.call("GET", day+forOlga, p.gus, nil, 403)

	p.delegate(p.olga, "gus@example.org", 201)
	list := p.invitations(p.gus, "?"+forOlga)
	check(t, list["waiting"] == float64(1) && objects(list["items"])[0]["title"] == "Review", "the owner's invitations")
	check(t, p.invitations(p.gus, "")["waiting"] == float64(0) && len(objects(p.invitations(p.gus, "")["actsFor"])) == 1, "and the own ones are the own")
	got, _ := p.h.call("GET", day+forOlga, p.gus, nil, 200)
	check(t, len(objects(got["items"])) == 1, "beside the owner's day")
	p.write("POST", path+"/respond", p.gus, object{"response": "accepted"}, 404) // not in the own name
	p.write("POST", path+"/respond", p.gus, object{"response": "tentative", "comment": "She is travelling", "for": "olga@example.org"}, 200)
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND email='olga@example.org' AND response='tentative'", str(ev["id"])) == 1, "the reply is Olga's")
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND email='gus@example.org'", str(ev["id"])) == 0, "Gus is no guest")
	check(t, p.h.count(`SELECT COUNT(*) FROM notifications WHERE recipient='eve@example.org' AND code='event.replied' AND json_extract(data,'$.by')='Gus Guest for Olga Organiser'`) == 1, "the organiser hears who answered for whom")
	p.write("POST", "/api/invitations/respond", p.gus, object{"items": []object{{"calendarId": "eve@example.org", "eventId": ev["id"], "response": "declined"}}, "for": "olga@example.org"}, 200)
	check(t, p.invitations(p.olga, "?response=declined")["total"] == float64(1), "several at once too")

	// A delegate of the organiser who is a guest answers as themselves.
	p.delegate(p.eve, "gus@example.org", 201)
	other := obj(p.write("POST", "/api/events", p.eve, meeting("Lunch", object{"guests": []object{{"email": "gus@example.org"}}}), 201)["event"])
	p.write("POST", "/api/events/eve@example.org/"+str(other["id"])+"/respond", p.gus, object{"response": "accepted"}, 200)
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND email='gus@example.org' AND response='accepted'", str(other["id"])) == 1, "in the own name")
}

func TestDelegateReadsOnlyTheOwnersOwnDay(t *testing.T) {
	p := roomOffice(t)
	p.delegate(p.olga, "gus@example.org", 201)
	// Eve shares her calendar with Olga: Gus does not get it through her.
	p.h.call("POST", "/calendar/v3/calendars/eve@example.org/acl", p.eve, object{"role": "reader", "scope": object{"type": "user", "value": "olga@example.org"}}, 200)
	p.write("POST", "/api/events", p.eve, meeting("Eve alone", nil), 201)
	query := url.Values{"from": {"2027-03-10"}, "to": {"2027-03-10"}, "zone": {"Europe/Oslo"}, "for": {"olga@example.org"}, "calendars": {"eve@example.org"}}
	got, _ := p.h.call("GET", "/api/occurrences?"+query.Encode(), p.gus, nil, 200)
	for _, item := range objects(got["items"]) {
		check(t, !strings.Contains(str(item["title"]), "Eve"), "nothing of Eve's")
	}
}

func TestSeedHasADelegate(t *testing.T) {
	h := apiHost(t)
	got, _ := h.call("GET", "/api/delegates", h.login("frida@example.com"), nil, 200)
	check(t, len(objects(got["actsFor"])) == 1 && objects(got["actsFor"])[0]["email"] == "dana@example.com", "Frida keeps Dana's calendar")
}
