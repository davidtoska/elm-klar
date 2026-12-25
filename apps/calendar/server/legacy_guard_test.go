package main

import (
	"path/filepath"
	"strings"
	"testing"
)

// An auditor reads: the older routes refuse every write of a calendar, as the newer ones do.
func TestAuditorWritesNothingThroughTheOlderRoutes(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "guard.sqlite"), "", true, "")
	ada, evan := h.login("ada@example.com"), h.login("evan@example.com")
	invitation := eventBody("Audit talk")
	invitation["attendees"] = []object{{"email": "evan@example.com"}}
	created, _ := h.call("POST", "/calendar/v3/calendars/primary/events", ada, invitation, 200)
	path := "/calendar/v3/calendars/primary/events/" + str(created["id"])
	writes := []struct {
		method, path string
		body         object
	}{
		{"PATCH", path, object{"attendees": []object{{"email": "evan@example.com", "responseStatus": "accepted"}}}},
		{"DELETE", path, nil},
		{"POST", "/calendar/v3/calendars/primary/events", eventBody("Own")},
		{"POST", "/calendar/v3/calendars/primary/events/import", object{"iCalUID": "x@y", "summary": "File"}},
		{"POST", "/calendar/v3/calendars", object{"summary": "Audit plan"}},
		{"PATCH", "/calendar/v3/calendars/primary", object{"summary": "Renamed"}},
		{"POST", "/calendar/v3/calendars/primary/acl", object{"role": "reader", "scope": object{"type": "user", "value": "frida@example.com"}}},
		{"POST", "/api/import/google", object{"calendar": object{"summary": "File"}, "items": []object{}}},
		{"POST", "/api/collaboration/share", object{"calendarId": "evan@example.com", "email": "frida@example.com", "role": "reader"}},
		{"POST", "/api/connections/google/dummy", object{}},
		{"GET", "/api/connections/google/authorize", nil},
	}
	for _, write := range writes {
		answer, _ := h.call(write.method, write.path, evan, write.body, 403)
		check(t, strings.Contains(str(obj(answer["error"])["message"]), "Your role may read calendars"), write.method+" "+write.path+" says why")
	}
	after, _ := h.call("GET", path, evan, nil, 200)
	for _, person := range objects(after["attendees"]) {
		check(t, str(person["email"]) != "evan@example.com" || str(person["responseStatus"]) == "needsAction", "the invitation is unanswered")
	}
	check(t, h.count("SELECT COUNT(*) FROM google_accounts WHERE email='evan@example.com'") == 0, "nothing is connected")
	// His own view of the list is his: he may hide and show a calendar, and read everything he could.
	h.call("PATCH", "/calendar/v3/users/me/calendarList/primary", evan, object{"selected": false}, 200)
	h.call("GET", "/api/connections/google", evan, nil, 200)
	h.call("POST", "/api/connections/google/dummy", ada, object{}, 200)
}

// A write through the older routes names the event in the trail, and the owner a delegate wrote for.
func TestOlderRoutesNameTheEventInTheTrail(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "trail.sqlite"), "", true, "")
	ada, bob := h.login("ada@example.com"), h.login("bob@example.com")
	h.keyed("/api/delegates", ada, "name-bob", object{"email": "bob@example.com"}, 201)
	body := eventBody("Ada plan")
	body["attendees"] = []object{{"email": "cleo@example.com"}}
	created, _ := h.call("POST", "/calendar/v3/calendars/ada@example.com/events", bob, body, 200)
	id := str(created["id"])
	h.call("PATCH", "/calendar/v3/calendars/ada@example.com/events/"+id, bob, object{"location": "Lobby"}, 200)
	detail, _ := h.call("GET", "/api/events/ada@example.com/"+id, ada, nil, 200)
	trail := objects(detail["trail"])
	if len(trail) != 2 {
		t.Fatalf("trail: %v", trail)
	}
	check(t, trail[1]["action"] == "event.create" && trail[1]["actor"] == "Bob Hansen for Ada Lovelace", "who made it, and for whom")
	check(t, trail[0]["action"] == "event.update", "and who changed it")
	check(t, h.count("SELECT COUNT(*) FROM audit_log WHERE entity='event' AND summary='Created Ada plan'") == 1, "the audit log names the event")
	h.call("DELETE", "/calendar/v3/calendars/primary/events/"+id, ada, nil, 204)
	check(t, h.count("SELECT COUNT(*) FROM audit_log WHERE action='event.delete' AND summary='Cancelled Ada plan'") == 1, "and its end")
}

func TestOneGuestIsSingular(t *testing.T) {
	for lang, want := range map[string][2]string{
		"en": {"1 guest is busy then.", "2 guests are busy then."},
		"nb": {"1 gjest er opptatt da.", "2 gjester er opptatt da."},
	} {
		c := &Ctx{lang: lang}
		check(t, c.sayCount("attendeeBusy", 1, 1) == want[0] && c.sayCount("attendeeBusy", 2, 2) == want[1], lang)
	}
	for key := range catalog {
		if base, one := strings.CutSuffix(key, "One"); one {
			_, both := catalog[base]
			check(t, both, key+" has its plural")
		}
	}
}
