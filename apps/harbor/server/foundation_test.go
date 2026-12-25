package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"testing"
)

func TestJ01CommercialThroughSettlement(t *testing.T) {
	s, _ := testStore(t)
	commercialThroughSettlement(t, s)
}

// commercialThroughSettlement is journey J01; TestCommandBudgetOnFullSeed times it as well.
func commercialThroughSettlement(t *testing.T, s *Store) {
	t.Helper()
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
		// Working days (a team is not booked in a weekend), between the two visits that the full seed
		// gives both teams on each of them: 08:00-10:00 and 11:30-13:30.
		day := []int{5, 8, 9, 10, 11, 12}[i/2]
		team := "installation-a"
		if i%2 == 1 {
			team = "installation-b"
		}
		command(t, s, "alex", task, "book", fields("resource", team, "start", fmt.Sprintf("2027-02-%02dT10:00:00+01:00", day), "end", fmt.Sprintf("2027-02-%02dT11:30:00+01:00", day), "zone", "Europe/Oslo"))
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
	invoice = command(t, s, "priya", invoice, "pay", fields("amount", "28500000", "reason", "Simulated receipt of customer funds."))
	if invoice.Status != "settled" {
		t.Fatal(invoice.Status)
	}
	if record(t, s, order.ID).Data["financial"] != "settled" {
		t.Fatal("order settlement did not reconcile")
	}
	var shipped int64
	if e = s.db.QueryRow(`SELECT -sum(quantity) FROM movements WHERE org='harbor' AND reason='Shipment dispatched' AND record IN (SELECT id FROM records WHERE kind='shipments' AND parent=?)`, order.ID).Scan(&shipped); e != nil || shipped != 120 {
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
	mustError(t, e, "independentReview")
}

func TestIdempotencyRestartAndKeyReuse(t *testing.T) {
	s, path := testStore(t)
	order := approvedOrder(t, s)
	p := command(t, s, "lin", order, "purchase", fields("supplier", "harbor-supplier-north", "quantity", "40", "cost", "140000", "due", deadline(-2)))
	p = command(t, s, "lin", p, "submit", nil)
	p = command(t, s, "taylor", p, "approve", fields("reason", "Approved"))
	// Over HTTP the command id is the Idempotency-Key: a repeat after a restart gets the first
	// answer back and runs nothing; the same id with other content is refused.
	c := Command{ID: "durable-placement-key", Action: "place", Revision: p.Revision, Fields: map[string]string{}}
	route := "/api/v1/purchases/" + p.ID + "/commands"
	server := serve(newServer(s, "../public", true))
	response := httpCall(t, clientFor(t, server.URL, "lin", "harbor"), "POST", server.URL+route, c)
	first := bodyText(t, response)
	server.Close()
	if response.StatusCode != 200 {
		t.Fatal(first)
	}
	s.db.Close()
	reopened, e := openStore(path)
	if e != nil {
		t.Fatal(e)
	}
	s.db = reopened.db
	server = serve(newServer(reopened, "../public", true))
	defer server.Close()
	lin := clientFor(t, server.URL, "lin", "harbor")
	if second := bodyText(t, httpCall(t, lin, "POST", server.URL+route, c)); second != first {
		t.Fatalf("replay differs: %s / %s", first, second)
	}
	var n int
	_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE kind='outbox' AND parent=?`, p.ID).Scan(&n)
	if n != 1 {
		t.Fatalf("outbound effect count %d", n)
	}
	c.Fields = fields("reason", "different")
	response = httpCall(t, lin, "POST", server.URL+route, c)
	if text := bodyText(t, response); response.StatusCode != 422 || !strings.Contains(text, `"idempotencyKeyReused"`) {
		t.Fatalf("a reused id: %d %s", response.StatusCode, text)
	}
}

func TestHTTPScopesCSRFExpiryAndRevocation(t *testing.T) {
	s, _ := testStore(t)
	server := serve(newServer(s, "../public", true))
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
	// A write from another site: klar-go refuses a foreign Origin (403); the cookie is SameSite=Strict.
	request, _ := http.NewRequest("POST", server.URL+"/api/v1/session", strings.NewReader(`{"actor":"drew","org":"harbor"}`))
	request.Header.Set("Content-Type", "application/json")
	request.Header.Set("Origin", "http://evil.example")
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
	if _, e = s.db.Exec(`UPDATE klar_sessions SET expires_at='2000-01-01T00:00:00Z'`); e != nil {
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
	server := serve(newServer(s, "../public", true))
	defer server.Close()
	client := clientFor(t, server.URL, "morgan", "harbor")
	c := Command{ID: "lost-response-create-customer", Action: "create", Fields: fields("title", "One customer", "orgNumber", "987654031", "email", "one@example.invalid")}
	request, _ := http.NewRequest("POST", server.URL+"/api/v1/customers", bytes.NewBufferString(encoded(c)))
	request.Header.Set("X-Harbor-Request", "1")
	request.Header.Set("Content-Type", "application/json")
	request.Header.Set("Idempotency-Key", c.ID)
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

func TestClientWorkspaceBindingPreventsCrossTabDisclosure(t *testing.T) {
	s, _ := testStore(t)
	server := serve(newServer(s, "../public", true))
	defer server.Close()
	client := clientFor(t, server.URL, "drew", "cove")
	response := httpCall(t, client, "GET", server.URL+"/api/v1/scope/harbor/morgan/orders", nil)
	if response.StatusCode != 401 {
		t.Fatal(bodyText(t, response))
	}
	if strings.Contains(bodyText(t, response), "Regional equipment") {
		t.Fatal("cross-tab workspace contents leaked")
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
	_ = s.db.QueryRow(`SELECT count(*) FROM klar_audit WHERE json_extract(detail,'$.command')='atomic-acceptance-failure'`).Scan(&n)
	if n != 0 {
		t.Fatal("failed effect reported as committed")
	}
}
