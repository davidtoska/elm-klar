package main

import (
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"
)

// sentQuote is the Beacon quotation after review: prepared, approved by Noor and sent by Morgan.
func sentQuote(t *testing.T, s *Store) Record {
	t.Helper()
	q := draftQuote(t, s)
	q = command(t, s, "morgan", q, "submit", nil)
	q = command(t, s, "noor", q, "approve", fields("reason", "Reviewed all twelve sites and exact price."))
	return command(t, s, "morgan", q, "send", nil)
}

var portalForbidden = []string{"cost", "margin", "supplier", "notes", "approval", "internalnotes"}

// walkKeys fails the test for a forbidden key anywhere in a decoded answer.
func walkKeys(t *testing.T, path string, v any) {
	t.Helper()
	switch v := v.(type) {
	case map[string]any:
		for k, inner := range v {
			if contains(portalForbidden, strings.ToLower(k)) {
				t.Errorf("%s carries the key %q", path, k)
			}
			walkKeys(t, path+"."+k, inner)
		}
	case []any:
		for _, inner := range v {
			walkKeys(t, path+"[]", inner)
		}
	}
}

func TestPortalNeverReturnsCostMarginSupplier(t *testing.T) {
	s, _ := testStore(t)
	q := sentQuote(t, s)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	riley := clientFor(t, server.URL, "riley", "harbor")
	base := server.URL + "/api/v1/scope/harbor/riley/"
	get := func(path string) map[string]any {
		t.Helper()
		response := httpCall(t, riley, "GET", base+path, nil)
		body := bodyText(t, response)
		if response.StatusCode != 200 {
			t.Fatalf("%s: %d %s", path, response.StatusCode, body)
		}
		var out map[string]any
		if e := json.Unmarshal([]byte(body), &out); e != nil {
			t.Fatal(e)
		}
		walkKeys(t, path, out)
		return out
	}
	home := get("portal")
	if cards, _ := home["cards"].([]any); len(cards) == 0 {
		t.Fatal("the portal home lists the sent offer")
	}
	offer := get("portal-offer/" + q.ID)
	if lines, _ := offer["lines"].([]any); len(lines) != 12 || offer["net"].(float64) != 22800000 {
		t.Fatalf("the offer shows its twelve lines and 228 000,00 net: %v", offer["net"])
	}
	order := command(t, s, "riley", q, "accept", fields("reason", "Accepted for all twelve locations."))
	if order.Kind != "orders" {
		t.Fatalf("accept creates an order, got %s", order.Kind)
	}
	view := get("portal-order/" + order.ID)
	if sites, _ := view["sites"].([]any); len(sites) != 12 {
		t.Fatalf("the order shows twelve sites, got %d", len(sites))
	}
	get("portal")
	// Staff have no portal, and a customer cannot open a staff record through it.
	morgan := clientFor(t, server.URL, "morgan", "harbor")
	if response := httpCall(t, morgan, "GET", server.URL+"/api/v1/scope/harbor/morgan/portal", nil); response.StatusCode != 403 {
		t.Fatalf("staff portal: %d", response.StatusCode)
	}
	if response := httpCall(t, riley, "GET", base+"portal-offer/"+order.ID, nil); response.StatusCode != 404 {
		t.Fatalf("an order is no offer: %d", response.StatusCode)
	}
}

func TestPortalAcceptExactRevision(t *testing.T) {
	s, _ := testStore(t)
	q := sentQuote(t, s)
	// A stale revision is refused and creates nothing.
	_, e := s.execute(actor("riley"), "quotations", q.ID, Command{ID: newID("test"), Action: "accept", Revision: q.Revision - 1, Fields: fields("reason", "Accept")})
	mustError(t, e, "conflict")
	var orders int
	count := func() int {
		if e := s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND parent=?`, q.ID).Scan(&orders); e != nil {
			t.Fatal(e)
		}
		return orders
	}
	if count() != 0 {
		t.Fatal("a refused accept made an order")
	}
	order := command(t, s, "riley", q, "accept", fields("reason", "Accepted for all twelve locations."))
	if count() != 1 || num(order.Data, "quotationRevision") != int64(q.Revision+1) && num(order.Data, "quotationRevision") != int64(q.Revision) {
		t.Fatalf("one order from the exact revision: %d %v", orders, order.Data["quotationRevision"])
	}
	// A superseded revision cannot be accepted: Morgan made a new one.
	s2, _ := testStore(t)
	old := sentQuote(t, s2)
	command(t, s2, "morgan", old, "new-revision", nil)
	_, e = s2.execute(actor("riley"), "quotations", old.ID, Command{ID: newID("test"), Action: "accept", Revision: old.Revision, Fields: fields("reason", "Accept")})
	if e == nil {
		t.Fatal("a superseded revision was accepted")
	}
}

func TestPortalAskForChangeReturnsToDraft(t *testing.T) {
	s, _ := testStore(t)
	q := sentQuote(t, s)
	_, e := s.execute(actor("riley"), "quotations", q.ID, Command{ID: newID("test"), Action: "ask-change", Revision: q.Revision, Fields: fields("message", "  ")})
	mustError(t, e, "validation")
	asked := command(t, s, "riley", q, "ask-change", fields("message", "Please split the delivery of location 12 into two dates."))
	if asked.Status != "draft" || asked.ID != q.ID {
		t.Fatalf("ask-change returns the offer to draft: %s", asked.Status)
	}
	// Morgan reads the text on the quotation; the customer no longer sees a draft.
	view, e := quotationView(s.db, "harbor", asked, clock())
	if e != nil {
		t.Fatal(e)
	}
	request, _ := view["changeRequest"].(Object)
	if !strings.Contains(str(request, "text"), "split the delivery") || str(request, "byName") == "" {
		t.Fatalf("the preparer reads the request: %v", view["changeRequest"])
	}
	if _, e = authorized(s.db, actor("riley"), asked.ID); e == nil {
		t.Fatal("the customer still reads the draft")
	}
	var orders int
	if e := s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND parent=?`, q.ID).Scan(&orders); e != nil || orders != 0 {
		t.Fatalf("nothing was accepted: %d %v", orders, e)
	}
	// Sending again clears the request: the loop is closed.
	asked = command(t, s, "morgan", asked, "submit", nil)
	asked = command(t, s, "noor", asked, "approve", fields("reason", "Reviewed the changed delivery."))
	asked = command(t, s, "morgan", asked, "send", nil)
	if _, ok := asked.Data["changeRequest"]; ok {
		t.Fatal("the request stays on the re-sent offer")
	}
}
