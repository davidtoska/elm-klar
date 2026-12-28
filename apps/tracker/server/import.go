package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"net/http"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Import of issues from a CSV file (E6, screen 33). The preview reads the file, keeps its cells in imports
// and answers every row as the fields of an issue, with what it could not read; the mapping can be changed
// and answers the same again; the import writes all rows or none. An open import belongs to the person who
// sent the file.

// ImportRow is a row of the file as an issue. Unread holds the file's own text of the cells that say
// nothing the project knows; Problems has a sentence for each field that stops the import.
type ImportRow struct {
	Line       int               `json:"line"`
	Title      string            `json:"title"`
	Type       string            `json:"type"`
	Priority   string            `json:"priority"`
	Status     string            `json:"status"`
	Estimate   *int              `json:"estimate"`
	AssigneeID *int64            `json:"assigneeId"`
	Labels     string            `json:"labels"`
	StartDate  string            `json:"startDate"`
	DueDate    string            `json:"dueDate"`
	Unread     map[string]string `json:"unread"`
	Problems   map[string]string `json:"problems"`
	SameAs     string            `json:"sameAs"`

	description string
}

type importColumn struct {
	Name   string `json:"name"`
	Sample string `json:"sample"`
}

type importPerson struct {
	ID    int64  `json:"id"`
	Name  string `json:"name"`
	email string
}

type importStatus struct {
	Key  string `json:"key"`
	Name string `json:"name"`
}

// ImportPreview answers the preview and every change of the mapping.
type ImportPreview struct {
	ID         int64          `json:"id"`
	ProjectKey string         `json:"projectKey"`
	FileName   string         `json:"fileName"`
	Columns    []importColumn `json:"columns"`
	Mapping    map[string]int `json:"mapping"`
	Statuses   []importStatus `json:"statuses"`
	People     []importPerson `json:"people"`
	Rows       []ImportRow    `json:"rows"`
	Problems   int            `json:"problemRows"`
}

type storedImport struct {
	id, project int64
	key, file   string
	columns     []string
	mapping     map[string]int
	lines       []importLine
	state       string
}

// importProject is the project of an import: one the caller sees and that still takes changes.
func importProject(c *Ctx, key string) (int64, error) {
	vis, args := visibleProjects(c, "p")
	var id int64
	err := c.DB.QueryRow(`SELECT p.id FROM projects p WHERE p.key=? AND `+vis, append([]any{key}, args...)...).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, c.Invalid("project", "Choose a project.", "Velg et prosjekt.")
	}
	if err != nil {
		return 0, err
	}
	return id, requireWritable(c, id)
}

func (s *Server) previewImport(c *Ctx) (any, error) {
	key := c.Param("project")
	project, err := importProject(c, key)
	if err != nil {
		return nil, err
	}
	var file klar.Part
	for _, p := range c.Parts() {
		if p.Name == "file" && p.Filename != "" {
			file = p
		}
	}
	columns, lines, err := splitCSV(c, file.Body)
	if err != nil {
		return nil, err
	}
	imp := &storedImport{project: project, key: key, file: attachmentName(file.Filename), columns: columns, mapping: guessMapping(columns), lines: lines, state: "open"}
	names, _ := json.Marshal(columns)
	mapping, _ := json.Marshal(imp.mapping)
	cells, _ := json.Marshal(lines)
	res, err := c.DB.Exec(`INSERT INTO imports(project,user,file_name,columns,mapping,cells,created_at) VALUES(?,?,?,?,?,?,?)`,
		project, c.User.ID, imp.file, string(names), string(mapping), string(cells), stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	imp.id, _ = res.LastInsertId()
	if err = c.Audit("import.preview", "import", imp.id, fmt.Sprintf("Read %s for %s, %d rows", imp.file, key, len(lines)), request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return importAnswer(c, imp)
}

// loadImport finds an open import of the caller.
func loadImport(c *Ctx, id int64) (*storedImport, error) {
	imp := &storedImport{id: id}
	var columns, mapping, cells string
	err := c.DB.QueryRow(`SELECT m.project,p.key,m.file_name,m.columns,m.mapping,m.cells,m.state FROM imports m JOIN projects p ON p.id=m.project WHERE m.id=? AND m.user=?`, id, c.User.ID).
		Scan(&imp.project, &imp.key, &imp.file, &columns, &mapping, &cells, &imp.state)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errMissing
	}
	if err != nil {
		return nil, err
	}
	if imp.state != "open" {
		return nil, c.Fail(http.StatusConflict, "alreadyImported", "This file is imported already.", "Denne filen er allerede importert.")
	}
	if _, err = importProject(c, imp.key); err != nil {
		return nil, err
	}
	for text, into := range map[string]any{columns: &imp.columns, mapping: &imp.mapping, cells: &imp.lines} {
		if err = json.Unmarshal([]byte(text), into); err != nil {
			return nil, err
		}
	}
	return imp, nil
}

func (s *Server) remapImport(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Mapping map[string]int `json:"mapping"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	imp, err := loadImport(c, id)
	if err != nil {
		return nil, err
	}
	for field, column := range in.Mapping {
		if !importFieldKnown(field) || column < 0 || column >= len(imp.columns) {
			return nil, c.Invalid("mapping", "Choose columns of the file.", "Velg kolonner fra filen.")
		}
	}
	if _, ok := in.Mapping["title"]; !ok {
		return nil, c.Invalid("title", "Choose the column that holds the title.", "Velg kolonnen som har tittelen.")
	}
	if maps.Equal(imp.mapping, in.Mapping) {
		out, err := importAnswer(c, imp)
		return asItIs(c, out, err)
	}
	imp.mapping = in.Mapping
	mapping, _ := json.Marshal(in.Mapping)
	if _, err = c.DB.Exec(`UPDATE imports SET mapping=? WHERE id=?`, string(mapping), id); err != nil {
		return nil, err
	}
	if err = c.Audit("import.mapping", "import", id, fmt.Sprintf("Chose the columns of %s", imp.file), request(c)); err != nil {
		return nil, err
	}
	return importAnswer(c, imp)
}

// importContext is what the words of a file are read against.
type importContext struct {
	statuses []importStatus
	people   []importPerson
	titles   map[string]string // the title in lower case of a live issue, to its key
}

func newImportContext(c *Ctx, project int64) (*importContext, error) {
	x := &importContext{statuses: []importStatus{}, people: []importPerson{}, titles: map[string]string{}}
	each := func(query string, args []any, scan func(*sql.Rows) error) error {
		rows, err := c.DB.Query(query, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			if err = scan(rows); err != nil {
				return err
			}
		}
		return rows.Err()
	}
	err := each(`SELECT key,name FROM workflow_statuses WHERE project=? ORDER BY position`, []any{project}, func(r *sql.Rows) error {
		var s importStatus
		err := r.Scan(&s.Key, &s.Name)
		x.statuses = append(x.statuses, s)
		return err
	})
	if err != nil {
		return nil, err
	}
	err = each(`SELECT id,name,email FROM users WHERE active=1 AND role<>'guest' ORDER BY name,id`, nil, func(r *sql.Rows) error {
		var p importPerson
		err := r.Scan(&p.ID, &p.Name, &p.email)
		x.people = append(x.people, p)
		return err
	})
	if err != nil {
		return nil, err
	}
	err = each(`SELECT i.title,p.key||'-'||i.number FROM issues i JOIN projects p ON p.id=i.project WHERE i.project=? AND i.deleted_at='' ORDER BY i.id DESC`, []any{project}, func(r *sql.Rows) error {
		var title, key string
		err := r.Scan(&title, &key)
		x.titles[strings.ToLower(title)] = key
		return err
	})
	return x, err
}

// read turns one row of the file into the fields of an issue. An empty type is a task and an empty
// priority medium, as in the form.
func (x *importContext) read(c *Ctx, imp *storedImport, line importLine) ImportRow {
	cell := func(field string) string {
		if i, ok := imp.mapping[field]; ok && i < len(line.Cells) {
			return line.Cells[i]
		}
		return ""
	}
	row := ImportRow{Line: line.Line, Title: cell("title"), Type: "task", Priority: "medium", Labels: strings.Join(splitLabels(cell("labels")), ", "),
		Unread: map[string]string{}, Problems: map[string]string{}, description: cell("description")}
	unread := func(field, text, en, nb string) {
		row.Unread[field] = text
		quoted := shorten(text, 60)
		row.Problems[field] = c.Say(`"`+quoted+`" `+en, "«"+quoted+"» "+nb)
	}
	if text := cell("type"); text != "" {
		if row.Type = typeWords[strings.ToLower(text)]; row.Type == "" {
			unread("type", text, "is not a type. Choose epic, story, task or bug.", "er ikke en type. Velg epic, historie, oppgave eller feil.")
		}
	}
	if text := cell("priority"); text != "" {
		if row.Priority = priorityWords[strings.ToLower(text)]; row.Priority == "" {
			unread("priority", text, "is not a priority. Choose low, medium, high or urgent.", "er ikke en prioritet. Velg lav, middels, høy eller haster.")
		}
	}
	if text := cell("status"); text != "" {
		for _, s := range x.statuses {
			if strings.EqualFold(s.Name, text) || strings.EqualFold(s.Key, text) {
				row.Status = s.Key
				break
			}
		}
		if row.Status == "" {
			unread("status", text, "is not a status of this project. Choose one, or leave it empty for the first.", "er ikke en status i dette prosjektet. Velg en, eller la feltet stå tomt for den første.")
		}
	}
	if text := cell("estimate"); text != "" {
		if m := wholeNumber.FindStringSubmatch(text); m != nil {
			n, _ := strconv.Atoi(m[1])
			row.Estimate = &n
		} else {
			unread("estimate", text, "is not a whole number of points.", "er ikke et helt antall poeng.")
		}
	}
	if text := cell("assigneeId"); text != "" {
		found := []int64{}
		for _, p := range x.people {
			if strings.EqualFold(p.Name, text) || strings.EqualFold(p.email, text) {
				found = append(found, p.ID)
			}
		}
		if len(found) == 1 {
			row.AssigneeID = &found[0]
		} else {
			unread("assigneeId", text, "is not one person here. Choose one, or leave it empty.", "er ikke én person her. Velg en, eller la feltet stå tomt.")
		}
	}
	date := func(field string) string {
		text := cell(field)
		if text == "" {
			return ""
		}
		day, ok := readDate(text)
		if !ok {
			unread(field, text, "is not a date. Write 2026-12-14.", "er ikke en dato. Skriv 14.12.2026.")
		}
		return day
	}
	row.StartDate, row.DueDate = date("startDate"), date("dueDate")
	row.SameAs = x.titles[strings.ToLower(row.Title)]
	return row
}

// check applies the rules of an issue to a row and adds what they say to its problems.
func (r *ImportRow) check(c *Ctx, rec *issueRec) {
	set := func(v string) Opt[string] { return Opt[string]{Set: true, Value: v} }
	p := issuePatch{Title: set(r.Title), Description: set(r.description), StartDate: set(r.StartDate), DueDate: set(r.DueDate),
		Labels: Opt[[]string]{Set: true, Value: splitLabels(r.Labels)}, Type: set(r.Type), Priority: set(r.Priority)}
	if r.Status != "" {
		p.Status = set(r.Status)
	}
	if r.Estimate != nil {
		p.Estimate = Opt[int]{Set: true, Value: *r.Estimate}
	}
	if r.AssigneeID != nil {
		p.Assignee = Opt[int64]{Set: true, Value: *r.AssigneeID}
	}
	for field, message := range applyPatch(c, rec, p, true) {
		if _, had := r.Problems[field]; !had {
			r.Problems[field] = message
		}
	}
}

func importAnswer(c *Ctx, imp *storedImport) (*ImportPreview, error) {
	x, err := newImportContext(c, imp.project)
	if err != nil {
		return nil, err
	}
	out := &ImportPreview{ID: imp.id, ProjectKey: imp.key, FileName: imp.file, Columns: []importColumn{}, Mapping: imp.mapping, Statuses: x.statuses, People: x.people, Rows: []ImportRow{}}
	for i, name := range imp.columns {
		column := importColumn{Name: name}
		for _, line := range imp.lines {
			if line.Cells[i] != "" {
				column.Sample = shorten(line.Cells[i], 60)
				break
			}
		}
		out.Columns = append(out.Columns, column)
	}
	if _, ok := imp.mapping["title"]; !ok {
		return out, nil // without a title there are no issues to show
	}
	for _, line := range imp.lines {
		row := x.read(c, imp, line)
		row.check(c, newIssue(c, imp.project, imp.key))
		if len(row.Problems) > 0 {
			out.Problems++
		}
		out.Rows = append(out.Rows, row)
	}
	return out, nil
}

func shorten(s string, max int) string {
	s = strings.Join(strings.Fields(s), " ")
	if r := []rune(s); len(r) > max {
		return string(r[:max-1]) + "…"
	}
	return s
}

// importProblems is the most sentences a refused import answers.
const importProblems = 100

func (s *Server) runImport(c *Ctx) (any, error) {
	var in struct {
		ID     int64       `json:"id"`
		Triage bool        `json:"triage"`
		Skip   []int       `json:"skip"`
		Rows   []ImportRow `json:"rows"` // the rows changed in the review, whole
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	imp, err := loadImport(c, in.ID)
	if err != nil {
		return nil, err
	}
	if _, ok := imp.mapping["title"]; !ok {
		return nil, c.Invalid("title", "Choose the column that holds the title.", "Velg kolonnen som har tittelen.")
	}
	x, err := newImportContext(c, imp.project)
	if err != nil {
		return nil, err
	}
	skip, changed := map[int]bool{}, map[int]ImportRow{}
	for _, line := range in.Skip {
		skip[line] = true
	}
	for _, row := range in.Rows {
		changed[row.Line] = row
	}
	bad := map[string]string{}
	issues := []*issueRec{}
	for _, line := range imp.lines {
		if skip[line.Line] {
			continue
		}
		row := x.read(c, imp, line)
		if edit, ok := changed[line.Line]; ok {
			edit.description, edit.Problems = row.description, map[string]string{}
			row = edit
		}
		rec := newIssue(c, imp.project, imp.key)
		row.check(c, rec)
		for field, message := range row.Problems {
			if len(bad) < importProblems {
				bad[fmt.Sprintf("rows.%d.%s", line.Line, field)] = message
			}
		}
		issues = append(issues, rec)
	}
	if len(bad) > 0 {
		return nil, invalid(c, bad)
	}
	if len(issues) == 0 {
		return nil, c.Invalid("rows", "No rows are left to import.", "Det er ingen rader igjen å importere.")
	}
	for _, rec := range issues {
		if err = insertIssue(c, rec, in.Triage); err != nil {
			return nil, err
		}
	}
	first, last := issues[0].key(), issues[len(issues)-1].key()
	if _, err = c.DB.Exec(`UPDATE imports SET state='done',cells='[]',created=?,done_at=? WHERE id=?`, len(issues), stamp(c.Now()), imp.id); err != nil {
		return nil, err
	}
	if err = c.Audit("import", "issue", 0, fmt.Sprintf("Imported %d issues from %s, %s to %s", len(issues), imp.file, first, last), request(c)); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return map[string]any{"created": len(issues), "firstKey": first, "lastKey": last, "projectKey": imp.key}, nil
}
