package main

// seedVat files every VAT term before the last ended one (plan S20): the settlement entry is
// dated a few days before the due date, and the payable is paid on the due date through a
// bank line matched with an entry to the settlement account, so match score 75 and
// paid_entry_id have seed data. The last ended term and the running term stay open.
func (e *seedEnv) seedVat() error {
	var first string
	if err := e.db.QueryRow(`SELECT COALESCE(MIN(l.entry_date),'') FROM journal_lines l JOIN journal_entries je ON je.id=l.entry_id WHERE je.source<>'opening'`).Scan(&first); err != nil || first == "" {
		return err
	}
	lastEnded := previousTerm(termContaining(e.today))
	user := e.ids["_kari"]
	for t := termContaining(parseDay(first)); t.To < lastEnded.From; t = termContaining(parseDay(t.To).AddDate(0, 0, 1)) {
		due := parseDay(t.Due)
		if due.After(e.today) {
			break
		}
		day := e.weekday(due.AddDate(0, 0, -4))
		id, err := fileVatCore(e.db, user, e.at, t, e.day(day))
		if err != nil {
			return seedErr("vat "+t.Label, err)
		}
		var payable int64
		if err := e.db.QueryRow(`SELECT payable FROM vat_returns WHERE id=?`, id).Scan(&payable); err != nil {
			return err
		}
		if payable > 0 {
			pay := e.weekday(due)
			if err := e.bankEntry(e.day(pay), -payable, "Skatteetaten VAT "+t.Label, "Skatteetaten", "2740", "", user); err != nil {
				return err
			}
		}
	}
	return nil
}
