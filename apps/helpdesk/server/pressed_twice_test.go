package main

import (
	"encoding/json"
	"fmt"
	"testing"
	"time"
)

// The page gives every press that sets a state a key of its own (Api.writeAnew), so a press repeated after a
// lost answer runs the handler again. It finds things as it wants them: it is answered as the first, writes
// nothing in the log or in the ticket's history, and raises no version that somebody else has read.
func TestAPressRepeatedAfterALostAnswerIsNoSecondChange(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, lead := e.agent(), e.lead()
	solved := e.solvedIn(1)
	id := e.openTicketIn(1)
	var rules struct{ Items []struct{ ID int64 } }
	lead.get("/api/automations", &rules)
	var order []int64
	for _, r := range rules.Items {
		order = append([]int64{r.ID}, order...)
	}
	if len(order) < 2 {
		t.Fatalf("%d rules", len(order))
	}
	plan := slaPlansOf(t, lead)[0].input()
	plan.Targets[2].ResolutionMinutes += 60
	if status, body := lead.write("PUT", fmt.Sprintf("/api/sla/plans/%d", slaPlansOf(t, lead)[0].ID), plan); status != 200 {
		t.Fatalf("the plan: %d %s", status, body)
	}
	ticket := func(rest string) string { return fmt.Sprintf("/api/tickets/%d/%s", id, rest) }
	state := func() [3]int {
		return [3]int{
			count(t, e, `SELECT COUNT(*) FROM klar_audit`),
			count(t, e, `SELECT COUNT(*) FROM ticket_events`),
			count(t, e, `SELECT (SELECT SUM(version) FROM tickets)+(SELECT SUM(version) FROM users)`),
		}
	}
	for _, c := range []struct {
		who          *client
		method, path string
		body         any
	}{
		{agent, "POST", ticket("snooze"), map[string]any{"snoozedUntilAt": testNow.Add(24 * time.Hour).UnixMilli()}},
		{agent, "POST", ticket("snooze"), map[string]any{"snoozedUntilAt": nil}},
		{agent, "POST", ticket("followers"), map[string]any{"userIds": []int{3}, "from": []int{}}},
		{agent, "POST", fmt.Sprintf("/api/tickets/%d/survey", solved), map[string]any{}},
		{agent, "PUT", "/api/me", map[string]any{"name": "Ada the Second", "notificationsOff": []string{"assigned"}}},
		{lead, "PUT", "/api/sla/plans/order", map[string]any{"ids": []int{2, 1, 3}}},
		{lead, "POST", "/api/sla/recalculate", nil},
		{lead, "PUT", "/api/automations/order", map[string]any{"ids": order}},
		{lead, "POST", "/api/tickets/bulk", map[string]any{"ids": []int64{id}, "action": "priority", "priority": "urgent"}},
	} {
		before := state()
		if status, body := c.who.write(c.method, c.path, c.body); status >= 300 {
			t.Fatalf("%s: %d %s", c.path, status, body)
		}
		once := state()
		if once[0] != before[0]+1 {
			t.Errorf("%s: the first press wrote %d rows in the log", c.path, once[0]-before[0])
		}
		if status, body := c.who.write(c.method, c.path, c.body); status >= 300 {
			t.Fatalf("%s again: %d %s", c.path, status, body)
		}
		if again := state(); again != once {
			t.Errorf("%s again: log, history and versions went from %v to %v", c.path, once, again)
		}
	}
}

// "Solve incidents" once more finds none left: it says so, and the log has no row that nothing was solved.
func TestSolveIncidentsAgainFindsNoneLeft(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	problem, incidents := fixtureProblem(t, e)
	open := count(t, e, `SELECT COUNT(*) FROM tickets WHERE problem_id=? AND status IN ('new','open','pending')`, problem)
	if len(incidents) == 0 || open == 0 {
		t.Fatal("the problem has no active incident")
	}
	solve := func() int {
		status, body := lead.write("POST", fmt.Sprintf("/api/tickets/%d/solve-incidents", problem), map[string]any{"body": "It is fixed."})
		var out struct {
			Solved int
			Detail json.RawMessage
		}
		decodeInto(t, body, &out)
		if status != 200 || len(out.Detail) == 0 {
			t.Fatalf("solve: %d %s", status, body)
		}
		return out.Solved
	}
	if n := solve(); n != open {
		t.Fatalf("%d solved", n)
	}
	logged, replies := count(t, e, `SELECT COUNT(*) FROM klar_audit`), count(t, e, `SELECT COUNT(*) FROM messages`)
	if n := solve(); n != 0 {
		t.Fatalf("%d solved again", n)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit`) != logged || count(t, e, `SELECT COUNT(*) FROM messages`) != replies {
		t.Fatal("the second press left a row in the log or a reply")
	}
}
