package main

import (
	"encoding/json"
	"testing"
)

// reorderPair is a (product, warehouse) with a reorder row, its supplier's minimum, and nothing else
// in the way: no open demand, no incoming, so the projection is the stock level alone.
func reorderPair(t *testing.T, s *Store) (product, warehouse string, minimum int64) {
	t.Helper()
	var supplier string
	if e := s.db.QueryRow(`SELECT o.product, o.warehouse, o.supplier FROM reorder o WHERE o.org='harbor' AND o.supplier!='' ORDER BY o.product, o.warehouse LIMIT 1 OFFSET 40`).Scan(&product, &warehouse, &supplier); e != nil {
		t.Fatal(e)
	}
	sp := record(t, s, supplier)
	minimum = num(sp.Data, "minOrder")
	if _, e := s.db.Exec(`DELETE FROM order_lines WHERE org='harbor' AND product=?`, product); e != nil {
		t.Fatal(e)
	}
	return
}

func setLevel(t *testing.T, s *Store, product, warehouse string, available, incoming int64) {
	t.Helper()
	if _, e := s.db.Exec(`INSERT OR REPLACE INTO stock_levels(org,product,warehouse,on_hand,held,reserved,incoming,value) VALUES('harbor',?,?,?,0,0,?,0)`, product, warehouse, available, incoming); e != nil {
		t.Fatal(e)
	}
}

func suggestionFor(t *testing.T, s *Store, product, warehouse string) (Suggestion, bool) {
	t.Helper()
	list, e := suggestions(s.db, actor("lin"), product, warehouse, "")
	if e != nil {
		t.Fatal(e)
	}
	if len(list) > 1 {
		t.Fatalf("one pair gave %d rows", len(list))
	}
	if len(list) == 0 {
		return Suggestion{}, false
	}
	return list[0], true
}

func TestReplenishmentSuggestionQuantity(t *testing.T) {
	s, _ := testStore(t)
	product, warehouse, minimum := reorderPair(t, s)
	set := func(point, quantity int64) {
		if _, e := s.db.Exec(`UPDATE reorder SET point=?, quantity=? WHERE org='harbor' AND product=? AND warehouse=?`, point, quantity, product, warehouse); e != nil {
			t.Fatal(e)
		}
	}
	set(100, 10)
	setLevel(t, s, product, warehouse, 101, 0)
	if _, ok := suggestionFor(t, s, product, warehouse); ok {
		t.Fatal("above the point: a row")
	}
	setLevel(t, s, product, warehouse, 100, 0)
	if _, ok := suggestionFor(t, s, product, warehouse); ok {
		t.Fatal("exactly at the point: a row")
	}
	// Below: point - projected = 500 beats the reorder quantity of 10.
	setLevel(t, s, product, warehouse, 0, 0)
	set(500, 10)
	got, ok := suggestionFor(t, s, product, warehouse)
	if !ok || got.Quantity != max(500, minimum) || got.Projected != 0 {
		t.Fatalf("below the point: %+v", got)
	}
	// Incoming counts as supply: 90 incoming leaves 410 to buy.
	setLevel(t, s, product, warehouse, 0, 90)
	if got, _ = suggestionFor(t, s, product, warehouse); got.Quantity != max(410, minimum) {
		t.Fatalf("with incoming: %+v", got)
	}
	// The reorder quantity wins when it is larger than the gap; the minimum rounds up a small one.
	set(100, 300)
	setLevel(t, s, product, warehouse, 99, 0)
	if got, _ = suggestionFor(t, s, product, warehouse); got.Quantity != max(300, minimum) {
		t.Fatalf("reorder quantity: %+v", got)
	}
	set(100, 1)
	if got, _ = suggestionFor(t, s, product, warehouse); got.Quantity != max(1, minimum) || got.Quantity < minimum {
		t.Fatalf("minimum rounding: %+v (minimum %d)", got, minimum)
	}
	// No reorder row: never suggested, whatever the stock.
	if _, e := s.db.Exec(`DELETE FROM reorder WHERE org='harbor' AND product=? AND warehouse=?`, product, warehouse); e != nil {
		t.Fatal(e)
	}
	setLevel(t, s, product, warehouse, 0, 0)
	if _, ok = suggestionFor(t, s, product, warehouse); ok {
		t.Fatal("no reorder row: a row")
	}
}

// lowPairs makes three pairs of two suppliers short and returns their suggestions.
func lowPairs(t *testing.T, s *Store) []Suggestion {
	t.Helper()
	rows, e := s.db.Query(`SELECT product, warehouse FROM reorder WHERE org='harbor' AND supplier!='' ORDER BY supplier, product, warehouse`)
	if e != nil {
		t.Fatal(e)
	}
	var pairs [][2]string
	for rows.Next() {
		var p, w string
		_ = rows.Scan(&p, &w)
		pairs = append(pairs, [2]string{p, w})
	}
	rows.Close()
	// Everything short by a lot; then keep the first three of each of the first two suppliers.
	if _, e := s.db.Exec(`UPDATE reorder SET point=100000 WHERE org='harbor'`); e != nil {
		t.Fatal(e)
	}
	all, e := suggestions(s.db, actor("lin"), "", "", "")
	if e != nil || len(all) == 0 {
		t.Fatalf("no suggestions: %v", e)
	}
	chosen := []Suggestion{}
	bySupplier := map[string]int{}
	for _, g := range all {
		if len(bySupplier) < 2 || bySupplier[g.Supplier] > 0 {
			if bySupplier[g.Supplier] < 2 {
				bySupplier[g.Supplier]++
				chosen = append(chosen, g)
			}
		}
	}
	if len(chosen) < 3 {
		t.Fatalf("only %d chosen", len(chosen))
	}
	return chosen
}

func suggestionLines(sug []Suggestion) string {
	list := []Object{}
	for _, g := range sug {
		list = append(list, Object{"product": g.Product, "warehouse": g.Warehouse, "quantity": g.Quantity})
	}
	return encoded(list)
}

func TestCreatePurchasesGroupsBySupplier(t *testing.T) {
	s, _ := testStore(t)
	chosen := lowPairs(t, s)
	out, e := s.execute(actor("lin"), "replenishment", "", Command{ID: newID("test"), Action: "create-purchases", Fields: fields("lines", suggestionLines(chosen))})
	if e != nil {
		t.Fatal(e)
	}
	groups := map[string]bool{}
	var want int64
	for _, g := range chosen {
		groups[g.Supplier+"|"+g.Warehouse+"|"+g.Currency] = true
		want += g.Quantity * g.Cost
	}
	if len(*out.Records) != len(groups) || len(groups) < 2 {
		t.Fatalf("%d purchases for %d groups", len(*out.Records), len(groups))
	}
	var got, lines int64
	for _, id := range *out.Records {
		p := record(t, s, id)
		if p.Status != "draft" || p.Supplier == "" || len(objects(p.Data, "lines")) == 0 {
			t.Fatalf("purchase %+v", p)
		}
		got += num(p.Data, "total")
		lines += int64(len(objects(p.Data, "lines")))
		var n int64
		_ = s.db.QueryRow(`SELECT count(*) FROM purchase_lines WHERE purchase_id=?`, id).Scan(&n)
		if n != int64(len(objects(p.Data, "lines"))) {
			t.Fatalf("projected %d lines of %d", n, len(objects(p.Data, "lines")))
		}
	}
	if got != want || lines != int64(len(chosen)) {
		t.Fatalf("totals %d want %d, lines %d want %d", got, want, lines, len(chosen))
	}
}

func TestCreatePurchasesAllOrNothing(t *testing.T) {
	s, _ := testStore(t)
	chosen := lowPairs(t, s)
	var before int64
	_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND kind='purchases'`).Scan(&before)
	bad := append(append([]Suggestion{}, chosen...), Suggestion{Product: "harbor-product-none", Warehouse: chosen[0].Warehouse, Quantity: 5})
	_, e := s.execute(actor("lin"), "replenishment", "", Command{ID: newID("test"), Action: "create-purchases", Fields: fields("lines", suggestionLines(bad))})
	p, ok := e.(*Problem)
	if !ok || p.Status != 422 || p.Fields[lineKey(len(bad), "product")] == "" {
		t.Fatalf("%v", e)
	}
	var after int64
	_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND kind='purchases'`).Scan(&after)
	if after != before {
		t.Fatalf("a refused command created %d purchases", after-before)
	}
	// Another role may not create them.
	_, e = s.execute(actor("sam"), "replenishment", "", Command{ID: newID("test"), Action: "create-purchases", Fields: fields("lines", suggestionLines(chosen))})
	mustError(t, e, "forbidden")
}

func TestPurchaseOverLimitNeedsFinance(t *testing.T) {
	s, base := listServer(t)
	chosen := lowPairs(t, s)
	one := chosen[:1]
	out, e := s.execute(actor("lin"), "replenishment", "", Command{ID: newID("test"), Action: "create-purchases", Fields: fields("lines", suggestionLines(one))})
	if e != nil {
		t.Fatal(e)
	}
	p := record(t, s, (*out.Records)[0])
	// Make the lines over NOK 250 000.
	line := one[0]
	big := Object{"product": line.Product, "quantity": 100, "cost": 500000, "due": ""}
	p = command(t, s, "lin", p, "set-lines", fields("lines", encoded([]Object{big})))
	if !truthy(p.Data, "overlimit") {
		t.Fatal("not flagged over the limit")
	}
	p = command(t, s, "lin", p, "submit", nil)
	view := func() Object {
		_, body := httpGetBody(t, base, "lin", "purchases/"+p.ID)
		var all map[string]any
		if e := json.Unmarshal([]byte(body), &all); e != nil {
			t.Fatal(e)
		}
		return Object(all["view"].(map[string]any))
	}
	steps := objects(objectOf(view(), "approval"), "steps")
	if len(steps) != 2 || str(steps[0], "role") != "manager" || str(steps[1], "role") != "finance" {
		t.Fatalf("steps %v", steps)
	}
	// The requester cannot decide; Priya cannot go first; Taylor then Priya.
	_, e = s.execute(actor("lin"), "purchases", p.ID, Command{ID: newID("test"), Action: "approve", Revision: p.Revision, Fields: fields("reason", "Own")})
	mustError(t, e, "forbidden")
	_, e = s.execute(actor("priya"), "purchases", p.ID, Command{ID: newID("test"), Action: "approve", Revision: p.Revision, Fields: fields("reason", "First")})
	mustError(t, e, "notASeat")
	p = command(t, s, "taylor", p, "approve", fields("reason", "Reviewed"))
	if p.Status != "awaiting approval" {
		t.Fatalf("one step of two: %s", p.Status)
	}
	p = command(t, s, "priya", p, "approve", fields("reason", "Over the limit, reviewed"))
	if p.Status != "approved" {
		t.Fatalf("both steps: %s", p.Status)
	}
	// A small purchase needs the manager only.
	out, e = s.execute(actor("lin"), "replenishment", "", Command{ID: newID("test"), Action: "create-purchases", Fields: fields("lines", suggestionLines(chosen[1:2]))})
	if e != nil {
		t.Fatal(e)
	}
	small := command(t, s, "lin", record(t, s, (*out.Records)[0]), "set-lines", fields("lines", encoded([]Object{{"product": chosen[1].Product, "quantity": 2, "cost": 1000}})))
	small = command(t, s, "lin", small, "submit", nil)
	if n := len(objects(objectOf(small.Data, "approval"), "steps")); n != 1 {
		t.Fatalf("a small purchase has %d steps", n)
	}
}

func TestOneLinePurchaseKeepsOldKeys(t *testing.T) {
	s, _ := testStore(t)
	p := placedPurchase(t, s, approvedOrder(t, s))
	if str(p.Data, "product") == "" || num(p.Data, "quantity") != 40 || num(p.Data, "cost") != 140000 || p.Data["received"] == nil {
		t.Fatalf("old keys: %v", p.Data)
	}
	var n, q int64
	if e := s.db.QueryRow(`SELECT count(*), sum(quantity) FROM purchase_lines WHERE purchase_id=?`, p.ID).Scan(&n, &q); e != nil || n != 1 || q != 40 {
		t.Fatalf("lines %d quantity %d %v", n, q, e)
	}
	// A draft with two lines drops them, and a receive without a line is refused.
	draft := command(t, s, "lin", record(t, s, p.ID), "cancel-remainder", fields("reason", "x"))
	_ = draft
	multi := Object{"lines": []Object{{"id": "a", "product": "x", "quantity": 1}, {"id": "b", "product": "y", "quantity": 2}}}
	r := record(t, s, p.ID)
	r.Data["lines"] = multi["lines"]
	r.Status = "placed"
	if e := saveRecord(s.db, &r); e != nil {
		t.Fatal(e)
	}
	_, e := s.execute(actor("sam"), "purchases", r.ID, Command{ID: newID("test"), Action: "receive", Revision: r.Revision, Fields: fields("quantity", "1", "warehouse", "harbor-warehouse-0", "reason", "x")})
	mustError(t, e, "validation")
}
