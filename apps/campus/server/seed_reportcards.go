package main

// The seeded report cards (3.4, F10): every closed term gets a published card per student with completed
// enrolments, issued on the term's last day. Closed terms of the enrolment seed may lack a mark
// (a share of IV has no percent); a missing mark is filled in so every line has one.

func (sd *seeder) reportCards() {
	if sd.err != nil {
		return
	}
	sd.exec(`UPDATE enrollments SET final_mark='3',final_percent_bp=5200 WHERE status='completed' AND final_mark IS NULL`)
	rows, err := sd.tx.Query(`SELECT id,starts_on,ends_on FROM terms WHERE status='closed' ORDER BY starts_on`)
	if err != nil {
		sd.err = err
		return
	}
	type term struct {
		id       int64
		from, to string
	}
	var list []term
	for rows.Next() {
		var t term
		if sd.err = rows.Scan(&t.id, &t.from, &t.to); sd.err != nil {
			rows.Close()
			return
		}
		list = append(list, t)
	}
	rows.Close()
	for _, t := range list {
		if _, sd.err = writeReportCards(sd.tx, t.id, "published", t.to, "Astrid Lund", t.to+"T12:00:00Z", t.from, t.to); sd.err != nil {
			return
		}
	}
}
