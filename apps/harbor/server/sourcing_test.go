package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

// Suppliers and requests for offers (H30).

func newRfq(t *testing.T, s *Store, pairs ...string) Record {
	t.Helper()
	f := fields("product", "harbor-product-dock", "quantity", "40", "needBy", deadline(0), "due", todayString(), "warehouse", "harbor-warehouse-0", "suppliers", "harbor-supplier-north,harbor-supplier-east,harbor-supplier-003")
	for i := 0; i < len(pairs); i += 2 {
		f[pairs[i]] = pairs[i+1]
	}
	out, e := s.execute(actor("lin"), "rfqs", "", Command{ID: newID("test"), Action: "create", Fields: f})
	if e != nil {
		t.Fatal(e)
	}
	return record(t, s, out.Record)
}

func answers(t *testing.T, s *Store, who string, rfq Record, supplier, price, currency, due string) Record {
	t.Helper()
	return command(t, s, who, record(t, s, rfq.ID), "offer", fields("supplier", supplier, "price", price, "shipping", "10000", "currency", currency, "minimum", "5", "quantity", "40", "due", due, "reason", "Written offer"))
}

func TestOfferLandedCostWithRate(t *testing.T) {
	s, _ := testStore(t)
	rfq := newRfq(t, s)
	answers(t, s, "lin", rfq, "harbor-supplier-east", "130000", "NOK", deadline(0))
	eur := answers(t, s, "lin", rfq, "harbor-supplier-003", "11000", "EUR", deadline(0))
	if got := record(t, s, rfq.ID); got.Status != "open" {
		t.Fatalf("two of three have answered: %s", got.Status)
	}
	answers(t, s, "casey", rfq, "", "125000", "NOK", deadline(0))
	if got := record(t, s, rfq.ID); got.Status != "answered" {
		t.Fatalf("all have answered: %s", got.Status)
	}
	view, e := rfqView(s.db, actor("lin"), record(t, s, rfq.ID))
	if e != nil {
		t.Fatal(e)
	}
	offers := view["offers"].([]Object)
	if len(offers) != 3 || len(view["invited"].([]Object)) != 3 {
		t.Fatalf("%v", view)
	}
	for _, offer := range offers {
		want := num(offer, "price")*40 + 10000
		if num(offer, "landed") != want {
			t.Errorf("%v landed %d, want %d", offer["supplierTitle"], num(offer, "landed"), want)
		}
		nok := toNOK(s.db, "harbor", str(offer, "currency"), todayString()[:7], want)
		if num(offer, "landedNok") != nok || (offer["id"] == eur.ID) == (nok == want) {
			t.Errorf("%v in NOK %d, want %d", offer["supplierTitle"], num(offer, "landedNok"), nok)
		}
	}
	// A new answer replaces the supplier's earlier one.
	answers(t, s, "casey", rfq, "", "120000", "NOK", deadline(0))
	list, _ := offersOf(s.db, rfq)
	counted := 0
	for _, offer := range list {
		if offer.Supplier == "harbor-supplier-north" && offer.Status == "submitted" {
			counted++
		}
	}
	if len(list) != 4 || counted != 1 {
		t.Fatalf("%d offers, %d of them count for the supplier", len(list), counted)
	}
	// The supplier sees its own answers, and neither the others nor who was asked.
	own, e := rfqView(s.db, actor("casey"), rfq)
	if e != nil || len(own["offers"].([]Object)) != 2 || len(own["invited"].([]Object)) != 0 {
		t.Fatalf("%v %v", own, e)
	}
	if p := projected(actor("casey"), rfq); p.Data["invited"] != nil {
		t.Fatal("a supplier reads who else is invited")
	}
	if canRead(actor("casey"), newRfq(t, s, "suppliers", "harbor-supplier-east,harbor-supplier-west")) {
		t.Fatal("a supplier reads a request it is not invited to")
	}
	mustError(t, tryCommand(s, "lin", record(t, s, rfq.ID), "offer", fields("supplier", "harbor-supplier-west", "price", "1", "currency", "NOK", "minimum", "1", "quantity", "1", "due", deadline(0), "reason", "x")), "validation")
	mustError(t, tryCommand(s, "taylor", record(t, s, rfq.ID), "offer", fields()), "forbidden")
}

func TestAwardCreatesPurchaseLines(t *testing.T) {
	s, _ := testStore(t)
	rfq := newRfq(t, s)
	north := answers(t, s, "casey", rfq, "", "125000", "NOK", deadline(0))
	east := answers(t, s, "lin", rfq, "harbor-supplier-east", "130000", "NOK", deadline(0))
	for _, who := range []string{"casey", "taylor", "sam", "priya", "ellis"} {
		mustError(t, tryCommand(s, who, record(t, s, rfq.ID), "award", fields("offer", north.ID, "reason", "Best")), "forbidden")
	}
	mustError(t, tryCommand(s, "lin", record(t, s, rfq.ID), "award", fields("offer", north.ID, "quantity", "4", "reason", "Best")), "validation")
	purchase := command(t, s, "lin", record(t, s, rfq.ID), "award", fields("offer", north.ID, "reason", "Lowest landed cost"))
	lines := objects(purchase.Data, "lines")
	if purchase.Kind != "purchases" || purchase.Status != "draft" || purchase.Supplier != "harbor-supplier-north" || len(lines) != 1 || num(lines[0], "quantity") != 40 || num(lines[0], "cost") != 125000 || num(purchase.Data, "total") != 40*125000+10000 {
		t.Fatalf("%+v", purchase)
	}
	if r := record(t, s, rfq.ID); r.Status != "awarded" || str(r.Data, "purchase") != purchase.ID || record(t, s, north.ID).Status != "awarded" || record(t, s, east.ID).Status != "declined" {
		t.Fatalf("after the award: %s, %s, %s", r.Status, record(t, s, north.ID).Status, record(t, s, east.ID).Status)
	}
	// Another product from the same supplier to the same warehouse joins the draft.
	other := newRfq(t, s, "product", "harbor-product-002")
	second := answers(t, s, "casey", other, "", "50000", "NOK", deadline(0))
	joined := command(t, s, "lin", record(t, s, other.ID), "award", fields("offer", second.ID, "reason", "Same delivery"))
	if joined.ID != purchase.ID || len(objects(joined.Data, "lines")) != 2 || num(joined.Data, "total") != 40*125000+40*50000+20000 || num(joined.Data, "shipping") != 20000 || joined.Data["product"] != nil {
		t.Fatalf("%+v", joined)
	}
	// The same product again is a purchase of its own.
	again := newRfq(t, s)
	third := answers(t, s, "casey", again, "", "125000", "NOK", deadline(0))
	if p := command(t, s, "lin", record(t, s, again.ID), "award", fields("offer", third.ID, "reason", "More")); p.ID == purchase.ID {
		t.Fatal("the product is twice on one purchase")
	}
	mustError(t, tryCommand(s, "lin", record(t, s, rfq.ID), "award", fields("offer", east.ID, "reason", "Again")), "transition")
	command(t, s, "lin", joined, "submit", fields())
}

func TestLateOfferNeedsChangePath(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	rfq := newRfq(t, s, "order", order.ID, "needBy", str(order.Data, "due"), "product", str(objects(order.Data, "lines")[0], "product"))
	late := answers(t, s, "casey", rfq, "", "100000", "NOK", deadline(7))
	award := func(quantity string) error {
		return tryCommand(s, "lin", record(t, s, rfq.ID), "award", fields("offer", late.ID, "quantity", quantity, "reason", "Cheapest"))
	}
	e := award("10")
	mustError(t, e, "validation")
	if p := e.(*Problem); !strings.Contains(p.Fields["offer"], "after the goods are needed") {
		t.Fatalf("%v", p.Fields)
	}
	view, _ := rfqView(s.db, actor("lin"), record(t, s, rfq.ID))
	if offer := view["offers"].([]Object)[0]; offer["late"] != true || offer["refusal"] != "late" {
		t.Fatalf("%v", offer)
	}
	change := command(t, s, "morgan", record(t, s, order.ID), "change", fields("line", str(objects(order.Data, "lines")[0], "id"), "quantity", "5", "due", deadline(7), "reason", "Supplier is late"))
	change = command(t, s, "noor", change, "commercial-review", fields("reason", "Fine"))
	change = command(t, s, "alex", change, "planning-review", fields("reason", "Fine"))
	command(t, s, "riley", change, "accept", fields("reason", "We can wait"))
	mustError(t, award("10"), "validation")
	if e = award("5"); e != nil {
		t.Fatalf("the customer accepted five later: %v", e)
	}
	// The request's other rules, all reported at once.
	_, e = s.execute(actor("lin"), "rfqs", "", Command{ID: newID("test"), Action: "create", Fields: fields("product", "harbor-product-001", "quantity", "0", "needBy", "2026-01-01", "due", "2026-01-02", "warehouse", "nowhere", "suppliers", "harbor-supplier-north", "order", "harbor-customer-beacon")})
	mustError(t, e, "validation")
	for _, key := range []string{"product", "quantity", "due", "needBy", "warehouse", "suppliers", "order"} {
		if e.(*Problem).Fields[key] == "" {
			t.Errorf("no problem on %s: %v", key, e.(*Problem).Fields)
		}
	}
	open := newRfq(t, s, "suppliers", "harbor-supplier-north,harbor-supplier-east")
	mustError(t, tryCommand(s, "lin", open, "invite", fields("supplier", "harbor-supplier-north")), "validation")
	open = command(t, s, "lin", open, "invite", fields("supplier", "harbor-supplier-west"))
	if len(stringsIn(open.Data, "invited")) != 3 {
		t.Fatalf("%v", open.Data)
	}
	if closed := command(t, s, "lin", open, "close", fields("reason", "Not needed")); closed.Status != "closed" {
		t.Fatal(closed.Status)
	}
}

func TestSupplierOnTimeByMonth(t *testing.T) {
	s, _ := testStore(t)
	view, e := supplierView(s.db, actor("lin"), record(t, s, "harbor-supplier-north"))
	if e != nil {
		t.Fatal(e)
	}
	ranking, e := supplierRanking(s.db, "harbor", monthStart(-11), dayFrom(-1))
	if e != nil {
		t.Fatal(e)
	}
	var due, onTime int64
	for _, m := range view["months"].([]Object) {
		due += num(m, "due")
		onTime += num(m, "onTime")
	}
	found := false
	for _, r := range ranking {
		if r.Key == "harbor-supplier-north" {
			found = true
			if r.Due != due || r.OnTime != onTime || view["due"].(int64) != due {
				t.Fatalf("the page counts %d of %d, the report %d of %d", onTime, due, r.OnTime, r.Due)
			}
		}
	}
	if !found || len(view["months"].([]Object)) != 12 || num(view["lead"].(Object), "count") == 0 || len(view["prices"].([]any)) == 0 {
		t.Fatalf("%v", view)
	}
}

func TestSupplierCreateAndEdit(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	good := fields("title", "Fjord Components", "currency", "EUR", "leadDays", "9", "minOrder", "20", "contact", "Ada", "email", "ada@fjord.example", "phone", "+47 22 00 00 00")
	create := func(who string, f map[string]string) (Outcome, error) {
		return s.execute(actor(who), "suppliers", "", Command{ID: newID("test"), Action: "create", Fields: f})
	}
	for _, who := range []string{"morgan", "sam", "priya", "ellis", "drew", "casey"} {
		_, e := create(who, good)
		mustError(t, e, "forbidden")
	}
	_, e := create("lin", fields("title", "supplier north", "currency", "USD", "leadDays", "900", "minOrder", "0", "email", "nobody"))
	mustError(t, e, "validation")
	if p := e.(*Problem); len(p.Fields) < 4 {
		t.Fatalf("%v", p.Fields)
	}
	out, e := create("lin", good)
	if e != nil {
		t.Fatal(e)
	}
	r := record(t, s, out.Record)
	if r.Supplier != r.ID || str(r.Data, "currency") != "EUR" {
		t.Fatalf("%+v", r)
	}
	good["leadDays"], good["email"] = "12", ""
	r = command(t, s, "taylor", r, "edit", good)
	if num(r.Data, "leadDays") != 12 || r.Data["email"] != nil {
		t.Fatalf("%v", r.Data)
	}
	good["title"] = record(t, s, "harbor-supplier-north").Title
	mustError(t, tryCommand(s, "lin", r, "edit", good), "validation")
	// The reads: the list with its measures, the page, and the offers of a product.
	for who, want := range map[string]int{"lin": 200, "ellis": 200, "sam": 200, "morgan": 403, "riley": 403, "drew": 403} {
		client := clientFor(t, server.URL, who, "harbor")
		base := server.URL + "/api/v1/scope/harbor/" + who + "/"
		for _, path := range []string{"suppliers", "rfqs", "products/harbor-product-dock/offers"} {
			var body Object
			if code := getJSON(t, client, base+path, &body); code != want {
				t.Errorf("%s as %s: %d, want %d", path, who, code, want)
			}
		}
	}
	casey := clientFor(t, server.URL, "casey", "harbor")
	base := server.URL + "/api/v1/scope/harbor/casey/"
	var body Object
	if code := getJSON(t, casey, base+"products/harbor-product-dock/offers", &body); code != 403 {
		t.Fatalf("a supplier reads the offers of others: %d", code)
	}
	var list struct {
		Items []rfqRow
		Total int
	}
	if code := getJSON(t, casey, base+"rfqs?quick=open", &list); code != 200 || list.Total == 0 {
		t.Fatalf("%d %d", code, list.Total)
	}
	for _, r := range list.Items {
		if r.Invited != 0 || r.Offers != 0 {
			t.Fatalf("a supplier counts the others: %+v", r)
		}
	}
}

func TestBulkPlacePurchases(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	rfq := newRfq(t, s, "quantity", "10")
	offer := answers(t, s, "casey", rfq, "", "5000", "NOK", deadline(0))
	draft := command(t, s, "lin", record(t, s, rfq.ID), "award", fields("offer", offer.ID, "reason", "Best"))
	ready := command(t, s, "taylor", command(t, s, "lin", draft, "submit", fields()), "approve", fields("reason", "Fine"))
	if ready.Status != "approved" {
		t.Fatal(ready.Status)
	}
	other := command(t, s, "lin", newRfq(t, s, "product", "harbor-product-002"), "offer", fields("supplier", "harbor-supplier-east", "price", "5000", "currency", "NOK", "minimum", "1", "quantity", "40", "due", deadline(0), "reason", "Written"))
	unready := command(t, s, "lin", record(t, s, other.Parent), "award", fields("offer", other.ID, "reason", "Best"))
	for who, want := range map[string]int{"taylor": 403, "sam": 403, "lin": 200} {
		id := newID("bulk")
		r := httpCall(t, clientFor(t, server.URL, who, "harbor"), "POST", server.URL+"/api/v1/scope/harbor/"+who+"/purchases/bulk/place", Object{"id": id, "ids": []string{ready.ID, unready.ID}})
		if body := bodyText(t, r); r.StatusCode != want || want == 200 && !strings.Contains(body, `"done":1`) {
			t.Fatalf("%s: %d %s", who, r.StatusCode, body)
		}
	}
	if record(t, s, ready.ID).Status != "placed" || record(t, s, unready.ID).Status != "draft" {
		t.Fatal("only the approved purchase is placed")
	}
}
