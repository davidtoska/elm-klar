package main

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

const maxExportRows = 100_000

// csvCell guards a text cell against formula injection: a leading = + - @ or tab gets a quote.
func csvCell(s string) string {
	if s != "" && strings.ContainsRune("=+-@\t\r", rune(s[0])) {
		return "'" + s
	}
	return s
}

// csvOut is a CSV answer being written: a UTF-8 byte order mark, the header row, then the rows.
type csvOut struct {
	*csv.Writer
	name string
	buf  *bytes.Buffer
}

func (c *Ctx) csvWriter(filename string, header []string) *csvOut {
	buf := &bytes.Buffer{}
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(buf)
	_ = w.Write(header)
	return &csvOut{Writer: w, name: filename, buf: buf}
}

// file ends the answer; klar sends it as an attachment.
func (o *csvOut) file() klar.File {
	o.Flush()
	return klar.File{Name: o.name, Type: "text/csv; charset=utf-8", Body: o.buf.Bytes()}
}

// exportServices is GET /services/export.csv: every service the list parameters match, no paging.
func (s *Server) exportServices(c *Ctx) (any, error) {
	l, err := c.servicesList()
	if err != nil {
		return nil, err
	}
	l.Columns = serviceColumns + ",(SELECT COALESCE(group_concat(tag,' '),'') FROM (SELECT tag FROM service_tags WHERE service_id=s.id ORDER BY tag))"
	type line struct {
		r    serviceRow
		tags string
	}
	var lines []line
	total, err := c.All(l, maxExportRows, func(rows *sql.Rows) error {
		var ln line
		var since string
		ln.r.Spark = nil
		if err := rows.Scan(&ln.r.id, &ln.r.Key, &ln.r.Name, &ln.r.Kind, &ln.r.Tier, &ln.r.Language, &ln.r.Version, &ln.r.Team.ID, &ln.r.Team.Key, &ln.r.Team.Name, &ln.r.Team.ColorHex, &ln.r.Status, &since, &ln.tags); err != nil {
			return err
		}
		lines = append(lines, ln)
		return nil
	})
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "service", "", "Exported the services list", map[string]any{"rows": min(len(lines), maxExportRows)}); err != nil {
		return nil, err
	}
	name := "pulse-services-" + c.Now().UTC().Format("2006-01-02") + ".csv"
	w := c.csvWriter(name, []string{c.Say("Key", "Nøkkel"), c.Say("Name", "Navn"), c.Say("Kind", "Type"), c.Say("Tier", "Nivå"), c.Say("Team", "Team"), c.Say("Status", "Status"), c.Say("Language", "Språk"), c.Say("Tags", "Etiketter")})
	for _, ln := range lines {
		_ = w.Write([]string{csvCell(ln.r.Key), csvCell(ln.r.Name), ln.r.Kind, strconv.Itoa(ln.r.Tier), csvCell(ln.r.Team.Name), ln.r.Status, csvCell(ln.r.Language), csvCell(ln.tags)})
	}
	if total > maxExportRows {
		_ = w.Write([]string{c.Say("Cut at "+strconv.Itoa(maxExportRows)+" rows.", "Kuttet ved "+strconv.Itoa(maxExportRows)+" rader.")})
	}
	return w.file(), nil
}
