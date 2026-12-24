package main

import (
	"bytes"
	"database/sql"
	stdcsv "encoding/csv"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Import of customers from a CSV file (X1), in two steps: the upload is read, checked and
// kept as a draft with the problems of each row, and a second request creates the customers
// of the rows without problems. Nothing is created by the upload.

const (
	maxImportFile = 1 << 20
	maxImportRows = 2000
	// importLife is how long a draft that nobody confirms is kept: it holds personal data.
	importLife = 24 * time.Hour
)

// ImportRow is one line of the file as it was read, with what is wrong with it.
type ImportRow struct {
	Line     int             `json:"line"` // the line in the file, as a spreadsheet counts
	Name     string          `json:"name"`
	Email    string          `json:"email"`
	Phone    string          `json:"phone"`
	Org      string          `json:"org"`
	Language string          `json:"language"`
	Notes    string          `json:"notes"`
	Problems []ImportProblem `json:"problems"`
}

// ImportProblem names a field of the row and says what is wrong with it.
type ImportProblem struct {
	Field   string `json:"field"`
	Message string `json:"message"`
}

// importColumns are the headings the file may use, in lower case. The first of each list is
// what the customer export writes, so an export can be edited and read back.
var importColumns = map[string][]string{
	"name":     {"name", "navn"},
	"email":    {"email", "e-mail", "e-post", "epost"},
	"phone":    {"phone", "telephone", "telefon"},
	"org":      {"organisation", "organization", "organisasjon"},
	"language": {"language", "språk"},
	"notes":    {"notes", "notater"},
}

var importLanguages = map[string]string{"": "en", "en": "en", "english": "en", "engelsk": "en", "nb": "nb", "no": "nb", "norwegian": "nb", "norsk": "nb"}

// importCell takes the apostrophe off that csvCell put in front of a cell (export.go).
func importCell(v string) string {
	v = strings.TrimSpace(v)
	if rest, ok := strings.CutPrefix(v, "'"); ok && strings.ContainsRune("=+-@", firstRune(rest)) {
		return rest
	}
	return v
}

// delimiterOf looks at the heading line: spreadsheets in Norwegian save with semicolons.
func delimiterOf(body []byte) rune {
	head, _, _ := bytes.Cut(body, []byte("\n"))
	best, most := ',', bytes.Count(head, []byte(","))
	for _, d := range []rune{';', '\t'} {
		if n := bytes.Count(head, []byte(string(d))); n > most {
			best, most = d, n
		}
	}
	return best
}

// readImport turns the file into rows, or says why it cannot be read at all.
func (c *Ctx) readImport(body []byte) ([]ImportRow, error) {
	bad := func(en, nb string) ([]ImportRow, error) { return nil, c.Invalid("file", en, nb) }
	body = bytes.TrimPrefix(body, []byte("\ufeff"))
	if len(bytes.TrimSpace(body)) == 0 {
		return bad("The file is empty.", "Filen er tom.")
	}
	if !utf8.Valid(body) || bytes.IndexByte(body, 0) >= 0 {
		return bad("Save the file as CSV with UTF-8 text.", "Lagre filen som CSV med UTF-8-tekst.")
	}
	r := stdcsv.NewReader(bytes.NewReader(body))
	r.Comma, r.FieldsPerRecord = delimiterOf(body), -1
	head, err := r.Read()
	if err != nil {
		return bad("The first line could not be read.", "Den første linjen kunne ikke leses.")
	}
	at := map[string]int{}
	for i, cell := range head {
		for field, names := range importColumns {
			if _, seen := at[field]; !seen && slices.Contains(names, strings.ToLower(strings.TrimSpace(cell))) {
				at[field] = i
			}
		}
	}
	for _, need := range []string{"name", "email", "org"} {
		if _, ok := at[need]; !ok {
			return bad("The first line must name the columns name, email and organisation.", "Den første linjen må ha kolonnene navn, e-post og organisasjon.")
		}
	}
	rows := []ImportRow{}
	for {
		record, err := r.Read()
		if err != nil {
			var broken *stdcsv.ParseError
			if errors.As(err, &broken) {
				return bad(fmt.Sprintf("Line %d cannot be read: check its quotation marks.", broken.Line), fmt.Sprintf("Linje %d kan ikke leses: se etter anførselstegn.", broken.Line))
			}
			break // the end of the file
		}
		cell := func(field string) string {
			if i, ok := at[field]; ok && i < len(record) {
				return importCell(record[i])
			}
			return ""
		}
		line, _ := r.FieldPos(0)
		row := ImportRow{Line: line, Name: cell("name"), Email: cell("email"), Phone: cell("phone"), Org: cell("org"), Language: cell("language"), Notes: cell("notes"), Problems: []ImportProblem{}}
		if row.Name+row.Email+row.Phone+row.Org+row.Language+row.Notes == "" {
			continue // an empty line
		}
		if len(rows) == maxImportRows {
			return bad("The file has more than 2 000 customers. Divide it.", "Filen har mer enn 2 000 kunder. Del den opp.")
		}
		rows = append(rows, row)
	}
	if len(rows) == 0 {
		return bad("The file has no customers under the first line.", "Filen har ingen kunder under den første linjen.")
	}
	return rows, nil
}

// checkImport fills Problems of every row and answers the input of each row without any. The
// rules are those of the customer form; the two lookups are read once for the whole file.
func (c *Ctx) checkImport(rows []ImportRow) ([]customerInput, error) {
	orgs, err := textIndex(c.DB, `SELECT name,id FROM organisations`)
	if err != nil {
		return nil, err
	}
	taken, err := textIndex(c.DB, `SELECT email,id FROM customers`)
	if err != nil {
		return nil, err
	}
	inFile := map[string]int{}
	ready := []customerInput{}
	for i := range rows {
		row := &rows[i]
		row.Problems = []ImportProblem{}
		language, known := importLanguages[strings.ToLower(row.Language)]
		if !known {
			language = row.Language
		}
		in := customerInput{Name: row.Name, Email: row.Email, Phone: row.Phone, OrgID: orgs[strings.ToLower(row.Org)], Language: language, Notes: row.Notes}
		f := c.Fields()
		checkCustomer(f, &in, taken[strings.ToLower(row.Email)] != 0, in.OrgID != 0)
		found := map[string]string{}
		var p *klar.Problem
		if errors.As(f.Err(), &p) {
			found = p.Fields
		}
		if found["orgId"] != "" && row.Org != "" {
			found["orgId"] = c.Say("There is no organisation with this name.", "Det finnes ingen organisasjon med dette navnet.")
		}
		if row.Email != "" {
			if first, twice := inFile[strings.ToLower(row.Email)]; twice && found["email"] == "" {
				found["email"] = c.Say(fmt.Sprintf("Line %d has the same email address.", first), fmt.Sprintf("Linje %d har samme e-postadresse.", first))
			} else if !twice {
				inFile[strings.ToLower(row.Email)] = row.Line
			}
		}
		for _, field := range []string{"name", "email", "phone", "orgId", "language", "notes"} {
			if found[field] != "" {
				row.Problems = append(row.Problems, ImportProblem{Field: field, Message: found[field]})
			}
		}
		if len(row.Problems) == 0 {
			ready = append(ready, in)
		}
	}
	return ready, nil
}

// textIndex reads (text, id) rows into a map by the text in lower case.
func textIndex(db DB, query string) (map[string]int64, error) {
	rows, err := db.Query(query)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]int64{}
	for rows.Next() {
		var text string
		var id int64
		if err = rows.Scan(&text, &id); err != nil {
			return nil, err
		}
		out[strings.ToLower(text)] = id
	}
	return out, rows.Err()
}

// uploadImport is POST /customer-imports (multipart: "file"): the check, and the draft.
func uploadImport(c *Ctx) (any, error) {
	var file klar.Part
	files := 0
	for _, p := range c.Parts() {
		if p.Name == "file" && p.Filename != "" {
			file = p
			files++
		}
	}
	if files != 1 {
		return nil, c.Invalid("file", "Choose one file.", "Velg én fil.")
	}
	if len(file.Body) > maxImportFile {
		return nil, c.Invalid("file", "The file is larger than 1 MB.", "Filen er større enn 1 MB.")
	}
	rows, err := c.readImport(file.Body)
	if err != nil {
		return nil, err
	}
	ready, err := c.checkImport(rows)
	if err != nil {
		return nil, err
	}
	name := cleanFileName(file.Filename)
	raw, err := json.Marshal(rows)
	if err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO customer_imports(file_name,rows,created_by,created_at) VALUES(?,?,?,?)`, name, string(raw), c.User.ID, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.Audit("customer.importCheck", "customerImport", id, fmt.Sprintf("%s: %d of %d rows ready", name, len(ready), len(rows)), nil); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return map[string]any{"id": id, "fileName": name, "ready": len(ready), "rows": rows}, nil
}

// confirmImport is POST /customer-imports/{id}/confirm, for the person who uploaded the file.
// The rows are checked again: a colleague may have made one of the customers in between.
func confirmImport(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var name, raw, done string
	err = c.DB.QueryRow(`SELECT file_name,rows,done_at FROM customer_imports WHERE id=? AND created_by=?`, id, c.User.ID).Scan(&name, &raw, &done)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.Fail(404, "notFound", "That import does not exist. Upload the file again.", "Importen finnes ikke. Last opp filen på nytt.")
	}
	if err != nil {
		return nil, err
	}
	if done != "" {
		return nil, c.Fail(409, "alreadyImported", "This file has already been imported.", "Filen er allerede importert.")
	}
	var rows []ImportRow
	if err = json.Unmarshal([]byte(raw), &rows); err != nil {
		return nil, err
	}
	ready, err := c.checkImport(rows)
	if err != nil {
		return nil, err
	}
	if len(ready) == 0 {
		return nil, c.Fail(409, "nothingToImport", "No row in the file can be imported.", "Ingen rader i filen kan importeres.")
	}
	for i := range ready {
		if _, err = c.insertCustomer(&ready[i]); err != nil {
			return nil, err
		}
	}
	// The customers are in their own table now: the draft's copy of them goes.
	if _, err = c.DB.Exec(`UPDATE customer_imports SET rows='[]',done_at=? WHERE id=?`, stamp(c.Now()), id); err != nil {
		return nil, err
	}
	if err = c.Audit("customer.import", "customerImport", id, fmt.Sprintf("%s: %d customers", name, len(ready)), nil); err != nil {
		return nil, err
	}
	return map[string]any{"created": len(ready), "skipped": len(rows) - len(ready)}, nil
}

// dropOldImports deletes the drafts nobody confirmed (scheduler.go).
func dropOldImports(db DB, now time.Time) error {
	_, err := db.Exec(`DELETE FROM customer_imports WHERE done_at='' AND created_at<?`, stamp(now.Add(-importLife)))
	return err
}
