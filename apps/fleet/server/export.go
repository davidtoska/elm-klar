package main

import (
	"encoding/csv"
	"fmt"
	"net/http"
	"strings"
)

// The CSV writer of COMMON 1.18. No route uses it yet: the list slices add the routes
// (`GET /api/<list>/export.csv`) and call csvStart, row and finish.

const maxCSVRows = 100_000

// csvOut streams one CSV file row by row.
type csvOut struct {
	w    http.ResponseWriter
	cw   *csv.Writer
	rows int
	cut  bool
	lang string
}

// guardCell stops a spreadsheet from running a formula: a cell that starts with =, +, -, @
// or a tab gets a leading apostrophe.
func guardCell(cell string) string {
	if cell != "" && strings.ContainsRune("=+-@\t", rune(cell[0])) {
		return "'" + cell
	}
	return cell
}

// csvStart writes the headers, the byte order mark (so a spreadsheet reads æøå) and the
// header row, which the caller has already put in the request's language.
func (c *Ctx) csvStart(list string, header []string) *csvOut {
	h := c.w.Header()
	h.Set("Content-Type", "text/csv; charset=utf-8")
	h.Set("Content-Disposition", fmt.Sprintf("attachment; filename=\"fleet-%s-%s.csv\"", list, c.s.today()))
	c.w.WriteHeader(http.StatusOK)
	_, _ = c.w.Write([]byte("\xEF\xBB\xBF"))
	out := &csvOut{w: c.w, cw: csv.NewWriter(c.w), lang: languageOf(c.r)}
	_ = out.cw.Write(header)
	return out
}

// row writes one row and reports whether there is room for more. After maxCSVRows rows it
// writes nothing and finish adds the line that says the file was cut.
func (o *csvOut) row(cells ...string) bool {
	if o.rows >= maxCSVRows {
		o.cut = true
		return false
	}
	guarded := make([]string, len(cells))
	for i, cell := range cells {
		guarded[i] = guardCell(cell)
	}
	_ = o.cw.Write(guarded)
	o.rows++
	return true
}

func (o *csvOut) finish() {
	if o.cut {
		_ = o.cw.Write([]string{pick(o.lang,
			fmt.Sprintf("Cut after %d rows.", maxCSVRows), fmt.Sprintf("Avkortet etter %d rader.", maxCSVRows))})
	}
	o.cw.Flush()
}
