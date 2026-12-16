package main

import (
	"crypto/sha256"
	"encoding/csv"
	"encoding/hex"
	"fmt"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

// The reading of a bank statement (plan 5.2): the character set, the lines before the header
// row, the separator, the date format, the decimal mark and the columns are guessed from the
// file and can be corrected. Nothing here touches the database.

// csvMapping is what the person confirms in step 2. Column names are header cells of the
// file, "" meaning none. Headers is written by the server and ignored when it is read back.
type csvMapping struct {
	Encoding     string   `json:"encoding"`   // utf8 or cp1252
	Separator    string   `json:"separator"`  // ";", "," or a tab
	HeaderRow    int      `json:"headerRow"`  // the record that holds the column names (0-based)
	DateFormat   string   `json:"dateFormat"` // dmy (31.12.2026) or iso (2026-12-31)
	Decimal      string   `json:"decimal"`    // comma or dot
	Date         string   `json:"date"`
	Text         string   `json:"text"`
	Amount       string   `json:"amount"`
	In           string   `json:"in"`
	Out          string   `json:"out"`
	Reference    string   `json:"reference"`
	KID          string   `json:"kid"`
	Counterparty string   `json:"counterparty"`
	Headers      []string `json:"headers"`
	Guess        bool     `json:"guess,omitempty"` // a request: read the columns, date format and decimal mark anew
}

const maxImportRows = 20000

// parsedRow is one line of the statement after the header row. Problem is a code, optionally
// followed by "|" and the offending text; the handler turns it into a sentence.
type parsedRow struct {
	RowNo        int
	Raw          []string
	Date         string
	Text         string
	Reference    string
	KID          string
	Counterparty string
	Amount       int64
	Problem      string
	Fingerprint  string
}

// cp1252Special are the characters Windows-1252 puts where Latin-1 has control codes.
var cp1252Special = map[byte]rune{
	0x80: '€', 0x82: '‚', 0x83: 'ƒ', 0x84: '„', 0x85: '…', 0x86: '†', 0x87: '‡', 0x88: 'ˆ', 0x89: '‰',
	0x8a: 'Š', 0x8b: '‹', 0x8c: 'Œ', 0x8e: 'Ž', 0x91: '‘', 0x92: '’', 0x93: '“', 0x94: '”', 0x95: '•',
	0x96: '–', 0x97: '—', 0x98: '˜', 0x99: '™', 0x9a: 'š', 0x9b: '›', 0x9c: 'œ', 0x9e: 'ž', 0x9f: 'Ÿ',
}

// detectEncoding is utf8 when the bytes are valid UTF-8, else cp1252 (what Norwegian banks'
// older exports use).
func detectEncoding(b []byte) string {
	if utf8.Valid(b) {
		return "utf8"
	}
	return "cp1252"
}

// decodeText turns the bytes into text; a byte order mark is dropped.
func decodeText(b []byte, encoding string) string {
	if encoding != "cp1252" {
		return strings.TrimPrefix(string(b), "\xef\xbb\xbf")
	}
	var sb strings.Builder
	for _, c := range b {
		if r, ok := cp1252Special[c]; ok {
			sb.WriteRune(r)
		} else {
			sb.WriteRune(rune(c))
		}
	}
	return sb.String()
}

// encodeCP1252 is the inverse for the sample statement; a character outside the set is "?".
func encodeCP1252(s string) []byte {
	back := map[rune]byte{}
	for c, r := range cp1252Special {
		back[r] = c
	}
	out := make([]byte, 0, len(s))
	for _, r := range s {
		if c, ok := back[r]; ok {
			out = append(out, c)
		} else if r < 0x100 {
			out = append(out, byte(r))
		} else {
			out = append(out, '?')
		}
	}
	return out
}

func readRecords(text, separator string) ([][]string, error) {
	r := csv.NewReader(strings.NewReader(text))
	r.Comma = []rune(separator)[0]
	r.FieldsPerRecord = -1
	r.LazyQuotes = true
	return r.ReadAll()
}

// guessMapping reads the file the first time: the separator that gives the most records of
// the usual width, the header row, the columns by their names, the date format and the decimal mark.
func guessMapping(content []byte) (csvMapping, error) {
	m := csvMapping{Encoding: detectEncoding(content)}
	text := decodeText(content, m.Encoding)
	var best [][]string
	bestScore := 0
	for _, sep := range []string{";", ",", "\t"} {
		recs, err := readRecords(text, sep)
		if err != nil {
			continue
		}
		widths := map[int]int{}
		for _, rec := range recs {
			if len(rec) >= 3 {
				widths[len(rec)]++
			}
		}
		score := 0
		for _, n := range widths {
			if n > score {
				score = n
			}
		}
		if score > bestScore {
			best, bestScore, m.Separator = recs, score, sep
		}
	}
	if bestScore < 2 {
		return m, fmt.Errorf("no columns")
	}
	widths := map[int]int{}
	for _, rec := range best {
		widths[len(rec)]++
	}
	mode := 0
	for w, n := range widths {
		if w >= 3 && n > widths[mode] || (w >= 3 && n == widths[mode] && w > mode) {
			mode = w
		}
	}
	for i, rec := range best {
		if len(rec) == mode {
			m.HeaderRow = i
			break
		}
	}
	fillGuess(&m, best)
	return m, nil
}

// fillGuess reads the header row the mapping names and guesses the columns, the date format and
// the decimal mark from it and from the first rows below it.
func fillGuess(m *csvMapping, best [][]string) {
	m.Headers = append([]string{}, best[m.HeaderRow]...)
	m.Date, m.Text, m.Amount, m.In, m.Out, m.Reference, m.KID, m.Counterparty = "", "", "", "", "", "", "", ""
	guessColumns(m)
	var dates, amounts []string
	index := columnIndexes(*m)
	for _, rec := range best[m.HeaderRow+1:] {
		for _, pair := range []struct {
			name string
			into *[]string
		}{{m.Date, &dates}, {m.Amount, &amounts}, {m.In, &amounts}, {m.Out, &amounts}} {
			if i, ok := index[pair.name]; ok && pair.name != "" && i < len(rec) && strings.TrimSpace(rec[i]) != "" && len(*pair.into) < 50 {
				*pair.into = append(*pair.into, strings.TrimSpace(rec[i]))
			}
		}
	}
	m.DateFormat = "dmy"
	for _, d := range dates {
		if isoDate.MatchString(d) {
			m.DateFormat = "iso"
		}
	}
	m.Decimal = "dot"
	if m.Separator == ";" {
		m.Decimal = "comma"
	}
	for _, a := range amounts {
		if commaDecimal.MatchString(a) {
			m.Decimal = "comma"
			break
		}
		if dotDecimal.MatchString(a) {
			m.Decimal = "dot"
			break
		}
	}
}

var (
	isoDate      = regexp.MustCompile(`^\d{4}-\d{1,2}-\d{1,2}`)
	dmyDate      = regexp.MustCompile(`^(\d{1,2})[./-](\d{1,2})[./-](\d{4})$`)
	commaDecimal = regexp.MustCompile(`\d,\d{1,2}-?$`)
	dotDecimal   = regexp.MustCompile(`\d\.\d{1,2}-?$`)
	amountShape  = regexp.MustCompile(`^\d*(\.\d{0,2})?$`)
)

// plain lower-cases a header and takes the Norwegian letters out of it, so "Bokføringsdato"
// and "bokforingsdato" are one name.
func plain(s string) string {
	s = strings.ToLower(strings.TrimSpace(s))
	return strings.NewReplacer("æ", "ae", "ø", "o", "å", "a", "é", "e", "ü", "u", "ö", "o", "ä", "a").Replace(s)
}

func guessColumns(m *csvMapping) {
	pick := func(into *string, names ...string) {
		for _, name := range names {
			for _, h := range m.Headers {
				if plain(h) == name && h != "" {
					*into = h
					return
				}
			}
		}
		for _, name := range names {
			for _, h := range m.Headers {
				if h != "" && strings.Contains(plain(h), name) {
					*into = h
					return
				}
			}
		}
	}
	pick(&m.Date, "dato", "bokforingsdato", "date", "booking date", "transaction date", "valuteringsdato")
	pick(&m.Text, "tekst", "beskrivelse", "text", "description", "forklaring", "melding")
	pick(&m.Amount, "belop", "amount", "sum")
	if m.Amount == "" {
		pick(&m.In, "inn", "innskudd", "inn pa konto", "in", "credit", "deposit")
		pick(&m.Out, "ut", "uttak", "ut fra konto", "out", "debit", "withdrawal")
	}
	pick(&m.Reference, "referanse", "reference", "ref", "arkivref")
	pick(&m.KID, "kid", "kidnummer")
	pick(&m.Counterparty, "motpart", "avsender", "mottaker", "counterparty", "navn", "name")
}

func columnIndexes(m csvMapping) map[string]int {
	out := map[string]int{}
	for i, h := range m.Headers {
		if _, taken := out[h]; !taken {
			out[h] = i
		}
	}
	return out
}

// parseStatementDate reads a date in the given format and answers YYYY-MM-DD.
func parseStatementDate(s, format string) (string, bool) {
	s = strings.TrimSpace(s)
	var y, mo, d int
	if format == "iso" {
		m := isoDate.FindString(s)
		if m == "" {
			return "", false
		}
		parts := strings.Split(m, "-")
		y, _ = strconv.Atoi(parts[0])
		mo, _ = strconv.Atoi(parts[1])
		d, _ = strconv.Atoi(parts[2])
	} else {
		m := dmyDate.FindStringSubmatch(s)
		if m == nil {
			return "", false
		}
		d, _ = strconv.Atoi(m[1])
		mo, _ = strconv.Atoi(m[2])
		y, _ = strconv.Atoi(m[3])
	}
	t := time.Date(y, time.Month(mo), d, 0, 0, 0, 0, time.UTC)
	if t.Year() != y || int(t.Month()) != mo || t.Day() != d || y < 1990 || y > 2100 {
		return "", false
	}
	return t.Format("2006-01-02"), true
}

// parseStatementAmount reads "-1 250,50", "1,250.50" or "250-" as minor units.
func parseStatementAmount(s, decimal string) (int64, bool) {
	s = strings.NewReplacer(" ", "", " ", "", "'", "", " ", "").Replace(strings.TrimSpace(s))
	if s == "" {
		return 0, false
	}
	neg := false
	if strings.HasSuffix(s, "-") {
		neg, s = true, strings.TrimSuffix(s, "-")
	}
	if strings.HasPrefix(s, "-") {
		neg, s = true, s[1:]
	} else if strings.HasPrefix(s, "+") {
		s = s[1:]
	}
	if decimal == "comma" {
		s = strings.ReplaceAll(s, ".", "")
		s = strings.ReplaceAll(s, ",", ".")
	} else {
		s = strings.ReplaceAll(s, ",", "")
	}
	if s == "" || s == "." || !amountShape.MatchString(s) {
		return 0, false
	}
	whole, frac, _ := strings.Cut(s, ".")
	if len(whole) > 13 {
		return 0, false
	}
	frac = (frac + "00")[:2]
	w, _ := strconv.ParseInt("0"+whole, 10, 64)
	f, _ := strconv.ParseInt(frac, 10, 64)
	v := w*100 + f
	if neg {
		v = -v
	}
	return v, true
}

func digitsOnly(s string) string {
	var sb strings.Builder
	for _, r := range s {
		if r >= '0' && r <= '9' {
			sb.WriteRune(r)
		}
	}
	return sb.String()
}

// parseStatement turns the records after the header row into rows, each with its problem or
// its fingerprint. Two equal lines of one file get different fingerprints (their ordinal).
func parseStatement(recs [][]string, m csvMapping, accountID int64) []parsedRow {
	index := columnIndexes(m)
	cell := func(rec []string, name string) string {
		if i, ok := index[name]; ok && name != "" && i < len(rec) {
			return strings.TrimSpace(rec[i])
		}
		return ""
	}
	var rows []parsedRow
	seen := map[string]int{}
	for i := m.HeaderRow + 1; i < len(recs); i++ {
		rec := recs[i]
		blank := true
		for _, c := range rec {
			if strings.TrimSpace(c) != "" {
				blank = false
			}
		}
		if blank {
			continue
		}
		row := parsedRow{RowNo: i + 1, Raw: rec, Text: cell(rec, m.Text), Reference: cell(rec, m.Reference),
			KID: digitsOnly(cell(rec, m.KID)), Counterparty: cell(rec, m.Counterparty)}
		dateText := cell(rec, m.Date)
		amountText, inText, outText := cell(rec, m.Amount), cell(rec, m.In), cell(rec, m.Out)
		if dateText == "" && amountText == "" && inText == "" && outText == "" {
			continue // a trailer: totals, a footer line
		}
		var ok bool
		if m.Date == "" {
			row.Problem = "noDateColumn"
		} else if row.Date, ok = parseStatementDate(dateText, m.DateFormat); !ok {
			row.Problem = "badDate|" + dateText
		}
		if row.Problem == "" {
			switch {
			case m.Amount != "":
				if row.Amount, ok = parseStatementAmount(amountText, m.Decimal); !ok {
					row.Problem = "badAmount|" + amountText
				}
			case m.In != "" || m.Out != "":
				var in, out int64
				okIn, okOut := true, true
				if inText != "" {
					in, okIn = parseStatementAmount(inText, m.Decimal)
				}
				if outText != "" {
					out, okOut = parseStatementAmount(outText, m.Decimal)
				}
				switch {
				case !okIn:
					row.Problem = "badAmount|" + inText
				case !okOut:
					row.Problem = "badAmount|" + outText
				case inText == "" && outText == "":
					row.Problem = "badAmount|"
				default:
					if out < 0 {
						out = -out
					}
					row.Amount = in - out
				}
			default:
				row.Problem = "noAmountColumn"
			}
		}
		if row.Problem == "" {
			key := fmt.Sprintf("%d|%s|%d|%s|%s", accountID, row.Date, row.Amount, row.Text, row.Reference)
			n := seen[key]
			seen[key] = n + 1
			sum := sha256.Sum256([]byte(fmt.Sprintf("%s|%d", key, n)))
			row.Fingerprint = hex.EncodeToString(sum[:16])
		}
		rows = append(rows, row)
	}
	return rows
}
