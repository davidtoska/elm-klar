package main

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

func TestImportMappingAndAmbiguousNumbers(t *testing.T) {
	for _, c := range []struct {
		text, format string
		want         int64
	}{
		{"210000", "", 210000}, {"1,234", "", 0}, {"2100", "auto", 210000}, {"2 100,50", "auto", 210050}, {"2\u00a0100.5", "auto", 210050},
		{"1.234,50", "auto", 123450}, {"1,234.50", "auto", 123450}, {"1.234", "auto", 0}, {"1,234", "auto", 0},
		{"1.234", "comma", 123400}, {"1,234", "point", 123400}, {"1,234", "comma", 0}, {"1.234", "point", 0}, {"-5", "auto", 0}, {"12,5 kr", "comma", 0}, {"", "comma", 0},
	} {
		if got, problem := importPrice(c.text, c.format); got != c.want || (problem == "") != (c.want > 0) {
			t.Errorf("%q as %q: %d %s", c.text, c.format, got, problem)
		}
	}
	s, _ := testStore(t)
	file := "Varenummer;Beskrivelse;Ny pris\nKIT-0000;Dock Pro kit;2.150\nKIT-0002;\"Arm; long\";6200,00\n"
	create := func(who, format, price string) (Record, error) {
		out, e := s.execute(actor(who), "imports", "", Command{ID: newID("test"), Action: "create", Fields: fields("csv", file, "sku-column", "varenummer", "price-column", price, "number-format", format)})
		if e != nil {
			return Record{}, e
		}
		return record(t, s, out.Record), nil
	}
	_, e := create("lin", "auto", "Ny pris")
	mustError(t, e, "validation")
	if p := e.(*Problem); len(p.Fields) != 1 || !strings.Contains(p.Fields["row:2"], "2.150") {
		t.Fatalf("the ambiguous number is named on its row: %v", p.Fields)
	}
	_, e = create("lin", "comma", "Pris")
	mustError(t, e, "validation")
	if p := e.(*Problem); p.Fields["price-column"] == "" {
		t.Fatalf("a column the file does not have: %v", p.Fields)
	}
	for _, who := range []string{"sam", "riley", "noor", "ellis"} {
		if _, e = create(who, "comma", "Ny pris"); e == nil {
			t.Errorf("%s prepared an import", who)
		}
	}
	plan, e := create("lin", "comma", "Ny pris")
	if e != nil {
		t.Fatal(e)
	}
	if rows := objects(plan.Data, "rows"); len(rows) != 2 || num(rows[0], "after") != 215000 || num(rows[1], "after") != 620000 || num(rows[1], "row") != 3 {
		t.Fatalf("the plan: %v", rows)
	}
	// One row is left out: its price stays, and it is not part of the finished import.
	arm := record(t, s, "harbor-product-002")
	_, e = s.execute(actor("lin"), "imports", plan.ID, Command{ID: newID("test"), Action: "exclude-rows", Revision: plan.Revision, Fields: fields("rows", "[2,3]")})
	mustError(t, e, "validation")
	plan = command(t, s, "lin", plan, "exclude-rows", fields("rows", "[3]"))
	plan = command(t, s, "lin", plan, "commit", fields("reason", "New agreement with the factory."))
	if rows := objects(plan.Data, "rows"); plan.Status != "committed" || len(rows) != 1 || num(plan.Data, "leftOut") != 1 {
		t.Fatalf("the finished import: %s %v", plan.Status, rows)
	}
	if now := record(t, s, arm.ID); num(now.Data, "price") != num(arm.Data, "price") || now.Revision != arm.Revision {
		t.Error("the row that was left out changed its product")
	}
	price, _, e := resolvePrice(s.db, "harbor", "", "harbor-product-dock", todayString())
	if e != nil || price.Price != 215000 || num(record(t, s, "harbor-product-dock").Data, "price") != 215000 {
		t.Errorf("the standard list has the new price: %+v %v", price, e)
	}
}

// An import is held to the approval policies of a price change.
func TestImportNeedsTheApprovalOfAPriceChange(t *testing.T) {
	s, _ := testStore(t)
	dock := record(t, s, "harbor-product-dock")
	cost := num(dock.Data, "cost")
	prepare := func(price int64) (Record, error) {
		out, e := s.execute(actor("lin"), "imports", "", Command{ID: newID("test"), Action: "create", Fields: fields("csv", fmt.Sprintf("sku,price,currency\nKIT-0000,%d,NOK\n", price))})
		if e != nil {
			return Record{}, e
		}
		return record(t, s, out.Record), nil
	}
	_, e := prepare(cost - 100)
	mustError(t, e, "validation")
	plan, e := prepare(cost + 10000) // from 2 000,00: far over 10 % down
	if e != nil {
		t.Fatal(e)
	}
	for _, who := range []string{"lin", "morgan"} {
		_, e = s.execute(actor(who), "imports", plan.ID, Command{ID: newID("test"), Action: "commit", Revision: plan.Revision, Fields: fields("reason", "Sale")})
		mustError(t, e, "approvalNeeded")
	}
	if done := command(t, s, "noor", plan, "commit", fields("reason", "Agreed for the campaign.")); done.Status != "committed" {
		t.Fatal(done.Status)
	}
}

// A file of 20 000 rows: read, reviewed and committed in one go. Skipped with -short.
func TestImportTwentyThousandRows(t *testing.T) {
	if testing.Short() {
		t.Skip("20 000 products")
	}
	s, _ := testStore(t)
	tx, e := s.db.Begin()
	if e != nil {
		t.Fatal(e)
	}
	var file strings.Builder
	file.WriteString("sku;price\n")
	for i := range 20_000 {
		r := Record{Org: "harbor", Kind: "products", Title: fmt.Sprintf("Bulk part %d", i), Status: "active", Data: Object{"sku": fmt.Sprintf("BULK-%05d", i), "price": 10000, "cost": 5000, "currency": "NOK"}}
		if e = insertRecord(tx, &r); e != nil {
			t.Fatal(e)
		}
		fmt.Fprintf(&file, "BULK-%05d;%d,50\n", i, 101+i%9)
	}
	if e = tx.Commit(); e != nil {
		t.Fatal(e)
	}
	start := time.Now()
	out, e := s.execute(actor("lin"), "imports", "", Command{ID: newID("test"), Action: "create", Fields: fields("csv", file.String(), "sku-column", "sku", "price-column", "price", "number-format", "auto")})
	if e != nil {
		t.Fatal(e)
	}
	prepared := time.Since(start)
	plan := record(t, s, out.Record)
	if num(plan.Data, "count") != 20_000 {
		t.Fatal(plan.Data["count"])
	}
	start = time.Now()
	plan = command(t, s, "lin", plan, "commit", fields("reason", "The yearly list."))
	t.Logf("prepared in %s, committed in %s", prepared, time.Since(start))
	var changed int
	if e = s.db.QueryRow(`SELECT count(*) FROM prices WHERE org='harbor' AND valid_from=? AND product IN (SELECT id FROM records WHERE org='harbor' AND kind='products' AND number LIKE 'BULK-%')`, todayString()).Scan(&changed); e != nil || changed != 20_000 {
		t.Fatalf("%d prices on the list, %v", changed, e)
	}
	_, e = s.execute(actor("lin"), "imports", "", Command{ID: newID("test"), Action: "create", Fields: fields("csv", file.String()+"BULK-X;1\n", "sku-column", "sku", "price-column", "price", "number-format", "auto")})
	mustError(t, e, "validation")
}
