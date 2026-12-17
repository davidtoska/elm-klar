package main

import "testing"

// TestInvoiceLinesInInvoiceLanguage: a line is written in the language of its invoice, with the
// numbers grouped as that language writes them, and the seed follows the same rule.
func TestInvoiceLinesInInvoiceLanguage(t *testing.T) {
	cases := []struct{ lang, key, want string }{
		{"nb", "seats", "Seter (90)"},
		{"en", "seats", "Seats (90)"},
	}
	for _, c := range cases {
		if got := lineText(c.lang, c.key, 90); got != c.want {
			t.Errorf("%s %s: %q, want %q", c.lang, c.key, got, c.want)
		}
	}
	if got := lineText("nb", "usage", lineText("nb", "api_calls"), "2026-11", int64(250000)); got != "API-kall i 2026-11 over 250 000 inkludert" {
		t.Errorf("nb usage: %q", got)
	}
	if got := lineText("en", "plan", "growth", lineText("en", "year")); got != "Plan growth, yearly" {
		t.Errorf("en plan: %q", got)
	}
	if invoiceLang("NO") != "nb" || invoiceLang("SE") != "en" {
		t.Errorf("invoiceLang: NO %s, SE %s", invoiceLang("NO"), invoiceLang("SE"))
	}
	ts := newTestServer(t)
	if n := ts.one(`SELECT COUNT(*) FROM invoice_lines l JOIN invoices i ON i.id=l.invoice_id WHERE i.language='nb'`); n == 0 {
		t.Fatal("the seed has no Norwegian invoice lines")
	}
	for _, q := range []string{
		`SELECT COUNT(*) FROM invoice_lines l JOIN invoices i ON i.id=l.invoice_id WHERE i.language='nb' AND (l.description LIKE '%monthly%' OR l.description LIKE '%yearly%' OR l.description LIKE 'Seats (%' OR l.description LIKE 'Credit %')`,
		`SELECT COUNT(*) FROM invoice_lines l JOIN invoices i ON i.id=l.invoice_id WHERE i.language='en' AND (l.description LIKE '%månedlig%' OR l.description LIKE '%årlig%' OR l.description LIKE 'Seter (%' OR l.description LIKE 'Kredit%')`,
	} {
		if n := ts.one(q); n != 0 {
			t.Errorf("%d lines in the other language: %s", n, q)
		}
	}
}
