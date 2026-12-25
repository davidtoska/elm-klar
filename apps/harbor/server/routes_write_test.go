package main

import (
	"net/http"
	"strings"
	"testing"
)

// The writes no other test sends over HTTP with success: the routes of the group commands, the
// drafts and the sign-outs. The rules behind them have their own tests.
func TestWriteRoutesOverHTTP(t *testing.T) {
	s, _ := testStore(t)
	server := serve(newServer(s, "../public", true))
	defer server.Close()
	send := func(who, path string, body Object, holds string) {
		t.Helper()
		answer := httpCall(t, clientFor(t, server.URL, who, "harbor"), "POST", server.URL+"/api/v1/scope/harbor/"+who+"/"+path, body)
		if text := bodyText(t, answer); answer.StatusCode != 200 || !strings.Contains(text, holds) {
			t.Errorf("POST %s as %s: %d %.300s, want 200 with %s", path, who, answer.StatusCode, text, holds)
		}
	}

	send("morgan", "drafts", Object{"record": "harbor-customer-beacon", "action": "edit-site", "revision": 1, "fields": fields("contact", "Ada")}, `"saved":true`)
	answer := httpCall(t, clientFor(t, server.URL, "morgan", "harbor"), "GET", server.URL+"/api/v1/scope/harbor/morgan/drafts?record=harbor-customer-beacon&action=edit-site", nil)
	if text := bodyText(t, answer); !strings.Contains(text, `"contact":"Ada"`) {
		t.Errorf("the draft is not kept: %d %s", answer.StatusCode, text)
	}

	chosen := lowPairs(t, s)
	send("lin", "replenishment/commands", Object{"id": "replenish-over-http", "action": "create-purchases", "fields": fields("lines", suggestionLines(chosen[:1]))}, `"records":[`)

	purchases, e := recordsWhere(s.db, `org='harbor' AND kind='purchases' AND status='awaiting approval' ORDER BY id`)
	if e != nil || len(purchases) == 0 {
		t.Fatal("no purchase in review", e)
	}
	send("taylor", "purchases/bulk/approve", Object{"id": "approve-over-http", "ids": []string{purchases[0].ID}, "revisions": Object{purchases[0].ID: purchases[0].Revision}, "fields": fields("reason", "Approved together.")}, `"done":1`)
	if after := record(t, s, purchases[0].ID); after.Revision == purchases[0].Revision {
		t.Error("the approval is not kept")
	}

	_, planned := releasedOrder(t, s)
	send("sam", "deliveries/"+str(planned[0].Data, "delivery")+"/commands", Object{"id": "pick-over-http", "action": "start-pick", "fields": fields()}, `"records":[`)
	if after := record(t, s, planned[0].ID); after.Status != "picking" {
		t.Errorf("the shipment is %s", after.Status)
	}

	// Both ways to sign out end the session, Harbor's and klar-go's own.
	for _, path := range []string{"/api/v1/session", "/api/session"} {
		client := clientFor(t, server.URL, "morgan", "harbor")
		for _, step := range []struct {
			method string
			want   int
		}{{"GET", 200}, {"DELETE", 200}, {"GET", 401}} {
			answer := httpCall(t, client, step.method, server.URL+path, nil)
			if text := bodyText(t, answer); answer.StatusCode != step.want && !(step.method == "DELETE" && answer.StatusCode == http.StatusNoContent) {
				t.Errorf("%s %s: %d %.200s, want %d", step.method, path, answer.StatusCode, text, step.want)
			}
		}
	}
}
