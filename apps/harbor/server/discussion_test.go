package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestInternalCommentsHiddenFromExternal(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	at := func(who, kind, id string) string {
		return server.URL + "/api/v1/scope/harbor/" + who + "/" + kind + "/" + id + "/comments"
	}
	post := func(who, visibility, body string, parent int) (int, string) {
		response := httpCall(t, clientFor(t, server.URL, who, "harbor"), "POST", at(who, "orders", order.ID), Object{"id": newID("comment"), "visibility": visibility, "body": body, "parent": parent})
		return response.StatusCode, bodyText(t, response)
	}
	read := func(who, kind, id string) (int, string) {
		response := httpCall(t, clientFor(t, server.URL, who, "harbor"), "GET", at(who, kind, id), nil)
		return response.StatusCode, bodyText(t, response)
	}
	if status, text := post("morgan", "internal", "The margin is thin on this one", 0); status != 200 {
		t.Fatalf("%d %s", status, text)
	}
	if status, text := post("morgan", "shared", "Delivery starts on Monday", 0); status != 200 {
		t.Fatalf("%d %s", status, text)
	}
	if status, text := read("morgan", "orders", order.ID); status != 200 || !strings.Contains(text, "margin is thin") || !strings.Contains(text, "starts on Monday") {
		t.Fatalf("%d %s", status, text)
	}
	status, text := read("riley", "orders", order.ID)
	if status != 200 || strings.Contains(text, "internal") || strings.Contains(text, "margin") || !strings.Contains(text, "starts on Monday") {
		t.Fatalf("the customer got %d %s", status, text)
	}
	// The seeded comments of the customer's open orders hold no internal one either.
	orders, e := recordsWhere(s.db, `org='harbor' AND kind='orders' AND customer='harbor-customer-beacon' AND status!='draft'`)
	if e != nil {
		t.Fatal(e)
	}
	for _, o := range orders {
		if status, text := read("riley", "orders", o.ID); status != 200 || strings.Contains(text, `"internal"`) {
			t.Fatalf("%s: %d %s", o.ID, status, text)
		}
	}
	// Neither may they write one, nor answer one they cannot see, nor reach another customer's order.
	if status, text := post("riley", "internal", "Sneaky", 0); status != 403 {
		t.Fatalf("%d %s", status, text)
	}
	if status, text := post("riley", "shared", "An answer to a hidden note", 1); status != 422 {
		t.Fatalf("%d %s", status, text)
	}
	var other string
	if e := s.db.QueryRow(`SELECT id FROM records WHERE org='harbor' AND kind='orders' AND customer!='harbor-customer-beacon' LIMIT 1`).Scan(&other); e != nil {
		t.Fatal(e)
	}
	if status, text := read("riley", "orders", other); status != 404 {
		t.Fatalf("%d %s", status, text)
	}
	if status, _ := read("casey", "orders", order.ID); status != 404 {
		t.Fatalf("the supplier got %d", status)
	}
	// The auditor reads and does not write; an administrator does neither; other kinds have no discussion.
	if status, _ := read("ellis", "orders", order.ID); status != 200 {
		t.Fatalf("the auditor got %d", status)
	}
	for _, who := range []string{"ellis", "drew", "casey"} {
		if status, text := post(who, "shared", "No", 0); status != 403 {
			t.Fatalf("%s: %d %s", who, status, text)
		}
	}
	if status, _ := read("morgan", "customers", "harbor-customer-beacon"); status != 404 {
		t.Fatalf("a customer has a discussion: %d", status)
	}
	for _, body := range []string{"", "   ", strings.Repeat("x", maxComment+1)} {
		if status, _ := post("morgan", "shared", body, 0); status != 422 {
			t.Fatalf("%d for a body of %d", status, len(body))
		}
	}
	if status, _ := post("morgan", "public", "x", 0); status != 422 {
		t.Fatal("an unknown visibility was taken")
	}
}

func TestSharedCommentNotifiesOwner(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	told := func(who string) (n int) {
		if e := s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND kind='notifications' AND parent=? AND json_extract(data,'$.owner')=? AND title LIKE '%wrote in%'`, order.ID, who).Scan(&n); e != nil {
			t.Fatal(e)
		}
		return
	}
	say := func(who, visibility, body string) {
		t.Helper()
		if _, e := addComment(s.db, actor(who), "orders", order.ID, newComment{ID: newID("comment"), Visibility: visibility, Body: body}); e != nil {
			t.Fatal(e)
		}
	}
	owner := ownerOf(s.db, order)
	if owner != "morgan" {
		t.Fatalf("the owner is %q", owner)
	}
	say("riley", "shared", "When does it arrive?")
	if told(owner) != 1 {
		t.Fatalf("%d notifications", told(owner))
	}
	say("sam", "internal", "Two pallets are ready")
	say(owner, "shared", "On Monday")
	if told(owner) != 1 {
		t.Fatalf("an internal comment or the owner's own notified: %d", told(owner))
	}
	var rows int
	if e := s.db.QueryRow(`SELECT count(*) FROM klar_audit WHERE entity_id=? AND action IN ('comment-shared','comment-internal') AND summary NOT LIKE '%arrive%'`, order.ID).Scan(&rows); e != nil || rows != 3 {
		t.Fatalf("%d audit rows %v", rows, e)
	}
	// Every open order of the seed has two to six comments.
	var fewest, most int
	if e := s.db.QueryRow(`SELECT min(n),max(n) FROM (SELECT (SELECT count(*) FROM comments c WHERE c.record=r.id) n FROM records r WHERE r.org='harbor' AND r.kind='orders' AND r.status IN (`+openOrderStates+`) AND r.id!=?)`, order.ID).Scan(&fewest, &most); e != nil || fewest < 2 || most > 6 {
		t.Fatalf("%d to %d comments %v", fewest, most, e)
	}
}
