package main

import (
	"database/sql/driver"
	"fmt"
	"strings"
	"unicode"

	klar "github.com/davidtoska/elm-klar/klar-go"
	"modernc.org/sqlite"
)

// Searching for a person. SQLite's lower() and LIKE know only the letters of ASCII, so "ødegård" would
// not find "Ødegård", and a name is written with marks nobody types. fold makes both sides plain, and a
// search is its words in any order: "Ødegård, Tobias", "Tobias Ødegård" and "odegard" find the same.

var plainLetters = strings.NewReplacer(
	"æ", "ae", "ø", "o", "å", "a", "ß", "ss", "ð", "d", "þ", "th", "ł", "l", "đ", "d",
	"à", "a", "á", "a", "â", "a", "ã", "a", "ä", "a", "ą", "a", "ā", "a",
	"ç", "c", "ć", "c", "č", "c", "ď", "d",
	"è", "e", "é", "e", "ê", "e", "ë", "e", "ę", "e", "ě", "e", "ē", "e",
	"ì", "i", "í", "i", "î", "i", "ï", "i", "ī", "i", "ı", "i",
	"ñ", "n", "ń", "n", "ň", "n",
	"ò", "o", "ó", "o", "ô", "o", "õ", "o", "ö", "o", "ő", "o", "ō", "o",
	"ř", "r", "ś", "s", "š", "s", "ş", "s", "ș", "s", "ť", "t", "ţ", "t", "ț", "t",
	"ù", "u", "ú", "u", "û", "u", "ü", "u", "ű", "u", "ů", "u", "ū", "u",
	"ý", "y", "ÿ", "y", "ź", "z", "ż", "z", "ž", "z")

// foldText is the text in small plain letters, without marks that stand alone (a "é" typed as two).
func foldText(text string) string {
	text = strings.Map(func(r rune) rune {
		if unicode.Is(unicode.Mn, r) {
			return -1
		}
		return unicode.ToLower(r)
	}, text)
	return plainLetters.Replace(text)
}

func init() {
	sqlite.MustRegisterDeterministicScalarFunction("fold", 1, func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
		if text, ok := args[0].(string); ok {
			return foldText(text), nil
		}
		return args[0], nil
	})
}

// searchWords are the plain words of a search text; a comma or a semicolon stands between words.
func searchWords(q string) []string {
	return strings.FieldsFunc(foldText(q), func(r rune) bool { return unicode.IsSpace(r) || r == ',' || r == ';' })
}

// personText joins the columns a person is searched by into one SQL text.
func personText(columns ...string) string {
	for i, column := range columns {
		columns[i] = "COALESCE(" + column + ",'')"
	}
	return "fold(" + strings.Join(columns, "||' '||") + ")"
}

// matchWords is the condition that the text holds every word of the search, and its arguments. A search
// of commas alone has no word and finds nobody.
func matchWords(q, text string) (string, []any) {
	words := searchWords(q)
	if len(words) == 0 {
		return "1=0", nil
	}
	conditions, args := make([]string, len(words)), make([]any, len(words))
	for i, word := range words {
		conditions[i], args[i] = text+` LIKE ? ESCAPE '\'`, klar.LikePattern(word)
	}
	return "(" + strings.Join(conditions, " AND ") + ")", args
}

// searchPeople keeps the rows whose columns hold the words of the query parameter q.
func (c *Ctx) searchPeople(l *klar.List, columns ...string) {
	if q := c.Param("q"); q != "" {
		condition, args := matchWords(q, personText(columns...))
		l.Where(condition, args...)
	}
}

// plural is a count with its noun: "1 mark", "2 marks".
func plural(n int, one, many string) string {
	if n == 1 {
		return "1 " + one
	}
	return fmt.Sprintf("%d %s", n, many)
}

// rateBp is part of whole in basis points, rounded to the nearest; 0 of nothing.
func rateBp(part, whole int) int {
	if whole <= 0 {
		return 0
	}
	return (part*10000 + whole/2) / whole
}
