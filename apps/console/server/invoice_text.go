package main

import (
	"fmt"
	"strconv"
)

// The text of invoice lines is stored on the invoice and written once, in the invoice's language
// (vatFor's rule: a Norwegian tenant gets a Norwegian invoice, every other tenant an English one).

// invoiceLang is the language of an invoice to a tenant of this country.
func invoiceLang(country string) string {
	_, _, _, lang := vatFor(country, "", 0)
	return lang
}

// lineTexts holds each line pattern in English and in Norwegian Bokmål.
var lineTexts = map[string][2]string{
	"plan":             {"Plan %s, %s", "Plan %s, %s"},
	"seats":            {"Seats (%s)", "Seter (%s)"},
	"usage":            {"%s in %s above %s included", "%s i %s over %s inkludert"},
	"credit":           {"Credit for unused %s (%s)", "Kreditt for ubrukt %s (%s)"},
	"proration":        {"Plan %s, %s seats (%s)", "Plan %s, %s seter (%s)"},
	"span":             {"%s of %s days", "%s av %s dager"},
	"goodwill":         {"Credit note, goodwill", "Kreditnota, goodwill"},
	"creditNote":       {"Credit note: %s", "Kreditnota: %s"},
	"month":            {"monthly", "månedlig"},
	"year":             {"yearly", "årlig"},
	"api_calls":        {"API calls", "API-kall"},
	"events_delivered": {"Events delivered", "Leverte hendelser"},
	"storage_gb":       {"Storage (GB)", "Lagring (GB)"},
}

// lineText writes one pattern of lineTexts in the language; whole numbers among args are grouped
// as the language writes them ("12,500" or "12 500").
func lineText(lang, key string, args ...any) string {
	pattern := lineTexts[key][0]
	if lang == "nb" {
		pattern = lineTexts[key][1]
	}
	for i, a := range args {
		switch n := a.(type) {
		case int:
			args[i] = groupInt(lang, int64(n))
		case int64:
			args[i] = groupInt(lang, n)
		}
	}
	return fmt.Sprintf(pattern, args...)
}

// groupInt writes n with thousands grouped: a comma in English, a no-break space in Norwegian.
func groupInt(lang string, n int64) string {
	sep := ","
	if lang == "nb" {
		sep = " "
	}
	s := strconv.FormatInt(n, 10)
	sign := ""
	if n < 0 {
		sign, s = "−", s[1:]
	}
	out := ""
	for len(s) > 3 {
		out = sep + s[len(s)-3:] + out
		s = s[:len(s)-3]
	}
	return sign + s + out
}
