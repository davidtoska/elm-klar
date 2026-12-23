package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

// receivedPurchase is Lin's purchase of 40 kits at NOK 1 400, received in full.
func receivedPurchase(t *testing.T, s *Store) Record {
	t.Helper()
	p := placedPurchase(t, s, approvedOrder(t, s))
	return command(t, s, "sam", p, "receive", fields("quantity", "40", "damaged", "0", "warehouse", "harbor-warehouse-0", "reason", "Forty kits counted"))
}

func supplierInvoiceOf(t *testing.T, s *Store, p Record, ref string, pairs ...string) Record {
	t.Helper()
	f := fields(append([]string{"purchase", p.ID, "reference", ref, "currency", "NOK"}, pairs...)...)
	out, e := s.execute(actor("priya"), "invoices", "", Command{ID: newID("test"), Action: "create", Fields: f})
	if e != nil {
		t.Fatal(e)
	}
	return record(t, s, out.Record)
}

func run(s *Store, who string, r Record, action string, f map[string]string) error {
	_, e := s.execute(actor(who), r.Kind, r.ID, Command{ID: newID("test"), Action: action, Revision: r.Revision, Fields: f})
	return e
}

func codesOf(r Record) string {
	list, _ := r.Data["codes"].([]any)
	out := []string{}
	for _, c := range list {
		out = append(out, c.(string))
	}
	return strings.Join(out, ",")
}

var because = fields("reason", "Checked against the receipt")

func TestMatchWithinTolerance(t *testing.T) {
	s, _ := testStore(t)
	p := receivedPurchase(t, s)
	// 1 401 against 1 400: 0.07 percent and NOK 40 in all.
	invoice := command(t, s, "priya", supplierInvoiceOf(t, s, p, "N-1", "quantity", "40", "price", "140100"), "match", because)
	if invoice.Status != "matched" || str(invoice.Data, "variance") != "" {
		t.Fatalf("%s %v", invoice.Status, invoice.Data)
	}
	if got := purchaseLinesWithIDs(record(t, s, p.ID))[0]; num(got, "invoiced") != 40 {
		t.Fatalf("the purchase line was not marked invoiced: %v", got)
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatal(broken)
	}
}

func TestMatchPriceVarianceDisputes(t *testing.T) {
	s, _ := testStore(t)
	invoice := command(t, s, "priya", supplierInvoiceOf(t, s, receivedPurchase(t, s), "N-2", "quantity", "40", "price", "144340"), "match", because)
	if invoice.Status != "disputed" || codesOf(invoice) != "priceVariance" || str(invoice.Data, "variance") != "price" {
		t.Fatalf("%s %v", invoice.Status, invoice.Data)
	}
	mustError(t, run(s, "priya", invoice, "pay", fields("amount", "100", "reason", "Too early")), "transition")
	quantity := command(t, s, "priya", supplierInvoiceOf(t, s, record(t, s, invoice.Parent), "N-3", "quantity", "41", "price", "140000"), "match", because)
	if quantity.Status != "disputed" || codesOf(quantity) != "quantityOverReceived" {
		t.Fatalf("%s %v", quantity.Status, quantity.Data)
	}
	mustError(t, run(s, "priya", quantity, "accept-variance", because), "evidenceMissing")
}

func TestMatchPartialInvoice(t *testing.T) {
	s, _ := testStore(t)
	p := receivedPurchase(t, s)
	command(t, s, "priya", supplierInvoiceOf(t, s, p, "N-4", "quantity", "25", "price", "140000"), "match", because)
	// Without quantity and price the next invoice covers the 15 that are left.
	rest := supplierInvoiceOf(t, s, p, "N-5")
	if lines := objects(rest.Data, "lines"); len(lines) != 1 || num(lines[0], "quantity") != 15 || num(rest.Data, "total") != 15*140000 {
		t.Fatalf("%v", rest.Data)
	}
	over := supplierInvoiceOf(t, s, p, "N-6", "quantity", "16", "price", "140000")
	if got := command(t, s, "priya", over, "match", because); got.Status != "disputed" {
		t.Fatalf("16 of 15 left was %s", got.Status)
	}
	command(t, s, "priya", rest, "match", because)
	_, e := s.execute(actor("priya"), "invoices", "", Command{ID: newID("test"), Action: "create", Fields: fields("purchase", p.ID, "reference", "N-7", "currency", "NOK")})
	mustError(t, e, "validation")
}

func TestUnorderedFreightWithinTolerance(t *testing.T) {
	s, _ := testStore(t)
	p := receivedPurchase(t, s)
	if got := command(t, s, "priya", supplierInvoiceOf(t, s, p, "N-8", "quantity", "10", "price", "140000", "freight", "150000"), "match", because); got.Status != "matched" {
		t.Fatalf("freight of NOK 1 500: %s", got.Status)
	}
	got := command(t, s, "priya", supplierInvoiceOf(t, s, p, "N-9", "quantity", "10", "price", "140000", "freight", "150100"), "match", because)
	if got.Status != "disputed" || codesOf(got) != "unorderedCharge" {
		t.Fatalf("%s %v", got.Status, got.Data)
	}
	if got = command(t, s, "priya", got, "accept-variance", because); got.Status != "matched" {
		t.Fatalf("accepted freight: %s", got.Status)
	}
}

func TestAcceptVarianceNeedsManagerWhenLarge(t *testing.T) {
	s, _ := testStore(t)
	p := receivedPurchase(t, s)
	// 40 x NOK 43 = NOK 1 720: over the tolerance and under five times it: finance alone.
	small := command(t, s, "priya", supplierInvoiceOf(t, s, p, "N-10", "quantity", "20", "price", "144300"), "match", because)
	mustError(t, run(s, "taylor", small, "accept-variance", because), "reviewRequired")
	if got := command(t, s, "priya", small, "accept-variance", because); got.Status != "matched" {
		t.Fatalf("small variance: %s", got.Status)
	}
	// 20 x NOK 200 = NOK 4 000: a manager after finance.
	large := command(t, s, "priya", supplierInvoiceOf(t, s, p, "N-11", "quantity", "20", "price", "160000"), "match", because)
	mustError(t, run(s, "taylor", large, "accept-variance", because), "reviewRequired")
	large = command(t, s, "priya", large, "accept-variance", because)
	if large.Status != "disputed" || str(large.Data, "varianceRequestedBy") != "priya" {
		t.Fatalf("%s %v", large.Status, large.Data)
	}
	mustError(t, run(s, "priya", large, "accept-variance", because), "reviewRequired")
	if large = command(t, s, "taylor", large, "accept-variance", because); large.Status != "matched" || num(large.Data, "acceptedVariance") != 400000 {
		t.Fatalf("%s %v", large.Status, large.Data)
	}
}

func TestVoidDuplicate(t *testing.T) {
	s, _ := testStore(t)
	p := receivedPurchase(t, s)
	first := supplierInvoiceOf(t, s, p, "N-12", "quantity", "10", "price", "140000")
	second := supplierInvoiceOf(t, s, p, "N-12", "quantity", "10", "price", "140000")
	mustError(t, run(s, "priya", first, "void-duplicate", because), "notDuplicate")
	mustError(t, run(s, "priya", second, "match", because), "duplicateInvoice")
	mustError(t, run(s, "priya", second, "accept-variance", because), "duplicateInvoice")
	if got := command(t, s, "priya", second, "void-duplicate", because); got.Status != "voided" {
		t.Fatalf("%s", got.Status)
	}
	if got := command(t, s, "priya", first, "match", because); got.Status != "matched" {
		t.Fatalf("the original: %s", got.Status)
	}
}

func TestSettlementNeverExceedsTotal(t *testing.T) {
	s, _ := testStore(t)
	invoice := command(t, s, "priya", supplierInvoiceOf(t, s, receivedPurchase(t, s), "N-13", "quantity", "10", "price", "140000"), "match", because)
	mustError(t, run(s, "priya", invoice, "pay", fields("amount", "1400001", "reason", "One øre too much")), "validation")
	invoice = command(t, s, "priya", invoice, "pay", fields("amount", "400000", "reason", "First part"))
	if invoice.Status != "partially settled" {
		t.Fatalf("%s", invoice.Status)
	}
	mustError(t, run(s, "priya", invoice, "pay", fields("amount", "1000001", "reason", "Over the rest")), "validation")
	if invoice = command(t, s, "priya", invoice, "pay", fields("amount", "1000000", "reason", "The rest")); invoice.Status != "settled" {
		t.Fatalf("%s", invoice.Status)
	}
}

func TestMatchLinesAndRoles(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	// A six-line invoice where one line differs: exactly that line carries a code.
	var id string
	rows, e := recordsWhere(s.db, `org='harbor' AND kind='invoices' AND status='issued' AND json_extract(data,'$.variance')='price' ORDER BY id`)
	if e != nil || len(rows) == 0 {
		t.Fatalf("the seed has no price variance: %v", e)
	}
	id = rows[0].ID
	purchase := record(t, s, rows[0].Parent)
	m, e := matchInvoice(s.db, rows[0], purchase)
	if e != nil {
		t.Fatal(e)
	}
	toned := 0
	for _, l := range m.Lines {
		if len(l.Codes) > 0 {
			toned++
		}
	}
	if toned != 1 || len(m.Lines) != len(objects(rows[0].Data, "lines")) {
		t.Fatalf("%d of %d lines differ: %+v", toned, len(m.Lines), m)
	}
	for who, status := range map[string]int{"priya": 200, "taylor": 200, "ellis": 200, "morgan": 200, "sam": 403, "lin": 403, "drew": 403, "casey": 403} {
		client := clientFor(t, server.URL, who, "harbor")
		response := httpCall(t, client, "GET", server.URL+"/api/v1/scope/harbor/"+who+"/settings/matching", nil)
		if text := bodyText(t, response); response.StatusCode != status || (status == 200 && !strings.Contains(text, `"pricePercentBp":200`)) {
			t.Errorf("%s reads the tolerances: %d %s", who, response.StatusCode, text)
		}
	}
	for _, who := range []string{"morgan", "noor", "lin", "sam", "alex", "jamie", "ellis", "drew"} {
		if e := run(s, who, rows[0], "match", because); e == nil {
			t.Errorf("%s matched an invoice", who)
		}
		if e := run(s, who, record(t, s, id), "dispute", fields("reasonCode", "other", "reason", "No")); e == nil {
			t.Errorf("%s disputed an invoice", who)
		}
	}
	disputed := command(t, s, "priya", rows[0], "match", because)
	if disputed.Status != "disputed" {
		t.Fatalf("%s", disputed.Status)
	}
}

// TestCreateInvoicesBulk: the invoice made from an order carries its VAT, due date and lines, and a
// second run refuses the order by name.
func TestCreateInvoicesBulk(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	ready, e := recordsWhere(s.db, `org='harbor' AND kind='orders' AND status='fulfilled' AND json_extract(data,'$.financial')='not invoiced' ORDER BY id LIMIT 2`)
	if e != nil || len(ready) == 0 {
		t.Fatalf("no order to invoice: %d %v", len(ready), e)
	}
	ids := []string{}
	for _, r := range ready {
		ids = append(ids, r.ID)
	}
	priya := clientFor(t, server.URL, "priya", "harbor")
	body := bodyText(t, httpCall(t, priya, "POST", server.URL+"/api/v1/orders/bulk/invoice", Object{"id": "bulk-invoice-20", "ids": ids}))
	if !strings.Contains(body, `"refused":0`) {
		t.Fatal(body)
	}
	again := bodyText(t, httpCall(t, priya, "POST", server.URL+"/api/v1/orders/bulk/invoice", Object{"id": "bulk-invoice-21", "ids": ids}))
	if !strings.Contains(again, `"done":0`) {
		t.Fatal(again)
	}
	made, e := recordsWhere(s.db, `org='harbor' AND kind='invoices' AND parent=?`, ids[0])
	if e != nil || len(made) != 1 {
		t.Fatalf("%d invoices %v", len(made), e)
	}
	d := made[0].Data
	if num(d, "gross") != num(d, "total")+num(d, "vat") || str(d, "due") == "" || len(objects(d, "lines")) == 0 {
		t.Fatalf("%v", d)
	}
}
