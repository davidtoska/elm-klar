package main

import (
	"bytes"
	"encoding/csv"
	"fmt"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The CSV writer of COMMON 1.18: `GET /api/<list>/export.csv` calls csvStart, row and
// finish, and answers with the klar.File that finish returns.

const maxCSVRows = 100_000

// csvOut collects one CSV file row by row.
type csvOut struct {
	buf  bytes.Buffer
	cw   *csv.Writer
	name string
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

// csvStart starts the file with the byte order mark (so a spreadsheet reads æøå) and the
// header row, which the caller has already put in the request's language.
func (s *Server) csvStart(list, lang string, header []string) *csvOut {
	out := &csvOut{name: fmt.Sprintf("fleet-%s-%s.csv", list, s.today()), lang: lang}
	out.buf.WriteString("\xEF\xBB\xBF")
	out.cw = csv.NewWriter(&out.buf)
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

func (o *csvOut) finish() klar.File {
	if o.cut {
		_ = o.cw.Write([]string{pick(o.lang,
			fmt.Sprintf("Cut after %d rows.", maxCSVRows), fmt.Sprintf("Avkortet etter %d rader.", maxCSVRows))})
	}
	o.cw.Flush()
	return klar.File{Name: o.name, Type: "text/csv; charset=utf-8", Body: o.buf.Bytes()}
}
