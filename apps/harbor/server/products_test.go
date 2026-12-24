package main

import (
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"
)

const testLeaf = "harbor-cat-2-1-1" // Docks and hubs / Docking stations / USB-C docks

func createProduct(s *Store, who string, f map[string]string) (Outcome, error) {
	return s.execute(actor(who), "products", "", Command{ID: newID("test"), Action: "create", Fields: f})
}

func TestCategoryTreeCounts(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	client := clientFor(t, server.URL, "morgan", "harbor")
	base := server.URL + "/api/v1/scope/harbor/morgan/"
	var tree struct {
		Items []categoryNode
		Total int
	}
	if code := getJSON(t, client, base+"categories", &tree); code != 200 || len(tree.Items) != 90 {
		t.Fatalf("%d, %d categories", code, len(tree.Items))
	}
	children := map[string]int{}
	tops := 0
	for _, n := range tree.Items {
		if n.Parent == "" {
			tops += n.Count
		}
		children[n.Parent] += n.Count
		if n.NameNB == "" || n.NameEN == "" {
			t.Fatalf("a category without a name: %+v", n)
		}
	}
	if tops != tree.Total {
		t.Fatalf("the top categories hold %d of %d products", tops, tree.Total)
	}
	// Every branch counts what its children count, and the list of the branch agrees.
	for i, n := range tree.Items {
		if sum, ok := children[n.ID]; ok && sum != n.Count {
			t.Fatalf("%s counts %d, its children %d", n.Path, n.Count, sum)
		}
		if i%7 != 0 {
			continue
		}
		var list struct{ Total int }
		if code := getJSON(t, client, base+"products?branch="+n.ID, &list); code != 200 || list.Total != n.Count {
			t.Fatalf("%s: list %d %d, tree %d", n.Path, code, list.Total, n.Count)
		}
	}
	var none struct{ Total int }
	if getJSON(t, client, base+"products?branch=nowhere", &none); none.Total != 0 {
		t.Fatalf("an unknown category lists %d products", none.Total)
	}
	for who, want := range map[string]int{"sam": 200, "ellis": 200, "drew": 403, "riley": 403, "casey": 403} {
		var ignored any
		if code := getJSON(t, clientFor(t, server.URL, who, "harbor"), server.URL+"/api/v1/scope/harbor/"+who+"/categories", &ignored); code != want {
			t.Errorf("%s reads the categories: %d", who, code)
		}
	}
}

func TestProductEditAndDiscontinue(t *testing.T) {
	s, _ := testStore(t)
	good := func(pairs ...string) map[string]string {
		f := fields("title", "Fjord dock mini", "sku", "dck-mini", "category", testLeaf, "price", "129000", "cost", "90000", "currency", "NOK", "packSize", "4", "supplier", "harbor-supplier-north", "tags", `["usb-c","new"]`, "reorder", `[{"warehouse":"harbor-warehouse-0","point":12,"quantity":40}]`)
		for i := 0; i < len(pairs); i += 2 {
			f[pairs[i]] = pairs[i+1]
		}
		return f
	}
	// Every problem is reported at once, on its field.
	_, e := createProduct(s, "lin", good("sku", "KIT-0000", "category", "harbor-cat-2", "price", "0", "ean", "1234567890123", "vatBp", "1300"))
	mustError(t, e, "validation")
	for _, key := range []string{"sku", "category", "price", "ean", "vatBp"} {
		if e.(*Problem).Fields[key] == "" {
			t.Errorf("no problem on %s: %v", key, e.(*Problem).Fields)
		}
	}
	_, e = createProduct(s, "lin", good("reorder", `[{"warehouse":"harbor-warehouse-0","point":1,"quantity":0},{"warehouse":"harbor-warehouse-0","point":1,"quantity":5}]`))
	mustError(t, e, "validation")
	if f := e.(*Problem).Fields; f["reorder.0.quantity"] == "" || f["reorder.1.warehouse"] == "" {
		t.Fatalf("reorder rows: %v", f)
	}
	for _, who := range []string{"morgan", "noor", "sam", "priya", "ellis", "drew", "riley", "casey"} {
		if _, e = createProduct(s, who, good()); e == nil || e.(*Problem).Status != 403 {
			t.Errorf("%s creates a product: %v", who, e)
		}
	}
	out, e := createProduct(s, "lin", good())
	if e != nil {
		t.Fatal(e)
	}
	p := record(t, s, out.Record)
	if str(p.Data, "sku") != "DCK-MINI" || str(p.Data, "category") != "Docks and hubs / Docking stations / USB-C docks" || !validEAN(str(p.Data, "ean")) || num(p.Data, "vatBp") != 2500 {
		t.Fatalf("created %#v", p.Data)
	}
	price := func() int64 {
		r, _, e := resolvePrice(s.db, "harbor", "", p.ID, todayString())
		if e != nil {
			t.Fatal(e)
		}
		return r.Price
	}
	if price() != 129000 {
		t.Fatalf("the standard list says %d", price())
	}
	// An edit keeps its own SKU, moves the number with it, and writes the price into the list.
	p = command(t, s, "taylor", p, "edit", good("sku", "DCK-MINI-2", "price", "139000"))
	var number string
	if e = s.db.QueryRow(`SELECT number FROM records WHERE id=?`, p.ID).Scan(&number); e != nil || number != "DCK-MINI-2" || price() != 139000 {
		t.Fatalf("edited: %q %d %v", number, price(), e)
	}
	// Another product may not take its SKU or EAN; a substitute is another active product.
	_, e = createProduct(s, "lin", good("sku", "DCK-MINI-2", "ean", str(p.Data, "ean")))
	mustError(t, e, "validation")
	if f := e.(*Problem).Fields; f["sku"] == "" || f["ean"] == "" {
		t.Fatalf("duplicates: %v", f)
	}
	for _, ids := range []string{`["` + p.ID + `"]`, `["harbor-product-001"]`, `["harbor-product-dock","harbor-product-dock"]`, `["harbor-customer-beacon"]`, `{}`} {
		_, e = s.execute(actor("lin"), "products", p.ID, Command{ID: newID("test"), Action: "set-substitutes", Revision: p.Revision, Fields: fields("substitutes", ids)})
		mustError(t, e, "validation")
	}
	p = command(t, s, "lin", p, "discontinue", fields("reason", "Replaced by the larger dock.", "substitute", "harbor-product-dock"))
	if p.Status != "discontinued" || strings.Join(substitutesOf(p.Data), "") != "harbor-product-dock" {
		t.Fatalf("discontinued %#v", p)
	}
	_, e = s.execute(actor("lin"), "products", p.ID, Command{ID: newID("test"), Action: "discontinue", Revision: p.Revision, Fields: fields("reason", "Again.")})
	mustError(t, e, "transition")
	// It cannot be offered any more, and the message on the line says what to offer instead.
	quote, e := s.execute(actor("morgan"), "quotations", "", Command{ID: newID("test"), Action: "create", Fields: fields("customer", "harbor-customer-beacon")})
	if e != nil {
		t.Fatal(e)
	}
	q := record(t, s, quote.Record)
	_, e = s.execute(actor("morgan"), "quotations", q.ID, Command{ID: newID("test"), Action: "set-lines", Revision: q.Revision, Fields: fields("lines", fmt.Sprintf(`[{"product":%q,"site":"site-01","quantity":1}]`, p.ID))})
	mustError(t, e, "validation")
	if m := e.(*Problem).Fields["lines.1.product"]; !strings.Contains(m, "is discontinued") || !strings.Contains(m, "Dock Pro kit") {
		t.Fatalf("the line says %q", m)
	}
	// Nor replenished: no suggestion names it although it has none in stock.
	list, e := suggestions(s.db, actor("lin"), p.ID, "", "")
	if e != nil || len(list) != 0 {
		t.Fatalf("suggested after it was discontinued: %v %v", list, e)
	}
}

func TestProductViewStockPerWarehouse(t *testing.T) {
	s, _ := testStore(t)
	dock := record(t, s, "harbor-product-dock")
	dock = command(t, s, "lin", dock, "set-reorder", fields("reorder", `[{"warehouse":"harbor-warehouse-0","point":100,"quantity":60}]`))
	view, e := productView(s.db, actor("lin"), dock)
	if e != nil {
		t.Fatal(e)
	}
	stock := view["stock"].([]any)
	if len(stock) != 1 {
		t.Fatalf("the dock is in %d warehouses", len(stock))
	}
	level := stock[0].(stockLevelRow)
	if level.OnHand != 80 || level.Available != 80 || level.Point != 100 || !level.Below {
		t.Fatalf("level %+v", level)
	}
	if view["cost"] != int64(133000) || len(view["months"].([]Object)) != 12 {
		t.Fatalf("view %v", view)
	}
	current := 0
	for _, p := range view["prices"].([]any) {
		if p.(Object)["current"] == true {
			current++
		}
	}
	if current != 3 {
		t.Fatalf("%d current prices, want one per list", current)
	}
	if c := view["category"].(Object); c["id"] != testLeaf || c["nameNb"] != "Dokker og huber / Dokkingstasjoner / USB-C-dokker" {
		t.Fatalf("category %v", c)
	}
	// The audit row carries the old and the new points.
	entries, e := auditEntries(s.db, "harbor", dock.ID, 1)
	if e != nil || entries[0].Action != "set-reorder" || !strings.Contains(string(entries[0].Detail), "100 / 60") {
		t.Fatalf("audit %+v %v", entries, e)
	}
	// A warehouse member sees their own warehouses and no cost.
	if view, e = productView(s.db, actor("ingrid"), dock); e != nil || view["cost"] != nil || len(view["stock"].([]any)) != 0 {
		t.Fatalf("Ingrid reads %v %v", view["stock"], e)
	}
	// The order for the dock shows as demand with what is reserved for it.
	order := approvedOrder(t, s)
	view, e = productView(s.db, actor("morgan"), dock)
	if e != nil {
		t.Fatal(e)
	}
	var open, covered int64
	for _, d := range view["demand"].([]any) {
		if d.(Object)["id"] == order.ID {
			open += d.(Object)["quantity"].(int64)
			covered += d.(Object)["covered"].(int64)
		}
	}
	if open != 120 || covered != 80 {
		t.Fatalf("demand %d, covered %d", open, covered)
	}
	if len(view["supply"].([]any)) != 0 {
		t.Fatal("sales reads purchases")
	}
}
