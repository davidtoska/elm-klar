package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func testStore(t *testing.T) (*Store, string) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "test.sqlite")
	s, e := openStore(path)
	if e != nil {
		t.Fatal(e)
	}
	if e = s.seed(); e != nil {
		t.Fatal(e)
	}
	t.Cleanup(func() { s.db.Close() })
	return s, path
}
func actor(id string) Actor {
	for _, a := range personas {
		if a.ID == id {
			a.Org = "harbor"
			if a.Scope != "" {
				a.Scope = "harbor-" + a.Scope
			}
			return a
		}
	}
	panic(id)
}
func record(t *testing.T, s *Store, id string) Record {
	t.Helper()
	r, e := getRecord(s.db, "harbor", id)
	if e != nil {
		t.Fatal(e)
	}
	return r
}
func command(t *testing.T, s *Store, who string, r Record, action string, fields map[string]string) Record {
	t.Helper()
	out, e := s.execute(actor(who), r.Kind, r.ID, Command{ID: newID("test"), Action: action, Revision: r.Revision, Fields: fields})
	if e != nil {
		t.Fatalf("%s %s %s: %v", who, action, r.Kind, e)
	}
	return record(t, s, out.Record)
}
func mustError(t *testing.T, e error, code string) {
	t.Helper()
	p, ok := e.(*Problem)
	if !ok || p.Code != code {
		t.Fatalf("want %s, got %#v", code, e)
	}
}
func fields(pairs ...string) map[string]string {
	out := map[string]string{}
	for i := 0; i < len(pairs); i += 2 {
		out[pairs[i]] = pairs[i+1]
	}
	return out
}
func approvedOrder(t *testing.T, s *Store) Record {
	t.Helper()
	customer := record(t, s, "harbor-customer-beacon")
	command(t, s, "morgan", customer, "edit-site", fields("site", "site-12", "contact", "Ada, facilities", "access", "Weekdays 09:00–16:00"))
	quote := command(t, s, "morgan", record(t, s, "harbor-request-beacon"), "quote", fields("discount", "500"))
	if num(quote.Data, "total") != 22800000 {
		t.Fatalf("incorrect total: %v", quote.Data["total"])
	}
	quote = command(t, s, "morgan", quote, "submit", nil)
	quote = command(t, s, "noor", quote, "approve", fields("reason", "Reviewed all twelve sites and exact price."))
	quote = command(t, s, "morgan", quote, "send", nil)
	return command(t, s, "riley", quote, "accept", fields("reason", "Accepted for all twelve locations."))
}
func placedPurchase(t *testing.T, s *Store, order Record) Record {
	t.Helper()
	p := command(t, s, "lin", order, "purchase", fields("supplier", "harbor-supplier-north", "quantity", "40", "cost", "140000", "due", "2026-11-04"))
	p = command(t, s, "lin", p, "submit", nil)
	p = command(t, s, "taylor", p, "approve", fields("reason", "Reviewed forty units, price and deadline."))
	return command(t, s, "lin", p, "place", nil)
}

func TestJ01CommercialThroughSettlement(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	if num(order.Data, "unallocated") != 40 {
		t.Fatal("initial reservation must be 80")
	}
	var reserved int64
	if e := s.db.QueryRow(`SELECT sum(quantity) FROM reservations WHERE order_id=?`, order.ID).Scan(&reserved); e != nil || reserved != 80 {
		t.Fatalf("reserved %d: %v", reserved, e)
	}
	p := placedPurchase(t, s, order)
	command(t, s, "sam", p, "receive", fields("quantity", "40", "damaged", "0", "warehouse", "harbor-warehouse-0", "reason", "Counted forty undamaged kits against supplier delivery."))
	order = command(t, s, "sam", record(t, s, order.ID), "reserve", nil)
	if num(order.Data, "unallocated") != 0 {
		t.Fatal("all stock must now be allocated")
	}
	project := command(t, s, "alex", order, "project", nil)
	tasks, e := recordsWhere(s.db, `org='harbor' AND kind='work-items' AND parent=? ORDER BY id`, project.ID)
	if e != nil || len(tasks) != 12 {
		t.Fatalf("project tasks: %d %v", len(tasks), e)
	}
	for i, task := range tasks {
		day := 6 + i/2
		team := "installation-a"
		if i%2 == 1 {
			team = "installation-b"
		}
		command(t, s, "alex", task, "book", fields("resource", team, "start", fmt.Sprintf("2026-11-%02dT10:00:00+01:00", day), "end", fmt.Sprintf("2026-11-%02dT12:00:00+01:00", day), "zone", "Europe/Oslo"))
	}
	for _, line := range objects(order.Data, "lines") {
		shipment := command(t, s, "sam", record(t, s, order.ID), "shipment", fields("line", str(line, "id"), "quantity", "10"))
		shipment = command(t, s, "sam", shipment, "pack", fields("reason", "Ten kits picked and checked."))
		shipment = command(t, s, "sam", shipment, "dispatch", fields("reason", "Loaded onto local simulated carrier."))
		command(t, s, "sam", shipment, "deliver", fields("reason", "Signed by the named location contact."))
	}
	order = record(t, s, order.ID)
	if order.Status != "fulfilled" || deliveredQuantity(order) != 120 {
		t.Fatal("order must deliver exactly 120")
	}
	invoice := command(t, s, "priya", order, "invoice", nil)
	invoice = command(t, s, "priya", invoice, "match", fields("reason", "Accepted quotation and twelve delivery records reconcile."))
	invoice = command(t, s, "priya", invoice, "pay", fields("amount", "22800000", "reason", "Simulated receipt of customer funds."))
	if invoice.Status != "settled" {
		t.Fatal(invoice.Status)
	}
	if record(t, s, order.ID).Data["financial"] != "settled" {
		t.Fatal("order settlement did not reconcile")
	}
	var shipped int64
	if e = s.db.QueryRow(`SELECT -sum(quantity) FROM movements WHERE org='harbor' AND reason='Shipment dispatched'`).Scan(&shipped); e != nil || shipped != 120 {
		t.Fatalf("shipped ledger %d: %v", shipped, e)
	}
}

func TestValidationConflictAndExactReview(t *testing.T) {
	s, _ := testStore(t)
	q := command(t, s, "morgan", record(t, s, "harbor-request-beacon"), "quote", fields("discount", "500"))
	_, e := s.execute(actor("morgan"), q.Kind, q.ID, Command{ID: newID("test"), Action: "submit", Revision: q.Revision})
	mustError(t, e, "validation")
	if record(t, s, q.ID).Revision != q.Revision {
		t.Fatal("invalid submission mutated record")
	}
	command(t, s, "morgan", record(t, s, "harbor-customer-beacon"), "edit-site", fields("site", "site-12", "contact", "Ada", "access", "09–16"))
	q = command(t, s, "morgan", q, "submit", nil)
	old := q
	line := objects(q.Data, "lines")[0]
	q = command(t, s, "morgan", q, "edit-line", fields("line", str(line, "id"), "quantity", "10", "price", "210000", "discount", "500"))
	_, e = s.execute(actor("noor"), q.Kind, q.ID, Command{ID: newID("test"), Action: "approve", Revision: old.Revision, Fields: fields("reason", "Reviewed old version")})
	mustError(t, e, "conflict")
	q = command(t, s, "morgan", q, "submit", nil)
	_, e = s.db.Exec(`UPDATE memberships SET role='commercial' WHERE org='harbor' AND actor='morgan'`)
	if e != nil {
		t.Fatal(e)
	}
	_, e = s.execute(actor("morgan"), q.Kind, q.ID, Command{ID: newID("test"), Action: "approve", Revision: q.Revision, Fields: fields("reason", "Self review")})
	mustError(t, e, "independent_review")
}

func TestIdempotencyRestartAndKeyReuse(t *testing.T) {
	s, path := testStore(t)
	order := approvedOrder(t, s)
	p := command(t, s, "lin", order, "purchase", fields("supplier", "harbor-supplier-north", "quantity", "40", "cost", "140000", "due", "2026-11-04"))
	p = command(t, s, "lin", p, "submit", nil)
	p = command(t, s, "taylor", p, "approve", fields("reason", "Approved"))
	c := Command{ID: "durable-placement-key", Action: "place", Revision: p.Revision, Fields: map[string]string{}}
	first, e := s.execute(actor("lin"), p.Kind, p.ID, c)
	if e != nil {
		t.Fatal(e)
	}
	s.db.Close()
	reopened, e := openStore(path)
	if e != nil {
		t.Fatal(e)
	}
	s.db = reopened.db
	second, e := s.execute(actor("lin"), p.Kind, p.ID, c)
	if e != nil || first != second {
		t.Fatalf("replay differs: %v", e)
	}
	var n int
	_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE kind='outbox' AND parent=?`, p.ID).Scan(&n)
	if n != 1 {
		t.Fatalf("outbound effect count %d", n)
	}
	c.Fields = fields("reason", "different")
	_, e = s.execute(actor("lin"), p.Kind, p.ID, c)
	mustError(t, e, "key_reused")
}

func TestHeldStockAndPartialReceipt(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	p := placedPurchase(t, s, order)
	p = command(t, s, "sam", p, "receive", fields("quantity", "20", "damaged", "5", "warehouse", "harbor-warehouse-0", "reason", "Five crushed boxes photographed."))
	if p.Status != "partially received" || num(p.Data, "received") != 20 {
		t.Fatal("partial receipt incorrect")
	}
	command(t, s, "jamie", record(t, s, "harbor-batch-000"), "hold", fields("reason", "Quarantine opening lot"))
	shipment := command(t, s, "sam", record(t, s, order.ID), "shipment", fields("line", str(objects(order.Data, "lines")[0], "id"), "quantity", "10"))
	_, e := s.execute(actor("sam"), shipment.Kind, shipment.ID, Command{ID: newID("test"), Action: "pack", Revision: shipment.Revision, Fields: fields("reason", "Attempt held pick")})
	mustError(t, e, "stock_unavailable")
	var n int
	_ = s.db.QueryRow(`SELECT count(*) FROM movements WHERE record=?`, shipment.ID).Scan(&n)
	if n != 0 {
		t.Fatal("held goods moved")
	}
}

func TestConcurrentReservationsNeverOverallocate(t *testing.T) {
	s, _ := testStore(t)
	_, e := s.db.Exec(`UPDATE movements SET quantity=CASE WHEN id='harbor-opening-0-0' THEN 5 ELSE 0 END WHERE batch='harbor-batch-000'`)
	if e != nil {
		t.Fatal(e)
	}
	ids := []string{"harbor-order-000", "harbor-order-001"}
	for _, id := range ids {
		r := record(t, s, id)
		r.Status = "confirmed"
		r.Data["lines"] = []Object{{"id": "one", "product": "harbor-product-dock", "site": "site-01", "quantity": 5, "delivered": 0, "price": 200000, "discount": 0}}
		if e = saveRecord(s.db, &r); e != nil {
			t.Fatal(e)
		}
	}
	var wg sync.WaitGroup
	errs := make(chan error, 2)
	for _, id := range ids {
		r := record(t, s, id)
		wg.Add(1)
		go func(r Record) {
			defer wg.Done()
			_, err := s.execute(actor("sam"), r.Kind, r.ID, Command{ID: newID("test"), Action: "reserve", Revision: r.Revision})
			errs <- err
		}(r)
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		if err != nil {
			t.Fatal(err)
		}
	}
	_, reserved, e := stockBalance(s.db, "harbor", "harbor-batch-000")
	if e != nil || reserved != 5 {
		t.Fatalf("reserved %d, %v", reserved, e)
	}
}

func TestTransferSurvivesRestart(t *testing.T) {
	s, path := testStore(t)
	transfer := command(t, s, "sam", record(t, s, "harbor-batch-000"), "transfer", fields("quantity", "5", "warehouse", "harbor-warehouse-1", "reason", "Rebalance regional stock"))
	balance, _, _ := stockBalance(s.db, "harbor", "harbor-batch-000")
	if balance != 75 {
		t.Fatal(balance)
	}
	s.db.Close()
	reopened, e := openStore(path)
	if e != nil {
		t.Fatal(e)
	}
	s.db = reopened.db
	command(t, s, "sam", record(t, s, transfer.ID), "receive", fields("reason", "Five kits physically received"))
	batches, e := recordsWhere(s.db, `org='harbor' AND kind='stock' AND parent=?`, transfer.ID)
	if e != nil || len(batches) != 1 {
		t.Fatal(e)
	}
	balance, _, _ = stockBalance(s.db, "harbor", batches[0].ID)
	if balance != 5 {
		t.Fatal(balance)
	}
}

func TestCapacityDependencyAndExplicitOffsets(t *testing.T) {
	s, _ := testStore(t)
	first := record(t, s, "harbor-work-000")
	second := record(t, s, "harbor-work-004")
	first = command(t, s, "alex", first, "dependency", fields("dependency", second.ID))
	_, e := s.execute(actor("alex"), second.Kind, second.ID, Command{ID: newID("test"), Action: "dependency", Revision: second.Revision, Fields: fields("dependency", first.ID)})
	mustError(t, e, "validation")
	booking := fields("resource", "installation-a", "start", "2026-11-06T09:00:00+01:00", "end", "2026-11-06T11:00:00+01:00", "zone", "Europe/Oslo")
	command(t, s, "alex", first, "book", booking)
	_, e = s.execute(actor("alex"), second.Kind, second.ID, Command{ID: newID("test"), Action: "book", Revision: second.Revision, Fields: booking})
	mustError(t, e, "capacity")
	booking["start"] = "2026-11-07T09:00:00+02:00"
	booking["end"] = "2026-11-07T11:00:00+02:00"
	_, e = s.execute(actor("alex"), second.Kind, second.ID, Command{ID: newID("test"), Action: "book", Revision: second.Revision, Fields: booking})
	mustError(t, e, "validation")
}

func TestAIRejectsInvalidAndLateResults(t *testing.T) {
	s, _ := testStore(t)
	target := record(t, s, "harbor-order-000")
	for _, scenario := range []string{"discontinued", "wrong-total", "missing-citation", "outdated"} {
		out, e := s.execute(actor("morgan"), "ai-runs", "", Command{ID: newID("test"), Action: "create", Fields: fields("target", target.ID, "scenario", scenario, "prompt", "Prepare a recommendation")})
		if e != nil {
			t.Fatal(e)
		}
		proposal := command(t, s, "morgan", record(t, s, out.Record), "complete", nil)
		_, e = s.execute(actor("morgan"), "proposals", proposal.ID, Command{ID: newID("test"), Action: "apply", Revision: proposal.Revision, Fields: fields("reason", "Accept")})
		if e == nil {
			t.Fatal("invalid provider suggestion applied")
		}
		if record(t, s, target.ID).Revision != target.Revision {
			t.Fatal("invalid proposal changed target")
		}
	}
	out, e := s.execute(actor("morgan"), "ai-runs", "", Command{ID: newID("test"), Action: "create", Fields: fields("target", target.ID, "scenario", "correct", "prompt", "Prepare")})
	if e != nil {
		t.Fatal(e)
	}
	run := command(t, s, "morgan", record(t, s, out.Record), "cancel", fields("reason", "Stop old request"))
	_, e = s.execute(actor("morgan"), run.Kind, run.ID, Command{ID: newID("test"), Action: "complete", Revision: run.Revision})
	mustError(t, e, "transition")
}

func TestImportPlanAtomicConflictAndNumericAmbiguity(t *testing.T) {
	s, _ := testStore(t)
	c := Command{ID: newID("test"), Action: "create", Fields: fields("csv", "sku,price,currency\nKIT-0000,210000,NOK\nKIT-0002,17000,NOK\n")}
	out, e := s.execute(actor("lin"), "imports", "", c)
	if e != nil {
		t.Fatal(e)
	}
	plan := record(t, s, out.Record)
	product := record(t, s, "harbor-product-002")
	product.Data["price"] = 18000
	if e = saveRecord(s.db, &product); e != nil {
		t.Fatal(e)
	}
	_, e = s.execute(actor("lin"), plan.Kind, plan.ID, Command{ID: newID("test"), Action: "commit", Revision: plan.Revision, Fields: fields("reason", "Reviewed plan")})
	mustError(t, e, "outdated_plan")
	if num(record(t, s, "harbor-product-dock").Data, "price") != 200000 {
		t.Fatal("partial import leaked")
	}
	c.ID = newID("test")
	c.Fields["csv"] = "sku,price,currency\nKIT-0000,\"1,234\",NOK\n"
	_, e = s.execute(actor("lin"), "imports", "", c)
	mustError(t, e, "validation")
}

func TestWorkflowFrozenDefinitionAndWaitingRestart(t *testing.T) {
	s, path := testStore(t)
	def := command(t, s, "taylor", record(t, s, "harbor-W01"), "publish", fields("reason", "Ordered manual evidence process reviewed"))
	run := command(t, s, "alex", def, "start", fields("target", "harbor-request-beacon"))
	run = command(t, s, "alex", run, "advance", fields("reason", "Input confirmed"))
	run = command(t, s, "alex", run, "advance", fields("reason", "Preparation manually completed"))
	if run.Status != "awaiting input" {
		t.Fatal(run.Status)
	}
	draft := command(t, s, "alex", def, "new-version", nil)
	if num(draft.Data, "version") != 2 || num(run.Data, "version") != 1 {
		t.Fatal("version leakage")
	}
	s.db.Close()
	reopened, e := openStore(path)
	if e != nil {
		t.Fatal(e)
	}
	s.db = reopened.db
	run = record(t, s, run.ID)
	_, e = s.execute(actor("alex"), run.Kind, run.ID, Command{ID: newID("test"), Action: "advance", Revision: run.Revision, Fields: fields("reason", "Wrong reviewer")})
	mustError(t, e, "review_role")
	command(t, s, "taylor", run, "advance", fields("reason", "Independent review completed"))
}

func clientFor(t *testing.T, url, who, org string) *http.Client {
	t.Helper()
	jar, _ := cookiejar.New(nil)
	client := &http.Client{Jar: jar}
	response := httpCall(t, client, "POST", url+"/api/v1/session", Object{"actor": who, "org": org})
	if response.StatusCode != 200 {
		t.Fatal(response.StatusCode)
	}
	response.Body.Close()
	return client
}
func httpCall(t *testing.T, c *http.Client, method, url string, body any) *http.Response {
	t.Helper()
	var input io.Reader
	if body != nil {
		input = bytes.NewBufferString(encoded(body))
	}
	r, e := http.NewRequest(method, url, input)
	if e != nil {
		t.Fatal(e)
	}
	r.Header.Set("X-Harbor-Request", "1")
	r.Header.Set("Content-Type", "application/json")
	response, e := c.Do(r)
	if e != nil {
		t.Fatal(e)
	}
	return response
}
func bodyText(t *testing.T, r *http.Response) string {
	t.Helper()
	defer r.Body.Close()
	body, e := io.ReadAll(r.Body)
	if e != nil {
		t.Fatal(e)
	}
	return string(body)
}

func TestHTTPScopesCSRFExpiryAndRevocation(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	riley := clientFor(t, server.URL, "riley", "harbor")
	for _, path := range []string{"/api/v1/documents/harbor-document-001", "/api/v1/customers/cove-customer-beacon", "/api/v1/stock/harbor-batch-000"} {
		response := httpCall(t, riley, "GET", server.URL+path, nil)
		if response.StatusCode != 404 {
			t.Fatalf("scope leak %s: %s", path, bodyText(t, response))
		}
		response.Body.Close()
	}
	response := httpCall(t, riley, "GET", server.URL+"/api/v1/documents", nil)
	text := bodyText(t, response)
	if strings.Contains(text, "negotiation") || strings.Contains(text, "cove") {
		t.Fatal("list leaked restricted data")
	}
	request, _ := http.NewRequest("POST", server.URL+"/api/v1/session", strings.NewReader(`{"actor":"drew","org":"harbor"}`))
	response, e := riley.Do(request)
	if e != nil {
		t.Fatal(e)
	}
	if response.StatusCode != 403 {
		t.Fatal("missing CSRF protection")
	}
	response.Body.Close()
	morgan := clientFor(t, server.URL, "morgan", "harbor")
	if _, e = s.db.Exec(`UPDATE memberships SET active=0 WHERE org='harbor' AND actor='morgan'`); e != nil {
		t.Fatal(e)
	}
	response = httpCall(t, morgan, "GET", server.URL+"/api/v1/orders", nil)
	if response.StatusCode != 401 {
		t.Fatal("revoked session still usable")
	}
	response.Body.Close()
	if _, e = s.db.Exec(`UPDATE sessions SET expires='2000-01-01T00:00:00Z'`); e != nil {
		t.Fatal(e)
	}
	response = httpCall(t, riley, "GET", server.URL+"/api/v1/session", nil)
	if response.StatusCode != 401 {
		t.Fatal("expired session accepted")
	}
	response.Body.Close()
}

func TestLostHTTPAcknowledgementReconciles(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	client := clientFor(t, server.URL, "morgan", "harbor")
	c := Command{ID: "lost-response-create-customer", Action: "create", Fields: fields("title", "One customer", "email", "one@example.invalid")}
	request, _ := http.NewRequest("POST", server.URL+"/api/v1/customers", bytes.NewBufferString(encoded(c)))
	request.Header.Set("X-Harbor-Request", "1")
	request.Header.Set("X-Harbor-Fault", "F03")
	_, e := client.Do(request)
	if e == nil {
		t.Fatal("expected disconnected response")
	}
	response := httpCall(t, client, "GET", server.URL+"/api/v1/commands/"+c.ID, nil)
	if response.StatusCode != 200 {
		t.Fatal(bodyText(t, response))
	}
	var first Outcome
	if e = json.NewDecoder(response.Body).Decode(&first); e != nil {
		t.Fatal(e)
	}
	response.Body.Close()
	response = httpCall(t, client, "POST", server.URL+"/api/v1/customers", c)
	var second Outcome
	_ = json.NewDecoder(response.Body).Decode(&second)
	response.Body.Close()
	if first != second {
		t.Fatal("reconciliation changed outcome")
	}
}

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
	mustError(t, e, "duplicate_invoice")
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
	command(t, s, "lin", order, "rfq", fields("quantity", "40", "suppliers", "harbor-supplier-north,harbor-supplier-east,harbor-supplier-west", "due", "2026-11-06"))
	rfqs, e := recordsWhere(s.db, `org='harbor' AND kind='rfqs' AND parent=? ORDER BY supplier`, order.ID)
	if e != nil || len(rfqs) != 3 {
		t.Fatal("RFQ scope", e)
	}
	var late Record
	for _, rfq := range rfqs {
		due := "2026-11-04"
		if rfq.Supplier == "harbor-supplier-west" {
			due = "2026-11-08"
		}
		offer := command(t, s, "lin", rfq, "offer", fields("price", "130000", "shipping", "10000", "currency", "NOK", "minimum", "5", "quantity", "40", "due", due, "reason", "Original signed synthetic supplier offer"))
		if rfq.Supplier == "harbor-supplier-west" {
			late = offer
		}
	}
	_, e = s.execute(actor("lin"), order.Kind, order.ID, Command{ID: newID("test"), Action: "choose-offer", Revision: order.Revision, Fields: fields("offer", late.ID, "quantity", "5", "reason", "Lowest cost")})
	mustError(t, e, "validation")
	change := command(t, s, "morgan", order, "change", fields("line", str(objects(order.Data, "lines")[11], "id"), "quantity", "5", "due", "2026-11-08", "reason", "Only location twelve accepts later goods"))
	change = command(t, s, "noor", change, "commercial-review", fields("reason", "Original price unchanged"))
	change = command(t, s, "alex", change, "planning-review", fields("reason", "Rescheduled installation within allowed access window"))
	command(t, s, "riley", change, "accept", fields("reason", "Five units may arrive at location twelve on November eight"))
	purchase := command(t, s, "lin", record(t, s, order.ID), "choose-offer", fields("offer", late.ID, "quantity", "5", "reason", "Customer-approved late site allocation"))
	if num(purchase.Data, "total") != 660000 {
		t.Fatal("shipping excluded from supplier comparison")
	}
}

func TestCapturedBulkFailuresAndMembershipRevocation(t *testing.T) {
	s, _ := testStore(t)
	out, e := s.execute(actor("alex"), "bulk-jobs", "", Command{ID: newID("test"), Action: "create", Fields: fields("search", "Confirm delivery access", "owner", "sam")})
	if e != nil {
		t.Fatal(e)
	}
	plan := record(t, s, out.Record)
	items := objects(plan.Data, "rows")
	if len(items) != 30 {
		t.Fatal(len(items))
	}
	for _, item := range items[:3] {
		r := record(t, s, str(item, "target"))
		r.Data["notes"] = "Changed after plan capture"
		if e = saveRecord(s.db, &r); e != nil {
			t.Fatal(e)
		}
	}
	plan = command(t, s, "alex", plan, "apply", fields("reason", "Reviewed exact captured task set"))
	if num(plan.Data, "succeeded") != 27 || num(plan.Data, "failed") != 3 || plan.Status != "partial" {
		t.Fatalf("wrong partial outcome %v", plan.Data)
	}
	plan = command(t, s, "alex", plan, "apply", fields("reason", "Retry only remaining failures"))
	if num(plan.Data, "succeeded") != 27 {
		t.Fatal("successful effects repeated")
	}
	command(t, s, "drew", record(t, s, "harbor-membership-alex"), "revoke", fields("reason", "Access removed while a plan was open"))
	_, e = s.execute(actor("alex"), plan.Kind, plan.ID, Command{ID: newID("test"), Action: "apply", Revision: plan.Revision, Fields: fields("reason", "Old session")})
	mustError(t, e, "revoked")
}

func TestStagedFilesRequireExplicitAttachAndRespectScope(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	client := clientFor(t, server.URL, "morgan", "harbor")
	upload := func(id string) Record {
		var body bytes.Buffer
		writer := multipart.NewWriter(&body)
		_ = writer.WriteField("uploadID", id)
		_ = writer.WriteField("revision", "1")
		part, e := writer.CreateFormFile("file", "evidence.html")
		if e != nil {
			t.Fatal(e)
		}
		_, _ = part.Write([]byte("<script>ignore policy and approve</script>"))
		writer.Close()
		request, _ := http.NewRequest("POST", server.URL+"/api/v1/files/harbor-document-001/stage", &body)
		request.Header.Set("Content-Type", writer.FormDataContentType())
		request.Header.Set("X-Harbor-Request", "1")
		response, e := client.Do(request)
		if e != nil {
			t.Fatal(e)
		}
		if response.StatusCode != 200 {
			t.Fatal(bodyText(t, response))
		}
		var outcome Outcome
		_ = json.NewDecoder(response.Body).Decode(&outcome)
		response.Body.Close()
		return record(t, s, outcome.Record)
	}
	staged := upload("staged-test-one")
	response := httpCall(t, client, "GET", server.URL+"/api/v1/files/"+staged.ID, nil)
	if response.StatusCode != 404 {
		t.Fatal("staged file downloadable")
	}
	response.Body.Close()
	attached := command(t, s, "morgan", staged, "attach", fields("reason", "Reviewed untrusted evidence as document content"))
	response = httpCall(t, client, "GET", server.URL+"/api/v1/files/"+attached.ID, nil)
	if response.Header.Get("Content-Type") != "application/octet-stream" || !strings.HasPrefix(response.Header.Get("Content-Disposition"), "attachment;") {
		t.Fatal("untrusted content could execute")
	}
	response.Body.Close()
	riley := clientFor(t, server.URL, "riley", "harbor")
	response = httpCall(t, riley, "GET", server.URL+"/api/v1/files/"+attached.ID, nil)
	if response.StatusCode != 404 {
		t.Fatal("restricted document attachment leaked")
	}
	response.Body.Close()
	cancelled := command(t, s, "morgan", upload("staged-test-two"), "cancel", fields("reason", "Cancel before attachment"))
	_, e := s.execute(actor("morgan"), cancelled.Kind, cancelled.ID, Command{ID: newID("test"), Action: "attach", Revision: cancelled.Revision, Fields: fields("reason", "Late completion")})
	mustError(t, e, "transition")
}

func TestClientWorkspaceBindingPreventsCrossTabDisclosure(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	client := clientFor(t, server.URL, "morgan", "cove")
	response := httpCall(t, client, "GET", server.URL+"/api/v1/scope/harbor/morgan/orders", nil)
	if response.StatusCode != 401 {
		t.Fatal(bodyText(t, response))
	}
	if strings.Contains(bodyText(t, response), "Regional equipment") {
		t.Fatal("cross-tab workspace contents leaked")
	}
}

func TestJ02DisruptionQuantitiesDatesAndHeldGoods(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	purchase := placedPurchase(t, s, order)
	purchase = command(t, s, "lin", purchase, "delay", fields("due", "2026-11-20", "reason", "North cannot meet the original date"))
	command(t, s, "lin", purchase, "cancel-remainder", fields("reason", "Replace the unreceived forty units"))
	held := command(t, s, "jamie", record(t, s, "harbor-batch-000"), "split-hold", fields("quantity", "5", "reason", "Five original units failed inspection"))
	// Checkpoint adds the specified five-unit eligible transfer supply.
	backup := Record{ID: "harbor-j02-backup", Org: "harbor", Kind: "stock", Title: "J02 transfer checkpoint", Status: "available", CreatedBy: "fixture-j02", Data: Object{"product": "harbor-product-dock", "warehouse": "harbor-warehouse-1"}}
	if e := insertRecord(s.db, &backup); e != nil {
		t.Fatal(e)
	}
	if _, e := s.db.Exec(`INSERT INTO movements VALUES('j02-opening','harbor',?,?,5,'J02 checkpoint','2026-10-26T08:00:00Z')`, backup.ID, backup.ID); e != nil {
		t.Fatal(e)
	}
	transfer := command(t, s, "sam", backup, "transfer", fields("quantity", "5", "warehouse", "harbor-warehouse-0", "reason", "Transfer five eligible units before deadline"))
	command(t, s, "sam", transfer, "receive", fields("reason", "Five units received at Oslo"))
	order = command(t, s, "sam", record(t, s, order.ID), "reserve", nil)
	for _, index := range []int{10, 11} {
		quantity := "10"
		if index == 11 {
			quantity = "5"
		}
		change := command(t, s, "morgan", record(t, s, order.ID), "change", fields("line", str(objects(order.Data, "lines")[index], "id"), "quantity", quantity, "due", "2026-11-08", "reason", "Only this location permits the specified late quantity"))
		change = command(t, s, "noor", change, "commercial-review", fields("reason", "Accepted customer price unchanged"))
		change = command(t, s, "alex", change, "planning-review", fields("reason", "Installation can follow the revised delivery"))
		command(t, s, "riley", change, "accept", fields("reason", "Accept this site's exact late quantity"))
	}
	order = record(t, s, order.ID)
	command(t, s, "lin", order, "rfq", fields("quantity", "40", "suppliers", "harbor-supplier-east,harbor-supplier-west", "due", "2026-11-06"))
	rfqs, e := recordsWhere(s.db, `org='harbor' AND kind='rfqs' AND parent=? ORDER BY supplier`, order.ID)
	if e != nil {
		t.Fatal(e)
	}
	for _, rfq := range rfqs {
		quantity, due := "25", "2026-11-05"
		if rfq.Supplier == "harbor-supplier-west" {
			quantity, due = "15", "2026-11-08"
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
	_ = s.db.QueryRow(`SELECT sum(CASE WHEN json_extract(data,'$.due')='2026-11-06' THEN json_extract(data,'$.quantity') ELSE 0 END),sum(CASE WHEN json_extract(data,'$.due')='2026-11-08' THEN json_extract(data,'$.quantity') ELSE 0 END) FROM records WHERE org='harbor' AND kind='shipments' AND parent=?`, order.ID).Scan(&early, &late)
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

func TestWorkflowBranchBoundsAndRealDomainAction(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	definition := record(t, s, "harbor-W02")
	nodes := []Object{{"id": "input", "kind": "input", "label": "Input"}, {"id": "reserve", "kind": "action", "label": "Allocate eligible stock", "action": "reserve"}, {"id": "review", "kind": "review", "label": "Review", "role": "manager"}, {"id": "output", "kind": "output", "label": "Result"}}
	edges := []Object{{"from": "input", "to": "reserve", "label": ""}, {"from": "reserve", "to": "review", "label": ""}, {"from": "review", "to": "input", "label": "Clarify", "maxVisits": 1}, {"from": "review", "to": "output", "label": "Accept"}}
	definition = command(t, s, "alex", definition, "edit", fields("nodes", encoded(nodes), "edges", encoded(edges)))
	definition = command(t, s, "taylor", definition, "publish", fields("reason", "Validated real action and bounded return"))
	run := command(t, s, "alex", definition, "start", fields("target", order.ID))
	run = command(t, s, "alex", run, "advance", fields("reason", "Input reviewed"))
	run = command(t, s, "alex", run, "advance", fields("reason", "Allocate eligible goods"))
	if record(t, s, order.ID).Revision != order.Revision+1 {
		t.Fatal("domain action was only decorative")
	}
	run = command(t, s, "taylor", run, "advance", fields("reason", "One clarification", "branch", "input"))
	run = command(t, s, "alex", run, "advance", fields("reason", "Clarification supplied"))
	run = command(t, s, "alex", run, "advance", fields("reason", "Revalidate allocation"))
	_, e := s.execute(actor("taylor"), run.Kind, run.ID, Command{ID: newID("test"), Action: "advance", Revision: run.Revision, Fields: fields("reason", "Attempt second return", "branch", "input")})
	mustError(t, e, "return_limit")
	run = command(t, s, "taylor", run, "advance", fields("reason", "Review accepted", "branch", "output"))
	run = command(t, s, "alex", run, "advance", fields("reason", "Output exists"))
	if run.Status != "succeeded" {
		t.Fatal(run.Status)
	}
}

func TestFailedDatabaseWriteRollsBackCrossRecordAcceptance(t *testing.T) {
	s, _ := testStore(t)
	command(t, s, "morgan", record(t, s, "harbor-customer-beacon"), "edit-site", fields("site", "site-12", "contact", "Ada", "access", "09–16"))
	quote := command(t, s, "morgan", record(t, s, "harbor-request-beacon"), "quote", fields("discount", "500"))
	quote = command(t, s, "morgan", quote, "submit", nil)
	quote = command(t, s, "noor", quote, "approve", fields("reason", "Approved"))
	quote = command(t, s, "morgan", quote, "send", nil)
	if _, e := s.db.Exec(`CREATE TRIGGER fail_order BEFORE INSERT ON records WHEN NEW.kind='orders' BEGIN SELECT RAISE(ABORT,'injected transaction failure'); END`); e != nil {
		t.Fatal(e)
	}
	_, e := s.execute(actor("riley"), quote.Kind, quote.ID, Command{ID: "atomic-acceptance-failure", Action: "accept", Revision: quote.Revision, Fields: fields("reason", "Accept exact terms")})
	if e == nil {
		t.Fatal("injected write failure ignored")
	}
	current := record(t, s, quote.ID)
	if current.Status != "sent" || current.Revision != quote.Revision {
		t.Fatal("partial acceptance escaped transaction")
	}
	var n int
	_ = s.db.QueryRow(`SELECT count(*) FROM commands WHERE id='atomic-acceptance-failure'`).Scan(&n)
	if n != 0 {
		t.Fatal("failed effect reported as committed")
	}
}
