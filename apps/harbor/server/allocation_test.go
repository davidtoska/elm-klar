package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

// Transfers and allocation (H39).

const dock = "harbor-product-dock"

func transferFields(from, to, quantity string) map[string]string {
	return fields("from", from, "warehouse", to, "quantity", quantity, "reason", "Rebalance the warehouses")
}

func TestProductTransferTakesTheOldestBatchFirst(t *testing.T) {
	s, _ := testStore(t)
	// A second, younger batch beside the 80 units of the seed.
	command(t, s, "jamie", record(t, s, "harbor-batch-000"), "adjust", fields("difference", "-70", "reason", "Leaves ten"))
	young := Record{ID: "harbor-young", Org: "harbor", Kind: "stock", Title: "Young batch", Status: "available", Data: Object{"product": dock, "warehouse": "harbor-warehouse-0"}}
	if e := insertRecord(s.db, &young); e != nil {
		t.Fatal(e)
	}
	command(t, s, "jamie", young, "adjust", fields("difference", "20", "reason", "Found twenty"))
	product := record(t, s, dock)
	mustError(t, tryCommand(s, "ingrid", product, "transfer", transferFields("harbor-warehouse-0", "harbor-warehouse-1", "5")), "forbidden") // Bergen only
	for _, who := range []string{"morgan", "lin", "alex", "taylor", "ellis", "drew", "riley", "casey"} {
		if e := tryCommand(s, who, product, "transfer", transferFields("harbor-warehouse-0", "harbor-warehouse-1", "5")); e == nil {
			t.Fatalf("%s may not transfer", who)
		}
	}
	fieldProblem(t, tryCommand(s, "sam", product, "transfer", transferFields("harbor-warehouse-0", "harbor-warehouse-0", "5")), "warehouse")
	fieldProblem(t, tryCommand(s, "sam", product, "transfer", transferFields("harbor-warehouse-0", "harbor-warehouse-1", "31")), "quantity")
	transfer := command(t, s, "sam", product, "transfer", transferFields("harbor-warehouse-0", "harbor-warehouse-1", "25"))
	taken := objects(transfer.Data, "batches")
	if len(taken) != 2 || str(taken[0], "batch") != "harbor-batch-000" || num(taken[0], "quantity") != 10 || num(taken[1], "quantity") != 15 {
		t.Fatalf("batches %v", taken)
	}
	days, ok, e := laneDays(s.db, "harbor", "harbor-warehouse-0", "harbor-warehouse-1")
	if e != nil || !ok || str(transfer.Data, "expected") != workday(clock(), days).Format("2006-01-02") {
		t.Fatalf("expected %v after %d days %v", transfer.Data["expected"], days, e)
	}
	levels := levelRows(t, s)
	if a, b := levels[pair{dock, "harbor-warehouse-0"}], levels[pair{dock, "harbor-warehouse-1"}]; a.OnHand != 5 || b.OnHand != 0 || b.Incoming != 25 {
		t.Fatalf("in transit: %+v %+v", a, b)
	}
	// It counts as supply on its day for an order from the destination, and once only.
	got, e := availabilityOf(s.db, "harbor", "", []demandLine{
		{ID: "a", Product: dock, Warehouse: "harbor-warehouse-1", Due: str(transfer.Data, "expected"), Position: 1, Quantity: 20, Own: true},
		{ID: "b", Product: dock, Warehouse: "harbor-warehouse-1", Due: str(transfer.Data, "expected"), Position: 2, Quantity: 20, Own: true}}, clock())
	if e != nil || len(got["a"].Incoming) != 1 || got["a"].Incoming[0].Purchase != transfer.ID || got["b"].Incoming[0].Quantity != 5 || got["b"].Short != 15 {
		t.Fatalf("availability %+v %v", got, e)
	}
	transfer = command(t, s, "ingrid", transfer, "receive", fields("reason", "Counted at the gate"))
	if l := levelRows(t, s)[pair{dock, "harbor-warehouse-1"}]; l.OnHand != 25 || l.Incoming != 0 || str(transfer.Data, "destinationBatch") == "" {
		t.Fatalf("received %+v %v", l, transfer.Data)
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatal(broken)
	}
}

func TestTransferOptions(t *testing.T) {
	s, _ := testStore(t)
	app := httptest.NewServer(newServer(s, "../public", true))
	defer app.Close()
	for who, want := range map[string]int{"sam": 200, "alex": 403, "ellis": 403, "riley": 403, "casey": 403} {
		var out struct {
			From, To []struct {
				ID   string
				Free int
			}
			Lanes []struct{ From, To, Arrives string }
		}
		status := getJSON(t, clientFor(t, app.URL, who, "harbor"), app.URL+"/api/v1/scope/harbor/"+who+"/products/"+dock+"/transfer-options", &out)
		if status != want {
			t.Fatalf("%s: %d", who, status)
		}
		if who == "sam" && (len(out.From) != 1 || out.From[0].Free != 80 || len(out.To) < 3 || len(out.Lanes) == 0 || out.Lanes[0].Arrives <= todayString()) {
			t.Fatalf("options %+v", out)
		}
	}
}

func TestMoveReservationKeepsBatchInvariants(t *testing.T) {
	s, _ := testStore(t)
	giver := approvedOrder(t, s) // 120 docks, 80 of them reserved
	waiting := draftOrder(t, s, 12)
	waiting = command(t, s, "morgan", waiting, "confirm", nil)
	if reservedFor(t, s, giver.ID) != 80 || reservedFor(t, s, waiting.ID) != 0 {
		t.Fatalf("start: %d and %d", reservedFor(t, s, giver.ID), reservedFor(t, s, waiting.ID))
	}
	move := func(quantity string) map[string]string {
		return fields("product", dock, "order", waiting.ID, "quantity", quantity, "reason", "The smaller order leaves first")
	}
	for _, who := range []string{"morgan", "lin", "sam", "jamie", "priya", "ellis", "drew", "riley"} {
		for _, action := range []string{"move-reservation", "release-reservation"} {
			if e := tryCommand(s, who, record(t, s, giver.ID), action, move("5")); e == nil {
				t.Fatalf("%s may not %s", who, action)
			}
		}
	}
	fieldProblem(t, tryCommand(s, "alex", record(t, s, giver.ID), "move-reservation", move("13")), "quantity") // it waits for 12
	fieldProblem(t, tryCommand(s, "alex", record(t, s, giver.ID), "move-reservation", fields("product", dock, "order", giver.ID, "quantity", "1", "reason", "To itself")), "order")
	before := scalar(t, s, `SELECT count(*) FROM klar_audit`)
	giver = command(t, s, "alex", record(t, s, giver.ID), "move-reservation", move("12"))
	if reservedFor(t, s, giver.ID) != 68 || reservedFor(t, s, waiting.ID) != 12 {
		t.Fatalf("moved: %d and %d", reservedFor(t, s, giver.ID), reservedFor(t, s, waiting.ID))
	}
	taker := record(t, s, waiting.ID)
	if num(giver.Data, "unallocated") != 52 || num(taker.Data, "unallocated") != 0 || str(giver.Data, "exception") != "shortage" {
		t.Fatalf("flags: %v %v, %v", giver.Data["unallocated"], giver.Data["exception"], taker.Data["unallocated"])
	}
	if scalar(t, s, `SELECT count(*) FROM klar_audit`)-before != 2 {
		t.Fatal("one audit row on each order")
	}
	for _, id := range []string{giver.ID, taker.ID} {
		entries, e := auditEntries(s.db, "harbor", id, 1)
		if e != nil || entries[0].Action != "move-reservation" || !strings.Contains(entries[0].Summary, "12 × Dock Pro kit") || !strings.Contains(string(entries[0].Detail), "reserved") {
			t.Fatalf("audit of %s: %+v %v", id, entries, e)
		}
	}
	// The free stock goes to the earliest promise first, and the view says so.
	giver = command(t, s, "taylor", giver, "release-reservation", fields("product", dock, "quantity", "8", "reason", "Keep eight back"))
	claims, free, e := productClaims(s.db, "harbor", dock)
	if e != nil || free != 8 || len(claims) < 2 {
		t.Fatalf("%d free, %+v %v", free, claims, e)
	}
	var next int64
	for i, c := range claims {
		if i > 0 && (claims[i-1].Due > c.Due || claims[i-1].Due == c.Due && claims[i-1].Ordered > c.Ordered) {
			t.Fatalf("order of the claims: %+v", claims)
		}
		next += c.Next
	}
	if next != 8 {
		t.Fatalf("%d of the free units are promised on", next)
	}
	// What a planned delivery counts on stays.
	command(t, s, "alex", record(t, s, giver.ID), "release", nil)
	for _, c := range func() []claim { l, _, _ := productClaims(s.db, "harbor", dock); return l }() {
		if c.ID == giver.ID && c.Movable != 0 {
			t.Fatalf("a released order still gives %d of %d", c.Movable, c.Reserved)
		}
	}
	mustError(t, tryCommand(s, "alex", record(t, s, giver.ID), "release-reservation", fields("product", dock, "quantity", "1", "reason", "Too late")), "nothingToMove")
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatal(broken)
	}
}
