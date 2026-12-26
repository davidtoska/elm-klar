package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
)

// Every text of the server that a person reads is written in both languages where it is made:
// say("Choose a product.", "Velg et produkt."). The rules sit deep below the request and do not
// know the reader, so the text carries both languages until it leaves the server: the answer's
// writer (languageWriter) keeps the reader's one. A text can be joined to other strings, put in a
// Problem, in a field's label or in stored data; only code that writes to something else than a
// JSON answer (a CSV file, the log) picks a language itself, with inLanguage.
//
// The marks are three control characters: open + English + middle + Norwegian + end.
const (
	sayOpen   = "\x1e"
	sayMiddle = "\x1f"
	sayEnd    = "\x1d"
)

// say is one text in English and Norwegian. A text inside a text is resolved to each language.
func say(en, nb string) string {
	return sayOpen + inLanguage(en, "en") + sayMiddle + inLanguage(nb, "nb") + sayEnd
}

// sayf is say with a format per language; both take the same arguments.
func sayf(en, nb string, args ...any) string {
	in := func(language, format string) string {
		own := make([]any, len(args))
		for i, a := range args {
			if s, ok := a.(string); ok {
				a = inLanguage(s, language)
			}
			own[i] = a
		}
		return fmt.Sprintf(format, own...)
	}
	return say(in("en", en), in("nb", nb))
}

// oneOrMany is the text for one, or the one for any other number.
func oneOrMany[N int | int64](n N, one, many string) string {
	if n == 1 {
		return one
	}
	return many
}

// unitsOf is "1 unit" or "3 units".
func unitsOf(n int64) string {
	return oneOrMany(n, say("1 unit", "1 enhet"), sayf("%d units", "%d enheter", n))
}

// correctFields heads a refusal of several fields; one is told in the singular.
func correctFields(n int) string {
	return oneOrMany(n, say("Correct the field marked below.", "Rett feltet som er merket nedenfor."), sayf("Correct the %d fields marked below.", "Rett de %d feltene som er merket nedenfor.", n))
}

// inLanguage keeps one language ("nb" or "en") of every text with both.
func inLanguage(s, language string) string {
	return string(pickLanguage([]byte(s), []byte(sayOpen), []byte(sayMiddle), []byte(sayEnd), language))
}

func pickLanguage(s, open, middle, end []byte, language string) []byte {
	if !bytes.Contains(s, open) {
		return s
	}
	out := make([]byte, 0, len(s))
	for {
		before, rest, found := bytes.Cut(s, open)
		out = append(out, before...)
		if !found {
			return out
		}
		both, after, ended := bytes.Cut(rest, end)
		en, nb, whole := bytes.Cut(both, middle)
		if !ended || !whole { // a cut text: drop the mark, keep the letters
			s = rest
			continue
		}
		if language == "nb" {
			en = nb
		}
		out = append(out, en...)
		s = after
	}
}

// languageWriter keeps the reader's language in a JSON answer. encoding/json writes a whole
// answer in one Write, with the marks escaped as \u001e, \u001f and \u001d.
type languageWriter struct {
	http.ResponseWriter
	language string
}

func (w *languageWriter) Write(b []byte) (int, error) {
	if strings.HasPrefix(w.Header().Get("Content-Type"), "application/json") {
		_, e := w.ResponseWriter.Write(pickLanguage(b, []byte(`\u001e`), []byte(`\u001f`), []byte(`\u001d`), w.language))
		return len(b), e
	}
	return w.ResponseWriter.Write(b)
}

// Unwrap lets http.ResponseController reach the connection's own writer.
func (w *languageWriter) Unwrap() http.ResponseWriter { return w.ResponseWriter }

// reading sets the language of the answer: the one the person of a scoped address chose in the
// app, else the browser's. It writes it back as Accept-Language, which klar-go's own messages use.
func (s *Server) reading(w http.ResponseWriter, r *http.Request) (http.ResponseWriter, *http.Request) {
	chosen := language(r)
	if path := segments(r.URL.Path); len(path) >= 5 && path[2] == "scope" {
		if own, e := s.store.chosenLanguage(path[3], path[4]); e == nil && own != "" {
			chosen = own
		}
	}
	r = r.Clone(r.Context())
	r.Header.Set("Accept-Language", chosen)
	return &languageWriter{w, chosen}, r
}

// chosenLanguage is the language a person saved in the app; empty when nothing is saved.
func (st *Store) chosenLanguage(org, actor string) (string, error) {
	var text string
	e := st.db.QueryRow(`SELECT json FROM preferences WHERE org=? AND actor=?`, org, actor).Scan(&text)
	if errors.Is(e, sql.ErrNoRows) {
		return "", nil
	}
	if e != nil {
		return "", e
	}
	var stored struct{ Locale string }
	e = json.Unmarshal([]byte(text), &stored)
	return stored.Locale, e
}

// codeNames are the codes the generic page and the choices of a field show as words. Every other
// code is translated in the client.
var codeNames = map[string]string{
	"sales": say("sales", "selger"), "commercial": say("commercial reviewer", "kommersiell godkjenner"),
	"procurement": say("procurement", "innkjøper"), "warehouse": say("warehouse", "lagermedarbeider"),
	"planner": say("planner", "planlegger"), "quality": say("quality", "kvalitetsansvarlig"),
	"finance": say("finance", "økonomiansvarlig"), "manager": say("manager", "leder"),
	"auditor": say("auditor", "revisor"), "admin": say("administrator", "administrator"),
	"customer": say("customer", "kunde"), "supplier": say("supplier", "leverandør"),

	"price": say("Price", "Pris"), "delivery date": say("Delivery date", "Leveringsdato"),
	"chose competitor": say("Chose a competitor", "Valgte en konkurrent"), "no decision": say("No decision", "Ingen beslutning"),
	"other": say("Other", "Annet"), "priceVariance": say("Price differs", "Prisen avviker"),
	"quantityOverReceived": say("More invoiced than received", "Fakturert mer enn mottatt"), "missingReceipt": say("Not received", "Ikke mottatt"),
	"unorderedCharge": say("A charge that was not ordered", "Et tillegg som ikke er bestilt"), "currencyMismatch": say("Another currency", "En annen valuta"),

	"low": say("Low", "Lav"), "medium": say("Medium", "Middels"), "high": say("High", "Høy"),
	"restock": say("Put back in stock", "Legg tilbake på lager"), "repair": say("Repair", "Reparer"),
	"replace": say("Replace", "Erstatt"), "reject": say("Refuse the return", "Avslå returen"),

	"correct": say("A correct suggestion", "Et riktig forslag"), "discontinued": say("A discontinued product", "Et utgått produkt"),
	"wrong-total": say("A wrong total", "En feil sum"), "missing-citation": say("No source", "Ingen kilde"),
	"outdated": say("An outdated source", "En utdatert kilde"), "malformed": say("An unreadable answer", "Et svar som ikke kan leses"),
	"hostile": say("A document that gives orders", "Et dokument som gir ordre"),

	"not invoiced": say("Not invoiced", "Ikke fakturert"), "invoiced": say("Invoiced", "Fakturert"), "partially settled": say("Partly paid", "Delvis betalt"),
	"settled": say("Settled", "Oppgjort"), "credited": say("Credited", "Kreditert"), "available": say("Available", "Tilgjengelig"), "quarantined": say("Quarantined", "I karantene"),
	"customer-approved schedule change": say("New day accepted by the customer", "Ny dag godtatt av kunden"), "supplier delay": say("Supplier delay", "Forsinket leverandør"),
	"prepare only":     say("Only prepares, a person decides", "Forbereder bare, et menneske avgjør"),
	"deterministic-v1": say("Local demo service", "Lokal demotjeneste"), "rules-v1": say("The rules of the application", "Reglene i appen"),

	"hold":     say("Quality hold", "Kvalitetssperre"),
	"shortage": say("Shortage", "Mangler varer"), "delivery failed": say("Delivery failed", "Levering mislyktes"), "none": say("None", "Ingen"),
}

// stepKinds and stepActions are the words of a process step: what kind it is, and what it does to the record.
var stepKinds = map[string]string{
	"input": say("Start", "Start"), "ai": say("AI task", "KI-oppgave"), "review": say("Review", "Kontroll"), "action": say("Action", "Handling"),
	"decision": say("Decision", "Valg"), "wait": say("Wait", "Venting"), "output": say("Result", "Resultat"),
}

var stepActions = map[string]string{
	"record-evidence": say("Record evidence", "Skriv dokumentasjon"), "reserve": say("Reserve stock", "Reserver varer"), "place": say("Place the purchase", "Bestill innkjøpet"),
	"send": say("Send", "Send"), "match": say("Match the invoice", "Avstem fakturaen"),
}

// stepLabel is the name of a step. The templates name a step by its place and kind ("3 · review"); a name a person wrote stays.
func stepLabel(label string) string {
	place, kind, found := strings.Cut(label, between)
	if name := stepKinds[kind]; found && name != "" {
		return place + between + name
	}
	return label
}

// proposedFields are the fields a suggestion may name.
var proposedFields = map[string]string{"internalNotes": say("Internal note", "Intern merknad"), "product": say("Product", "Produkt"), "total": say("Total", "Sum")}

// codeName is the word of a code in both languages, and the code itself when it has none.
func codeName(code string) string {
	if name := codeNames[code]; name != "" {
		return name
	}
	return code
}

// movementNames are the usual reasons of a stock movement; a reason a person wrote stays as written.
var movementNames = map[string]string{
	"Opening balance": say("Opening balance", "Åpningsbalanse"), "Purchase receipt": say("Purchase receipt", "Varemottak"),
	"Purchase receipt, damaged": say("Purchase receipt, damaged", "Varemottak, skadet"),
	"Shipment dispatched":       say("Shipment dispatched", "Forsendelse sendt"), "Returned goods received": say("Returned goods received", "Returnerte varer mottatt"),
	"Returned goods restocked": say("Returned goods restocked", "Returnerte varer lagt på lager"),
	"Cycle count difference":   say("Cycle count difference", "Avvik i telling"), "Split quality hold": say("Split quality hold", "Del av parti sperret"),
	"Transfer dispatched": say("Transfer dispatched", "Overføring sendt"), "Transfer received": say("Transfer received", "Overføring mottatt"),
}

func movementText(reason string) string {
	if name := movementNames[reason]; name != "" {
		return name
	}
	for from, to := range map[string]string{"Cycle count ": "Telling ", "Scrapped after inspection of ": "Kassert etter kontroll av ", "Transfer ": "Overføring "} {
		if rest, found := strings.CutPrefix(reason, from); found && !strings.Contains(rest, " ") {
			return say(from+rest, to+rest)
		}
	}
	return reason
}
