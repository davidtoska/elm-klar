package main

import (
	"testing"
)

func TestDuplicateInvoiceAndReceiptMismatch(t *testing.T) {
	s, _ := testStore(t)
	p := placedPurchase(t, s, approvedOrder(t, s))
	create := func(ref string) Record {
		out, e := s.execute(actor("priya"), "invoices", "", Command{ID: newID("test"), Action: "create", Fields: fields("purchase", p.ID, "reference", ref, "quantity", "40", "price", "140000", "currency", "NOK")})
		if e != nil {
			t.Fatal(e)
		}
		return record(t, s, out.Record)
	}
	invoice := create("NORTH-1042")
	_, e := s.execute(actor("priya"), invoice.Kind, invoice.ID, Command{ID: newID("test"), Action: "match", Revision: invoice.Revision, Fields: fields("reason", "Attempt without receipt")})
	mustError(t, e, "validation")
	duplicate := create("NORTH-1042")
	if duplicate.Status != "disputed" {
		t.Fatal("duplicate not identified")
	}
	_, e = s.execute(actor("priya"), duplicate.Kind, duplicate.ID, Command{ID: newID("test"), Action: "match", Revision: duplicate.Revision, Fields: fields("reason", "Attempt duplicate")})
	mustError(t, e, "duplicateInvoice")
}

func TestCSVFormulaPolicyAndRounding(t *testing.T) {
	if safeCSV(" =HYPERLINK(\"bad\")")[0] != '\'' {
		t.Fatal("formula exported unescaped")
	}
	if lineTotal([]Object{{"quantity": 1, "price": 1, "discount": 5000}}) != 1 {
		t.Fatal("half away from zero rounding failed")
	}
}

func TestSupplierOffersCustomerChangesAndPartialHold(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	held := command(t, s, "jamie", record(t, s, "harbor-batch-000"), "split-hold", fields("quantity", "5", "reason", "Five units failed inspection"))
	onHand, reserved, e := stockBalance(s.db, "harbor", held.ID)
	if e != nil || onHand != 5 || reserved != 5 {
		t.Fatalf("held quantities %d %d %v", onHand, reserved, e)
	}
	command(t, s, "lin", order, "rfq", fields("quantity", "40", "suppliers", "harbor-supplier-north,harbor-supplier-east,harbor-supplier-west", "due", deadline(0)))
	rfqs, e := recordsWhere(s.db, `org='harbor' AND kind='rfqs' AND parent=? ORDER BY supplier`, order.ID)
	if e != nil || len(rfqs) != 3 {
		t.Fatal("RFQ scope", e)
	}
	var late Record
	for _, rfq := range rfqs {
		due := deadline(-2)
		if rfq.Supplier == "harbor-supplier-west" {
			due = deadline(2)
		}
		offer := command(t, s, "lin", rfq, "offer", fields("price", "130000", "shipping", "10000", "currency", "NOK", "minimum", "5", "quantity", "40", "due", due, "reason", "Original signed synthetic supplier offer"))
		if rfq.Supplier == "harbor-supplier-west" {
			late = offer
		}
	}
	_, e = s.execute(actor("lin"), order.Kind, order.ID, Command{ID: newID("test"), Action: "choose-offer", Revision: order.Revision, Fields: fields("offer", late.ID, "quantity", "5", "reason", "Lowest cost")})
	mustError(t, e, "validation")
	change := command(t, s, "morgan", order, "change", fields("line", str(objects(order.Data, "lines")[11], "id"), "quantity", "5", "due", deadline(2), "reason", "Only location twelve accepts later goods"))
	change = command(t, s, "noor", change, "commercial-review", fields("reason", "Original price unchanged"))
	change = command(t, s, "alex", change, "planning-review", fields("reason", "Rescheduled installation within allowed access window"))
	command(t, s, "riley", change, "accept", fields("reason", "Five units may arrive at location twelve on November eight"))
	purchase := command(t, s, "lin", record(t, s, order.ID), "choose-offer", fields("offer", late.ID, "quantity", "5", "reason", "Customer-approved late site allocation"))
	if num(purchase.Data, "total") != 660000 {
		t.Fatal("shipping excluded from supplier comparison")
	}
}

func TestJ02DisruptionQuantitiesDatesAndHeldGoods(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	purchase := placedPurchase(t, s, order)
	purchase = command(t, s, "lin", purchase, "delay", fields("due", nextDay(promisedDay(purchase)), "reason", "North cannot meet the original date"))
	command(t, s, "lin", purchase, "cancel-remainder", fields("reason", "Replace the unreceived forty units"))
	held := command(t, s, "jamie", record(t, s, "harbor-batch-000"), "split-hold", fields("quantity", "5", "reason", "Five original units failed inspection"))
	// Checkpoint adds the specified five-unit eligible transfer supply.
	backup := Record{ID: "harbor-j02-backup", Org: "harbor", Kind: "stock", Title: "J02 transfer checkpoint", Status: "available", CreatedBy: "fixture-j02", Data: Object{"product": "harbor-product-dock", "warehouse": "harbor-warehouse-1"}}
	if e := insertRecord(s.db, &backup); e != nil {
		t.Fatal(e)
	}
	if _, e := s.db.Exec(`INSERT INTO movements(org,batch,record,kind,quantity,reason,at) VALUES('harbor',?,?,'adjustment',5,'J02 checkpoint','2026-10-26T08:00:00Z')`, backup.ID, backup.ID); e != nil {
		t.Fatal(e)
	}
	// Ingrid works in the source warehouse (Bergen), Sam at the destination (Oslo): the warehouse scope of H16.
	transfer := command(t, s, "ingrid", backup, "transfer", fields("quantity", "5", "warehouse", "harbor-warehouse-0", "reason", "Transfer five eligible units before deadline"))
	command(t, s, "sam", transfer, "receive", fields("reason", "Five units received at Oslo"))
	order = command(t, s, "sam", record(t, s, order.ID), "reserve", nil)
	for _, index := range []int{10, 11} {
		quantity := "10"
		if index == 11 {
			quantity = "5"
		}
		change := command(t, s, "morgan", record(t, s, order.ID), "change", fields("line", str(objects(order.Data, "lines")[index], "id"), "quantity", quantity, "due", deadline(2), "reason", "Only this location permits the specified late quantity"))
		change = command(t, s, "noor", change, "commercial-review", fields("reason", "Accepted customer price unchanged"))
		change = command(t, s, "alex", change, "planning-review", fields("reason", "Installation can follow the revised delivery"))
		command(t, s, "riley", change, "accept", fields("reason", "Accept this site's exact late quantity"))
	}
	order = record(t, s, order.ID)
	command(t, s, "lin", order, "rfq", fields("quantity", "40", "suppliers", "harbor-supplier-east,harbor-supplier-west", "due", deadline(0)))
	rfqs, e := recordsWhere(s.db, `org='harbor' AND kind='rfqs' AND parent=? ORDER BY supplier`, order.ID)
	if e != nil {
		t.Fatal(e)
	}
	for _, rfq := range rfqs {
		quantity, due := "25", deadline(-1)
		if rfq.Supplier == "harbor-supplier-west" {
			quantity, due = "15", deadline(2)
		}
		offer := command(t, s, "lin", rfq, "offer", fields("quantity", quantity, "price", "145000", "currency", "NOK", "shipping", "0", "minimum", "1", "due", due, "reason", "Supplier's original offer"))
		p := command(t, s, "lin", record(t, s, order.ID), "choose-offer", fields("offer", offer.ID, "quantity", quantity, "reason", "Reviewed site constraints and supplier price"))
		p = command(t, s, "lin", p, "submit", nil)
		p = command(t, s, "taylor", p, "approve", fields("reason", "Approved replacement cost"))
		p = command(t, s, "lin", p, "place", nil)
		command(t, s, "sam", p, "receive", fields("quantity", quantity, "damaged", "0", "warehouse", "harbor-warehouse-0", "reason", "Received replacement goods"))
	}
	order = command(t, s, "sam", record(t, s, order.ID), "reserve", nil)
	if num(order.Data, "unallocated") != 0 {
		t.Fatal("replacement supply incomplete")
	}
	for _, line := range objects(order.Data, "lines") {
		for _, part := range []struct {
			quantity int64
			due      string
		}{{num(line, "quantity") - num(line, "lateQuantity"), str(order.Data, "due")}, {num(line, "lateQuantity"), str(line, "revisedDue")}} {
			if part.quantity == 0 {
				continue
			}
			shipment := command(t, s, "sam", record(t, s, order.ID), "shipment", fields("line", str(line, "id"), "quantity", describeInt(part.quantity), "due", part.due))
			shipment = command(t, s, "sam", shipment, "pack", fields("reason", "Eligible batches checked"))
			shipment = command(t, s, "sam", shipment, "dispatch", fields("reason", "Dispatched to approved site"))
			command(t, s, "sam", shipment, "deliver", fields("reason", "Customer accepted at the agreed site"))
		}
	}
	var early, late int64
	_ = s.db.QueryRow(`SELECT sum(CASE WHEN json_extract(data,'$.due')=? THEN json_extract(data,'$.quantity') ELSE 0 END),sum(CASE WHEN json_extract(data,'$.due')=? THEN json_extract(data,'$.quantity') ELSE 0 END) FROM records WHERE org='harbor' AND kind='shipments' AND parent=?`, deadline(0), deadline(2), order.ID).Scan(&early, &late)
	if early != 105 || late != 15 {
		t.Fatalf("promises: %d on time, %d late", early, late)
	}
	onHand, _, _ := stockBalance(s.db, "harbor", held.ID)
	if onHand != 5 {
		t.Fatal("held goods shipped")
	}
	if deliveredQuantity(record(t, s, order.ID)) != 120 {
		t.Fatal("not all goods delivered")
	}
}
