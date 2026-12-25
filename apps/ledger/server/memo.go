package main

import (
	"regexp"
	"strings"
)

// The journal keeps one text per entry, and a posted entry never changes. A text a person wrote
// stands as written; the words the server writes itself ("Reversal of JE-000504: ...") are kept
// in English and read in Norwegian here, in one place for the pages, the CSV files and the search.

// memoWord is one text the server writes: the English start, the Norwegian one, and what follows
// it, so that "Payment of rent", which a person wrote, is left alone.
type memoWord struct {
	en, nb string
	then   *regexp.Regexp
}

var (
	documentNumber = regexp.MustCompile(`^[A-Z]{2,3}-\d{6}`)
	vatTermLabel   = regexp.MustCompile(`^\d{4}-T[1-6]$`)
	plainDay       = regexp.MustCompile(`^\d{4}-\d\d-\d\d$`)
	nothingMore    = regexp.MustCompile(`^$`)
)

// The longer start comes first where one holds another.
var memoWords = []memoWord{
	{"Reversal of a bill payment: bank match undone", "Reversering av en regningsbetaling: avstemming angret", nothingMore},
	{"Reversal of bill ", "Reversering av regning ", documentNumber},
	{"Reversal of ", "Reversering av ", documentNumber},
	{"Payment of bill ", "Betaling av regning ", documentNumber},
	{"Payment of ", "Betaling av ", documentNumber},
	{"Refund of ", "Tilbakebetaling av ", documentNumber},
	{"Advance used on ", "Forskudd brukt på ", documentNumber},
	{"Invoice ", "Faktura ", documentNumber},
	{"Credit note ", "Kreditnota ", documentNumber},
	{"Bad debt ", "Tap på krav ", documentNumber},
	{"Reminder fee cancelled ", "Purregebyr annullert ", documentNumber},
	{"Reminder fee ", "Purregebyr ", documentNumber},
	{"Bill ", "Regning ", documentNumber},
	{"VAT return ", "Mva-melding ", vatTermLabel},
	{"VAT ", "Mva ", vatTermLabel},
	{"Bank line ", "Banklinje ", plainDay},
	{"Transfer between bank accounts", "Overføring mellom bankkontoer", nothingMore},
}

const (
	undoneEn = ": bank match undone"
	undoneNb = ": avstemming angret"
)

// memoNb is the Norwegian of a text the server wrote, and empty for any other text.
func memoNb(memo string) string {
	for _, w := range memoWords {
		rest, ok := strings.CutPrefix(memo, w.en)
		if !ok || !w.then.MatchString(rest) {
			continue
		}
		if w.en == "Reversal of " {
			if head, undone := strings.CutSuffix(rest, undoneEn); undone {
				rest = head + undoneNb
			}
		}
		return w.nb + rest
	}
	return ""
}

// memo is the text of an entry in the language of the person, for a CSV file.
func (c *Ctx) memo(text string) string {
	if nb := memoNb(text); nb != "" {
		return c.say(text, nb)
	}
	return text
}

// memoLikes are the LIKE patterns that find what was typed in the stored texts: as typed, and for a
// person who reads Norwegian also with the server's words put back into English.
func memoLikes(c *Ctx, q string) []any {
	out := []any{"%" + likeEscape(q) + "%"}
	if c.say("en", "nb") != "nb" || len([]rune(q)) < 3 {
		return out
	}
	for _, w := range memoWords {
		nb := strings.TrimSpace(w.nb)
		if typed := regexp.MustCompile("(?i)" + regexp.QuoteMeta(nb)); typed.MatchString(q) {
			out = append(out, "%"+likeEscape(typed.ReplaceAllLiteralString(q, strings.TrimSpace(w.en)))+"%")
		} else if strings.Contains(strings.ToLower(nb), strings.ToLower(q)) {
			out = append(out, likeEscape(strings.TrimSpace(w.en))+"%")
		}
	}
	return out
}

// memoCondition is "column LIKE ? OR column LIKE ? ..." for so many patterns.
func memoCondition(column string, patterns int) string {
	return strings.TrimSuffix(strings.Repeat(column+` LIKE ? ESCAPE '\' OR `, patterns), " OR ")
}
