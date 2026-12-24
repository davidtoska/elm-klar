package main

import (
	"bytes"
	"encoding/csv"
	"fmt"
	"io"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

// The import file (plan section 5.6): separator, header names and values as Norwegian and
// English spreadsheets write them. A cell is kept as the text the file had, so the person sees
// what was wrong with it; parseCells turns the texts into the order form's input.

// importCells is one row as text, stored in import_rows.json and sent to the grid.
type importCells struct {
	RecipientName  string `json:"recipientName"`
	RecipientPhone string `json:"recipientPhone"`
	Street         string `json:"street"`
	PostalCode     string `json:"postalCode"`
	DueOn          string `json:"dueOn"`
	WindowFrom     string `json:"windowFrom"`
	WindowTo       string `json:"windowTo"`
	Weight         string `json:"weight"`
	Volume         string `json:"volume"`
	Parcels        string `json:"parcels"`
	Cooled         string `json:"cooled"`
	Price          string `json:"price"`
	Reference      string `json:"reference"`
	Instructions   string `json:"instructions"`
}

type importColumn struct {
	key, en, nb string
	required    bool
	names       []string // other header names that are understood, in lower case
	cell        func(*importCells) *string
}

var importColumns = []importColumn{
	{"recipientName", "Recipient", "Mottaker", false, []string{"recipient name", "name", "navn"}, func(c *importCells) *string { return &c.RecipientName }},
	{"recipientPhone", "Phone", "Telefon", false, []string{"mobile", "mobil"}, func(c *importCells) *string { return &c.RecipientPhone }},
	{"street", "Street", "Gateadresse", true, []string{"address", "adresse", "gate"}, func(c *importCells) *string { return &c.Street }},
	{"postalCode", "Postal code", "Postnummer", true, []string{"postcode", "zip", "postnr"}, func(c *importCells) *string { return &c.PostalCode }},
	{"dueOn", "Due", "Leveringsdato", true, []string{"date", "due date", "delivery date", "dato"}, func(c *importCells) *string { return &c.DueOn }},
	{"windowFrom", "Window from", "Vindu fra", true, []string{"from", "fra"}, func(c *importCells) *string { return &c.WindowFrom }},
	{"windowTo", "Window to", "Vindu til", true, []string{"to", "til"}, func(c *importCells) *string { return &c.WindowTo }},
	{"weight", "Weight (kg)", "Vekt (kg)", true, []string{"weight", "weight kg", "vekt", "vekt kg"}, func(c *importCells) *string { return &c.Weight }},
	{"volume", "Volume (l)", "Volum (l)", false, []string{"volume", "volum"}, func(c *importCells) *string { return &c.Volume }},
	{"parcels", "Parcels", "Kolli", true, []string{"antall kolli"}, func(c *importCells) *string { return &c.Parcels }},
	{"cooled", "Cooled", "Kjølt", false, []string{"kjøl"}, func(c *importCells) *string { return &c.Cooled }},
	{"price", "Price (kr)", "Pris (kr)", false, []string{"price", "pris"}, func(c *importCells) *string { return &c.Price }},
	{"reference", "Reference", "Referanse", false, []string{"ref"}, func(c *importCells) *string { return &c.Reference }},
	{"instructions", "Instructions", "Instruks", false, []string{"note", "merknad"}, func(c *importCells) *string { return &c.Instructions }},
}

type importLine struct {
	line  int
	cells importCells
}

// splitImport reads the file into rows of text. What it refuses concerns the whole file and is a
// problem of the field "file".
func splitImport(body []byte) ([]importLine, error) {
	body = bytes.TrimPrefix(body, []byte("\xEF\xBB\xBF"))
	if len(bytes.TrimSpace(body)) == 0 {
		return nil, fieldProblem("file", "The file is empty.", "Filen er tom.")
	}
	if !utf8.Valid(body) || bytes.IndexByte(body, 0) >= 0 {
		return nil, fieldProblem("file", "The file is not UTF-8 text. Save it as \"CSV UTF-8\" and try again.", "Filen er ikke UTF-8-tekst. Lagre den som «CSV UTF-8» og prøv igjen.")
	}
	first, _, _ := bytes.Cut(body, []byte("\n"))
	r := csv.NewReader(bytes.NewReader(body))
	r.FieldsPerRecord = -1
	r.TrimLeadingSpace = true
	if bytes.Count(first, []byte(";")) > bytes.Count(first, []byte(",")) {
		r.Comma = ';'
	}
	header, err := r.Read()
	if err != nil {
		return nil, unreadable(err)
	}
	columns, err := matchHeader(header)
	if err != nil {
		return nil, err
	}
	var out []importLine
	for {
		record, err := r.Read()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, unreadable(err)
		}
		line, _ := r.FieldPos(0)
		row := importLine{line: line}
		empty := true
		for i, text := range record {
			if i >= len(columns) || columns[i] == nil {
				continue
			}
			text = strings.TrimSpace(text)
			// the apostrophe our own CSV files put before a formula sign is not part of the value
			if len(text) > 1 && text[0] == '\'' && strings.ContainsRune("=+-@", rune(text[1])) {
				text = text[1:]
			}
			*columns[i].cell(&row.cells) = text
			empty = empty && text == ""
		}
		if empty {
			continue
		}
		if len(out) == maxImportRows {
			return nil, fieldProblem("file", fmt.Sprintf("The file has more than %d rows. Split it into smaller files.", maxImportRows),
				fmt.Sprintf("Filen har mer enn %d rader. Del den i mindre filer.", maxImportRows))
		}
		out = append(out, row)
	}
	if len(out) == 0 {
		return nil, fieldProblem("file", "The file has a header and no rows.", "Filen har en overskriftsrad og ingen rader.")
	}
	return out, nil
}

func unreadable(err error) error {
	line := 1
	if e, ok := err.(*csv.ParseError); ok {
		line = e.Line
	}
	return fieldProblem("file", fmt.Sprintf("Line %d cannot be read as CSV. Check the quotation marks.", line),
		fmt.Sprintf("Linje %d kan ikke leses som CSV. Kontroller anførselstegnene.", line))
}

// matchHeader finds the column of each header cell; unknown columns are skipped.
func matchHeader(header []string) ([]*importColumn, error) {
	columns := make([]*importColumn, len(header))
	seen := map[string]bool{}
	for i, name := range header {
		name = strings.ToLower(strings.TrimSpace(name))
		for j := range importColumns {
			col := &importColumns[j]
			if !seen[col.key] && (name == strings.ToLower(col.en) || name == strings.ToLower(col.nb) || name == strings.ToLower(col.key) || contains(col.names, name)) {
				columns[i], seen[col.key] = col, true
				break
			}
		}
	}
	var en, nb []string
	for _, col := range importColumns {
		if col.required && !seen[col.key] {
			en, nb = append(en, col.en), append(nb, col.nb)
		}
	}
	if len(en) > 0 {
		return nil, fieldProblem("file", "These columns are missing: "+strings.Join(en, ", ")+". Start from the template.",
			"Disse kolonnene mangler: "+strings.Join(nb, ", ")+". Ta utgangspunkt i malen.")
	}
	return columns, nil
}

var (
	unclearNumber = regexp.MustCompile(`^[1-9]\d{0,2}[.,]\d{3}$`)
	plainNumber   = regexp.MustCompile(`^\d{1,9}([.,]\d{1,6})?$`)
	clockPattern  = regexp.MustCompile(`^(\d{1,2})[:.](\d{2})$`)
)

// importNumber reads a number with a comma or a dot as the decimal sign, times 1000. A text such
// as 1.234 is 1234 to one reader and 1 kg 234 g to another, so it is refused.
func importNumber(text string) (thousandths int, unclear, ok bool) {
	text = strings.NewReplacer(" ", "", "\u00a0", "", "\u202f", "").Replace(text)
	if unclearNumber.MatchString(text) {
		return 0, true, false
	}
	if !plainNumber.MatchString(text) {
		return 0, false, false
	}
	f, err := strconv.ParseFloat(strings.Replace(text, ",", ".", 1), 64)
	if err != nil {
		return 0, false, false
	}
	return int(f*1000 + 0.5), false, true
}

func importDate(text string) (string, bool) {
	for _, layout := range []string{"2006-01-02", "02.01.2006", "2.1.2006"} {
		if t, err := time.Parse(layout, text); err == nil {
			return t.Format("2006-01-02"), true
		}
	}
	return "", false
}

func importClock(text string) (int, bool) {
	m := clockPattern.FindStringSubmatch(text)
	if m == nil {
		return 0, false
	}
	h, _ := strconv.Atoi(m[1])
	min, _ := strconv.Atoi(m[2])
	if h > 24 || min > 59 || (h == 24 && min > 0) {
		return 0, false
	}
	return h*60 + min, true
}

// parseCells makes the order form's input of a row. Each value it cannot read is a problem of its
// column and quotes what the file had.
func parseCells(cells importCells, customer int64, lang string) (orderIn, problems) {
	var p problems
	in := orderIn{CustomerID: customer, Language: lang, Service: "delivery", Priority: "normal",
		RecipientName: cells.RecipientName, RecipientPhone: cells.RecipientPhone, Reference: cells.Reference, Instructions: cells.Instructions}
	number := func(field, text string, empty int) int {
		if text == "" && empty >= 0 {
			return empty
		}
		n, unclear, ok := importNumber(text)
		switch {
		case text == "":
			p.add(field, "Enter a number.", "Skriv et tall.")
		case unclear:
			whole := strings.NewReplacer(".", "", ",", "").Replace(text)
			p.add(field, fmt.Sprintf("\"%s\" is unclear. Write %s for the whole number or %s0 for the decimal.", text, whole, text),
				fmt.Sprintf("«%s» er uklart. Skriv %s for heltallet eller %s0 for desimaltallet.", text, whole, text))
		case !ok:
			p.add(field, fmt.Sprintf("\"%s\" is not a number.", text), fmt.Sprintf("«%s» er ikke et tall.", text))
		}
		return n
	}
	count := func(field, text string, empty int) int {
		had := len(p)
		n := number(field, text, empty)
		if len(p) == had && text != "" && n%1000 != 0 {
			p.add(field, "Use a whole number.", "Bruk et heltall.")
		}
		return n / 1000
	}
	in.WeightG = number("weight", cells.Weight, -1)
	in.VolumeL = count("volume", cells.Volume, 0)
	in.Parcels = count("parcels", cells.Parcels, -1)
	in.PriceMinor = number("price", cells.Price, 0) / 10
	if day, ok := importDate(cells.DueOn); ok {
		in.DueOn = day
	} else {
		p.add("dueOn", fmt.Sprintf("\"%s\" is not a date. Write 2026-12-14 or 14.12.2026.", cells.DueOn), fmt.Sprintf("«%s» er ikke en dato. Skriv 2026-12-14 eller 14.12.2026.", cells.DueOn))
	}
	clockOf := func(field, text string) int {
		min, ok := importClock(text)
		if !ok {
			p.add(field, fmt.Sprintf("\"%s\" is not a time. Write 08:00 or 08.00.", text), fmt.Sprintf("«%s» er ikke et klokkeslett. Skriv 08:00 eller 08.00.", text))
		}
		return min
	}
	in.WindowFromMin, in.WindowToMin = clockOf("windowFrom", cells.WindowFrom), clockOf("windowTo", cells.WindowTo)
	switch strings.ToLower(cells.Cooled) {
	case "", "no", "nei", "false", "0", "n":
	case "yes", "ja", "true", "1", "x", "y", "j":
		in.Cooled = true
	default:
		p.add("cooled", fmt.Sprintf("\"%s\" is neither yes nor no.", cells.Cooled), fmt.Sprintf("«%s» er verken ja eller nei.", cells.Cooled))
	}
	return in, p
}
