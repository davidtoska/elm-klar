package main

import (
	"fmt"
	"testing"
	"time"
)

type week struct {
	QueueID  int64
	From, To string
	Agents   []struct {
		ID   int64
		Name string
	}
	Shifts []struct {
		ID, AgentID, StartsAt, EndsAt int64
		Agent                         string
		Version                       int
	}
}

// at is a wall-clock time in Oslo on a day of the test's week (Monday 30 November 2026).
func at(day, hour int) int64 {
	return time.Date(2026, 11, 29+day, hour, 0, 0, 0, osloZone).UnixMilli()
}

func noShifts(t *testing.T, e *env) {
	t.Helper()
	if _, err := e.store.db.Exec(`DELETE FROM shifts`); err != nil {
		t.Fatal(err)
	}
}

func shiftBody(queue, agent, from, to int64) map[string]any {
	return map[string]any{"queueId": queue, "agentId": agent, "startsAt": from, "endsAt": to}
}

func TestShiftWeek(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	var w week
	if status := e.observer().get("/api/shifts?queue=2&date=2026-12-03", &w); status != 200 || w.QueueID != 2 || w.From != "2026-11-30" || w.To != "2026-12-06" {
		t.Fatalf("week: %d %+v", status, w)
	}
	if len(w.Shifts) == 0 || len(w.Agents) == 0 {
		t.Fatalf("the demo plan has %d shifts and %d people", len(w.Shifts), len(w.Agents))
	}
	for _, s := range w.Shifts {
		if s.StartsAt >= at(8, 0) || s.EndsAt <= at(1, 0) || s.Agent == "" {
			t.Fatalf("a shift outside the week: %+v", s)
		}
	}
	// Without a query: today, in the first queue the person is a member of.
	var mine week
	if status := e.agent().get("/api/shifts", &mine); status != 200 || mine.QueueID != 1 || mine.From != "2026-11-30" {
		t.Fatalf("no query: %d %+v", status, mine)
	}
	for _, path := range []string{"/api/shifts", "/api/shifts/coverage"} {
		for query, want := range map[string]int{"?date=yesterday": 422, "?queue=x": 422, "?queue=999": 404, "?queue=6": 404} { // 6 is restricted
			if status := e.agent().get(path+query, nil); status != want {
				t.Errorf("%s%s: %d, want %d", path, query, status, want)
			}
		}
	}
}

func TestShiftCoverage(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	noShifts(t, e)
	lead := e.lead()
	var out struct {
		Agents int
		Open   bool
		Gaps   []struct{ StartsAt, EndsAt int64 }
	}
	read := func(date string) {
		t.Helper()
		out.Gaps = nil
		if status := e.agent().get("/api/shifts/coverage?queue=2&date="+date, &out); status != 200 {
			t.Fatalf("coverage: %d", status)
		}
	}
	// The desk is open 08 to 17 (the standard plan's calendar); nobody works yet.
	read("2026-12-01")
	if out.Agents != 0 || !out.Open || len(out.Gaps) != 1 || out.Gaps[0].StartsAt != at(2, 8) || out.Gaps[0].EndsAt != at(2, 17) {
		t.Fatalf("an empty day: %+v", out)
	}
	for _, s := range [][3]int64{{1, at(2, 7), at(2, 11)}, {4, at(2, 10), at(2, 12)}, {1, at(2, 13), at(2, 16)}} {
		if status, body := lead.write("POST", "/api/shifts", shiftBody(2, s[0], s[1], s[2])); status != 201 {
			t.Fatalf("create: %d %s", status, body)
		}
	}
	read("2026-12-01")
	if out.Agents != 2 || len(out.Gaps) != 2 || out.Gaps[0].StartsAt != at(2, 12) || out.Gaps[0].EndsAt != at(2, 13) || out.Gaps[1].StartsAt != at(2, 16) {
		t.Fatalf("two gaps: %+v", out)
	}
	read("2026-12-05") // a Saturday
	if out.Open || len(out.Gaps) != 0 {
		t.Fatalf("a closed day: %+v", out)
	}
}

func TestShiftWrites(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	noShifts(t, e)
	lead := e.lead()
	good := shiftBody(2, 1, at(2, 22), at(3, 6)) // over midnight
	for role, c := range map[string]*client{"observer": e.observer(), "agent": e.agent(), "editor": e.editor()} {
		if status, _ := c.write("POST", "/api/shifts", good); status != 403 {
			t.Fatalf("%s plans a shift: %d", role, status)
		}
	}
	status, body := lead.write("POST", "/api/shifts", good)
	var s Shift
	decodeInto(t, body, &s)
	if status != 201 || s.Agent != "Ada Lindqvist" || s.Version != 1 || count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='shift.create'`) != 1 {
		t.Fatalf("create: %d %s", status, body)
	}
	var editor int64 // a member of two other queues only
	if err := e.store.db.QueryRow(`SELECT id FROM users WHERE email='editor@helpdesk.test'`).Scan(&editor); err != nil {
		t.Fatal(err)
	}
	for name, bad := range map[string]struct {
		in    map[string]any
		field string
	}{
		"overlap in another queue": {shiftBody(3, 1, at(3, 5), at(3, 9)), "agentId"},
		"not a member":             {shiftBody(2, editor, at(4, 8), at(4, 16)), "agentId"},
		"ends before it starts":    {shiftBody(2, 1, at(4, 16), at(4, 8)), "endsAt"},
		"too long":                 {shiftBody(2, 1, at(4, 8), at(4, 21)), "endsAt"},
		"no start":                 {map[string]any{"queueId": 2, "agentId": 1}, "startsAt"},
	} {
		if status, body := lead.write("POST", "/api/shifts", bad.in); status != 422 || fieldsOf(t, body)[bad.field] == "" {
			t.Errorf("%s: %d %s", name, status, body)
		}
	}
	// The message says where the other shift is, with the date when it starts on another day.
	_, body = lead.write("POST", "/api/shifts", shiftBody(3, 1, at(3, 5), at(3, 9)))
	var queue string
	if err := e.store.db.QueryRow(`SELECT name FROM queues WHERE id=2`).Scan(&queue); err != nil {
		t.Fatal(err)
	}
	from, to := fromMillis(at(2, 22)).In(osloZone), fromMillis(at(3, 6)).In(osloZone)
	want := "This person has another shift at that time: " + queue + ", " + from.Format("2006-01-02 15:04") + "–" + to.Format("15:04") + "."
	if said := fieldsOf(t, body)["agentId"]; said != want {
		t.Errorf("the clash says %q, want %q", said, want)
	}
	// Back to back is no overlap.
	if status, body = lead.write("POST", "/api/shifts", shiftBody(2, 1, at(3, 6), at(3, 8))); status != 201 {
		t.Fatalf("back to back: %d %s", status, body)
	}
	// A restricted queue does not exist for somebody who may not see it.
	if _, err := e.store.db.Exec(`INSERT INTO shifts(id,queue_id,agent_id,starts_at,ends_at) VALUES(900,6,4,'2026-12-10T08:00:00Z','2026-12-10T12:00:00Z')`); err != nil {
		t.Fatal(err)
	}
	if status, _ = lead.write("POST", "/api/shifts", shiftBody(6, 4, at(5, 8), at(5, 9))); status != 404 {
		t.Fatalf("a shift in a hidden queue: %d", status)
	}
	_, body = lead.write("POST", "/api/shifts", map[string]any{"queueId": 2, "agentId": 4, "startsAt": millis("2026-12-10T09:00:00Z"), "endsAt": millis("2026-12-10T10:00:00Z")})
	if said := fieldsOf(t, body)["agentId"]; said != "This person has another shift at that time: a restricted queue, 09:00–13:00." {
		t.Errorf("a clash with a hidden shift says %q", said)
	}
	if status, _ = lead.write("DELETE", "/api/shifts/900", nil); status != 404 {
		t.Fatalf("deleting a hidden shift: %d", status)
	}

	path := fmt.Sprintf("/api/shifts/%d", s.ID)
	move := shiftBody(2, 4, at(2, 20), at(3, 4))
	move["version"] = 1
	if status, _ = e.agent().write("PUT", path, move); status != 403 {
		t.Fatalf("an agent moves a shift: %d", status)
	}
	status, body = lead.write("PUT", path, move)
	decodeInto(t, body, &s)
	if status != 200 || s.AgentID != 4 || s.Version != 2 || millis(string(s.StartsAt)) != at(2, 20) {
		t.Fatalf("move: %d %s", status, body)
	}
	if status, body = lead.write("PUT", path, move); status != 409 || problemCode(t, body) != "conflict" {
		t.Fatalf("an old version: %d %s", status, body)
	}
	if status, _ = e.agent().write("DELETE", path, nil); status != 403 {
		t.Fatalf("an agent deletes a shift: %d", status)
	}
	if status, body = lead.write("DELETE", path, nil); status != 200 || count(t, e, `SELECT COUNT(*) FROM shifts WHERE id=?`, s.ID) != 0 {
		t.Fatalf("delete: %d %s", status, body)
	}
	if status, _ = lead.write("DELETE", path, nil); status != 404 {
		t.Fatalf("delete twice: %d", status)
	}
}

// Round robin gives the ticket to the person on shift, also with more tickets than the
// others; outside every shift, or with the person at capacity, the others take turns.
func TestRoundRobinReadsShifts(t *testing.T) {
	e := newAutoEnv(t)
	ids := onlyAgents(t, e, 3, 50) // it empties the plan
	on := ids[2]
	inTx(t, e.store, func(db DB) {
		_, err := db.Exec(`INSERT INTO shifts(queue_id,agent_id,starts_at,ends_at) VALUES(2,?,?,?),(3,?,?,?)`,
			on, stamp(testNow.Add(-time.Hour)), stamp(testNow.Add(time.Hour)), ids[1], stamp(testNow.Add(-time.Hour)), stamp(testNow.Add(time.Hour)))
		must1(t, err)
		_, err = db.Exec(`UPDATE tickets SET assignee_id=? WHERE id=?`, on, makeTicket(t, db, "Already hers"))
		must1(t, err)
		pick := func(at time.Time) int64 {
			t.Helper()
			who, ok, err := pickRoundRobin(db, at, 2)
			must1(t, err)
			if !ok {
				t.Fatal("somebody is eligible")
			}
			return who
		}
		if who := pick(testNow); who != on {
			t.Errorf("on shift: picked %d, want %d", who, on)
		}
		if who := pick(testNow.Add(time.Hour)); who != ids[0] {
			t.Errorf("after the shift: picked %d, want %d", who, ids[0])
		}
		_, err = db.Exec(`UPDATE users SET capacity=1 WHERE id=?`, on)
		must1(t, err)
		if who := pick(testNow); who != ids[0] {
			t.Errorf("the person on shift is full: picked %d, want %d", who, ids[0])
		}
	})
}
