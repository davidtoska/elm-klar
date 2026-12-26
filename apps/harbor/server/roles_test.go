package main

import (
	"encoding/json"
	"strings"
	"testing"
)

// What two testers found when they drove the app with every role: each case is one of their findings.

// reader asks the server as a person and gives the answer as text and as an object.
func reader(t *testing.T, s *Store) func(who, path string, status int) (string, Object) {
	t.Helper()
	app := serve(newServer(s, "../public", true))
	t.Cleanup(app.Close)
	return func(who, path string, status int) (string, Object) {
		t.Helper()
		response := httpCall(t, clientFor(t, app.URL, who, "harbor"), "GET", app.URL+"/api/v1/scope/harbor/"+who+"/"+path, nil)
		body := bodyText(t, response)
		if response.StatusCode != status {
			t.Fatalf("%s as %s: %d, want %d: %s", path, who, response.StatusCode, status, body)
		}
		out := Object{}
		_ = json.Unmarshal([]byte(body), &out)
		return body, out
	}
}

func creates(t *testing.T, s *Store, who, kind string, f map[string]string) (Record, error) {
	t.Helper()
	out, e := s.execute(actor(who), kind, "", Command{ID: newID("test"), Action: "create", Fields: f})
	if e != nil {
		return Record{}, e
	}
	return record(t, s, out.Record), nil
}

func has(t *testing.T, text string, parts ...string) {
	t.Helper()
	for _, p := range parts {
		if !strings.Contains(text, p) {
			t.Fatalf("%q is missing in %s", p, text)
		}
	}
}

func hasNot(t *testing.T, text string, parts ...string) {
	t.Helper()
	for _, p := range parts {
		if strings.Contains(text, p) {
			t.Fatalf("%q must not be in %s", p, text)
		}
	}
}

// harbor-1-1, 1-17, 1-18, 1-28.
func TestCustomerIsSavedWholeOrNotAtAll(t *testing.T) {
	s, _ := testStore(t)
	form := func(access string) map[string]string {
		return fields("title", "One AS", "orgNumber", "987654007", "email", "post@one.example", "accountManager", "noor",
			"sites", encoded([]Object{{"id": "new-1", "name": "Dock", "address": "Street 1", "contact": "Ada", "access": access}}))
	}
	_, e := creates(t, s, "morgan", "customers", form("whenever"))
	fieldProblem(t, e, "sites.0.access")
	if n := scalar(t, s, `SELECT count(*) FROM records WHERE kind='customers' AND title='One AS'`); n != 0 {
		t.Fatalf("%d customers were saved with a wrong site", n)
	}
	made, e := creates(t, s, "morgan", "customers", form("Weekdays 08:00–16:00"))
	if e != nil {
		t.Fatal(e)
	}
	if made.Revision != 1 || len(objects(made.Data, "sites")) != 1 {
		t.Fatalf("one save is one revision with its site: %d %v", made.Revision, made.Data)
	}
	bad := form("")
	bad["orgNumber"], bad["email"] = "123456785", "not-mail"
	_, e = creates(t, s, "morgan", "customers", bad)
	fieldProblem(t, e, "email")
	get := reader(t, s)
	body, _ := get("morgan", "lookup/colleagues", 200)
	has(t, body, `"morgan"`, "Morgan")
	hasNot(t, body, "riley", "casey")
	body, _ = get("morgan", "customers/"+made.ID, 200)
	has(t, body, `"accountManagerName":"Noor"`)
}

// harbor-1-2, 1-12, 2-3.
func TestSupplierAndAdministratorSeeNoStockNoCost(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	p := placedPurchase(t, s, order)
	get := reader(t, s)
	get("casey", "replenishment", 403)
	if said := inLanguage(forbidden("customers.create").Error(), "en"); !strings.Contains(said, "New customer") || strings.Contains(said, "customers.") {
		t.Fatalf("a refusal names the right in words: %s", said)
	}
	get("lin", "replenishment", 200)
	for _, path := range []string{"purchases", "purchases/" + p.ID, "search?q=PO-"} {
		body, _ := get("casey", path, 200)
		hasNot(t, body, "Twelve", "REQ-", "Offer ·")
	}
	for who, sees := range map[string]bool{"drew": false, "sam": false, "lin": true} {
		body, _ := get(who, "products/harbor-product-012", 200)
		if strings.Contains(body, `"cost":null`) == sees {
			t.Errorf("%s and the cost of a product: want %v", who, sees)
		}
	}
}

// harbor-1-3, 1-19, 1-24.
func TestRequestFromACustomer(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	body, _ := get("riley", "requests", 200)
	has(t, body, `"harbor-product-`)
	body, answer := get("riley", "lookup/products?q=dock", 200)
	found := objects(answer, "items")
	if len(found) == 0 {
		t.Fatalf("the customer finds no product: %s", body)
	}
	hasNot(t, body, "cost", "stock")
	form := fields("customer", "harbor-customer-beacon", "title", "Docks", "product", str(found[0], "id"), "notes", "For the hall", "quantity", "3", "due", "2020-01-01")
	_, e := creates(t, s, "riley", "requests", form)
	fieldProblem(t, e, "due")
	form["due"] = deadline(3)
	mine, e := creates(t, s, "riley", "requests", form)
	if e != nil {
		t.Fatal(e)
	}
	if str(mine.Data, "owner") == "" || str(mine.Data, "owner") == "riley" {
		t.Fatalf("a colleague owns the customer's request, not %q", str(mine.Data, "owner"))
	}
	other, e := creates(t, s, "morgan", "requests", form)
	if e != nil || str(other.Data, "owner") != "morgan" {
		t.Fatalf("Morgan owns her own request: %q %v", str(other.Data, "owner"), e)
	}
}

// harbor-1-8 to 1-11, 1-23, 1-24.
func TestQuotationFromARequest(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	q := draftQuote(t, s)
	if day := str(q.Data, "validUntil"); day != defaultValidity() {
		t.Fatalf("a quotation is valid until %q", day)
	}
	body, _ := get("morgan", "quotations/"+q.ID, 200)
	has(t, body, "QUO-1000")
	list, _ := get("morgan", "quotations?q=QUO-1000&quick=mine-draft", 200)
	has(t, list, defaultValidity(), "Morgan")
	hasNot(t, list, `"number":"REQ-`, str(q.Data, "due"))

	q = command(t, s, "morgan", q, "submit", nil)
	if item := itemFor(workOf(t, s, "noor"), q.ID); item == nil || item.Due != defaultValidity() {
		t.Fatalf("My work shows how long the quotation is valid: %+v", item)
	}
	q = command(t, s, "noor", q, "approve", fields("reason", "Reviewed"))
	q = command(t, s, "morgan", q, "send", nil)
	order := command(t, s, "riley", q, "accept", fields("reason", "Yes"))
	body, view := get("morgan", "orders/"+order.ID, 200)
	has(t, body, "ORD-1000")
	money := objectOf(view, "view")
	if num(money, "quotedCost") != num(money, "currentCost") || num(money, "quotedCost") == 0 {
		t.Fatalf("the cost of the quotation stays on the order: %v and %v", money["quotedCost"], money["currentCost"])
	}
}

// harbor-1-4, 1-15.
func TestReturnedPapersSayWhy(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	why := "The price for site twelve is wrong"
	q := command(t, s, "morgan", draftQuote(t, s), "submit", nil)
	command(t, s, "noor", q, "reject", fields("reasonCode", "price", "reason", why))
	body, view := get("morgan", "quotations/"+q.ID, 200)
	has(t, body, why)
	returned := objectOf(objectOf(view, "view"), "returned")
	if str(returned, "reason") != why || str(returned, "by") != "Noor" {
		t.Fatalf("returned: %v", returned)
	}
	body, _ = get("morgan", "notifications", 200)
	has(t, body, "was returned for correction", why)
}

// harbor-1-5, 1-6, 2-4, 2-5, 2-17, 2-27.
func TestDeliveryChangeReachesEveryoneWhoDecides(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	order := approvedOrder(t, s)
	line, later := str(objects(order.Data, "lines")[11], "id"), deadline(5)
	form := fields("line", line, "quantity", "10", "due", later, "reason", "The supplier is late")
	change := command(t, s, "morgan", order, "change", form)
	if strings.Contains(change.Title, "site-") {
		t.Fatalf("the title has the site's id: %s", change.Title)
	}
	mustError(t, tryCommand(s, "morgan", record(t, s, order.ID), "change", form), "changeOpen")

	for _, step := range []struct{ who, action string }{{"noor", "commercial-review"}, {"alex", "planning-review"}} {
		item := itemFor(workOf(t, s, step.who), change.ID)
		if item == nil || item.Why != "change" || len(item.Actions) == 0 {
			t.Fatalf("%s has the change in My work: %+v", step.who, item)
		}
		body, _ := get(step.who, "notifications", 200)
		has(t, body, change.ID)
		body, _ = get(step.who, "order-changes/"+change.ID, 200)
		has(t, body, "New delivery date", later, "The supplier is late")
		hasNot(t, body, "Original delivery date")
		change = command(t, s, step.who, change, step.action, fields("reason", "Fine"))
	}
	body, home := get("riley", "portal", 200)
	if first := objects(home, "cards"); len(first) == 0 || str(first[0], "kind") != "change" || str(first[0], "date") != later {
		t.Fatalf("the portal shows the change: %s", body)
	}
	body, _ = get("riley", "notifications", 200)
	has(t, body, change.ID)
	command(t, s, "riley", change, "accept", fields("reason", "Fine"))
	for who, path := range map[string]string{"riley": "portal-order/" + order.ID, "morgan": "orders/" + order.ID} {
		body, _ = get(who, path, 200)
		has(t, body, later)
	}
}

// harbor-1-7, 2-2.
func TestOrderListShowsSettledOrders(t *testing.T) {
	s, _ := testStore(t)
	_, answer := reader(t, s)("priya", "orders?q=ORD-10003", 200)
	rows := objects(answer, "items")
	if len(rows) != 1 || str(rows[0], "financial") != "settled" {
		t.Fatalf("ORD-10003: %v", rows)
	}
}

// harbor-1-13.
func TestDraftPurchaseCountsInReplenishment(t *testing.T) {
	s, _ := testStore(t)
	product, warehouse, _ := reorderPair(t, s)
	setLevel(t, s, product, warehouse, 0, 0)
	if _, e := s.db.Exec(`UPDATE reorder SET point=20, quantity=20 WHERE org='harbor' AND product=? AND warehouse=?`, product, warehouse); e != nil {
		t.Fatal(e)
	}
	before, found := suggestionFor(t, s, product, warehouse)
	if !found {
		t.Fatal("a pair below its point is suggested")
	}
	if _, e := s.execute(actor("lin"), "replenishment", "", Command{ID: newID("test"), Action: "create-purchases", Fields: fields("lines", suggestionLines([]Suggestion{before}))}); e != nil {
		t.Fatal(e)
	}
	if again, found := suggestionFor(t, s, product, warehouse); found && again.Drafted != before.Quantity {
		t.Fatalf("the draft of %d counts: %+v", before.Quantity, again)
	}
}

// harbor-1-21.
func TestAskedChangeWithdrawsTheOffer(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	q := sentQuote(t, s)
	command(t, s, "riley", q, "ask-change", fields("message", "Fewer docks, please"))
	body, view := get("riley", "portal-offer/"+q.ID, 200)
	has(t, body, `"withdrawn"`, "Fewer docks, please")
	if len(objects(view, "actions")) != 0 {
		t.Fatalf("a withdrawn offer has no actions: %s", body)
	}
}

// harbor-2-1, 2-13.
func TestCreditIsNotOfferedToItsAuthor(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	_, _, invoice := deliveredOrder(t, s, 1)
	left, e := creditable(s.db, invoice)
	if e != nil || left < 2600000 {
		t.Fatalf("the invoice is too small for a credit that needs approval: %d %v", left, e)
	}
	credit, e := creates(t, s, "priya", "credits", fields("invoice", invoice.ID, "amount", "2600000", "reason", "Quality rebate xyz"))
	if e != nil {
		t.Fatal(e)
	}
	has(t, func() string { b, _ := get("taylor", "credits/"+credit.ID, 200); return b }(), "Quality rebate xyz", `"approve"`)
	body, view := get("priya", "credits/"+credit.ID, 200)
	for _, a := range objects(view, "actions") {
		if str(a, "id") == "approve" {
			t.Fatalf("Priya made the credit and is offered to approve it: %s", body)
		}
	}
}

// harbor-2-1: only the warehouses of the person's list are offered.
func TestWarehousesOffered(t *testing.T) {
	s, _ := testStore(t)
	_, answer := reader(t, s)("sam", "counts", 200)
	create := objectOf(answer, "create")
	for _, f := range objects(create, "fields") {
		if str(f, "key") != "warehouse" {
			continue
		}
		own := memberWarehouses(s.db, actor("sam"))
		options := objects(f, "options")
		if len(own) == 0 || len(options) != len(own) {
			t.Fatalf("Sam may count in %v and is offered %v", own, options)
		}
		return
	}
	t.Fatalf("no choice of warehouse: %v", create)
}

// harbor-2-8.
func TestShortPickIsKeptOnTheShipment(t *testing.T) {
	s, _ := testStore(t)
	_, list := releasedOrder(t, s)
	sh := command(t, s, "sam", list[0], "start-pick", nil)
	lines, e := pickLines(s.db, sh)
	if e != nil {
		t.Fatal(e)
	}
	planned := num(sh.Data, "quantity")
	sh = command(t, s, "sam", sh, "pack", fields("picks", encoded([]Object{{"batch": str(lines[0], "batch"), "quantity": planned - 2}}), "short", "backorder", "reason", "Two are broken"))
	picks := objects(sh.Data, "picks")
	if len(picks) != 1 || num(picks[0], "quantity") != planned-2 || num(sh.Data, "quantity") != planned-2 {
		t.Fatalf("picked %v of %d", picks, planned)
	}
}

// harbor-2-10, 2-11.
func TestInvoicesByLineAndSettlement(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	body, answer := get("priya", "invoices", 200)
	hasNot(t, body, "JSON")
	if len(objects(objectOf(answer, "create"), "fields")) == 0 {
		t.Fatalf("no form for a supplier invoice: %s", body)
	}
	_, _, invoice := deliveredOrder(t, s, 1)
	id := invoice.ID
	_, view := get("priya", "invoices/"+id, 200)
	offered := []string{}
	for _, a := range objects(view, "actions") {
		offered = append(offered, str(a, "id"))
	}
	if contains(offered, "match") || contains(offered, "void") || !contains(offered, "pay") {
		t.Fatalf("an issued customer invoice is settled, not matched: %v", offered)
	}
}

// harbor-2-14.
func TestIncidentFindsARecordByItsNumber(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	get := reader(t, s)
	number := order.numberIn(s.db)
	body, _ := get("jamie", "lookup/orders?q="+number, 200)
	has(t, body, order.ID, number)
	form := fields("title", "Dent", "severity", "low", "target", "no such record", "notes", "A dent")
	_, e := creates(t, s, "jamie", "incidents", form)
	fieldProblem(t, e, "target")
	form["target"] = order.ID
	if _, e := creates(t, s, "jamie", "incidents", form); e != nil {
		t.Fatal(e)
	}
}

// harbor-2-15, 2-16.
func TestNothingToAllocateAndPastBookings(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	out, e := s.execute(actor("alex"), "orders", order.ID, Command{ID: newID("test"), Action: "reserve", Revision: order.Revision})
	if e != nil {
		t.Fatal(e)
	}
	if now := record(t, s, order.ID); now.Revision != order.Revision || !strings.Contains(out.Message, "No free stock") {
		t.Fatalf("revision %d became %d: %s", order.Revision, now.Revision, out.Message)
	}
	yesterday := clock().UTC().AddDate(0, 0, -1).Format("2006-01-02")
	e = tryCommand(s, "alex", record(t, s, "harbor-work-000"), "book", bookFields("installation-a", yesterday, "10:00", "12:00"))
	fieldProblem(t, e, "start")
}

// harbor-2-19, 2-20.
func TestMarksOfOldAndSmallPapers(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	_, answer := get("morgan", "quotations?q=QUO-20001", 200)
	rows := objects(answer, "items")
	if len(rows) != 1 {
		t.Fatalf("QUO-20001: %v", rows)
	}
	body, _ := get("sam", "quotations/"+str(rows[0], "id"), 200)
	hasNot(t, body, "Nobody can approve")
	_, answer = get("lin", "purchases?q=PO-20046", 200)
	for _, row := range objects(answer, "items") {
		_, view := get("lin", "purchases/"+str(row, "id"), 200)
		if over, _ := objectOf(view, "view")["overlimit"].(bool); over && str(row, "currency") == "NOK" && num(row, "amount") <= 25_000_000 {
			t.Fatalf("a purchase of %d is marked as over the limit", num(row, "amount"))
		}
	}
}

// harbor-2-21.
func TestAuditDetailInWords(t *testing.T) {
	s, _ := testStore(t)
	q := command(t, s, "morgan", draftQuote(t, s), "submit", nil)
	raw := encoded(Object{"changes": []Object{{"field": "amount", "from": nil, "to": 2600000}, {"field": "owner", "to": "morgan"}, {"field": "approval", "to": q.Data["approval"]}}})
	said := inLanguage(readableChanges(s.db, "harbor", q.ID, raw), "en")
	has(t, said, "26,000.00", "Morgan", "waits for")
	hasNot(t, said, "2600000", "decisions", "policy")
	if name := inLanguage(actionName("stock", "hold-batch"), "nb"); name != "Hold tilbake et parti" {
		t.Fatalf("the action is named %q", name)
	}
}
