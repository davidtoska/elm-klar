package main

import (
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"
)

// Returns, credit notes and incidents (H31).

// deliveredOrder is a delivered order without a return, one line of it with at least min units, and
// the invoice that is issued here.
func deliveredOrder(t *testing.T, s *Store, min int64) (order Record, line Object, invoice Record) {
	t.Helper()
	orders, e := recordsWhere(s.db, `org='harbor' AND kind='orders' AND status='fulfilled' ORDER BY id`)
	if e != nil {
		t.Fatal(e)
	}
	for _, r := range orders {
		returned, e := returnedByLine(s.db, r)
		if e != nil {
			t.Fatal(e)
		}
		in, e := customerInvoiceOf(s.db, "harbor", r.ID)
		if e != nil || len(returned) > 0 || in.ID != "" {
			continue
		}
		for _, l := range objects(r.Data, "lines") {
			if num(l, "delivered") >= min && num(l, "price") > 0 {
				in = command(t, s, "priya", r, "invoice", nil)
				return record(t, s, r.ID), l, in
			}
		}
	}
	t.Fatalf("no delivered order still to be invoiced with a line of %d", min)
	return
}

// deliveredToBeacon is Beacon's order with its first line delivered.
func deliveredToBeacon(t *testing.T, s *Store) (Record, Object) {
	t.Helper()
	order := command(t, s, "sam", approvedOrder(t, s), "reserve", nil)
	line := objects(order.Data, "lines")[0]
	shipment := command(t, s, "alex", order, "shipment", fields("line", str(line, "id"), "quantity", "10", "due", str(order.Data, "due")))
	because := fields("reason", "Counted and signed for.")
	command(t, s, "sam", command(t, s, "sam", command(t, s, "sam", shipment, "pack", because), "dispatch", because), "deliver", because)
	return record(t, s, order.ID), line
}

// The form "New return" lists the orders goods can come back from; the parameter is for orders only.
func TestLookupOfDeliveredOrders(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	order, _ := deliveredToBeacon(t, s)
	riley := clientFor(t, server.URL, "riley", "harbor")
	at := server.URL + "/api/v1/scope/harbor/riley/lookup/"
	response := httpCall(t, riley, "GET", at+"orders?delivered=true", nil)
	if text := bodyText(t, response); response.StatusCode != 200 || !strings.Contains(text, order.ID) {
		t.Fatalf("Riley's delivered orders: %d %s", response.StatusCode, text)
	}
	response = httpCall(t, riley, "GET", at+"customers?delivered=true", nil)
	response.Body.Close()
	if response.StatusCode != 422 {
		t.Fatalf("delivered on customers answered %d", response.StatusCode)
	}
}

func newReturn(t *testing.T, s *Store, who string, order Record, lines ...returnInput) Record {
	t.Helper()
	out, e := s.execute(actor(who), "returns", "", Command{ID: newID("test"), Action: "create", Fields: fields("order", order.ID, "lines", encoded(lines), "notes", "The cartons were wet.")})
	if e != nil {
		t.Fatal(e)
	}
	return record(t, s, out.Record)
}

func receivedReturn(t *testing.T, s *Store, order Record, line Object, q int64) Record {
	t.Helper()
	r := newReturn(t, s, "jamie", order, returnInput{str(line, "id"), q, "damaged"})
	r = command(t, s, "jamie", r, "authorize", fields("reason", "Photos show the damage."))
	return command(t, s, "sam", r, "receive", fields("warehouse", "harbor-warehouse-0", "reason", "Counted at the dock."))
}

func decided(restock, scrap, replace, credit int64) map[string]string {
	return fields("lines", encoded([]dispositionInput{{"1", restock, scrap, replace, credit}}), "reason", "Opened and tested.")
}

func fieldOf(t *testing.T, e error, field string) {
	t.Helper()
	mustError(t, e, "validation")
	if p := e.(*Problem); p.Fields[field] == "" {
		t.Fatalf("the problem is on %v, want %s", p.Fields, field)
	}
}

func TestReturnDispositionsPostMovements(t *testing.T) {
	s, _ := testStore(t)
	order, line, _ := deliveredOrder(t, s, 3)
	product := str(line, "product")
	level := func() (onHand, held int64) {
		_ = s.db.QueryRow(`SELECT on_hand,held FROM stock_levels WHERE org='harbor' AND product=? AND warehouse='harbor-warehouse-0'`, product).Scan(&onHand, &held)
		return
	}
	onHand, held := level()
	r := receivedReturn(t, s, order, line, 3)
	if a, b := level(); a != onHand+3 || b != held+3 {
		t.Fatalf("received goods must lie in quarantine: on hand %d to %d, held %d to %d", onHand, a, held, b)
	}
	fieldOf(t, tryCommand(s, "jamie", r, "set-dispositions", decided(1, 1, 0, 3)), "lines.0.restock")
	fieldOf(t, tryCommand(s, "jamie", r, "set-dispositions", decided(2, 1, 2, 2)), "lines.0.replace")
	mustError(t, tryCommand(s, "sam", r, "set-dispositions", decided(2, 1, 1, 2)), "forbidden")
	mustError(t, tryCommand(s, "priya", r, "set-dispositions", decided(2, 1, 1, 2)), "forbidden")
	total := num(order.Data, "total")
	r = command(t, s, "jamie", r, "set-dispositions", decided(2, 1, 1, 2))
	if r.Status != "inspected" {
		t.Fatal(r.Status)
	}
	if a, b := level(); a != onHand+2 || b != held {
		t.Fatalf("two are for sale and one is scrapped: on hand %d to %d, held %d to %d", onHand, a, held, b)
	}
	var sum, rows int64
	if e := s.db.QueryRow(`SELECT sum(quantity),count(*) FROM movements WHERE record=?`, r.ID).Scan(&sum, &rows); e != nil || sum != 2 || rows != 2 {
		t.Fatalf("movements of the return: %d in %d rows, %v", sum, rows, e)
	}
	// The replacement is a line without a price on the order, which is open again.
	order = record(t, s, order.ID)
	lines := objects(order.Data, "lines")
	last := lines[len(lines)-1]
	if order.Status != "fulfilling" || num(order.Data, "total") != total || str(last, "replacementFor") != r.ID || num(last, "quantity") != 1 || lineTotal([]Object{last}) != 0 {
		t.Fatalf("replacement: %s %v", order.Status, last)
	}
	command(t, s, "sam", order, "reserve", nil)
	command(t, s, "alex", record(t, s, order.ID), "shipment", fields("line", str(last, "id"), "quantity", "1", "due", str(last, "revisedDue")))
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatal(broken)
	}
}

// A return cannot send back more than was delivered, over all returns of the order; everything
// replaced leaves nothing to credit; a refused one gives the units back.
func TestReturnCountsAcrossReturns(t *testing.T) {
	s, _ := testStore(t)
	order, line, _ := deliveredOrder(t, s, 2)
	delivered := num(line, "delivered")
	first := newReturn(t, s, "jamie", order, returnInput{str(line, "id"), delivered, "defect"})
	_, e := s.execute(actor("jamie"), "returns", "", Command{ID: newID("test"), Action: "create", Fields: fields("order", order.ID, "lines", encoded([]returnInput{{str(line, "id"), 1, "damaged"}, {"nothing", 1, "damaged"}}))})
	fieldOf(t, e, "lines.0.quantity")
	fieldOf(t, e, "lines.1.line")
	mustError(t, tryCommand(s, "morgan", first, "reject", fields("reason", "x")), "forbidden")
	command(t, s, "jamie", first, "reject", fields("reason", "Outside the return period."))
	second := receivedReturn(t, s, order, line, 2)
	second = command(t, s, "jamie", second, "set-dispositions", decided(0, 2, 2, 0))
	if second.Status != "resolved" {
		t.Fatal("nothing to credit must end the return:", second.Status)
	}
	if b := record(t, s, str(objects(second.Data, "lines")[0], "batch")); b.Status != "exhausted" {
		t.Fatal("an empty batch is", b.Status)
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatal(broken)
	}
}

// Returns received in the seed have no batch: only what is kept enters the stock.
func TestSeededReturnCanBeInspected(t *testing.T) {
	s, _ := testStore(t)
	found, e := recordsWhere(s.db, `org='harbor' AND kind='returns' AND status='received' ORDER BY id`)
	if e != nil || len(found) == 0 {
		t.Fatal("no received return in the seed", e)
	}
	r := found[0]
	q := num(r.Data, "quantity")
	r = command(t, s, "jamie", r, "set-dispositions", decided(q, 0, 0, q))
	var kind string
	var moved int64
	if e = s.db.QueryRow(`SELECT kind,quantity FROM movements WHERE record=?`, r.ID).Scan(&kind, &moved); e != nil || kind != "return" || moved != q {
		t.Fatal(kind, moved, e)
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatal(broken)
	}
}

func TestCreditNeverExceedsInvoice(t *testing.T) {
	s, _ := testStore(t)
	order, line, invoice := deliveredOrder(t, s, 2)
	r := receivedReturn(t, s, order, line, 2)
	mustError(t, tryCommand(s, "priya", r, "credit", fields("reason", "Too early")), "transition")
	r = command(t, s, "jamie", r, "set-dispositions", decided(2, 0, 0, 2))
	view, e := returnView(s.db, actor("priya"), r)
	if e != nil {
		t.Fatal(e)
	}
	want := lineNet(2, num(line, "price"), num(line, "discount"))
	if num(view, "amount") != want || str(view, "invoice") != invoice.ID {
		t.Fatalf("%v, want %d", view, want)
	}
	if plain, _ := returnView(s.db, actor("sam"), r); num(plain, "amount") != 0 || plain["prices"] != false {
		t.Fatal("the warehouse sees no amount")
	}
	before, _ := openAmount(s.db, invoice)
	mustError(t, tryCommand(s, "morgan", r, "credit", fields("reason", "x")), "forbidden")
	r = command(t, s, "priya", r, "credit", fields("reason", "Two units credited."))
	credit := record(t, s, str(r.Data, "credit"))
	if r.Status != "resolved" || credit.Status != "posted" || credit.Parent != invoice.ID || num(credit.Data, "amount") != want {
		t.Fatalf("%s %s %v", r.Status, credit.Status, credit.Data)
	}
	invoice = record(t, s, invoice.ID)
	if after, _ := openAmount(s.db, invoice); before-after != roundHalfAway(want*invoiceGross(invoice), num(invoice.Data, "total")) {
		t.Fatalf("open went from %d to %d", before, after)
	}
	left, _ := creditable(s.db, invoice)
	fieldOf(t, tryCommand(s, "priya", invoice, "credit", fields("credit", describeInt(left+1), "reason", "Too much")), "credit")
	_, e = s.execute(actor("priya"), "credits", "", Command{ID: newID("test"), Action: "create", Fields: fields("invoice", invoice.ID, "amount", describeInt(left+1), "reason", "Too much")})
	fieldOf(t, e, "amount")
	mustError(t, tryCommand(s, "morgan", invoice, "credit", fields("credit", "1", "reason", "x")), "forbidden")
	if _, e = s.db.Exec(`UPDATE records SET status='rejected' WHERE kind='policies' AND json_extract(data,'$.target')='credit'`); e != nil {
		t.Fatal(e)
	}
	command(t, s, "priya", invoice, "credit", fields("credit", describeInt(left), "reason", "The rest is given up."))
	if got := record(t, s, invoice.ID); got.Status != "credited" {
		t.Fatal("an invoice with nothing left and nothing paid is", got.Status)
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatal(broken)
	}
}

func TestCreditOverLimitNeedsApproval(t *testing.T) {
	s, _ := testStore(t)
	found, e := recordsWhere(s.db, `org='harbor' AND kind='invoices' AND status='partially settled' AND customer!='' AND amount_nok>6000000 ORDER BY id`)
	if e != nil || len(found) == 0 {
		t.Fatal("no large invoice", e)
	}
	invoice := found[0]
	made := command(t, s, "priya", invoice, "credit", fields("credit", "2600000", "reason", "Agreed with the customer."))
	if made.Kind != "credits" || made.Status != "awaiting approval" {
		t.Fatal(made.Kind, made.Status)
	}
	open, _ := openAmount(s.db, invoice)
	if after, _ := openAmount(s.db, record(t, s, invoice.ID)); after != open {
		t.Fatal("a waiting credit already changed what is open")
	}
	if left, _ := creditable(s.db, invoice); left > num(invoice.Data, "total")-2600000 {
		t.Fatal("a waiting credit must take its part of what can be credited")
	}
	mustError(t, tryCommand(s, "priya", made, "approve", fields("reason", "My own")), "independentReview")
	mustError(t, tryCommand(s, "noor", made, "approve", fields("reason", "x")), "forbidden")
	waiting := false
	for _, item := range workOf(t, s, "taylor") {
		waiting = waiting || item.ID == made.ID && len(item.Actions) == 2
	}
	if !waiting {
		t.Fatal("the credit is not in the work of the manager")
	}
	posted := command(t, s, "taylor", made, "approve", fields("reason", "The agreement is attached."))
	if posted.Status != "posted" {
		t.Fatal(posted.Status)
	}
	if after, _ := openAmount(s.db, record(t, s, invoice.ID)); after >= open {
		t.Fatalf("open %d is still %d", open, after)
	}
	second := command(t, s, "priya", record(t, s, invoice.ID), "credit", fields("credit", "2500100", "reason", "Another."))
	if refused := command(t, s, "taylor", second, "reject", fields("reason", "Not agreed.")); refused.Status != "rejected" {
		t.Fatal(refused.Status)
	}
}

func TestIncidentHoldListsAffected(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	out, e := s.execute(actor("sam"), "incidents", "", Command{ID: newID("test"), Action: "create", Fields: fields("title", "Cracked housings", "severity", "high", "target", order.ID, "notes", "Three of ten are cracked.")})
	if e != nil {
		t.Fatal(e)
	}
	incident := record(t, s, out.Record)
	if incident.Customer != order.Customer || str(incident.Data, "severity") != "high" {
		t.Fatalf("%v", incident)
	}
	_, e = s.execute(actor("sam"), "incidents", "", Command{ID: newID("test"), Action: "create", Fields: fields("title", "x", "severity", "extreme", "notes", "x")})
	fieldOf(t, e, "severity")
	because := fields("batch", "harbor-batch-000", "reason", "Same delivery.")
	mustError(t, tryCommand(s, "sam", incident, "hold-batch", because), "forbidden")
	incident = command(t, s, "jamie", incident, "hold-batch", because)
	if record(t, s, "harbor-batch-000").Status != "quarantined" || incident.Status != "investigating" {
		t.Fatal("the batch is not held")
	}
	view, e := incidentView(s.db, actor("jamie"), incident)
	if e != nil {
		t.Fatal(e)
	}
	batches := view["batches"].([]Object)
	if len(batches) != 1 {
		t.Fatalf("%v", view)
	}
	affected := false
	for _, x := range batches[0]["reservations"].([]batchReservation) {
		affected = affected || x.Order == order.ID && x.Quantity > 0
	}
	if !affected {
		t.Fatalf("the order is not among what the hold affects: %v", batches[0])
	}
	// The customer reads its incident, not the batches.
	own, e := incidentView(s.db, actor("riley"), incident)
	if e != nil || len(own["batches"].([]Object)) != 0 {
		t.Fatal(own, e)
	}
	mustError(t, tryCommand(s, "jamie", incident, "resolve", fields("reason", "Done")), "batchesHeld")
	incident = command(t, s, "jamie", incident, "release-batch", because)
	fieldOf(t, tryCommand(s, "jamie", incident, "release-batch", because), "batch")
	if incident = command(t, s, "jamie", incident, "resolve", fields("reason", "Sorted out by hand.")); incident.Status != "resolved" {
		t.Fatal(incident.Status)
	}
}

func TestReturnableRouteAndCustomerScope(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	order, line := deliveredToBeacon(t, s)
	other, _, _ := deliveredOrder(t, s, 1)
	riley := clientFor(t, server.URL, "riley", "harbor")
	at := server.URL + "/api/v1/scope/harbor/riley/"
	response := httpCall(t, riley, "GET", at+"orders/"+order.ID+"/returnable", nil)
	var answer struct{ Lines []Object }
	if text := bodyText(t, response); response.StatusCode != 200 || json.Unmarshal([]byte(text), &answer) != nil || len(answer.Lines) == 0 || num(answer.Lines[0], "returnable") < 1 {
		t.Fatalf("%d %s", response.StatusCode, text)
	}
	if response = httpCall(t, riley, "GET", at+"orders/"+other.ID+"/returnable", nil); response.StatusCode != 404 {
		t.Fatalf("another customer's order: %d", response.StatusCode)
	}
	response.Body.Close()
	made := newReturn(t, s, "riley", order, returnInput{str(line, "id"), 1, "wrong-item"})
	if made.Status != "requested" || made.Customer != order.Customer {
		t.Fatalf("%v", made)
	}
	response = httpCall(t, riley, "GET", at+"returns/"+made.ID, nil)
	if text := bodyText(t, response); response.StatusCode != 200 || !strings.Contains(text, `"wrong-item"`) {
		t.Fatalf("%d %s", response.StatusCode, text)
	}
	lin := clientFor(t, server.URL, "lin", "harbor")
	if response = httpCall(t, lin, "GET", server.URL+"/api/v1/scope/harbor/lin/orders/"+order.ID+"/returnable", nil); response.StatusCode != 403 {
		t.Fatalf("procurement reads returns: %d", response.StatusCode)
	}
	response.Body.Close()
	_, e := s.execute(actor("morgan"), "returns", "", Command{ID: newID("test"), Action: "create", Fields: fields("order", order.ID, "lines", "[]")})
	mustError(t, e, "forbidden")
}
