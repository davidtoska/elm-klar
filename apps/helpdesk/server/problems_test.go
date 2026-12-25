package main

import (
	"fmt"
	"strings"
	"testing"
)

// fixtureProblem is the id of the demo problem and its linked active incidents.
func fixtureProblem(t *testing.T, e *env) (int64, []int64) {
	t.Helper()
	var pid int64
	if err := e.store.db.QueryRow(`SELECT id FROM tickets WHERE subject=? AND type='problem'`, fixProblem).Scan(&pid); err != nil {
		t.Fatal(err)
	}
	rows, err := e.store.db.Query(`SELECT id FROM tickets WHERE problem_id=? ORDER BY id`, pid)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var ids []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			t.Fatal(err)
		}
		ids = append(ids, id)
	}
	return pid, ids
}

func TestSolveIncidents(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	pid, ids := fixtureProblem(t, e)
	if len(ids) < 5 {
		t.Fatalf("the problem has %d linked incidents", len(ids))
	}
	// Keep exactly five linked.
	for _, extra := range ids[5:] {
		if _, err := e.store.db.Exec(`UPDATE tickets SET problem_id=NULL WHERE id=?`, extra); err != nil {
			t.Fatal(err)
		}
	}
	ids = ids[:5]
	var d Detail
	c.get(fmt.Sprintf("/api/tickets/%d", pid), &d)
	if d.IncidentCount != 5 || len(d.Incidents) != 5 {
		t.Fatalf("the problem counts %d incidents, lists %d", d.IncidentCount, len(d.Incidents))
	}
	c.get(fmt.Sprintf("/api/tickets/%d", ids[0]), &d)
	if d.Problem == nil || d.Problem.ID != pid || d.Ticket.ProblemID == nil {
		t.Fatalf("the incident names its problem: %+v", d.Problem)
	}
	// Solving one incident alone needs the confirmation while the problem is open.
	status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/messages", ids[4]), map[string]any{"body": "Fixed.", "status": "solved"})
	if status != 409 || problemCode(t, body) != "problemUnsolved" {
		t.Fatalf("solving an incident of an open problem: %d %s", status, body)
	}
	if status, body = c.write("POST", fmt.Sprintf("/api/tickets/%d/messages", ids[4]), map[string]any{"body": "Fixed.", "status": "solved", "solveAnyway": true}); status != 201 {
		t.Fatalf("solve anyway: %d %s", status, body)
	}
	if status, body = c.write("POST", fmt.Sprintf("/api/tickets/%d/solve-incidents", pid), map[string]any{"body": ""}); status != 422 {
		t.Fatalf("an empty reply: %d %s", status, body)
	}
	before := count(t, e, `SELECT COUNT(*) FROM messages WHERE internal=0 AND author_kind='agent'`)
	status, body = c.write("POST", fmt.Sprintf("/api/tickets/%d/solve-incidents", pid), map[string]any{"body": "Hi {{customer.name}}, the delay is fixed.\n\n{{agent.name}}"})
	if status != 200 {
		t.Fatalf("solve incidents: %d %s", status, body)
	}
	var out struct {
		Solved int `json:"solved"`
	}
	decodeInto(t, body, &out)
	if out.Solved != 4 {
		t.Fatalf("four were still active, solved %d", out.Solved)
	}
	if after := count(t, e, `SELECT COUNT(*) FROM messages WHERE internal=0 AND author_kind='agent'`); after != before+4 {
		t.Fatalf("four public messages, got %d", after-before)
	}
	for _, id := range ids[:4] { // the fifth was solved on its own above
		var status, customer string
		if err := e.store.db.QueryRow(`SELECT t.status,cu.name FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE t.id=?`, id).Scan(&status, &customer); err != nil {
			t.Fatal(err)
		}
		var text string
		if err := e.store.db.QueryRow(`SELECT body FROM messages WHERE ticket_id=? AND author_kind='agent' AND internal=0 ORDER BY id DESC LIMIT 1`, id).Scan(&text); err != nil {
			t.Fatal(err)
		}
		if status != "solved" || !strings.Contains(text, "Hi "+customer+",") || strings.Contains(text, "{{") {
			t.Fatalf("incident %d: %s, message %q for %q", id, status, text, customer)
		}
	}
}

func TestLinkProblem(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	pid, ids := fixtureProblem(t, e)
	if _, err := e.store.db.Exec(`UPDATE tickets SET problem_id=NULL WHERE id=?`, ids[0]); err != nil {
		t.Fatal(err)
	}
	path := func(id int64) string { return fmt.Sprintf("/api/tickets/%d/link", id) }
	if status, body := c.write("POST", path(ids[0]), map[string]any{"problemId": ids[1]}); status != 422 {
		t.Fatalf("an incident is not a problem: %d %s", status, body)
	}
	if status, body := c.write("POST", path(pid), map[string]any{"problemId": pid}); status != 409 || problemCode(t, body) != "notIncident" {
		t.Fatalf("a problem cannot be linked: %d %s", status, body)
	}
	status, body := c.write("POST", path(ids[0]), map[string]any{"problemId": pid})
	var d Detail
	decodeInto(t, body, &d)
	if status != 200 || d.Problem == nil || d.Problem.ID != pid {
		t.Fatalf("link: %d %s", status, body)
	}
	var list struct {
		Items []Ticket `json:"items"`
	}
	c.get(fmt.Sprintf("/api/tickets?problem=%d&size=100", pid), &list)
	if len(list.Items) != len(ids) {
		t.Fatalf("the problem filter lists %d, want %d", len(list.Items), len(ids))
	}
	if status, body = c.write("POST", path(ids[0]), map[string]any{"problemId": nil}); status != 200 {
		t.Fatalf("unlink: %d %s", status, body)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM tickets WHERE id=? AND problem_id IS NULL`, ids[0]); n != 1 {
		t.Fatal("unlinked")
	}
}

func TestClosedTicketCreatesFollowUp(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	id := c.newTicket(e.standardCustomer(), "email", "high").Ticket.ID
	if _, err := e.store.db.Exec(`UPDATE tickets SET status='closed',closed_at=created_at WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	before := count(t, e, `SELECT COUNT(*) FROM tickets`)
	landed, err := customerMessageTo(e.store.db, testNow, id, "It broke again.")
	if err != nil {
		t.Fatal(err)
	}
	if landed == id || count(t, e, `SELECT COUNT(*) FROM tickets`) != before+1 {
		t.Fatalf("a follow-up was made: landed on %d", landed)
	}
	var d Detail
	c.get(fmt.Sprintf("/api/tickets/%d", landed), &d)
	if d.Ticket.FollowUpOf == nil || *d.Ticket.FollowUpOf != id || d.FollowUpOf == nil || d.Ticket.Status != "new" || d.Ticket.Priority != "high" {
		t.Fatalf("the follow-up links back: %+v", d.Ticket)
	}
	linked := false
	for _, m := range d.Messages {
		linked = linked || (m.AuthorKind == "system" && strings.Contains(m.Body, fmt.Sprintf("#%d", id)))
	}
	if !linked {
		t.Fatalf("a system message links back: %+v", d.Messages)
	}
	var old Detail
	c.get(fmt.Sprintf("/api/tickets/%d", id), &old)
	if old.Ticket.Status != "closed" || len(old.FollowUps) != 1 || old.FollowUps[0].ID != landed {
		t.Fatalf("the closed ticket lists the follow-up: %+v", old.FollowUps)
	}
	for i := 0; i < 2; i++ {
		for ticket, want := range map[int64]string{landed: fmt.Sprintf("Oppfølging av #%d, som var lukket.", id), id: fmt.Sprintf("Kunden skrev igjen. Oppfølgingssaken #%d ble opprettet.", landed)} {
			if count(t, e, `SELECT COUNT(*) FROM messages WHERE ticket_id=? AND author_kind='system' AND body_nb=?`, ticket, want) != 1 {
				t.Fatalf("round %d: ticket %d does not say %q", i, ticket, want)
			}
		}
		oldSystemLines(t, e)
	}
}
