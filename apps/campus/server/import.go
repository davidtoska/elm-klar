package main

import (
	"encoding/csv"
	"errors"
	"fmt"
	"io"
	"strconv"
	"strings"
)

// Import of applicants from a CSV file (S33). The file is read here and not in the browser, so the rules
// of a row are the rules of an application; the page sends the corrected rows back and never the file twice.

const (
	importMaxBytes = 512 << 10
	importMaxRows  = 300
)

// importRow is one applicant as text, as the file and the grid have it. Line is the row's place in the file.
type importRow struct {
	Line          int             `json:"line"`
	FirstName     string          `json:"firstName"`
	LastName      string          `json:"lastName"`
	DateOfBirth   string          `json:"dateOfBirth"`
	YearLevel     string          `json:"yearLevel"`
	CurrentSchool string          `json:"currentSchool"`
	GuardianName  string          `json:"guardianName"`
	GuardianEmail string          `json:"guardianEmail"`
	GuardianPhone string          `json:"guardianPhone"`
	Source        string          `json:"source"`
	Problems      []importProblem `json:"problems"`
}

type importProblem struct {
	Column string `json:"column"`
	Text   string `json:"text"`
}

type importIn struct {
	IntakeYearID int64       `json:"intakeYearId"`
	CSV          string      `json:"csv"`
	Rows         []importRow `json:"rows"`
}

// importColumns is the columns of the file: the English and the Norwegian heading and the cell they fill.
var importColumns = []struct {
	name, nb string
	required bool
	cell     func(*importRow) *string
}{
	{"firstName", "fornavn", true, func(r *importRow) *string { return &r.FirstName }},
	{"lastName", "etternavn", true, func(r *importRow) *string { return &r.LastName }},
	{"dateOfBirth", "fødselsdato", true, func(r *importRow) *string { return &r.DateOfBirth }},
	{"yearLevel", "trinn", true, func(r *importRow) *string { return &r.YearLevel }},
	{"currentSchool", "nåværende skole", false, func(r *importRow) *string { return &r.CurrentSchool }},
	{"guardianName", "foresatt", true, func(r *importRow) *string { return &r.GuardianName }},
	{"guardianEmail", "e-post", false, func(r *importRow) *string { return &r.GuardianEmail }},
	{"guardianPhone", "telefon", false, func(r *importRow) *string { return &r.GuardianPhone }},
	{"source", "kilde", false, func(r *importRow) *string { return &r.Source }},
}

// parseApplicants reads the file: a heading line and a row per applicant, with comma or semicolon (what a
// Norwegian Excel writes), headings in either language and any order. A heading it does not know is refused.
func (c *Ctx) parseApplicants(text string) ([]importRow, error) {
	if len(text) > importMaxBytes {
		return nil, c.Invalid("csv", "The file is larger than 512 KiB.", "Filen er større enn 512 KiB.")
	}
	text = strings.TrimPrefix(text, "\ufeff")
	head, _, _ := strings.Cut(text, "\n")
	reader := csv.NewReader(strings.NewReader(text))
	if strings.Count(head, ";") > strings.Count(head, ",") {
		reader.Comma = ';'
	}
	names, err := reader.Read()
	if err != nil {
		return nil, c.Invalid("csv", "The file has no heading line.", "Filen har ingen overskriftslinje.")
	}
	cells, seen := make([]func(*importRow) *string, len(names)), map[string]bool{}
	for i, name := range names {
		name = strings.TrimSpace(name)
		for _, col := range importColumns {
			if strings.EqualFold(name, col.name) || strings.EqualFold(name, col.nb) {
				cells[i] = col.cell
				if seen[col.name] {
					cells[i] = nil
				}
				seen[col.name] = true
			}
		}
		if cells[i] == nil {
			return nil, c.Invalid("csv", fmt.Sprintf("Unknown or repeated column: %q.", name), fmt.Sprintf("Ukjent eller gjentatt kolonne: %q.", name))
		}
	}
	for _, col := range importColumns {
		if col.required && !seen[col.name] {
			return nil, c.Invalid("csv", "The column "+col.name+" is missing.", "Kolonnen "+col.nb+" mangler.")
		}
	}
	rows := []importRow{}
	for {
		record, err := reader.Read()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			line, _ := reader.FieldPos(0)
			var bad *csv.ParseError
			if errors.As(err, &bad) {
				line = bad.Line
			}
			return nil, c.Invalid("csv", fmt.Sprintf("Line %d cannot be read: it has another number of cells than the heading, or a quote is open.", line),
				fmt.Sprintf("Linje %d kan ikke leses: den har et annet antall celler enn overskriften, eller et anførselstegn er åpent.", line))
		}
		if len(rows) == importMaxRows {
			return nil, c.Invalid("csv", fmt.Sprintf("At most %d applicants in one file.", importMaxRows), fmt.Sprintf("Høyst %d søkere i én fil.", importMaxRows))
		}
		line, _ := reader.FieldPos(0)
		row := importRow{Line: line}
		for i, val := range record {
			*cells[i](&row) = strings.TrimSpace(val)
		}
		rows = append(rows, row)
	}
	if len(rows) == 0 {
		return nil, c.Invalid("csv", "The file has no applicants.", "Filen har ingen søkere.")
	}
	return rows, nil
}

// checkImport fills the problems of every row and answers the rows as applications and how many cells are wrong.
func (c *Ctx) checkImport(year int64, rows []importRow) ([]applicationIn, int, error) {
	known := map[string]string{}
	key := func(first, last, birth string) string {
		return strings.ToLower(strings.TrimSpace(first) + "|" + strings.TrimSpace(last) + "|" + birth)
	}
	found, err := c.DB.Query(`SELECT number,first_name,last_name,COALESCE(date_of_birth,'') FROM applications WHERE intake_year_id=?`, year)
	if err != nil {
		return nil, 0, err
	}
	defer found.Close()
	for found.Next() {
		var number, first, last, birth string
		if err = found.Scan(&number, &first, &last, &birth); err != nil {
			return nil, 0, err
		}
		known[key(first, last, birth)] = number
	}
	if err = found.Err(); err != nil {
		return nil, 0, err
	}
	list, wrong := make([]applicationIn, len(rows)), 0
	for i := range rows {
		row := &rows[i]
		row.Problems = []importProblem{}
		add := func(field, en, nb string) {
			row.Problems = append(row.Problems, importProblem{field, c.Say(en, nb)})
			wrong++
		}
		row.Source = strings.ToLower(strings.TrimSpace(row.Source))
		if row.Source == "" {
			row.Source = "web"
		}
		birth := strings.TrimSpace(row.DateOfBirth)
		in := applicationIn{IntakeYearID: year, FirstName: row.FirstName, LastName: row.LastName, DateOfBirth: &birth, CurrentSchool: row.CurrentSchool,
			GuardianName: row.GuardianName, GuardianEmail: row.GuardianEmail, GuardianPhone: row.GuardianPhone, Source: row.Source}
		in.YearLevel, _ = strconv.Atoi(strings.TrimSpace(row.YearLevel))
		c.checkApplication(&in, true, func(field, en, nb string) {
			if field == "siblingOf" { // the file cannot name the sibling
				field, en, nb = "source", "Import as referral, and choose the sibling on the application.", "Importer som anbefaling, og velg søskenet på søknaden."
			} else if field == "source" {
				en, nb = "Use web, referral or fair.", "Bruk web, referral eller fair."
			}
			add(field, en, nb)
		})
		if birth != "" && in.FirstName != "" {
			k := key(in.FirstName, in.LastName, birth)
			if number, ok := known[k]; ok && strings.HasPrefix(number, "A-") {
				add("firstName", "Has the application "+number+" already.", "Har allerede søknaden "+number+".")
			} else if ok {
				add("firstName", "The same applicant as line "+number+".", "Samme søker som linje "+number+".")
			} else {
				known[k] = strconv.Itoa(row.Line)
			}
		}
		list[i] = in
	}
	return list, wrong, nil
}

func (c *Ctx) importYear(id int64) (starts string, err error) {
	if err = c.DB.QueryRow(`SELECT starts_on FROM academic_years WHERE id=? AND EXISTS (SELECT 1 FROM intakes WHERE academic_year_id=?)`, id, id).Scan(&starts); err != nil {
		return "", c.Invalid("intakeYearId", "Choose a year that takes applications.", "Velg et år som tar imot søknader.")
	}
	return starts, nil
}

// importPreview is POST /api/applications/import/preview: the file, or the corrected rows, with the problems
// of every cell. It writes nothing.
func (s *Server) importPreview(c *Ctx) (any, error) {
	var in importIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if _, err := c.importYear(in.IntakeYearID); err != nil {
		return nil, err
	}
	var err error
	if in.CSV != "" || len(in.Rows) == 0 {
		if in.Rows, err = c.parseApplicants(in.CSV); err != nil {
			return nil, err
		}
	} else if len(in.Rows) > importMaxRows {
		return nil, c.Invalid("rows", "Too many rows.", "For mange rader.")
	}
	_, wrong, err := c.checkImport(in.IntakeYearID, in.Rows)
	if err != nil {
		return nil, err
	}
	return map[string]any{"rows": in.Rows, "problemCount": wrong}, nil
}

// importApplicants is POST /api/applications/import: every row becomes an application in the stage Applied, or
// none does. The rows are checked again, since an application may have come in after the preview.
func (s *Server) importApplicants(c *Ctx) (any, error) {
	var in importIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	starts, err := c.importYear(in.IntakeYearID)
	if err != nil {
		return nil, err
	}
	if len(in.Rows) == 0 || len(in.Rows) > importMaxRows {
		return nil, c.Invalid("rows", fmt.Sprintf("Send 1 to %d rows.", importMaxRows), fmt.Sprintf("Send 1 til %d rader.", importMaxRows))
	}
	list, wrong, err := c.checkImport(in.IntakeYearID, in.Rows)
	if err != nil {
		return nil, err
	}
	if wrong > 0 {
		v := c.Fields()
		for i, row := range in.Rows {
			for _, p := range row.Problems {
				v.Add(fmt.Sprintf("rows.%d.%s", i, p.Column), p.Text, p.Text)
			}
		}
		return nil, v.Err()
	}
	numbers := []string{}
	for _, p := range list {
		n, err := nextNumber(c.DB, "application-"+starts[:4], 1)
		if err != nil {
			return nil, err
		}
		number := fmt.Sprintf("A-%s-%04d", starts[:4], n)
		res, err := c.DB.Exec(`INSERT INTO applications(number,intake_year_id,year_level,first_name,last_name,date_of_birth,current_school,stage,position,stage_since,guardian_name,guardian_email,guardian_phone,source)
			VALUES(?,?,?,?,?,?,?,'applied',(SELECT count(*) FROM applications WHERE intake_year_id=? AND year_level=? AND stage='applied'),?,?,?,?,?)`,
			number, p.IntakeYearID, p.YearLevel, p.FirstName, p.LastName, p.DateOfBirth, p.CurrentSchool, p.IntakeYearID, p.YearLevel, schoolDate(c.Now()),
			p.GuardianName, p.GuardianEmail, p.GuardianPhone, p.Source)
		if err != nil {
			return nil, err
		}
		id, _ := res.LastInsertId()
		if err = c.applicationEvent(id, "", "applied", c.Say("Imported from a file", "Importert fra en fil")); err != nil {
			return nil, err
		}
		if err = c.Audit("application.import", "application", id, fmt.Sprintf("Application %s imported: %s %s", number, p.FirstName, p.LastName), nil); err != nil {
			return nil, err
		}
		numbers = append(numbers, number)
	}
	return map[string]any{"created": len(numbers), "numbers": numbers}, nil
}
