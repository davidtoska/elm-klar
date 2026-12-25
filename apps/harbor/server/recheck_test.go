package main

import (
	"fmt"
	"strings"
	"testing"
)

// What the second round of the role test found (harbor-2-3 and harbor-r-1 … r-18), one test per finding.

// noCosts fails for every key, and every changed field of a history, that says what something costs to buy.
func noCosts(t *testing.T, path string, v any) {
	t.Helper()
	switch v := v.(type) {
	case map[string]any:
		if costChange(v) {
			t.Errorf("%s has the change %v", path, v["field"])
		}
		for k, inner := range v {
			if contains(costKeys, k) {
				t.Errorf("%s has %s = %v", path, k, inner)
			}
			noCosts(t, path+"."+k, inner)
		}
	case []any:
		for _, inner := range v {
			noCosts(t, path+"[]", inner)
		}
	}
}

// harbor-2-3.
func TestCostsStayWithThoseWhoMayReadThem(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	order := approvedOrder(t, s)
	paths := []string{"quotations/harbor-quotation-001", "quotations/" + order.Parent, "orders/" + order.ID, "orders/harbor-order-001", "requests/harbor-request-beacon"}
	for _, who := range []string{"sam", "alex", "jamie"} {
		for _, path := range paths {
			_, answer := get(who, path, 200)
			noCosts(t, who+" "+path, map[string]any(answer))
		}
	}
	_, answer := get("morgan", paths[0], 200)
	view := objectOf(answer, "view")
	if num(view, "cost") == 0 || num(objects(view, "lines")[0], "cost") == 0 {
		t.Fatalf("Morgan reads the cost: %v", view["cost"])
	}
}

// harbor-r-1.
func TestAnyQuantityBecomesAQuotation(t *testing.T) {
	s, _ := testStore(t)
	for quantity, want := range map[string][]int64{"4": {1, 1, 1, 1}, "10": {1, 1, 1, 1, 1, 1, 1, 1, 1, 1}, "30": {3, 3, 3, 3, 3, 3, 2, 2, 2, 2, 2, 2}} {
		request, e := creates(t, s, "riley", "requests", fields("customer", "harbor-customer-beacon", "title", "Docks", "product", "harbor-product-dock", "quantity", quantity, "due", deadline(10), "notes", "For our new floor"))
		if e != nil {
			t.Fatal(e)
		}
		quote := command(t, s, "morgan", request, "quote", fields("discount", "0"))
		got := []int64{}
		for _, line := range objects(quote.Data, "lines") {
			got = append(got, num(line, "quantity"))
		}
		if quote.Status != "draft" || quote.Parent != request.ID || fmt.Sprint(got) != fmt.Sprint(want) {
			t.Fatalf("%s units: %s %s %v", quantity, quote.Status, quote.Parent, got)
		}
	}
	if got := shareOut(7, 3); fmt.Sprint(got) != "[3 2 2]" {
		t.Fatal(got)
	}
}

// harbor-r-2.
func TestCustomerIsToldOfTheInvoice(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	order := approvedOrder(t, s)
	order.Status = "fulfilled"
	if e := saveRecord(s.db, &order); e != nil {
		t.Fatal(e)
	}
	number := command(t, s, "priya", record(t, s, order.ID), "invoice", nil).numberIn(s.db)
	body, answer := get("riley", "portal-order/"+order.ID, 200)
	invoices := objects(answer, "invoices")
	if len(invoices) != 1 || str(invoices[0], "number") != number || num(invoices[0], "gross") == 0 {
		t.Fatalf("the order names its invoice: %s", body)
	}
	body, _ = get("riley", "notifications", 200)
	has(t, body, "Invoice "+number+" for ")
	get("riley", "invoices/"+str(invoices[0], "id"), 200)
}

// harbor-r-4 and harbor-r-5.
func TestPreparerHearsWhatTheCustomerSays(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	newServer(s, "../public", true)
	wish := "Please deliver site twelve a week later"
	quote := command(t, s, "riley", sentQuote(t, s), "ask-change", fields("message", wish))
	body, _ := get("morgan", "notifications", 200)
	has(t, body, "the customer asks for a change", wish)
	if item := itemFor(workOf(t, s, "morgan"), quote.ID); item == nil || item.Why != "asked" {
		t.Fatalf("Morgan's work has the offer: %+v", item)
	}
	quote = command(t, s, "morgan", quote, "submit", nil)
	if item := itemFor(workOf(t, s, "morgan"), quote.ID); item != nil && item.Why == "asked" {
		t.Fatal("a quotation in review is no longer asked about")
	}
	quote = command(t, s, "noor", quote, "approve", fields("reason", "Fine"))
	quote = command(t, s, "morgan", quote, "send", nil)

	why := "Too dear for us this year"
	quote = command(t, s, "riley", quote, "decline", fields("reasonCode", "price", "reason", why))
	body, _ = get("morgan", "notifications", 200)
	has(t, body, "was declined", why)
	_, answer := get("morgan", "quotations/"+quote.ID, 200)
	if declined := objectOf(objectOf(answer, "view"), "declined"); str(declined, "code") != "price" || str(declined, "reason") != why || str(declined, "byName") != "Riley" {
		t.Fatalf("declined: %v", declined)
	}

	// Morgan writes down a refusal herself: it is on the page, and she is not told what she knows.
	other := command(t, s, "morgan", record(t, s, firstWith(t, s, "quotations", "sent", "harbor-customer-beacon")), "decline", fields("reasonCode", "price", "reason", "Said on the phone"))
	_, answer = get("morgan", "quotations/"+other.ID, 200)
	if declined := objectOf(objectOf(answer, "view"), "declined"); str(declined, "reason") != "Said on the phone" || str(declined, "byName") != "Morgan" {
		t.Fatalf("declined by staff: %v", declined)
	}
	body, _ = get("morgan", "notifications", 200)
	if strings.Contains(body, "Said on the phone") && str(other.Data, "owner") == "morgan" {
		t.Fatal("Morgan was told of her own words")
	}
}

// firstWith is the first seeded record of a kind in a state that belongs to another customer than `not`.
func firstWith(t *testing.T, s *Store, kind, status, not string) string {
	t.Helper()
	var id string
	if e := s.db.QueryRow(`SELECT id FROM records WHERE org='harbor' AND kind=? AND status=? AND customer<>? ORDER BY id LIMIT 1`, kind, status, not).Scan(&id); e != nil {
		t.Fatal(kind, status, e)
	}
	return id
}

// harbor-r-8.
func TestTransferSaysWhereTheGoodsGo(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	moving, e := recordsWhere(s.db, `org='harbor' AND kind='transfers' AND status='in transit'`)
	if e != nil || len(moving) == 0 {
		t.Fatal("the seed has transfers on the way", e)
	}
	own := memberWarehouses(s.db, actor("sam"))
	elsewhere := 0
	for _, transfer := range moving {
		body, answer := get("sam", "transfers/"+transfer.ID, 200)
		from, to := record(t, s, str(transfer.Data, "source")), record(t, s, str(transfer.Data, "warehouse"))
		has(t, body, `"From"`, from.Title, `"To"`, to.Title, str(transfer.Data, "expected"))
		offered := false
		for _, a := range objects(answer, "actions") {
			offered = offered || str(a, "id") == "receive"
		}
		if offered != contains(own, to.ID) {
			t.Fatalf("receive at %s offered to Sam: %v", to.Title, offered)
		}
		if !offered {
			elsewhere++
			mustError(t, tryCommand(s, "sam", transfer, "receive", fields("reason", "It is here")), "forbidden")
		}
	}
	if elsewhere == 0 {
		t.Fatal("no transfer goes to a warehouse outside Sam's list")
	}
}

// harbor-r-9 and harbor-r-16.
func TestOrderListTellsTheSameAsThePage(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	order := approvedOrder(t, s)
	change := command(t, s, "morgan", order, "change", fields("line", str(objects(order.Data, "lines")[11], "id"), "quantity", "10", "due", deadline(5), "reason", "Late"))
	change = command(t, s, "noor", change, "commercial-review", fields("reason", "Fine"))
	change = command(t, s, "alex", change, "planning-review", fields("reason", "Fine"))
	command(t, s, "riley", change, "accept", fields("reason", "Fine"))
	row := func(query string) Object {
		_, answer := get("morgan", "orders?pageSize=100&"+query, 200)
		for _, o := range objects(answer, "items") {
			if str(o, "id") == order.ID {
				return o
			}
		}
		return nil
	}
	order = record(t, s, order.ID)
	_, answer := get("morgan", "orders/"+order.ID, 200)
	view := objectOf(answer, "view")
	if listed := row("q=" + order.numberIn(s.db)); str(listed, "exception") != "customer-approved schedule change" || str(view, "exception") != str(listed, "exception") {
		t.Fatalf("page %v, list %v", view["exception"], listed)
	}
	if num(view, "short") == 0 {
		t.Fatal("the order lacks goods")
	}
	if row("quick=shortage") == nil {
		t.Fatal("an order that lacks goods is not under Shortage")
	}
	command(t, s, "morgan", order, "cancel-remainder", fields("reason", "Not needed"))
	_, answer = get("morgan", "orders/"+order.ID, 200)
	view = objectOf(answer, "view")
	if str(view, "exception") != "none" || num(view, "short") != 0 {
		t.Fatalf("a cancelled order waits for nothing: %v short %v", view["exception"], view["short"])
	}
	if row("quick=shortage") != nil {
		t.Fatal("a cancelled order is under Shortage")
	}
}

// harbor-r-10 and harbor-r-15.
func TestCustomerReadsNoStaffWords(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	quote := sentQuote(t, s)
	body, _ := get("riley", "portal-offer/"+quote.ID, 200)
	has(t, body, "Decline this offer", "Your comment")
	hasNot(t, body, "Record decline", "lost-quotation")
	body, _ = get("morgan", "quotations/"+quote.ID, 200)
	has(t, body, "Record decline")
	incidents, e := recordsWhere(s.db, `org='harbor' AND kind='incidents' AND customer='harbor-customer-beacon'`)
	if e != nil {
		t.Fatal(e)
	}
	for _, incident := range incidents {
		body, answer := get("riley", "incidents/"+incident.ID, 200)
		if notes := str(incident.Data, "notes"); notes != "" {
			hasNot(t, body, notes)
		}
		if data := objectOf(objectOf(answer, "record"), "data"); data["notes"] != nil || data["severity"] != nil {
			t.Fatalf("the customer reads %v", data)
		}
	}
}

// harbor-r-12.
func TestExportsNameTheParties(t *testing.T) {
	_, base := listServer(t)
	for path, want := range map[string]string{"orders": "Beacon Offices", "stock-levels": "Oslo central", "movements": "Oslo central"} {
		status, body := httpGetBody(t, base, "taylor", path+"/export.csv")
		if status != 200 || !strings.Contains(body, want) {
			t.Errorf("%s: %d without %s", path, status, want)
		}
		for _, id := range []string{"harbor-customer-", "harbor-warehouse-", "harbor-supplier-"} {
			for _, line := range strings.Split(body, "\n")[1:] {
				if at := strings.Index(line, id); at > 0 {
					t.Errorf("%s has the id %.40s", path, line[at:])
					break
				}
			}
		}
	}
}
