package main

import (
	"fmt"
	"strings"
	"testing"
)

// assistTicket inserts an open ticket with a customer message in a queue and returns its id.
func (e *env) assistTicket(id int64, queue int, subject, body string) int64 {
	e.t.Helper()
	at := stamp(testNow)
	for _, q := range []string{
		fmt.Sprintf(`INSERT INTO tickets(id,subject,status,priority,queue_id,customer_id,channel,created_at,updated_at,first_response_due,resolution_due,org_id)
		  VALUES(%d,'%s','open','normal',%d,1,'email','%s','%s','%s','%s',(SELECT org_id FROM customers WHERE id=1))`, id, subject, queue, at, at, at, at),
		fmt.Sprintf(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at) VALUES(%d,'customer',1,'Someone',0,'%s','%s')`, id, body, at),
	} {
		if _, err := e.store.db.Exec(q); err != nil {
			e.t.Fatalf("%v\n%s", err, q)
		}
	}
	if err := backfillDerived(e.store.db, testNow); err != nil {
		e.t.Fatal(err)
	}
	return id
}

func (e *env) chargedTwice() int64 {
	return e.assistTicket(7801, 2, "Charged twice for INV-7", "My card was charged twice for INV-7.")
}

func generate(t *testing.T, c *client, id int64) suggestionsAnswer {
	t.Helper()
	status, body := c.write("POST", fmt.Sprintf("/api/tickets/%d/suggestions", id), map[string]any{})
	if status != 201 {
		t.Fatalf("generate: %d %s", status, body)
	}
	var a suggestionsAnswer
	decodeInto(t, body, &a)
	return a
}

func byKind(a suggestionsAnswer) map[string]suggestionRow {
	m := map[string]suggestionRow{}
	for _, r := range a.Items {
		if r.DecidedBy == nil {
			m[r.Kind] = r
		}
	}
	return m
}

func decide(c *client, id int64, ds ...map[string]any) (int, []byte) {
	return c.write("POST", fmt.Sprintf("/api/tickets/%d/suggestions/decisions", id), map[string]any{"decisions": ds})
}

func TestSuggestionsAreDeterministic(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.chargedTwice()
	ada := e.agent()
	first, second := generate(t, ada, id), generate(t, ada, id)
	if len(first.Items) != 5 || len(second.Items) != 5 {
		t.Fatalf("want queue, priority, reason, tags and reply: %d and %d", len(first.Items), len(second.Items))
	}
	for i, r := range first.Items {
		s := second.Items[i]
		if r.Kind != s.Kind || r.After != s.After || r.Rationale != s.Rationale || r.Revision != s.Revision || len(r.Sources) != len(s.Sources) {
			t.Fatalf("proposal %d differs between runs:\n%+v\n%+v", i, r, s)
		}
	}
	k := byKind(first)
	if k["queue"].After != "Billing" || k["priority"].After != "high" || k["topic"].After != "Charged twice" {
		t.Fatalf("wrong proposals: %+v", k)
	}
	if !strings.Contains(k["queue"].Rationale, "'charged twice'") || !strings.Contains(strings.ToLower(k["reply"].After), "refus") && !strings.Contains(k["reply"].After, "refund") {
		t.Fatalf("rationale or reply: %q / %q", k["queue"].Rationale, k["reply"].After)
	}
	if count(t, e, `SELECT COUNT(*) FROM suggestions WHERE ticket_id=?`, id) != 5 {
		t.Fatal("a second run must replace the undecided proposals, not add to them")
	}
	if status, _ := e.observer().write("POST", fmt.Sprintf("/api/tickets/%d/suggestions", id), map[string]any{}); status != 403 {
		t.Fatalf("an observer generated proposals: %d", status)
	}
}

// The proposals that a decision leaves open can be approved one by one; a change by somebody
// else still makes them stale.
func TestProposalsStayOpenAfterADecision(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.chargedTwice()
	ada := e.agent()
	k := byKind(generate(t, ada, id))
	approve := func(kind string) (int, suggestionsAnswer) {
		var a suggestionsAnswer
		status, body := decide(ada, id, map[string]any{"id": k[kind].ID, "revision": k[kind].Revision, "approved": true})
		if status == 200 {
			decodeInto(t, body, &a)
		}
		return status, a
	}
	for _, kind := range []string{"priority", "reply", "topic", "queue"} {
		status, a := approve(kind)
		if status != 200 {
			t.Fatalf("approve %s after the others: %d", kind, status)
		}
		k = byKind(a)
		for left, r := range k {
			if r.Revision != a.Revision {
				t.Fatalf("after %s the proposal %s is for version %d of %d", kind, left, r.Revision, a.Revision)
			}
		}
	}
	if len(k) != 1 || k["tags"].ID == 0 {
		t.Fatalf("the tags are left: %+v", k)
	}
	if status, body := putTicket(t, e.lead(), id, map[string]any{"priority": "low"}); status != 200 {
		t.Fatalf("somebody else: %d %s", status, body)
	}
	if status, _ := approve("tags"); status != 409 {
		t.Fatalf("a proposal from before somebody else's change: %d", status)
	}
}

func TestDecisionsApplyApprovedOnly(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.chargedTwice()
	ada := e.agent()
	k := byKind(generate(t, ada, id))
	status, body := decide(ada, id,
		map[string]any{"id": k["priority"].ID, "revision": k["priority"].Revision, "approved": true},
		map[string]any{"id": k["topic"].ID, "revision": k["topic"].Revision, "approved": true},
		map[string]any{"id": k["queue"].ID, "revision": k["queue"].Revision, "approved": false, "reason": "Technical handles invoices for this customer"})
	if status != 200 {
		t.Fatalf("decide: %d %s", status, body)
	}
	var queue, topic int64
	var priority string
	if err := e.store.db.QueryRow(`SELECT queue_id,priority,COALESCE(topic_id,0) FROM tickets WHERE id=?`, id).Scan(&queue, &priority, &topic); err != nil {
		t.Fatal(err)
	}
	if queue != 2 || priority != "high" || topic != 7 {
		t.Fatalf("only the approved changes apply: queue %d priority %s topic %d", queue, priority, topic)
	}
	if count(t, e, `SELECT COUNT(*) FROM ticket_events WHERE ticket_id=? AND cause='assistant' AND kind IN ('priority','topic')`, id) != 2 ||
		count(t, e, `SELECT COUNT(*) FROM ticket_events WHERE ticket_id=? AND kind='queue'`, id) != 0 {
		t.Fatal("events must carry the cause assistant, and a rejected queue writes none")
	}
	if count(t, e, `SELECT COUNT(*) FROM messages WHERE ticket_id=? AND via='assistant'`, id) != 0 {
		t.Fatal("an undecided reply was sent")
	}
	if count(t, e, `SELECT COUNT(*) FROM suggestions WHERE ticket_id=? AND approved=0 AND reason<>''`, id) != 1 {
		t.Fatal("the rejection and its reason are stored")
	}
	// The ticket moved on: a decision made on the page from before the change is refused.
	status, _ = decide(ada, id, map[string]any{"id": k["reply"].ID, "revision": k["reply"].Revision, "approved": true})
	if status != 409 {
		t.Fatalf("a proposal from before the change: %d", status)
	}
	k = byKind(generate(t, ada, id))
	if _, again := k["priority"]; again {
		t.Fatal("a priority that is already right is proposed again")
	}
	if status, body = decide(ada, id, map[string]any{"id": k["reply"].ID, "revision": k["reply"].Revision, "approved": true}); status != 200 {
		t.Fatalf("approve the reply: %d %s", status, body)
	}
	if count(t, e, `SELECT COUNT(*) FROM messages WHERE ticket_id=? AND via='assistant' AND internal=0 AND author_kind='agent'`, id) != 1 {
		t.Fatal("the approved reply is one public message from the agent")
	}
}

func TestRejectionNeedsReason(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.chargedTwice()
	ada := e.agent()
	k := byKind(generate(t, ada, id))
	for _, reason := range []string{"", "   "} {
		status, body := decide(ada, id, map[string]any{"id": k["queue"].ID, "revision": k["queue"].Revision, "approved": false, "reason": reason})
		if status != 422 || fieldsOf(t, body)["reason"] == "" {
			t.Fatalf("a rejection with reason %q: %d %s", reason, status, body)
		}
	}
	if count(t, e, `SELECT COUNT(*) FROM suggestions WHERE ticket_id=? AND decided_by IS NOT NULL`, id) != 0 {
		t.Fatal("a refused request recorded a decision")
	}
}

func TestStaleSuggestion409(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.chargedTwice()
	ada, lead := e.agent(), e.lead()
	k := byKind(generate(t, ada, id))
	if status, body := putTicket(t, lead, id, map[string]any{"subject": "Charged twice for INV-7 (call me)"}); status != 200 {
		t.Fatalf("a colleague edits the ticket: %d %s", status, body)
	}
	status, body := decide(ada, id,
		map[string]any{"id": k["priority"].ID, "revision": k["priority"].Revision, "approved": true},
		map[string]any{"id": k["queue"].ID, "revision": k["queue"].Revision, "approved": true})
	if status != 409 || !strings.Contains(string(body), `"stale"`) {
		t.Fatalf("stale proposals: %d %s", status, body)
	}
	var priority string
	_ = e.store.db.QueryRow(`SELECT priority FROM tickets WHERE id=?`, id).Scan(&priority)
	if priority != "normal" || count(t, e, `SELECT COUNT(*) FROM suggestions WHERE ticket_id=? AND decided_by IS NOT NULL`, id) != 0 {
		t.Fatal("a stale request changed something")
	}
	var a suggestionsAnswer
	if ada.get(fmt.Sprintf("/api/tickets/%d/suggestions", id), &a); a.Revision == k["priority"].Revision {
		t.Fatal("the answer must show the ticket's version now, so the client can see the proposals are stale")
	}
}

func TestSuggestionSourcesHideRestrictedTickets(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.chargedTwice()
	restricted := e.assistTicket(7802, 6, "Charged twice ZZ-SECRET", "charged twice")
	if _, err := e.store.db.Exec(`UPDATE tickets SET status='solved',topic_id=7,resolved_at=? WHERE id=?`, stamp(testNow), restricted); err != nil {
		t.Fatal(err)
	}
	jonas := e.as("agent2@helpdesk.test", "helpdesk-agent-2")
	if got := generate(t, jonas, id); !strings.Contains(fmt.Sprint(got.Items[0].Sources), "ZZ-SECRET") {
		t.Fatalf("a member of the restricted queue sees it as a source: %+v", got.Items[0].Sources)
	}
	var a suggestionsAnswer
	if status := e.agent().get(fmt.Sprintf("/api/tickets/%d/suggestions", id), &a); status != 200 || strings.Contains(fmt.Sprint(a), "ZZ-SECRET") {
		t.Fatalf("Ada reads proposals Jonas made: %d %+v", status, a)
	}
}

func TestSuggestionSourcesIncludeArticle(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	id := e.chargedTwice()
	var articleID int64
	var title string
	if err := e.store.db.QueryRow(`SELECT id,title FROM kb_articles WHERE topic_id=7 AND status='published' AND locale='en' ORDER BY published_at DESC, id DESC LIMIT 1`).Scan(&articleID, &title); err != nil {
		t.Fatalf("a published article of the reason: %v", err)
	}
	k := byKind(generate(t, e.agent(), id))
	found := false
	for _, s := range k["reply"].Sources {
		found = found || s.Kind == "article" && s.ID == articleID && s.Excerpt != ""
	}
	if !found {
		t.Fatalf("the article %d is not among the sources: %+v", articleID, k["reply"].Sources)
	}
	var token string
	if err := e.store.db.QueryRow(`SELECT share_token FROM kb_articles WHERE id=?`, articleID).Scan(&token); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(k["reply"].After, title) || !strings.Contains(k["reply"].After, "/help/"+token) {
		t.Fatalf("the reply does not link the article: %q", k["reply"].After)
	}
}
