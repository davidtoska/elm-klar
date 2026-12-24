package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

// "Start the tour again" (plan section 7): a fresh, pinned copy of the Beacon request, for sales, on
// Beacon Offices only.
func TestTourStartsAgainWithACopy(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	beacon := record(t, s, "harbor-customer-beacon")
	first := record(t, s, "harbor-request-beacon")
	copied := command(t, s, "morgan", beacon, tourAction, nil)
	if copied.Kind != "requests" || copied.ID == first.ID || copied.Status != "received" || copied.Customer != beacon.ID || !truthy(copied.Data, "pinned") {
		t.Fatalf("the copy: %+v", copied)
	}
	for _, key := range []string{"product", "quantity", "price", "discount", "currency"} {
		if encoded(copied.Data[key]) != encoded(first.Data[key]) {
			t.Errorf("%s: %v, the first request has %v", key, copied.Data[key], first.Data[key])
		}
	}
	if due := workday(clock(), 13).Format("2006-01-02"); str(copied.Data, "due") != due {
		t.Errorf("due %v, want %s", copied.Data["due"], due)
	}
	if again := record(t, s, first.ID); again.Revision != first.Revision || again.Status != first.Status {
		t.Error("the first request changed")
	}
	// The copy goes the same way as the first: quoted at 228 000,00.
	if quote := command(t, s, "morgan", copied, "quote", fields("discount", "500")); num(quote.Data, "total") != 22800000 {
		t.Errorf("the quotation of the copy: %v", quote.Data["total"])
	}
	for _, who := range []string{"sam", "riley", "taylor"} {
		if _, e := s.execute(actor(who), "customers", beacon.ID, Command{ID: newID("test"), Action: tourAction, Revision: beacon.Revision}); e == nil {
			t.Errorf("%s started the tour", who)
		}
	}
	var other string
	if e := s.db.QueryRow(`SELECT id FROM records WHERE org='harbor' AND kind='customers' AND status='active' AND id!=? ORDER BY id LIMIT 1`, beacon.ID).Scan(&other); e != nil {
		t.Fatal(e)
	}
	_, e := s.execute(actor("morgan"), "customers", other, Command{ID: newID("test"), Action: tourAction, Revision: record(t, s, other).Revision})
	mustError(t, e, "transition")
	// The page of Beacon Offices offers it, no other customer does.
	morgan := clientFor(t, server.URL, "morgan", "harbor")
	for id, want := range map[string]bool{beacon.ID: true, other: false} {
		text := bodyText(t, httpCall(t, morgan, "GET", server.URL+"/api/v1/scope/harbor/morgan/customers/"+id, nil))
		if strings.Contains(text, `"start-tour"`) != want {
			t.Errorf("%s offers the tour: %v, want %v", id, !want, want)
		}
	}
}

// The customer reads when the order was placed and what has left and arrived.
func TestPortalOrderTellsWhatHappened(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	order := approvedOrder(t, s)
	shipment := command(t, s, "sam", record(t, s, order.ID), "shipment", fields("line", str(objects(order.Data, "lines")[0], "id"), "quantity", "10"))
	shipment = command(t, s, "sam", shipment, "pack", fields("reason", "Ten kits picked and checked."))
	shipment = command(t, s, "sam", shipment, "dispatch", fields("reason", "Loaded onto local simulated carrier."))
	riley := clientFor(t, server.URL, "riley", "harbor")
	events := func() []string {
		var body struct {
			Events []struct{ At, Code, Number string }
		}
		if status := getJSON(t, riley, server.URL+"/api/v1/scope/harbor/riley/portal-order/"+order.ID, &body); status != 200 {
			t.Fatal(status)
		}
		out := []string{}
		for _, e := range body.Events {
			if e.At == "" {
				t.Errorf("%s has no time", e.Code)
			}
			out = append(out, e.Code)
		}
		return out
	}
	if got := strings.Join(events(), " "); got != "dispatched placed" {
		t.Errorf("after the dispatch: %s", got)
	}
	command(t, s, "sam", shipment, "deliver", fields("reason", "Signed by the named location contact."))
	if got := strings.Join(events(), " "); got != "delivered dispatched placed" {
		t.Errorf("after the delivery: %s", got)
	}
}

// What is bought for the shortage of an order is expected at the desk of the warehouse that holds
// the rest of the order, also when the order names no warehouse.
func TestShortagePurchaseReachesTheDesk(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	order := approvedOrder(t, s)
	purchase := command(t, s, "lin", record(t, s, order.ID), "purchase", fields("supplier", "harbor-supplier-north", "quantity", "40", "cost", "140000", "due", workday(clock(), 5).Format("2006-01-02")))
	purchase = command(t, s, "lin", purchase, "submit", nil)
	purchase = command(t, s, "taylor", purchase, "approve", fields("reason", "Forty kits for the order."))
	command(t, s, "lin", purchase, "place", nil)
	var body struct{ Items []struct{ ID string } }
	sam := clientFor(t, server.URL, "sam", "harbor")
	if status := getJSON(t, sam, server.URL+"/api/v1/scope/harbor/sam/receiving", &body); status != 200 {
		t.Fatal(status)
	}
	for _, item := range body.Items {
		if item.ID == purchase.ID {
			return
		}
	}
	t.Error("the purchase is not on the desk of Oslo")
}
