package main

import (
	"fmt"
	"net/url"
	"strings"
	"testing"
)

// ledger-f2-4: the words the server writes in an entry are read in Norwegian; what a person wrote is not.
func TestGeneratedMemosInNorwegian(t *testing.T) {
	for memo, want := range map[string]string{
		"Reversal of JE-000504: Dobbelt ført":            "Reversering av JE-000504: Dobbelt ført",
		"Reversal of JE-000504: bank match undone":       "Reversering av JE-000504: avstemming angret",
		"Reversal of a bill payment: bank match undone":  "Reversering av en regningsbetaling: avstemming angret",
		"Reversal of bill BL-000031: Wrong":              "Reversering av regning BL-000031: Wrong",
		"Payment of bill BL-000031 Marinegrossisten AS":  "Betaling av regning BL-000031 Marinegrossisten AS",
		"Payment of INV-000001 O'Brien Marine Ltd":       "Betaling av INV-000001 O'Brien Marine Ltd",
		"Credit note CN-000001 for INV-000002":           "Kreditnota CN-000001 for INV-000002",
		"VAT return 2026-T5":                             "Mva-melding 2026-T5",
		"Transfer between bank accounts":                 "Overføring mellom bankkontoer",
		"Payment of rent":                                "",
		"Invoice from the plumber":                       "",
		"VAT adviser":                                    "",
		"Transfer between bank accounts, second attempt": "",
	} {
		if got := memoNb(memo); got != want {
			t.Errorf("%q is %q, want %q", memo, got, want)
		}
	}
}

func TestReversalReadsInThePersonsLanguage(t *testing.T) {
	h := newHarness(t, 25)
	posted := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-12-03", 12345))
	if posted.status != 201 {
		t.Fatalf("post: %d %v", posted.status, posted.body)
	}
	rev := h.send("controller", "POST", fmt.Sprintf("/api/journal/%d/reverse", int64(posted.num("id"))), map[string]any{"reason": "Dobbelt ført", "date": "2026-12-04"})
	number := posted.str("number")
	en, nb := "Reversal of "+number+": Dobbelt ført", "Reversering av "+number+": Dobbelt ført"
	if rev.status != 201 || rev.str("memo") != en || rev.str("memoNb") != nb {
		t.Fatalf("reversal: %d %v", rev.status, rev.body)
	}
	find := func(lang, q string) int {
		t.Helper()
		r := h.sendLang("controller", lang, "GET", "/api/journal?q="+url.QueryEscape(q), nil)
		s := h.sendLang("controller", lang, "GET", "/api/search?q="+url.QueryEscape(q), nil)
		hits := 0
		for _, item := range s.items() {
			if item["kind"] == "journal" {
				hits++
				if item["subtitleNb"] != nb {
					t.Errorf("a hit reads %v", item["subtitleNb"])
				}
			}
		}
		if r.status != 200 || hits != len(r.items()) {
			t.Fatalf("%q: list %d with %d rows, search %d hits", q, r.status, len(r.items()), hits)
		}
		return hits
	}
	// What is on the page is what is found, half a word too; the stored words are found as before.
	for _, q := range []string{nb, "reversering av " + number, "Reversering", "Reversal of " + number} {
		if n := find("nb", q); n != 1 {
			t.Errorf("nb %q finds %d", q, n)
		}
	}
	if n := find("en", "Reversering"); n != 0 {
		t.Errorf("en: the Norwegian word finds %d", n)
	}
	for lang, want := range map[string]string{"en": en, "nb": nb} {
		if r := h.sendLang("controller", lang, "GET", "/api/journal/export.csv?q="+number, nil); !strings.Contains(r.raw, want) {
			t.Errorf("%s: the file lacks %q: %s", lang, want, r.raw)
		}
	}
}
