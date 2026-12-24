package main

import (
	"bytes"
	stdcsv "encoding/csv"
	"errors"
	"io"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

// The CSV file of an import (E6): the separator, the column names and the values as this application's own
// export and the common trackers write them, in English and Norwegian.

const (
	importMaxBytes = 1_000_000 // 1 MB, as Format.bytes writes it
	importMaxRows  = 2000
	importBody     = 2 << 20
)

// importField is one field of an issue that a column of the file can fill.
type importField struct {
	key   string
	names []string // column names that are understood, in lower case
}

var importFields = []importField{
	{"title", []string{"title", "tittel", "summary", "sammendrag", "name", "navn"}},
	{"description", []string{"description", "beskrivelse", "body", "details"}},
	{"type", []string{"type", "issue type", "sakstype"}},
	{"priority", []string{"priority", "prioritet"}},
	{"status", []string{"status", "state", "tilstand"}},
	{"estimate", []string{"estimate", "estimat", "points", "poeng", "story points", "storypoeng"}},
	{"assigneeId", []string{"assignee", "ansvarlig", "assigned to", "owner"}},
	{"labels", []string{"labels", "etiketter", "tags"}},
	{"startDate", []string{"start date", "startdato", "start"}},
	{"dueDate", []string{"due date", "frist", "due", "forfall"}},
}

func importFieldKnown(key string) bool {
	for _, f := range importFields {
		if f.key == key {
			return true
		}
	}
	return false
}

// importLine is one row of the file: its line number there, and its cells.
type importLine struct {
	Line  int      `json:"line"`
	Cells []string `json:"cells"`
}

// splitCSV reads a file into its column names and its rows. A problem concerns the whole file.
func splitCSV(c *Ctx, body []byte) ([]string, []importLine, error) {
	refuse := func(en, nb string) ([]string, []importLine, error) { return nil, nil, c.Invalid("file", en, nb) }
	body = bytes.TrimPrefix(body, []byte("\xEF\xBB\xBF"))
	switch {
	case len(body) > importMaxBytes:
		return refuse("The file is larger than 1 MB. Split it into smaller files.", "Filen er større enn 1 MB. Del den i mindre filer.")
	case len(bytes.TrimSpace(body)) == 0:
		return refuse("The file is empty.", "Filen er tom.")
	case !utf8.Valid(body) || bytes.IndexByte(body, 0) >= 0:
		return refuse(`The file is not UTF-8 text. Save it as "CSV UTF-8" and try again.`, "Filen er ikke UTF-8-tekst. Lagre den som «CSV UTF-8» og prøv igjen.")
	}
	first, _, _ := bytes.Cut(body, []byte("\n"))
	r := stdcsv.NewReader(bytes.NewReader(body))
	r.FieldsPerRecord = -1
	r.Comma = ','
	for _, sign := range []rune{';', '\t'} {
		if bytes.Count(first, []byte(string(sign))) > bytes.Count(first, []byte(string(r.Comma))) {
			r.Comma = sign
		}
	}
	unreadable := func(err error) ([]string, []importLine, error) {
		line := 1
		var parse *stdcsv.ParseError
		if errors.As(err, &parse) {
			line = parse.Line
		}
		n := strconv.Itoa(line)
		return refuse("Line "+n+" cannot be read as CSV. Check the quotation marks.", "Linje "+n+" kan ikke leses som CSV. Kontroller anførselstegnene.")
	}
	columns, err := r.Read()
	if err != nil {
		return unreadable(err)
	}
	for i := range columns {
		columns[i] = strings.TrimSpace(columns[i])
	}
	lines := []importLine{}
	for {
		record, err := r.Read()
		if err == io.EOF {
			break
		}
		if err != nil {
			return unreadable(err)
		}
		line, _ := r.FieldPos(0)
		cells := make([]string, len(columns))
		empty := true
		for i := range cells {
			if i < len(record) {
				cells[i] = unguard(strings.TrimSpace(record[i]))
				empty = empty && cells[i] == ""
			}
		}
		if empty {
			continue
		}
		if len(lines) == importMaxRows {
			return refuse("The file has more than 2 000 rows. Split it into smaller files.", "Filen har mer enn 2 000 rader. Del den i mindre filer.")
		}
		lines = append(lines, importLine{line, cells})
	}
	if len(lines) == 0 {
		return refuse("The file has column names and no rows.", "Filen har kolonnenavn og ingen rader.")
	}
	return columns, lines, nil
}

// unguard takes away the quote that a CSV export puts before a formula sign (formulaGuard).
func unguard(s string) string {
	if len(s) > 1 && s[0] == '\'' && strings.ContainsRune("=+-@", rune(s[1])) {
		return s[1:]
	}
	return s
}

// guessMapping finds a column for each field by its name.
func guessMapping(columns []string) map[string]int {
	out := map[string]int{}
	for _, f := range importFields {
		for i, column := range columns {
			if oneOf(strings.ToLower(column), f.names) {
				out[f.key] = i
				break
			}
		}
	}
	return out
}

var (
	typeWords     = map[string]string{"epic": "epic", "story": "story", "historie": "story", "task": "task", "oppgave": "task", "bug": "bug", "feil": "bug"}
	priorityWords = map[string]string{"low": "low", "lav": "low", "medium": "medium", "middels": "medium", "high": "high", "høy": "high", "urgent": "urgent", "haster": "urgent"}
	wholeNumber   = regexp.MustCompile(`^(\d{1,4})([.,]0+)?$`)
)

// readDate takes 2026-12-14 and 14.12.2026.
func readDate(text string) (string, bool) {
	for _, layout := range []string{"2006-01-02", "2.1.2006"} {
		if t, err := time.Parse(layout, text); err == nil {
			return t.Format("2006-01-02"), true
		}
	}
	return "", false
}

// splitLabels reads "a; b" (this application's export) and "a, b".
func splitLabels(text string) []string {
	out := []string{}
	for _, name := range strings.FieldsFunc(text, func(r rune) bool { return r == ';' || r == ',' }) {
		if name = strings.TrimSpace(name); name != "" {
			out = append(out, name)
		}
	}
	return out
}
