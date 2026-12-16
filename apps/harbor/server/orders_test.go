package main

import (
	"fmt"
	"testing"
	"time"
)

func ownLines(n int, quantity int64, due string) []demandLine {
	out := make([]demandLine, n)
	for i := range out {
		out[i] = demandLine{ID: fmt.Sprintf("line-%d", i+1), Product: "dock", Warehouse: "oslo", Due: due, Position: i + 1, Quantity: quantity, Own: true}
	}
	return out
}

func TestAvailabilityIsCumulativeAcrossLinesAndOrders(t *testing.T) {
	free := map[pairKey]int64{{"dock", "oslo"}: 80}
	got := allocate(ownLines(12, 10, "2026-12-20"), free, nil, func(string) string { return "2027-01-12" })
	var inStock, short int
	for i := 1; i <= 12; i++ {
		a := got[fmt.Sprintf("line-%d", i)]
		if a.Short == 0 {
			inStock++
			if i > 8 {
				t.Fatalf("line %d must be short", i)
			}
		} else {
			short++
			if a.Short != 10 || a.Earliest != "2027-01-12" {
				t.Fatalf("line %d: %+v", i, a)
			}
		}
	}
	if inStock != 8 || short != 4 {
		t.Fatalf("12 lines x 10 with 80 free: %d in stock, %d short", inStock, short)
	}
	// Another order due earlier takes its share first; one due later does not.
	lines := append(ownLines(2, 10, "2026-12-20"),
		demandLine{ID: "other/early", Product: "dock", Warehouse: "oslo", Due: "2026-12-18", Quantity: 15},
		demandLine{ID: "other/late", Product: "dock", Warehouse: "oslo", Due: "2026-12-30", Quantity: 50})
	got = allocate(lines, map[pairKey]int64{{"dock", "oslo"}: 20}, nil, nil)
	if got["line-1"].InStock != 5 || got["line-1"].Short != 5 || got["line-2"].Short != 10 {
		t.Fatalf("earlier promise must win: %+v %+v", got["line-1"], got["line-2"])
	}
	// An incoming purchase line is promised once.
	events := []supplyEvent{{Product: "dock", Warehouse: "oslo", Date: "2026-12-15", Purchase: "po-1", Quantity: 15}}
	got = allocate(ownLines(2, 10, "2026-12-20"), map[pairKey]int64{}, events, nil)
	if got["line-1"].Incoming[0].Quantity != 10 || got["line-2"].Incoming[0].Quantity != 5 || got["line-2"].Short != 5 {
		t.Fatalf("incoming promised twice: %+v %+v", got["line-1"], got["line-2"])
	}
	if len(got) != 2 {
		t.Fatalf("only the document's own lines are answered: %d", len(got))
	}
}

func TestAvailabilityIncomingTransferShort(t *testing.T) {
	events := []supplyEvent{
		{Product: "dock", Warehouse: "oslo", Date: "2026-12-10", Purchase: "po-1", Quantity: 4},
		{Product: "dock", Warehouse: "oslo", Date: "2027-01-05", Purchase: "po-2", Quantity: 20},
		{Product: "dock", Warehouse: "bergen", Date: "2026-12-01", Purchase: "po-3", Quantity: 99},
	}
	got := allocate(ownLines(1, 10, "2026-12-20"), map[pairKey]int64{{"dock", "oslo"}: 3}, events, nil)["line-1"]
	if got.InStock != 3 || len(got.Incoming) != 1 || got.Incoming[0].Quantity != 4 || got.Incoming[0].Purchase != "po-1" || got.Short != 3 || got.Earliest != "2027-01-05" {
		t.Fatalf("in stock, incoming, short, earliest: %+v", got)
	}
	// Reserved stock of the document's own order is not asked for again.
	reserved := ownLines(1, 10, "2026-12-20")
	reserved[0].Reserved = 10
	if a := allocate(reserved, map[pairKey]int64{}, nil, nil)["line-1"]; a.InStock != 10 || a.Short != 0 {
		t.Fatalf("reserved: %+v", a)
	}
	// Transfer advice from the database part: free stock in another warehouse within the lane's days.
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	var warehouse, other string
	if e := s.db.QueryRow(`SELECT warehouse FROM records WHERE id=?`, order.ID).Scan(&warehouse); e != nil {
		t.Fatal(e)
	}
	other = "harbor-warehouse-test"
	if _, e := s.db.Exec(`INSERT OR REPLACE INTO lanes(org,from_warehouse,to_warehouse,transit_days) VALUES('harbor',?,?,1)`, other, warehouse); e != nil {
		t.Fatal(e)
	}
	product := str(objects(order.Data, "lines")[0], "product")
	if _, e := s.db.Exec(`INSERT INTO stock_levels(org,product,warehouse,on_hand) VALUES('harbor',?,?,500) ON CONFLICT(org,product,warehouse) DO UPDATE SET on_hand=500,held=0,reserved=0`, product, other); e != nil {
		t.Fatal(e)
	}
	view, e := orderView(s.db, "harbor", record(t, s, order.ID), time.Date(2026, 11, 2, 9, 0, 0, 0, time.UTC))
	if e != nil {
		t.Fatal(e)
	}
	var advised bool
	for _, l := range view["lines"].([]orderLineView) {
		if l.Availability.Short > 0 && l.Availability.Transfer != "" {
			advised = true
		}
	}
	if !advised {
		t.Fatal("a short line must name the warehouse that can transfer")
	}
}

func TestOrderViewChainAndReservations(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	view, e := orderView(s.db, "harbor", record(t, s, order.ID), time.Date(2026, 11, 2, 9, 0, 0, 0, time.UTC))
	if e != nil {
		t.Fatal(e)
	}
	lines := view["lines"].([]orderLineView)
	if len(lines) != 12 || view["reserved"].(int64) != 80 || view["short"].(int64) != 40 {
		t.Fatalf("Beacon order: %d lines, %v reserved, %v short", len(lines), view["reserved"], view["short"])
	}
	if view["net"].(int64) != 22800000 || view["gross"].(int64) != 28500000 {
		t.Fatalf("money: net %v gross %v", view["net"], view["gross"])
	}
	if view["fulfilment"] != "confirmed" || view["financial"] != "not invoiced" || view["exception"] == "" {
		t.Fatalf("three states: %v %v %v", view["fulfilment"], view["financial"], view["exception"])
	}
	chain := view["chain"].(Object)
	if chain["quotation"] != 1 || chain["purchases"] != 0 {
		t.Fatalf("chain before purchasing: %v", chain)
	}
	placedPurchase(t, s, order)
	view, e = orderView(s.db, "harbor", record(t, s, order.ID), time.Date(2026, 11, 2, 9, 0, 0, 0, time.UTC))
	if e != nil {
		t.Fatal(e)
	}
	if view["chain"].(Object)["purchases"] != 1 {
		t.Fatalf("chain after purchasing: %v", view["chain"])
	}
}
