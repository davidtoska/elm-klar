package main

// withoutIndexes runs one bulk step of the seed without the plain indexes of the three largest
// tables, and builds them again after it. Keeping them in order row by row cost a third of the
// full seed. No statement of those steps looks rows up by them; UNIQUE indexes stay, because
// they are rules.
func withoutIndexes(db DB, step func() error) error {
	rows, err := db.Query(`SELECT name,sql FROM sqlite_master WHERE type='index' AND sql LIKE 'CREATE INDEX%'
 AND tbl_name IN ('journal_lines','journal_entries','bank_transactions') ORDER BY name`)
	if err != nil {
		return err
	}
	var names, texts []string
	for rows.Next() {
		var name, text string
		if err := rows.Scan(&name, &text); err != nil {
			_ = rows.Close()
			return err
		}
		names, texts = append(names, name), append(texts, text)
	}
	if err := rows.Close(); err != nil {
		return err
	}
	for _, name := range names {
		if _, err := db.Exec(`DROP INDEX ` + name); err != nil {
			return err
		}
	}
	if err := step(); err != nil {
		return err
	}
	for _, text := range texts {
		if _, err := db.Exec(text); err != nil {
			return err
		}
	}
	return nil
}
