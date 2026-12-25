package main

import (
	"context"
	"math/rand/v2"
	"strconv"
	"strings"
	"testing"
	"time"
)

// tickerHost is a small demo company at a fixed moment, a Tuesday morning.
func tickerHost(t *testing.T) (*store, *testHost, time.Time) {
	t.Helper()
	at := time.Date(2026, 12, 15, 7, 0, 0, 0, time.UTC)
	s, h := storeAt(t, at)
	return s, h, at
}

func simulate(t *testing.T, h *testHost, at time.Time, steps int) map[string]int {
	t.Helper()
	rng := rand.New(rand.NewPCG(7, 7))
	done := map[string]int{}
	for i := 0; i < steps; i++ {
		name, err := h.app.simulateStep(context.Background(), at, rng)
		if err != nil {
			t.Fatalf("step %d: %v", i, err)
		}
		done[name]++
	}
	return done
}

func TestSimulate300StepsKeepsInvariants(t *testing.T) {
	s, h, at := tickerHost(t)
	earlier := at.Add(-time.Hour)
	h.app.now = func() time.Time { return earlier }
	viewPeople{h: h}.write("POST", "/api/events", h.login("bob@example.com"), object{"title": "Open question", "start": "2027-01-20T10:00", "end": "2027-01-20T11:00", "zone": "Europe/Oslo",
		"guests": []object{{"email": "employee0002@example.test"}, {"email": "employee0003@example.test"}, {"email": "employee0004@example.test"}}}, 201)
	h.app.now = func() time.Time { return at }
	before := h.count("SELECT COALESCE(MAX(id),0) FROM audit_log")
	done := simulate(t, h, at, 300)
	doors := 0
	for minute := 0; minute < 9*60; minute += 5 { // the doors of a working day
		n, err := h.app.watchDoors(at.Add(time.Duration(minute) * time.Minute))
		if err != nil {
			t.Fatal(err)
		}
		doors += n
	}
	check(t, h.count("SELECT COUNT(*) FROM audit_log WHERE action='room.checkIn'") > 0 && doors == h.count("SELECT COUNT(*) FROM audit_log WHERE action='room.released'"), "people check in, and what is given back is in the log")
	for _, step := range []string{"reply", "invite", "move", "book", "request", "away"} {
		check(t, done[step] > 0, "300 steps hold at least one "+step)
	}
	check(t, h.count(`SELECT COUNT(*) FROM occurrences o1 JOIN event_attendees a1 ON a1.calendar_id=o1.calendar_id AND a1.event_id=o1.event_id
JOIN event_attendees a2 ON a2.email=a1.email AND a2.is_resource=1 AND a2.response='accepted'
JOIN occurrences o2 ON o2.calendar_id=a2.calendar_id AND o2.event_id=a2.event_id
WHERE a1.is_resource=1 AND a1.response='accepted' AND o1.busy=1 AND o2.busy=1 AND (o1.calendar_id<>o2.calendar_id OR o1.event_id<>o2.event_id)
 AND o1.start_utc<o2.end_utc AND o2.start_utc<o1.end_utc
 AND NOT EXISTS (SELECT 1 FROM occurrence_responses r WHERE r.email=a1.email AND r.response='declined' AND ((r.event_id=o1.event_id AND r.original_start_utc=o1.start_utc) OR (r.event_id=o2.event_id AND r.original_start_utc=o2.start_utc)))`) == 0, "no room holds two meetings at once")
	check(t, h.count("SELECT COUNT(*) FROM events e WHERE e.status<>'cancelled' AND e.rrule='' AND NOT EXISTS (SELECT 1 FROM occurrences o WHERE o.calendar_id=e.calendar_id AND o.event_id=e.id)") == 0, "every meeting has its occurrence")
	check(t, h.count("SELECT COUNT(*) FROM events e JOIN occurrences o ON o.calendar_id=e.calendar_id AND o.event_id=e.id WHERE e.rrule='' AND e.all_day=0 AND (o.start_utc<>e.start_utc OR o.end_utc<>e.end_utc)") == 0, "at its own time")
	check(t, h.count("SELECT COUNT(*) FROM audit_log WHERE id>? AND user_id<>'system'", before) == 0 && h.count("SELECT COUNT(*) FROM audit_log WHERE id>? AND user_name='System'", before) > 100, "every row names System")
	for _, email := range personaEmails {
		check(t, h.count("SELECT COUNT(*) FROM event_attendees a JOIN events e ON e.calendar_id=a.calendar_id AND e.id=a.event_id WHERE a.email=? AND a.response='needsAction' AND e.organizer<>? AND e.start_utc>?", email, email, at.Unix()) <= waitingLimit+5, "the inbox of "+email+" stays readable")
	}
	raw := 0
	if err := s.db.QueryRow("SELECT COUNT(*) FROM notifications WHERE code='event.invited' AND recipient LIKE '%@example.com'").Scan(&raw); err != nil || raw == 0 {
		t.Fatal("the demo people hear of it", err)
	}
}

// TestFirstStepInvitesWhoSignedIn: the demo script promises a new invitation within a minute.
func TestFirstStepInvitesWhoSignedIn(t *testing.T) {
	_, h, at := tickerHost(t)
	h.app.now = func() time.Time { return at }
	invited := func(email string) int {
		return h.count("SELECT COUNT(*) FROM notifications WHERE recipient=? AND code='event.invited' AND created>=?", email, at.UTC().Format("2006-01-02T15:04:05.000Z"))
	}
	simulate(t, h, at, 1)
	h.login("bob@example.com")
	before := invited("bob@example.com")
	check(t, simulate(t, h, at, 1)["invite"] == 1 && invited("bob@example.com") == max(before, 1), "the first step after a sign-in invites that person")
	h.login("cleo@example.com")
	simulate(t, h, at, 1)
	check(t, invited("cleo@example.com") == 1, "and so for the next one")
	at = at.Add(time.Minute)
	simulate(t, h, at, 8)
	check(t, invited("cleo@example.com") < 8, "after that the company goes on as before")
}

func TestTickerSparesFixtures(t *testing.T) {
	s, h, at := tickerHost(t)
	h.app.now = func() time.Time { return at }
	cookie := h.login("ada@example.com")
	p := viewPeople{h: h}
	own := str(obj(p.write("POST", "/api/events", cookie, object{"title": "Just made", "start": "2027-01-20T10:00", "end": "2027-01-20T11:00", "zone": "Europe/Oslo",
		"guests": []object{{"email": "employee0002@example.test"}, {"email": "employee0003@example.test"}}}, 201)["event"])["id"])
	fixtures := func() string {
		rows, err := s.db.Query("SELECT calendar_id||'/'||id||record FROM events WHERE json_extract(record,'$.extendedProperties.private.seedTag') IS NOT NULL OR id=? ORDER BY calendar_id,id", own)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		all := strings.Builder{}
		for rows.Next() {
			var one string
			if err = rows.Scan(&one); err != nil {
				t.Fatal(err)
			}
			all.WriteString(one)
		}
		return all.String()
	}
	before := fixtures()
	simulate(t, h, at, 200)
	check(t, before != "" && fixtures() == before, "the demo script's events and a meeting made just now are as they were")
	later := at.Add(11 * time.Minute)
	h.app.now = func() time.Time { return later }
	simulate(t, h, later, 200)
	check(t, h.count("SELECT COUNT(*) FROM event_attendees WHERE event_id=? AND response<>'needsAction' AND is_organizer=0", own) > 0, "ten minutes later the guests answer")
}

func TestChangesSince(t *testing.T) {
	p := viewHost(t)
	start, _ := p.h.call("GET", "/api/changes", p.gus, nil, 200)
	check(t, len(start["entities"].([]any)) == 0 && start["unread"] == float64(0), "without since only the present is told")
	latest := int64(start["latest"].(float64))
	since := func(n int64) object {
		got, _ := p.h.call("GET", "/api/changes?since="+strconv.FormatInt(n, 10), p.gus, nil, 200)
		return got
	}
	check(t, len(since(latest)["entities"].([]any)) == 0, "nothing new")
	invite(p, "Budget", nil)
	got := since(latest)
	check(t, len(got["entities"].([]any)) == 1 && got["entities"].([]any)[0] == "event" && got["latest"].(float64) > float64(latest) && got["unread"] == float64(1), "an event changed, and he has a notification")
	latest = int64(got["latest"].(float64))
	p.h.call("POST", "/calendar/v3/calendars/primary/events", p.olga, timed("Quick", "2027-03-10T12:00:00+01:00", "2027-03-10T12:30:00+01:00", nil), 200)
	got = since(latest)
	check(t, len(got["entities"].([]any)) == 1 && got["entities"].([]any)[0] == "event", "the Google-shaped routes count as events")
	p.h.call("GET", "/api/changes?since=x", p.gus, nil, 422)
	p.h.call("GET", "/api/changes", "", nil, 401)
}

func TestMaintainDropsOldAnswers(t *testing.T) {
	p := viewHost(t)
	invite(p, "One", nil)
	check(t, p.h.count("SELECT COUNT(*) FROM api_idempotency") == 1, "an answer is kept")
	p.h.app.now = func() time.Time { return time.Now().Add(25 * time.Hour) }
	if err := p.h.app.maintain(); err != nil {
		t.Fatal(err)
	}
	check(t, p.h.count("SELECT COUNT(*) FROM api_idempotency") == 0, "for a day")
}
