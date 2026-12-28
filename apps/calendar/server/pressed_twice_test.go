package main

import (
	"encoding/json"
	"path/filepath"
	"strconv"
	"testing"
)

// The page sends these presses under a new key each time (Klar.Api.writeAnew), also when the answer to the one
// before was lost. The second finds all as it is wanted: the same answer, and nothing more in the audit log or
// among the notifications.
func TestPressedTwice(t *testing.T) {
	p, at := doorHost(t)
	at("09:58")
	calendar := str(func() object {
		got, _ := p.h.call("POST", "/calendar/v3/calendars", p.olga, object{"summary": "Launch"}, 200)
		return got
	}()["id"])
	p.share(calendar, "gus@example.org", "reader")
	p.write("DELETE", "/api/calendars/"+calendar+"/subscribe", p.gus, object{}, 200)
	ev := invite(p, "Weekly", object{"rrule": "FREQ=WEEKLY;COUNT=3"})
	respond := "/api/events/olga@example.org/" + str(ev["id"]) + "/respond"
	second := p.starts(str(ev["id"]))[1] * 1000
	p.write("POST", "/api/events", p.olga, inRoom(roomA, "Planning", object{"start": "2027-03-10T10:00", "end": "2027-03-10T11:00"}), 201)
	booking := objects(p.door(roomA)["bookings"])[0]
	var note string
	if err := p.h.app.store.db.QueryRow("SELECT id FROM notifications WHERE recipient='gus@example.org' AND seen=0 LIMIT 1").Scan(&note); err != nil {
		t.Fatal(err)
	}
	every := object{"calendarId": "olga@example.org", "eventId": ev["id"], "response": "declined"}
	for _, press := range []struct {
		name, method, path, cookie string
		body                       object
	}{
		{"the preferences", "PUT", "/api/preferences", p.gus, object{"locale": "nb", "mode": "dark", "density": "compact"}},
		{"the saved views", "PUT", "/api/saved-views/events", p.gus, object{"views": []object{{"name": "Mine"}}}},
		{"no saved views", "PUT", "/api/saved-views/events", p.gus, object{"views": []object{}}},
		{"a notification read", "POST", "/api/notifications/read", p.gus, object{"ids": []string{note}}},
		{"a calendar added", "POST", "/api/calendars/" + calendar + "/subscribe", p.gus, object{}},
		{"a calendar taken off", "DELETE", "/api/calendars/" + calendar + "/subscribe", p.gus, object{}},
		{"an answer", "POST", respond, p.gus, object{"response": "accepted", "comment": "I will be there"}},
		{"another note", "POST", respond, p.gus, object{"response": "accepted", "comment": "A little late"}},
		{"an answer to one date", "POST", respond, p.gus, object{"response": "declined", "scope": "this", "originalStartMs": second}},
		{"the same answer to all dates", "POST", respond, p.gus, object{"response": "accepted", "comment": "A little late"}},
		{"many answers", "POST", "/api/invitations/respond", p.gus, object{"items": []object{every}}},
		{"checked in", "POST", "/api/rooms/" + roomA + "/checkin", p.rita, object{"startMs": booking["startMs"]}},
	} {
		logged := func() int {
			return p.h.count("SELECT COUNT(*) FROM audit_log") + p.h.count("SELECT COUNT(*) FROM notifications")
		}
		before := logged()
		first := p.write(press.method, press.path, press.cookie, press.body, 200)
		once := logged()
		check(t, once > before, press.name+": the first press is logged")
		again := p.write(press.method, press.path, press.cookie, press.body, 200)
		check(t, logged() == once, press.name+": the second is not")
		check(t, asText(first) == asText(again), press.name+": and has the same answer")
	}
}

func asText(v object) string {
	raw, _ := json.Marshal(v)
	return string(raw)
}

// The twenty-fifth calendar chosen again, after a lost answer, is there already: no refusal for being full.
func TestTheLastGoogleCalendarChosenTwice(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "full.sqlite"), "", true, "")
	ada := h.login("ada@example.com")
	h.call("POST", "/api/connections/google/dummy", ada, object{}, 200)
	h.call("POST", "/api/connections/google/select", ada, object{"id": "demo-primary"}, 200)
	for i := range 24 {
		id := "full-" + strconv.Itoa(i)
		if _, err := h.app.store.db.Exec("INSERT INTO google_streams(email,remote_id,local_id,summary) VALUES('ada@example.com',?,?,'')", id, id); err != nil {
			t.Fatal(err)
		}
	}
	h.call("POST", "/api/connections/google/select", ada, object{"id": "demo-primary"}, 200)
	if _, err := h.app.store.db.Exec("UPDATE google_streams SET remote_id='full-24' WHERE remote_id='demo-primary'"); err != nil {
		t.Fatal(err)
	}
	h.call("POST", "/api/connections/google/select", ada, object{"id": "demo-primary"}, 400)
}
