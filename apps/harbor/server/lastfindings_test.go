package main

import (
	"encoding/json"
	"strings"
	"testing"
)

// What the second and the third look at the last round found (harbor-f2-3 … f2-7, harbor-f3-3 … f3-7) in the server, one test per finding.

// harbor-f2-3. The client must know whether the language in the answer is the person's own.
func TestSessionSaysWhetherALanguageWasChosen(t *testing.T) {
	_, server := identityServer(t, true)
	client := clientFor(t, server.URL, "jamie", "harbor")
	chosen := func() bool {
		var session struct {
			LanguageChosen bool `json:"languageChosen"`
		}
		if e := json.Unmarshal([]byte(bodyText(t, httpCall(t, client, "GET", server.URL+"/api/v1/session", nil))), &session); e != nil {
			t.Fatal(e)
		}
		return session.LanguageChosen
	}
	url := server.URL + "/api/v1/scope/harbor/jamie/preferences"
	if chosen() {
		t.Fatal("Jamie never chose a language")
	}
	httpCall(t, client, "PUT", url, Object{"locale": "nb"}).Body.Close()
	if !chosen() {
		t.Fatal("Jamie chose Norwegian")
	}
}

// harbor-f2-4. No terms are the standard ones, and 0 days that were typed are due at once.
func TestPaymentTermsLeftEmptyAndTypedZero(t *testing.T) {
	s, _ := testStore(t)
	due := func(customer Record) string {
		t.Helper()
		order := approvedOrder(t, s)
		delete(order.Data, "paymentTerms")
		order.Data["paymentTerms"], order.Customer = termsOf(customer.Data), customer.ID
		tx, e := s.db.Begin()
		if e != nil {
			t.Fatal(e)
		}
		defer tx.Rollback()
		invoice, e := (Operation{db: tx, actor: actor("priya"), touched: map[pair]bool{}}).issueInvoice(&order)
		if e != nil {
			t.Fatal(e)
		}
		return str(invoice.Data, "due")
	}
	out, e := createCustomer(s, "morgan", fields("title", "QA Rader AS", "orgNumber", "987654007", "paymentTerms", ""))
	if e != nil {
		t.Fatal(e)
	}
	none := record(t, s, out.Record)
	if _, stored := none.Data["paymentTerms"]; stored || termsOf(none.Data) != standardTerms {
		t.Fatalf("no terms: %v", none.Data["paymentTerms"])
	}
	if got, want := due(none), clock().UTC().AddDate(0, 0, 30).Format("2006-01-02"); got != want {
		t.Fatalf("the standard terms: due %s, not %s", got, want)
	}
	s, _ = testStore(t)
	if out, e = createCustomer(s, "morgan", fields("title", "QA Rader AS", "orgNumber", "987654007", "paymentTerms", "0")); e != nil {
		t.Fatal(e)
	}
	atOnce := record(t, s, out.Record)
	if got := due(atOnce); got != todayString() {
		t.Fatalf("0 days: due %s", got)
	}
	// Emptied again, the customer is back at the standard.
	atOnce = command(t, s, "morgan", atOnce, "edit", fields("title", atOnce.Title, "orgNumber", "987654007", "paymentTerms", ""))
	if _, stored := atOnce.Data["paymentTerms"]; stored {
		t.Fatal("emptied terms are gone")
	}
}

// harbor-f2-5. A date the server always refuses is not filled in for the person.
func TestFormsDoNotFillInARefusedDate(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	filled := func(who string, r Record, action, key string) string {
		t.Helper()
		var detail struct{ Actions []Action }
		body, _ := get(who, r.Kind+"/"+r.ID, 200)
		if e := json.Unmarshal([]byte(body), &detail); e != nil {
			t.Fatal(e)
		}
		for _, a := range detail.Actions {
			for _, f := range a.Fields {
				if a.ID == action && f.Key == key {
					return f.Value
				}
			}
		}
		t.Fatalf("%s has no %s.%s on %s", who, action, key, r.ID)
		return ""
	}
	if v := filled("noor", record(t, s, "harbor-pricelist-standard"), "change-prices", "validFrom"); v != "" {
		t.Fatalf("a new price change starts on %s", v)
	}
	order := approvedOrder(t, s)
	if v := filled("morgan", order, "change", "due"); v != "" {
		t.Fatalf("the change of an order starts on its own day %s, which is refused", v)
	}
	if v := filled("lin", placedPurchase(t, s, order), "delay", "due"); v != "" {
		t.Fatalf("a delay starts on the promised day %s, which is refused", v)
	}
}

// harbor-f2-6. A product is held to the rule of a price change, when its price is what is changed.
func TestProductPriceBelowCost(t *testing.T) {
	s, _ := testStore(t)
	product := func(price string) map[string]string {
		return fields("title", "QA lamp", "sku", "QA-LMP-1", "category", testLeaf, "unit", "pcs", "currency", "NOK", "price", price, "cost", "25000", "vat", "2500")
	}
	_, e := createProduct(s, "lin", product("10000"))
	mustError(t, e, "validation")
	if !strings.Contains(e.(*Problem).Fields["price"], "Below cost") {
		t.Fatalf("the refusal lands on the price: %#v", e)
	}
	out, e := createProduct(s, "lin", product("25000"))
	if e != nil {
		t.Fatal(e)
	}
	p := record(t, s, out.Record)
	_, e = s.execute(actor("lin"), "products", p.ID, Command{ID: newID("test"), Action: "edit", Revision: p.Revision, Fields: product("24999")})
	mustError(t, e, "validation")
	// A product from before the rule keeps its price through an edit of something else.
	if _, e = s.db.Exec(`UPDATE records SET data=json_set(data,'$.price',10000) WHERE id=?`, p.ID); e != nil {
		t.Fatal(e)
	}
	renamed := product("10000")
	renamed["title"] = "QA lamp, renamed"
	if p = command(t, s, "lin", record(t, s, p.ID), "edit", renamed); p.Title != "QA lamp, renamed" {
		t.Fatal(p.Title)
	}
}

// harbor-f2-7. The words the application writes itself are in the reader's language.
func TestNorwegianWordsOfTheApplication(t *testing.T) {
	for _, x := range [][3]string{
		{"stage-upload", "Staged ev.png", "Lastet opp ev.png"},
		{"submit", "Submitted QUO-1001", "Sendte inn QUO-1001"},
		{"create", "Created Fjell AS", "Opprettet Fjell AS"},
		{"approve", "Approved after a call", "Approved after a call"}, // a person's own reason
		{"set-prices", "2 prices", "2 priser"},
	} {
		if got := inLanguage(summaryText(x[0], x[1]), "nb"); got != x[2] {
			t.Errorf("%s is %q, not %q", x[1], got, x[2])
		}
	}
	if got := inLanguage(visibilityNames["internal"], "nb"); got != "Intern" {
		t.Error(got)
	}
	s, _ := testStore(t)
	_, e := s.execute(actor("jamie"), "incidents", "", Command{ID: newID("test"), Action: "create", Fields: fields("title", "Riper", "severity", "worse", "notes", "Tre bord")})
	mustError(t, e, "validation")
	if got := inLanguage(e.(*Problem).Fields["severity"], "nb"); !strings.Contains(got, "lav, middels eller høy") {
		t.Error(got)
	}
}

// harbor-f3-3. Whoever registers a delay gives a later day, and no promise is for a day that has passed.
func TestDelayAsksForALaterDay(t *testing.T) {
	s, _ := testStore(t)
	purchase := placedPurchase(t, s, approvedOrder(t, s))
	promised := promisedDay(purchase)
	yesterday := clock().UTC().AddDate(0, 0, -1).Format("2006-01-02")
	delay := func(day string) error {
		return tryCommand(s, "lin", purchase, "delay", fields("due", day, "reason", "Short of parts"))
	}
	for _, day := range []string{yesterday, todayString(), promised} {
		fieldProblem(t, delay(day), "due")
	}
	fieldProblem(t, tryCommand(s, "casey", purchase, "acknowledge", fields("due", yesterday)), "due")
	if same := record(t, s, purchase.ID); same.Status != purchase.Status || promisedDay(same) != promised {
		t.Fatalf("a refused day changes nothing: %s %s", same.Status, promisedDay(same))
	}
	purchase = command(t, s, "lin", purchase, "delay", fields("due", nextDay(promised), "reason", "Short of parts"))
	if purchase.Status != "delayed" || promisedDay(purchase) != nextDay(promised) {
		t.Fatalf("%s, expected %s", purchase.Status, promisedDay(purchase))
	}
	// The second delay counts from the first.
	fieldProblem(t, delay(nextDay(promised)), "due")
}

// harbor-f3-6. The pages of a process and of a preparation have words in the reader's language.
func TestProcessAndPreparationInNorwegian(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	page := func(r Record) string {
		t.Helper()
		if _, e := s.db.Exec(`INSERT INTO preferences(org,actor,json) VALUES('harbor','taylor','{"locale":"nb"}') ON CONFLICT(org,actor) DO UPDATE SET json=excluded.json`); e != nil {
			t.Fatal(e)
		}
		body, _ := get("taylor", r.Kind+"/"+r.ID, 200)
		var detail struct {
			Record   Record
			Facts    []Fact
			Sections []Section
		}
		if e := json.Unmarshal([]byte(body), &detail); e != nil {
			t.Fatal(e)
		}
		return encoded(Object{"title": detail.Record.Title, "notes": detail.Record.Data["notes"], "after": detail.Record.Data["after"], "evidence": detail.Record.Data["evidence"], "facts": detail.Facts, "sections": detail.Sections})
	}
	must := func(text string, has, hasNot []string) {
		t.Helper()
		for _, word := range has {
			if !strings.Contains(text, word) {
				t.Errorf("%q is missing in %s", word, text)
			}
		}
		for _, word := range hasNot {
			if strings.Contains(text, word) {
				t.Errorf("%q is in %s", word, text)
			}
		}
	}
	for _, id := range []string{"harbor-W01", "harbor-W02", "harbor-W03"} {
		must(page(record(t, s, id)), []string{"En mal å begynne med", "· Kontroll\"", "\"Kontroll\"", "Skriv dokumentasjon"}, []string{"Template", "record-evidence", "\"review\"", "· review", "\"input\"", "\"output\""})
	}
	order := approvedOrder(t, s)
	out, e := s.execute(actor("taylor"), "ai-runs", "", Command{ID: newID("test"), Action: "create", Fields: fields("target", order.ID, "scenario", "correct", "prompt", "Look")})
	if e != nil {
		t.Fatal(e)
	}
	run := record(t, s, out.Record)
	must(page(run), []string{"Forberedelse ·", "Forbereder bare"}, []string{"Preparation", "prepare only", "deterministic"})
	proposal := command(t, s, "taylor", run, "complete", fields())
	if proposal.Kind != "proposals" {
		proposal = record(t, s, str(record(t, s, run.ID).Data, "proposal"))
	}
	must(page(proposal), []string{"Forslag ·", "Intern merknad", "Kontroller kontaktpersonen"}, []string{"Suggestion", "internalNotes", "Verify every", "harbor-document-000"})
}

// harbor-f3-7. A sentence with a count reads right for one.
func TestOneIsNotMany(t *testing.T) {
	s, _ := testStore(t)
	incident := record(t, s, "harbor-incident-demo")
	incident = command(t, s, "jamie", incident, "hold-batch", fields("batch", "harbor-batch-001", "reason", "Wet"))
	e := tryCommand(s, "jamie", incident, "resolve", fields("reason", "Done"))
	mustError(t, e, "batchesHeld")
	for language, want := range map[string]string{"en": "1 batch is still on hold for this incident. Release it first.", "nb": "1 parti er fortsatt sperret av dette avviket. Frigi det først."} {
		if got := inLanguage(e.(*Problem).Message, language); got != want {
			t.Errorf("%s: %q", language, got)
		}
	}
	for n, want := range map[int64]string{1: "1 unit", 2: "2 units"} {
		if got := inLanguage(unitsOf(n), "en"); got != want {
			t.Errorf("%q", got)
		}
	}
	if got := inLanguage(correctFields(1), "nb"); got != "Rett feltet som er merket nedenfor." {
		t.Errorf("%q", got)
	}
}
