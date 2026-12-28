package main

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

// solvedIn makes a ticket of the queue solved and unrated, as solving it now would.
func (e *env) solvedIn(queue int64) int64 {
	e.t.Helper()
	id := e.openTicketIn(int(queue))
	if _, err := e.store.db.Exec(`UPDATE tickets SET status='solved',assignee_id=1,csat=NULL,csat_comment='',csat_at='',csat_requested_at=?,resolved_at=? WHERE id=?`, stamp(testNow), stamp(testNow), id); err != nil {
		e.t.Fatal(err)
	}
	return id
}

func (c *client) surveyPath(id int64) string {
	c.e.t.Helper()
	status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/survey", id), map[string]any{})
	if status != 201 && status != 200 {
		c.e.t.Fatalf("survey link: %d %s", status, body)
	}
	var out struct{ URL string }
	decodeInto(c.e.t, body, &out)
	return out.URL
}

func TestSurveyLink(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	ada, editor := e.agent(), e.editor()
	id := e.solvedIn(1)
	path := ada.surveyPath(id)
	if !strings.HasPrefix(path, "/survey/") || len(path) < len("/survey/")+22 {
		t.Fatalf("path %q", path)
	}
	if again := ada.surveyPath(id); again != path {
		t.Fatalf("a second request made another link: %q and %q", path, again)
	}
	if other := ada.surveyPath(e.solvedInAnother(id)); other == path {
		t.Fatal("two tickets share a link")
	}
	link := fmt.Sprintf("/api/tickets/%d/survey", id)
	if status, body := editor.write("POST", link, map[string]any{}); status != 403 || problemCode(t, body) != "notQueueMember" {
		t.Fatalf("a non-member: %d %s", status, body)
	}
	if status, _ := e.observer().write("POST", link, map[string]any{}); status != 403 {
		t.Fatalf("the observer: %d", status)
	}
	if status, _ := ada.write("POST", fmt.Sprintf("/api/tickets/%d/survey", e.solvedIn(6)), map[string]any{}); status != 404 {
		t.Fatalf("a restricted ticket: %d", status)
	}
	if status, body := ada.write("POST", fmt.Sprintf("/api/tickets/%d/survey", e.openTicketIn(1)), map[string]any{}); status != 409 || problemCode(t, body) != "notSolved" {
		t.Fatalf("an open ticket: %d %s", status, body)
	}
	token := strings.TrimPrefix(path, "/survey/")
	if n := count(t, e, `SELECT COUNT(*) FROM klar_idempotency WHERE instr(body,?)>0`, token); n != 0 {
		t.Fatal("the stored answers hold the token")
	}
	if n := count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='ticket.surveyLink' AND entity_id=?`, id); n != 1 { // the second request made nothing
		t.Fatalf("%d audit rows", n)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE instr(summary||detail,?)>0`, token); n != 0 {
		t.Fatal("the audit trail holds the token")
	}
}

func (e *env) solvedInAnother(not int64) int64 {
	if id := e.solvedIn(1); id != not {
		return id
	}
	e.t.Fatal("the same ticket twice")
	return 0
}

func TestSurveyRating(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.solvedIn(1)
	path := "/api/surveys/" + strings.TrimPrefix(e.agent().surveyPath(id), "/survey/")
	stranger := e.anon()

	var s Survey
	if status := stranger.get(path, &s); status != 200 || s.State != "open" || s.TicketID != id || s.Score != nil || strings.Contains(s.Name, " ") {
		t.Fatalf("the survey: %d %+v", status, s)
	}
	if status := stranger.get("/api/surveys/no-such-token", nil); status != 404 {
		t.Fatalf("an unknown token: %d", status)
	}
	if status, _ := stranger.do("POST", "/api/surveys/no-such-token", map[string]any{"score": 5}, ""); status != 404 {
		t.Fatalf("rating with an unknown token: %d", status)
	}
	before := rowCounts(t, e)
	for _, bad := range []map[string]any{{"score": 0}, {"score": 6}, {"score": 4, "comment": strings.Repeat("a", 1001)}} {
		if status, body := stranger.do("POST", path, bad, ""); status != 422 || len(fieldsOf(t, body)) != 1 {
			t.Fatalf("%v: %d %s", bad, status, body)
		}
	}
	if after := rowCounts(t, e); after != before {
		t.Fatalf("a refused rating wrote rows:\n%s\n%s", before, after)
	}
	status, body := stranger.do("POST", path, map[string]any{"score": 2, "comment": "  Too slow.  "}, "")
	decodeInto(t, body, &s)
	if status != 200 || s.State != "rated" || s.Score == nil || *s.Score != 2 || s.Comment != "Too slow." {
		t.Fatalf("rating: %d %s", status, body)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM tickets WHERE id=? AND csat=2 AND csat_comment='Too slow.' AND csat_at<>''`, id); n != 1 {
		t.Fatal("the ticket has no rating")
	}
	if n := count(t, e, `SELECT COUNT(*) FROM notifications WHERE ticket_id=? AND kind='badRating'`, id); n != 1 {
		t.Fatalf("%d notifications of a bad rating", n)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='ticket.rated' AND entity_id=? AND user_id IS NULL`, id); n != 1 {
		t.Fatal("the rating is not in the audit trail as the customer's")
	}
	if status, body = stranger.do("POST", path, map[string]any{"score": 5}, ""); status != 409 || problemCode(t, body) != "alreadyRated" {
		t.Fatalf("a second rating: %d %s", status, body)
	}
}

func TestSurveyStates(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.solvedIn(1)
	ada := e.agent()
	path := "/api/surveys/" + strings.TrimPrefix(ada.surveyPath(id), "/survey/")
	stranger := e.anon()
	check := func(state, code string) {
		t.Helper()
		var s Survey
		stranger.get(path, &s)
		if s.State != state {
			t.Fatalf("state %q, want %q", s.State, state)
		}
		if status, body := stranger.do("POST", path, map[string]any{"score": 5}, ""); status != 409 || problemCode(t, body) != code {
			t.Fatalf("rating when %s: %d %s", state, status, body)
		}
		if status, body := ada.write("POST", fmt.Sprintf("/api/tickets/%d/survey", id), map[string]any{}); status != 409 || problemCode(t, body) != code {
			t.Fatalf("a link when %s: %d %s", state, status, body)
		}
	}
	set := func(query string, args ...any) {
		t.Helper()
		if _, err := e.store.db.Exec(query, append(args, id)...); err != nil {
			t.Fatal(err)
		}
	}
	set(`UPDATE tickets SET status='open' WHERE id=?`)
	check("reopened", "notSolved")
	set(`UPDATE tickets SET status='closed',csat_requested_at=? WHERE id=?`, stamp(testNow.Add(-surveyLife)))
	check("expired", "surveyExpired")
	set(`UPDATE tickets SET csat_requested_at=? WHERE id=?`, stamp(testNow.Add(-surveyLife+time.Second)))
	var s Survey
	if stranger.get(path, &s); s.State != "open" {
		t.Fatalf("one second before the end: %q", s.State)
	}
	set(`UPDATE tickets SET merged_into_id=(SELECT MIN(id) FROM tickets) WHERE id=?`)
	check("reopened", "notSolved")
}
