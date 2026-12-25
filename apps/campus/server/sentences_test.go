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
		{"lesson.update", "Lesson Physics 11-1 2026-12-14 changed: the room: too small", "Time Physics 11-1 2026-12-14 endret: the room: too small"},
		{"invoice.void", "F-2026-1 voided:", "F-2026-1 annullert"},
		{"moved", "Moved from Physics 11-1.", "Flyttet fra Physics 11-1."},
		{"registerMissing", "The register of Drama 9 on 2026-12-14 has not been taken.", "Fraværslisten for Drama 9 den 2026-12-14 er ikke ført."},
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
