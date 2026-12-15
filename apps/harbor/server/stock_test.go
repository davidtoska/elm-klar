package main

import (
	"sync"
	"testing"
)

func TestHeldStockAndPartialReceipt(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	p := placedPurchase(t, s, order)
	p = command(t, s, "sam", p, "receive", fields("quantity", "20", "damaged", "5", "warehouse", "harbor-warehouse-0", "reason", "Five crushed boxes photographed."))
	if p.Status != "partially received" || num(p.Data, "received") != 20 {
		t.Fatal("partial receipt incorrect")
	}
	command(t, s, "jamie", record(t, s, "harbor-batch-000"), "hold", fields("reason", "Quarantine opening lot"))
	shipment := command(t, s, "sam", record(t, s, order.ID), "shipment", fields("line", str(objects(order.Data, "lines")[0], "id"), "quantity", "10"))
	_, e := s.execute(actor("sam"), shipment.Kind, shipment.ID, Command{ID: newID("test"), Action: "pack", Revision: shipment.Revision, Fields: fields("reason", "Attempt held pick")})
	mustError(t, e, "stockUnavailable")
	var n int
	_ = s.db.QueryRow(`SELECT count(*) FROM movements WHERE record=?`, shipment.ID).Scan(&n)
	if n != 0 {
		t.Fatal("held goods moved")
	}
}

func TestConcurrentReservationsNeverOverallocate(t *testing.T) {
	s, _ := testStore(t)
	_, e := s.db.Exec(`UPDATE movements SET quantity=CASE WHEN id=(SELECT min(id) FROM movements WHERE batch='harbor-batch-000') THEN 5 ELSE 0 END WHERE batch='harbor-batch-000'`)
	if e != nil {
		t.Fatal(e)
	}
	ids := []string{"harbor-order-000", "harbor-order-001"}
	for _, id := range ids {
		r := record(t, s, id)
		r.Status = "confirmed"
		r.Data["lines"] = []Object{{"id": "one", "product": "harbor-product-dock", "site": "site-01", "quantity": 5, "delivered": 0, "price": 200000, "discount": 0}}
		if e = saveRecord(s.db, &r); e != nil {
			t.Fatal(e)
		}
	}
	var wg sync.WaitGroup
	errs := make(chan error, 2)
	for _, id := range ids {
		r := record(t, s, id)
		wg.Add(1)
		go func(r Record) {
			defer wg.Done()
			_, err := s.execute(actor("sam"), r.Kind, r.ID, Command{ID: newID("test"), Action: "reserve", Revision: r.Revision})
			errs <- err
		}(r)
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		if err != nil {
			t.Fatal(err)
		}
	}
	_, reserved, e := stockBalance(s.db, "harbor", "harbor-batch-000")
	if e != nil || reserved != 5 {
		t.Fatalf("reserved %d, %v", reserved, e)
	}
}

func TestTransferSurvivesRestart(t *testing.T) {
	s, path := testStore(t)
	transfer := command(t, s, "sam", record(t, s, "harbor-batch-000"), "transfer", fields("quantity", "5", "warehouse", "harbor-warehouse-1", "reason", "Rebalance regional stock"))
	balance, _, _ := stockBalance(s.db, "harbor", "harbor-batch-000")
	if balance != 75 {
		t.Fatal(balance)
	}
	s.db.Close()
	reopened, e := openStore(path)
	if e != nil {
		t.Fatal(e)
	}
	s.db = reopened.db
	command(t, s, "sam", record(t, s, transfer.ID), "receive", fields("reason", "Five kits physically received"))
	batches, e := recordsWhere(s.db, `org='harbor' AND kind='stock' AND parent=?`, transfer.ID)
	if e != nil || len(batches) != 1 {
		t.Fatal(e)
	}
	balance, _, _ = stockBalance(s.db, "harbor", batches[0].ID)
	if balance != 5 {
		t.Fatal(balance)
	}
}
