package main

import (
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"
)

func workOf(t *testing.T, s *Store, who string) []workItem {
	t.Helper()
	items, _, e := s.server.workItems(s.db, actor(who), "en")
	if e != nil {
		t.Fatalf("%s: %v", who, e)
	}
	return items
}

func itemFor(items []workItem, id string) *workItem {
	for i := range items {
		if items[i].ID == id {
			return &items[i]
		}
	}
	return nil
}

func TestWorkItemsForActor(t *testing.T) {
	s, _ := testStore(t)
	newServer(s, "../public", true) // sets the server the queue is read through
	quote := command(t, s, "morgan", draftQuote(t, s), "submit", nil)
	noor := itemFor(workOf(t, s, "noor"), quote.ID)
	if noor == nil || noor.Why != "approve" || noor.Amount == 0 || noor.Number == "" || noor.Party == "" || len(noor.Actions) != 2 {
		t.Fatalf("Noor has a seat: %+v", noor)
	}
	// The preparer, and a role with no seat in the step, do not get it.
	for _, who := range []string{"morgan", "taylor", "priya"} {
		if item := itemFor(workOf(t, s, who), quote.ID); item != nil && item.Why == "approve" {
			t.Fatalf("%s got an approval they cannot give: %+v", who, item)
		}
	}
	// Whatever is offered as an approval can be given: none is refused for lack of a seat.
	for _, who := range []string{"noor", "taylor", "priya"} {
		for _, item := range workOf(t, s, who) {
			if item.Why != "approve" {
				continue
			}
			e := run(s, who, record(t, s, item.ID), "approve", fields("reason", "Checked in My work."))
			if p, ok := e.(*Problem); ok && (p.Status == 403 || p.Status == 422 && p.Code == "approval") {
				t.Errorf("%s was offered %s and refused: %v", who, item.Number, e)
			}
			break
		}
	}
	// A task is in the queue of the person who owns it, only.
	if _, e := s.db.Exec(`UPDATE records SET owner='sam', status='ready' WHERE id=(SELECT id FROM records WHERE org='harbor' AND kind='work-items' LIMIT 1)`); e != nil {
		t.Fatal(e)
	}
	tasks := 0
	for _, p := range personas {
		for _, item := range workOf(t, s, p.ID) {
			if item.Why == "task" {
				tasks++
				if item.Owner != p.ID {
					t.Errorf("%s got the task of %q", p.ID, item.Owner)
				}
			}
		}
	}
	if tasks == 0 {
		t.Error("no task in any queue")
	}
	for _, who := range []string{"riley", "casey"} {
		if items := workOf(t, s, who); len(items) != 0 {
			t.Errorf("the external contact %s has %d items", who, len(items))
		}
	}
}

// Every offer and purchase the seed leaves waiting has somebody who can decide its current step.
func TestWorkSeedHasSeats(t *testing.T) {
	s, _ := testStore(t)
	waiting, e := recordsWhere(s.db, `kind='quotations' AND status='in review' OR kind='purchases' AND status='awaiting approval'`)
	if e != nil || len(waiting) == 0 {
		t.Fatal(len(waiting), e)
	}
	for _, r := range waiting {
		if view, e := approvalView(s.db, r, clock()); e != nil || view["problem"] != "" {
			t.Errorf("%s: %v %v", r.ID, view["problem"], e)
		}
	}
}

// A purchase goes back to its requester: by a seat of the step only, who is then told.
func TestPurchaseReturned(t *testing.T) {
	s, _ := testStore(t)
	list, e := recordsWhere(s.db, `org='harbor' AND kind='purchases' AND status='awaiting approval' ORDER BY id`)
	if e != nil || len(list) == 0 {
		t.Fatal(e)
	}
	r := list[0]
	mustError(t, run(s, "lin", r, "reject", fields("reason", "No")), "forbidden")
	mustError(t, run(s, "priya", r, "reject", fields("reason", "Not my step")), "notASeat")
	r = command(t, s, "taylor", r, "reject", fields("reason", "Ask for a better price first."))
	if r.Status != "draft" || r.Data["approval"] != nil || str(r.Data, "reviewReason") == "" {
		t.Fatalf("%s %v", r.Status, r.Data)
	}
	var told int
	if e := s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND kind='notifications' AND parent=? AND json_extract(data,'$.owner')=?`, r.ID, ownerOf(s.db, r)).Scan(&told); e != nil || told != 1 {
		t.Fatalf("%d told %v", told, e)
	}
}

func TestAlreadyDecidedItem(t *testing.T) {
	s, _ := testStore(t)
	quote := command(t, s, "morgan", draftQuote(t, s), "submit", nil)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	noor := clientFor(t, server.URL, "noor", "harbor")
	at := server.URL + "/api/v1/scope/harbor/noor/"
	if itemFor(workOf(t, s, "noor"), quote.ID) == nil {
		t.Fatal("not in the queue")
	}
	command(t, s, "noor", quote, "approve", fields("reason", "Decided elsewhere."))
	if itemFor(workOf(t, s, "noor"), quote.ID) != nil {
		t.Fatal("a decided item is still in the queue")
	}
	// The queue on the screen still has it: the answer is a conflict, and the outcome names who and when.
	response := httpCall(t, noor, "POST", at+"quotations/"+quote.ID+"/commands", Command{ID: "late-decision-1", Action: "approve", Revision: quote.Revision, Fields: fields("reason", "Late.")})
	if body := bodyText(t, response); response.StatusCode != 409 {
		t.Fatalf("%d %s", response.StatusCode, body)
	}
	if _, e := addComment(s.db, actor("morgan"), "quotations", quote.ID, newComment{ID: "after-decision", Visibility: "internal", Body: "Thanks"}); e != nil {
		t.Fatal(e)
	}
	response = httpCall(t, noor, "GET", at+"work-outcome/"+quote.ID, nil)
	var out struct{ By, Action, Status, At string }
	text := bodyText(t, response)
	if e := json.Unmarshal([]byte(text), &out); e != nil || out.By != "Noor" || out.Action != "Approve quotation" || out.Status != "approved" || out.At == "" {
		t.Fatalf("%d %s", response.StatusCode, text)
	}
	for who, status := range map[string]int{"casey": 404, "riley": 404, "alex": 403} {
		id := quote.ID
		if who == "alex" {
			var e error
			if e = s.db.QueryRow(`SELECT id FROM records WHERE org='harbor' AND kind='memberships' LIMIT 1`).Scan(&id); e != nil {
				t.Fatal(e)
			}
		}
		if r := httpCall(t, clientFor(t, server.URL, who, "harbor"), "GET", server.URL+"/api/v1/scope/harbor/"+who+"/work-outcome/"+id, nil); r.StatusCode != status {
			t.Errorf("%s: %d, want %d", who, r.StatusCode, status)
		}
	}

	// Approve selected: one goes through, one was changed by another person, one is out of reach.
	two := []Record{}
	list, e := recordsWhere(s.db, `org='harbor' AND kind='quotations' AND status='in review' ORDER BY id`)
	if e != nil {
		t.Fatal(e)
	}
	for _, r := range list {
		if itemFor(workOf(t, s, "noor"), r.ID) != nil && len(two) < 2 {
			two = append(two, r)
		}
	}
	if len(two) < 2 {
		t.Fatalf("the seed gives Noor %d approvals", len(two))
	}
	body := Object{"id": "bulk-approve-1", "ids": []string{two[0].ID, two[1].ID, "harbor-nothing"}, "revisions": Object{two[0].ID: two[0].Revision, two[1].ID: two[1].Revision + 7}, "fields": fields("reason", "Approved together.")}
	response = httpCall(t, noor, "POST", at+"quotations/bulk/approve", body)
	if text := bodyText(t, response); response.StatusCode != 200 || !strings.Contains(text, `"done":1`) || !strings.Contains(text, `"refused":2`) {
		t.Fatalf("%d %s", response.StatusCode, text)
	}
	if after := record(t, s, two[1].ID); after.Revision != two[1].Revision {
		t.Fatal("the stale one was changed")
	}
	for _, c := range []struct{ who, kind string }{{"morgan", "quotations"}, {"riley", "quotations"}, {"ellis", "quotations"}, {"lin", "purchases"}, {"noor", "purchases"}} {
		r := httpCall(t, clientFor(t, server.URL, c.who, "harbor"), "POST", server.URL+"/api/v1/scope/harbor/"+c.who+"/"+c.kind+"/bulk/approve", Object{"id": "bulk-" + c.who + c.kind, "ids": []string{two[1].ID}, "fields": fields("reason", "No.")})
		if text := bodyText(t, r); r.StatusCode != 403 {
			t.Errorf("%s %s: %d %s", c.who, c.kind, r.StatusCode, text)
		}
	}
}
