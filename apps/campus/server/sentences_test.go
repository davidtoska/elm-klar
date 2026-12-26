package main

import (
	"fmt"
	"os"
	"regexp"
	"strings"
	"testing"
)

func TestStoredSentencesAreSaidInTheLanguageOfTheReader(t *testing.T) {
	for _, x := range []struct{ action, en, nb string }{
		{"enrolment.drop", "Dropped from Mathematics 11-1", "Meldt av Mathematics 11-1"},
		{"auth.logout", "Marte Nygård signed out", "Marte Nygård logget ut"},
		{"user.create", "User created: Ada Berg (teacher)", "Bruker opprettet: Ada Berg (lærer)"},
		{"term.status", "Term 1 2026/27: open to grading", "Term 1 2026/27: åpen til vurdering"},
		{"application.move", "Application A-1 (Lea Vik): Interview to Offered", "Søknad A-1 (Lea Vik): Intervju til Tilbud"},
		{"export.csv", "Exported 1 student as CSV", "Eksporterte 1 elev som CSV"},
		{"export.csv", "Exported 12 absence log rows as CSV", "Eksporterte 12 rader i fraværsloggen som CSV"},
		{"invoice.void", "F-2026-1 voided:", "F-2026-1 annullert"},
		{"moved", "Moved from Physics 11-1.", "Flyttet fra Physics 11-1."},
		{"note", "Absence follow-up resolved: Agreed a plan.", "Fraværsoppfølging løst: Agreed a plan."},
		{"note", "Warning to guardians drafted (absence limit, Drama 9).", "Utkast til varsel til foresatte laget (fraværsgrensen, Drama 9)."},
	} {
		if got := sayStored("nb", x.action, x.en); got != x.nb {
			t.Errorf("%s in Norwegian: %q, want %q", x.action, got, x.nb)
		}
		if got := sayStored("en", x.action, x.nb); got != x.en {
			t.Errorf("%s in English: %q, want %q", x.action, got, x.en)
		}
		if sayStored("nb", x.action, x.nb) != x.nb || sayStored("en", x.action, x.en) != x.en {
			t.Errorf("%s changes a sentence that already is in the language", x.action)
		}
	}
	if got := sayStored("nb", "moved", "Asked for by the parents"); got != "Asked for by the parents" {
		t.Errorf("what a person wrote became %q", got)
	}
}

// campus-f3-2: a day and an amount are stored one way and said as the rest of the page writes them; what a
// person typed stays, also when it looks like one.
func TestStoredDaysAndAmountsAreInTheFormatOfTheReader(t *testing.T) {
	for _, x := range []struct{ action, stored, en, nb string }{
		{"payment.create", "Payment of 1000.00 NOK on INV-2026-00090", "Payment of NOK 1,000.00 on INV-2026-00090", "Betaling på 1 000,00 NOK for INV-2026-00090"},
		{"invoice.issue", "INV-2026-00090 issued to Omar Ibrahim: 56800.00 NOK", "INV-2026-00090 issued to Omar Ibrahim: NOK 56,800.00", "INV-2026-00090 utstedt til Omar Ibrahim: 56 800,00 NOK"},
		{"invoice.update", "Draft invoice changed: -1234567.05 EUR", "Draft invoice changed: −EUR 1,234,567.05", "Kladd til faktura endret: −1 234 567,05 EUR"},
		{"invoice.credit", "Credit note C-1 of 999.90 NOK on INV-1: paid 1000.00 NOK on 2026-12-01", "Credit note C-1 of NOK 999.90 on INV-1: paid 1000.00 NOK on 2026-12-01", "Kreditnota C-1 på 999,90 NOK til INV-1: paid 1000.00 NOK on 2026-12-01"},
		{"feeItem.update", "Tuition: Year 8: 0.00 NOK", "Tuition: Year 8: NOK 0.00", "Tuition: Year 8: 0,00 NOK"},
		{"notice.create", "Absence notice 2026-12-17 to 2026-12-18 recorded: 1 mark changed", "Absence notice 2026-12-17 to 2026-12-18 recorded: 1 mark changed", "Fraværsmelding 17.12.2026 til 18.12.2026 registrert: 1 føring endret"},
		{"lesson.update", "Lesson Physics 11-1 2026-12-14 changed: the room: too small", "Lesson Physics 11-1 2026-12-14 changed: the room: too small", "Time Physics 11-1 14.12.2026 endret: the room: too small"},
		{"registerMissing", "The register of Drama 9 on 2026-12-14 has not been taken.", "The register of Drama 9 on 2026-12-14 has not been taken.", "Fraværslisten for Drama 9 den 14.12.2026 er ikke ført."},
	} {
		// the client's spaces inside an amount do not break
		for lang, want := range map[string]string{"en": x.en, "nb": x.nb} {
			if got := strings.ReplaceAll(sayStored(lang, x.action, x.stored), "\u00a0", " "); got != want {
				t.Errorf("%s in %s: %q, want %q", x.action, lang, got, want)
			}
		}
	}
	if got := sumText(1, "56800.00 NOK"); got != "56\u00a0800,00\u00a0NOK" {
		t.Errorf("%q", got)
	}
}

func TestInvoiceHistoryBellAndAuditLogWriteAmountsAsThePage(t *testing.T) {
	a := newApp(t, true)
	c := a.bursar()
	inv := a.act(c, a.draft(c, "S-20006", "NOK", line("Trip", 1, 5_680_000)), "issue", nil).json()
	// the administrator records it, so the bursar is told
	if r := a.act(a.admin(), inv, "payments", pay(100_000)); r.status >= 300 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	read := func(path, cookie, lang string) string {
		return strings.ReplaceAll(string(a.do("GET", path, nil, opts{cookie: cookie, lang: lang}).body), "\u00a0", " ")
	}
	for _, path := range []string{fmt.Sprintf("/api/invoices/%.0f", inv["id"]), "/api/audit?q=1+000,00"} {
		if got := read(path, a.admin(), "nb"); !strings.Contains(got, "Betaling på 1 000,00 NOK for") || strings.Contains(got, "1000.00") {
			t.Errorf("%s in Norwegian: %s", path, got)
		}
	}
	if got := read("/api/audit?q=NOK+1,000.00", a.admin(), "en"); !strings.Contains(got, "Payment of NOK 1,000.00 on") {
		t.Errorf("the audit log in English: %s", got)
	}
	if got := read("/api/notifications", c, "nb"); !strings.Contains(got, "Betaling på 1 000,00 NOK for") {
		t.Errorf("the bell: %s", got)
	}
	if r := a.do("POST", fmt.Sprintf("/api/invoices/%.0f/payments", inv["id"]), map[string]any{"version": 3, "receivedOn": "2026-12-14", "amountMinor": 9_000_000, "method": "bank", "reference": ""}, opts{cookie: c, lang: "nb"}); !strings.Contains(strings.ReplaceAll(string(r.body), "\u00a0", " "), "Bare 55 800,00 NOK står åpent") {
		t.Errorf("too much: %d %s", r.status, r.body)
	}
}

// Every action can be chosen in the filter of the audit log; tests/AuditTest.elm checks that each has its words.
func TestEveryAuditedActionIsInTheFilter(t *testing.T) {
	page, err := os.ReadFile("../src/Page/Audit.elm")
	if err != nil {
		t.Fatal(err)
	}
	// klar-go writes auth.sso, and Campus has no such sign-in
	kinds := map[string]bool{"waitingListPromotion": true}
	for action := range sentences {
		if strings.Contains(action, ".") && !kinds[action] && !strings.Contains(string(page), `"`+action+`"`) {
			t.Errorf("%s is not in the filter of the audit log", action)
		}
	}
}

// Every action the server audits has its sentence, also the ones no test reaches.
func TestEveryAuditedActionHasASentence(t *testing.T) {
	files, err := os.ReadDir(".")
	if err != nil {
		t.Fatal(err)
	}
	call, found := regexp.MustCompile(`Audit\([^"\n]*"([a-zA-Z]+\.[a-zA-Z]+)"`), 0
	for _, f := range files {
		if !strings.HasSuffix(f.Name(), ".go") || strings.HasSuffix(f.Name(), "_test.go") {
			continue
		}
		source, err := os.ReadFile(f.Name())
		if err != nil {
			t.Fatal(err)
		}
		for _, m := range call.FindAllStringSubmatch(string(source), -1) {
			found++
			if len(sentences[m[1]]) == 0 {
				t.Errorf("%s audits %s, which sentences.go does not know", f.Name(), m[1])
			}
		}
	}
	if found < 60 {
		t.Fatalf("only %d calls of Audit found", found)
	}
}

func TestHistoryAuditLogAndBellSpeakTheLanguageOfTheReader(t *testing.T) {
	a := newApp(t, true)
	section := a.openSection("Chemistry 11-1")
	name := a.oneString(`SELECT name FROM sections WHERE id=?`, section)
	if r := dropFirstEnrolled(a, rosterOf(a, section)); r.status != 200 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	nb := func(path, cookie string) reply { return a.do("GET", path, nil, opts{cookie: cookie, lang: "nb"}) }
	student := a.one(`SELECT entity_id FROM klar_audit WHERE action='student.update' LIMIT 1`)
	if r := nb(fmt.Sprintf("/api/students/%d", student), a.registrar()); !strings.Contains(string(r.body), "Elevopplysninger oppdatert") || strings.Contains(string(r.body), "record updated") {
		t.Errorf("the history of a student: %s", r.body)
	}
	// the search finds what the page shows
	if r := nb("/api/audit?q=meldt+av", a.admin()); len(r.items()) != 1 || r.items()[0].(map[string]any)["summary"] != "Meldt av "+name {
		t.Errorf("the audit log in Norwegian: %s", r.body)
	}
	if r := a.get("/api/audit?q=dropped+from", a.admin()); len(r.items()) != 1 || r.items()[0].(map[string]any)["summary"] != "Dropped from "+name {
		t.Errorf("the audit log in English: %s", r.body)
	}
	if r := nb("/api/notifications", a.registrar()); !strings.Contains(string(r.body), "Fikk plass: Jonas Lie") || !strings.Contains(string(r.body), "flyttet opp fra ventelisten i "+name) {
		t.Errorf("the bell: %s", r.body)
	}
	if r := nb(fmt.Sprintf("/api/sections/%d/roster", section), a.registrar()); !strings.Contains(string(r.body), "Flyttet opp fra ventelisten.") {
		t.Errorf("the history of the section: %s", r.body)
	}
}

func TestSearchTellsTheTermsApart(t *testing.T) {
	a := newApp(t, true)
	hits := func(q, kind, lang string) (map[string]any, []any) {
		for _, g := range a.do("GET", "/api/search?q="+q, nil, opts{cookie: a.admin(), lang: lang}).json()["groups"].([]any) {
			if m := g.(map[string]any); m["kind"] == kind {
				return m, m["items"].([]any)
			}
		}
		t.Fatalf("no %s for %q", kind, q)
		return nil, nil
	}
	group, sections := hits("mathematics", "sections", "en")
	if len(sections) != searchLimit || group["more"] != true {
		t.Errorf("%d sections, more is %v", len(sections), group["more"])
	}
	term := a.oneString(`SELECT name FROM terms WHERE id=?`, currentTermID(a.store.db, schoolDate(testNow)))
	if first := sections[0].(map[string]any); !strings.Contains(first["detail"].(string), " - "+term+" - block ") {
		t.Errorf("the first section is %v, not one of %s", first, term)
	}
	group, sections = hits("mathematics+10-1", "sections", "nb")
	seen := map[string]bool{}
	for _, s := range sections {
		m := s.(map[string]any)
		seen[m["label"].(string)+m["detail"].(string)] = true
		if !strings.Contains(m["detail"].(string), " - blokk ") {
			t.Errorf("not in Norwegian: %v", m)
		}
	}
	if len(sections) < 2 || len(seen) != len(sections) || group["more"] != false {
		t.Errorf("%d sections with %d texts: %v", len(sections), len(seen), group)
	}
	if _, students := hits("farah", "students", "nb"); !strings.Contains(students[0].(map[string]any)["detail"].(string), ". trinn") {
		t.Errorf("a student in Norwegian: %v", students[0])
	}
}
