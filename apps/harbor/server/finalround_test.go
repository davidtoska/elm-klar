package main

import (
	"encoding/csv"
	"strings"
	"testing"
)

// What the last round of the role test found (harbor-f1-3 … f1-12) in the server, one test per finding.

// harbor-f1-3. Whoever has the next step on a return or a purchase has it in My work until it is taken.
func TestTheNextStepIsInSomebodysWork(t *testing.T) {
	s, _ := testStore(t)
	newServer(s, "../public", true)
	waits := func(who, id, why, action string) {
		t.Helper()
		item := itemFor(workOf(t, s, who), id)
		if item == nil || item.Why != why || len(item.Actions) != 1 || item.Actions[0].ID != action {
			t.Fatalf("%s should have %s as %q: %+v", who, id, why, item)
		}
	}
	gone := func(who, id string) {
		t.Helper()
		if item := itemFor(workOf(t, s, who), id); item != nil {
			t.Fatalf("%s still has %s: %+v", who, id, item)
		}
	}
	for _, id := range []string{"harbor-return-007", "harbor-return-008"} {
		goods := record(t, s, id)
		gone("priya", id)
		line := returnLines(goods)[0]
		lines := encoded([]Object{{"id": str(line, "id"), "restock": num(line, "quantity"), "scrap": 0, "replace": 0, "credit": num(line, "quantity")}})
		goods = command(t, s, "jamie", goods, "set-dispositions", fields("lines", lines, "reason", "Dry and whole"))
		if goods.Status != "inspected" {
			t.Fatal(goods.Status)
		}
		waits("priya", id, "to-credit", "credit")
		if item := itemFor(workOf(t, s, "priya"), id); item.Party == "" {
			t.Fatalf("whose return is it: %+v", item)
		}
		command(t, s, "priya", goods, "credit", fields("reason", "Goods are back"))
		gone("priya", id)
	}
	id := firstWith(t, s, "returns", "authorized", "")
	waits("sam", id, "take-in", "receive")
	command(t, s, "sam", record(t, s, id), "receive", fields("warehouse", "harbor-warehouse-0", "reason", "Two boxes"))
	gone("sam", id)

	p := command(t, s, "lin", approvedOrder(t, s), "purchase", fields("supplier", "harbor-supplier-north", "quantity", "40", "cost", "140000", "due", deadline(5)))
	p = command(t, s, "taylor", command(t, s, "lin", p, "submit", nil), "approve", fields("reason", "Checked"))
	waits("lin", p.ID, "place", "place")
	command(t, s, "lin", p, "place", nil)
	gone("lin", p.ID)
}

// harbor-f1-6 and harbor-f1-7.
func TestCustomerReadsItsOwnWords(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	riley := actor("riley")
	made, e := s.execute(riley, "requests", "", Command{ID: newID("test"), Action: "create", Fields: fields("customer", "harbor-customer-beacon", "title", "Ten kits", "product", "harbor-product-dock", "quantity", "10", "due", deadline(10), "notes", "For our new floor")})
	if e != nil {
		t.Fatal(e)
	}
	if said := inLanguage(made.Message, "en"); !strings.HasPrefix(said, "We have received your request (REQ-") {
		t.Fatal(said)
	}
	request := record(t, s, made.Record)
	body, answer := get("riley", "requests/"+request.ID, 200)
	hasNot(t, body, "Keep uncertainties explicit", "Preserve the original")
	title := ""
	for _, a := range objects(answer, "actions") {
		for _, f := range objects(a, "fields") {
			if str(f, "key") == "title" {
				title = str(f, "value")
			}
		}
	}
	if title != "Ten kits" {
		t.Fatalf("the title to edit is %q", title)
	}
	edited := command(t, s, "riley", request, "edit", fields("title", "Eleven kits", "quantity", "11", "due", deadline(10), "notes", "One more"))
	if edited.Title != request.numberIn(s.db)+" · Eleven kits" {
		t.Fatalf("the number stays: %q", edited.Title)
	}
	body, _ = get("riley", "requests", 200)
	hasNot(t, body, "Keep the original requirements as evidence")

	// The customer finds the offer from its request when it is sent, never the draft of it.
	quote := command(t, s, "morgan", edited, "quote", fields("discount", "0"))
	offered := func() Object { _, a := get("riley", "requests/"+request.ID, 200); return objectOf(a, "view") }
	if v := offered(); str(v, "quotation")+str(v, "quotationTitle")+str(v, "quotationStatus") != "" {
		t.Fatalf("a draft is shown: %v", v)
	}
	quote = command(t, s, "noor", command(t, s, "morgan", quote, "submit", nil), "approve", fields("reason", "Fine"))
	quote = command(t, s, "morgan", quote, "send", nil)
	if v := offered(); str(v, "quotation") != quote.ID || str(v, "quotationStatus") != "sent" {
		t.Fatalf("the offer is not on the request: %v", v)
	}
	out, e := s.execute(riley, "quotations", quote.ID, Command{ID: newID("test"), Action: "decline", Revision: quote.Revision, Fields: fields("reasonCode", "price")})
	if e != nil {
		t.Fatal(e)
	}
	if want := "You declined the offer (" + quote.numberIn(s.db) + ")."; inLanguage(out.Message, "en") != want || !strings.HasPrefix(inLanguage(out.Message, "nb"), "Du takket nei") {
		t.Fatalf("%q", out.Message)
	}
	if v := offered(); str(v, "quotation") != "" || str(v, "quotationStatus") != "declined" {
		t.Fatalf("after the answer: %v", v)
	}
	// Every action of a customer says who does it, not how the staff file it.
	for kind := range map[string]bool{"requests": true, "quotations": true, "order-changes": true, "shipments": true} {
		for _, a := range actionCatalog(kind) {
			if _, own := customerWords[kind+"."+a.ID]; contains(a.Roles, "customer") && !own {
				t.Errorf("%s.%s has the words of the staff", kind, a.ID)
			}
		}
	}
	for _, kind := range []string{"requests", "returns", "incidents"} {
		if a, ok := createAction(kind); !ok || !contains(a.Roles, "customer") || customerWords[kind+".create"].name.En == "" {
			t.Errorf("a new record of %s has the words of the staff", kind)
		}
	}
}

// harbor-f1-8 and harbor-f1-9.
func TestPeopleAndCustomersHaveNames(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	_, answer := get("morgan", "requests", 200)
	for _, row := range objects(answer, "items") {
		if str(row, "party") != record(t, s, str(row, "customer")).Title {
			t.Fatalf("whose request is it: %v", row)
		}
	}
	_, answer = get("riley", "customers/harbor-customer-beacon", 200)
	if manager := str(objectOf(objectOf(answer, "record"), "data"), "accountManager"); manager != "Morgan" {
		t.Fatalf("the account manager is %q", manager)
	}
	command(t, s, "sam", placedPurchase(t, s, approvedOrder(t, s)), "receive", fields("quantity", "40", "warehouse", "harbor-warehouse-0", "reason", "Counted."))
	names := func(rows []Object) map[string]bool {
		out := map[string]bool{}
		for _, row := range rows {
			out[str(row, "actorName")] = true
		}
		return out
	}
	_, answer = get("sam", "movements?limit=100", 200)
	if got := names(objects(answer, "items")); !got["Sam"] || !got["The system"] || got["sam"] || got["seed"] {
		t.Fatalf("the ledger names %v", got)
	}
	var batch string
	if e := s.db.QueryRow(`SELECT batch FROM movements WHERE org='harbor' AND actor='sam' LIMIT 1`).Scan(&batch); e != nil {
		t.Fatal(e)
	}
	_, answer = get("sam", "stock/"+batch, 200)
	if got := names(objects(objectOf(answer, "view"), "ledger")); !got["Sam"] {
		t.Fatalf("the ledger of the batch names %v", got)
	}
	body, _ := get("morgan", "requests/export.csv", 200)
	if rows, e := csv.NewReader(strings.NewReader(strings.TrimPrefix(body, "\ufeff"))).ReadAll(); e != nil || len(rows) < 2 {
		t.Fatal(len(rows), e)
	}
}

// harbor-f1-10. An order that lacks goods says shortage, however it was made, until it has them.
func TestShortageIsSaidOnEveryOrder(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	order := approvedOrder(t, s) // 120 ordered, 80 free
	_, answer := get("morgan", "orders/"+order.ID, 200)
	if v := objectOf(answer, "view"); str(v, "exception") != "shortage" || num(v, "short") != 40 {
		t.Fatalf("the page: %v, %v short", v["exception"], v["short"])
	}
	_, answer = get("morgan", "orders?quick=shortage&pageSize=100", 200)
	found := false
	for _, row := range objects(answer, "items") {
		found = found || str(row, "id") == order.ID && str(row, "exception") == "shortage"
	}
	if !found {
		t.Fatal("the order is not among the shortages")
	}
	command(t, s, "sam", placedPurchase(t, s, order), "receive", fields("quantity", "40", "warehouse", "harbor-warehouse-0", "reason", "Counted."))
	order = record(t, s, order.ID)
	if num(order.Data, "unallocated") > 0 {
		order = command(t, s, "morgan", order, "reserve", nil)
	}
	if num(order.Data, "unallocated") != 0 || str(order.Data, "exception") != "none" {
		t.Fatalf("the goods are here: %v, %v", order.Data["unallocated"], order.Data["exception"])
	}
}

// harbor-f1-12. What the seed leaves as a draft can be published, and what the builder marks as wrong cannot.
func TestDraftWorkflowsCanBePublished(t *testing.T) {
	s, _ := testStore(t)
	for _, seeded := range seedTemplates {
		r := record(t, s, "harbor-"+seeded.ID)
		if e := validateNodes(objects(r.Data, "nodes")); e != nil {
			t.Errorf("%s: %v", seeded.ID, e)
		}
		if e := validateEdges(objects(r.Data, "nodes"), objects(r.Data, "edges")); e != nil {
			t.Errorf("%s: %v", seeded.ID, e)
		}
	}
	draft := record(t, s, "harbor-W01")
	nodes, edges := objects(draft.Data, "nodes"), objects(draft.Data, "edges")
	nodes[3]["state"] = "reserve"
	broken := command(t, s, "alex", draft, "edit", fields("nodes", encoded(nodes), "edges", encoded(edges)))
	mustError(t, tryCommand(s, "taylor", broken, "publish", fields("reason", "Checked")), "validation")
	nodes[3]["state"] = `{"action":"reserve"}`
	one := []Object{}
	for _, edge := range edges {
		if str(edge, "label") != "Look again" {
			one = append(one, edge)
		}
	}
	broken = command(t, s, "alex", broken, "edit", fields("nodes", encoded(nodes), "edges", encoded(one)))
	mustError(t, tryCommand(s, "taylor", broken, "publish", fields("reason", "Checked")), "validation")
	whole := command(t, s, "alex", broken, "edit", fields("nodes", encoded(nodes), "edges", encoded(edges)))
	command(t, s, "taylor", whole, "publish", fields("reason", "Checked"))
}
