package main

import (
	"encoding/csv"
	"net/http"
	"strconv"
	"strings"
)

// rawDone is what a handler returns after writing its own body.
type rawDone struct{}

const maxExportRows = 100_000

// csvCell guards a text cell against formula injection: a leading = + - @ or tab gets a quote.
func csvCell(s string) string {
	if s != "" && strings.ContainsRune("=+-@\t\r", rune(s[0])) {
		return "'" + s
	}
	return s
}

// csvWriter starts a CSV answer: the headers, a UTF-8 byte order mark and the header row.
func (c *Ctx) csvWriter(filename string, header []string) *csv.Writer {
	h := c.w.Header()
	h.Set("Content-Type", "text/csv; charset=utf-8")
	h.Set("Content-Disposition", `attachment; filename="`+filename+`"`)
	_, _ = c.w.Write([]byte("\xEF\xBB\xBF"))
	w := csv.NewWriter(c.w)
	_ = w.Write(header)
	return w
}

// exportServices is GET /services/export.csv: every service the list parameters match, no paging.
func (s *Server) exportServices(c *Ctx) (any, error) {
	l := c.servicesSpec()
	order := c.orderBy(l)
	if len(l.fields) > 0 {
		return nil, c.invalid(l.fields)
	}
	rows, err := c.db.Query("SELECT "+serviceColumns+",(SELECT COALESCE(group_concat(tag,' '),'') FROM (SELECT tag FROM service_tags WHERE service_id=s.id ORDER BY tag)) FROM "+
		l.from+l.condition()+" ORDER BY "+order+" LIMIT ?", append(append([]any{}, l.args...), maxExportRows+1)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type line struct {
		r    serviceRow
		tags string
	}
	var lines []line
	for rows.Next() {
		var ln line
		var since string
		ln.r.Spark = nil
		if err = rows.Scan(&ln.r.id, &ln.r.Key, &ln.r.Name, &ln.r.Kind, &ln.r.Tier, &ln.r.Language, &ln.r.Version, &ln.r.Team.ID, &ln.r.Team.Key, &ln.r.Team.Name, &ln.r.Team.ColorHex, &ln.r.Status, &since, &ln.tags); err != nil {
			return nil, err
		}
		lines = append(lines, ln)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	rows.Close()
	if err = c.audit("export.csv", "service", "", "Exported the services list", map[string]any{"rows": min(len(lines), maxExportRows)}); err != nil {
		return nil, err
	}
	name := "pulse-services-" + c.now().UTC().Format("2006-01-02") + ".csv"
	w := c.csvWriter(name, []string{c.say("Key", "Nøkkel"), c.say("Name", "Navn"), c.say("Kind", "Type"), c.say("Tier", "Nivå"), c.say("Team", "Team"), c.say("Status", "Status"), c.say("Language", "Språk"), c.say("Tags", "Etiketter")})
	for i, ln := range lines {
		if i == maxExportRows {
			_ = w.Write([]string{c.say("Cut at "+strconv.Itoa(maxExportRows)+" rows.", "Kuttet ved "+strconv.Itoa(maxExportRows)+" rader.")})
			break
		}
		_ = w.Write([]string{csvCell(ln.r.Key), csvCell(ln.r.Name), ln.r.Kind, strconv.Itoa(ln.r.Tier), csvCell(ln.r.Team.Name), ln.r.Status, csvCell(ln.r.Language), csvCell(ln.tags)})
	}
	w.Flush()
	c.status = http.StatusOK
	return rawDone{}, nil
}
