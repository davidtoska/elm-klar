package main

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"fmt"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// maxExportRows cuts a CSV export; a last line says so (COMMON 1.18).
const maxExportRows = 100000

// formulaGuard keeps a spreadsheet from running a cell as a formula.
func formulaGuard(s string) string {
	if s != "" && strings.ContainsRune("=+-@\t\r", rune(s[0])) {
		return "'" + s
	}
	return s
}

// oneLine puts a free text on one line, so a CSV has exactly one line per row.
func oneLine(s string) string {
	return strings.Join(strings.Fields(s), " ")
}

// exportLeave answers the leave requests of the list, with the same filters and the same
// scope, as a CSV: a header line and one line per request (total + 1 lines). It is audited.
func (s *Server) exportLeave(q *req, db DB) (any, error) {
	l, err := s.leaveFilter(q, db)
	if err != nil {
		return nil, err
	}
	rows := [][]string{}
	total, err := q.All(&l, maxExportRows, func(r *sql.Rows) error {
		x, err := s.scanLeave(r, q.user)
		if err != nil {
			return err
		}
		half := ""
		if x.HalfStart || x.HalfEnd {
			half = q.say("yes", "ja")
		}
		rows = append(rows, []string{x.EmployeeName, x.DepartmentName, x.Type, x.StartDate, x.EndDate, fmt.Sprintf("%.2f", float64(x.AmountC)/100), half, x.Status, x.DecidedByName, oneLine(x.Reason)})
		return nil
	})
	if err != nil {
		return nil, err
	}
	if err := q.audit(db, "export.csv", "leave", 0, fmt.Sprintf("Exported %d leave requests as CSV", len(rows))); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	_ = w.Write([]string{q.say("Person", "Person"), q.say("Department", "Avdeling"), q.say("Type", "Type"), q.say("From", "Fra"), q.say("To", "Til"),
		q.say("Days", "Dager"), q.say("Half day", "Halv dag"), q.say("Status", "Status"), q.say("Decided by", "Avgjort av"), q.say("Reason", "Begrunnelse")})
	for _, r := range rows {
		for i := range r {
			r[i] = formulaGuard(r[i])
		}
		_ = w.Write(r)
	}
	if total > maxExportRows {
		_ = w.Write([]string{q.say("The export stops at 100 000 rows.", "Eksporten stopper ved 100 000 rader.")})
	}
	w.Flush()
	return klar.File{Name: "people-leave-requests-" + q.today() + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}
