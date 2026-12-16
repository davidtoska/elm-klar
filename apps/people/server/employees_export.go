package main

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"fmt"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// exportEmployees answers the people the directory shows for the same filters as a CSV: a
// header line and one line per person (total + 1 lines). Public and employment columns
// only: no pay, no private data. It is audited.
func (s *Server) exportEmployees(q *req, db DB) (any, error) {
	l, err := s.employeeFilter(q)
	if err != nil {
		return nil, err
	}
	today := q.today()
	rows := [][]string{}
	total, err := q.All(&l, maxExportRows, func(r *sql.Rows) error {
		var e employeeRecord
		if err := e.scan(r); err != nil {
			return err
		}
		rows = append(rows, []string{e.Number, e.FirstName + " " + e.LastName, e.Email, e.Title, e.DepartmentName, e.ManagerName,
			e.state(today), e.Location, e.EmploymentType, fmt.Sprint(e.Level), e.HireDate})
		return nil
	})
	if err != nil {
		return nil, err
	}
	if err := q.audit(db, "export.csv", "employee", 0, fmt.Sprintf("Exported %d people as CSV", len(rows))); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	_ = w.Write([]string{q.say("Number", "Nummer"), q.say("Name", "Navn"), q.say("Email", "E-post"), q.say("Title", "Stilling"),
		q.say("Department", "Avdeling"), q.say("Manager", "Leder"), q.say("Status", "Status"), q.say("Location", "Sted"),
		q.say("Employment type", "Ansettelsestype"), q.say("Level", "Nivå"), q.say("Hired", "Ansatt")})
	for _, r := range rows {
		for i := range r {
			r[i] = formulaGuard(oneLine(r[i]))
		}
		_ = w.Write(r)
	}
	if total > maxExportRows {
		_ = w.Write([]string{q.say("The export stops at 100 000 rows.", "Eksporten stopper ved 100 000 rader.")})
	}
	w.Flush()
	return klar.File{Name: "people-directory-" + q.today() + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}
