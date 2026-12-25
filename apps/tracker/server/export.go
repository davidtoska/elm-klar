package main

import (
	"bytes"
	"database/sql"
	csvfile "encoding/csv"
	"fmt"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// maxExportRows cuts a CSV export; a last line says so (COMMON 1.18).
const maxExportRows = 100000

// formulaGuard puts a quote before a cell a spreadsheet would run as a formula.
func formulaGuard(s string) string {
	if s != "" && strings.ContainsRune("=+-@\t\r", rune(s[0])) {
		return "'" + s
	}
	return s
}

func dayOf(m Moment) string {
	if len(m) >= 10 {
		return string(m[:10])
	}
	return ""
}

// exportIssues answers GET /api/issues/export.csv: every issue the list's filters match, in the list's
// order, as one file (COMMON 1.18).
func (s *Server) exportIssues(c *Ctx) (any, error) {
	w, err := issueFilters(c)
	if err != nil {
		return nil, err
	}
	l := klar.List{Columns: issueColumns, From: issueTables, Sorts: issueSorts, Sort: "updated", Desc: true, Key: "i.id"}
	w.into(&l)
	rows := []IssueRow{}
	total, err := c.All(&l, maxExportRows, func(r *sql.Rows) error {
		row, err := scanIssue(r)
		rows = append(rows, row)
		return err
	})
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "issue", 0, fmt.Sprintf("Exported %d issues as CSV", len(rows)), request(c)); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	out := csvfile.NewWriter(&buf)
	_ = out.Write([]string{c.Say("Key", "Nøkkel"), c.Say("Title", "Tittel"), c.Say("Type", "Type"), c.Say("Status", "Status"), c.Say("Category", "Kategori"),
		c.Say("Priority", "Prioritet"), c.Say("Estimate", "Estimat"), c.Say("Assignee", "Ansvarlig"), c.Say("Sprint", "Sprint"), c.Say("Parent", "Overordnet"),
		c.Say("Labels", "Etiketter"), c.Say("Start date", "Startdato"), c.Say("Due date", "Frist"), c.Say("Created", "Opprettet"), c.Say("Updated", "Endret")})
	for _, r := range rows {
		points := ""
		if r.Estimated {
			points = strconv.Itoa(r.Estimate)
		}
		cells := []string{r.Key, r.Title, r.Type, r.StatusName, r.StatusCategory, r.Priority, points, r.AssigneeName, r.SprintName, r.ParentKey,
			strings.Join(r.Labels, "; "), r.StartDate, r.DueDate, dayOf(r.CreatedAt), dayOf(r.UpdatedAt)}
		for i := range cells {
			cells[i] = formulaGuard(cells[i])
		}
		_ = out.Write(cells)
	}
	if total > maxExportRows {
		_ = out.Write([]string{c.Say("The export stops at 100 000 rows.", "Eksporten stopper ved 100 000 rader.")})
	}
	out.Flush()
	return klar.File{Name: "tracker-issues-" + today(c) + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}
