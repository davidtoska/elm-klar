package main

import "database/sql"

// deferIndexes drops the indexes of the given tables, except those named in keep, and
// answers a function that makes them again from their own SQL. Filling a table first and
// indexing it afterwards is several times faster than keeping six indexes in step with
// a hundred thousand inserts. Everything happens inside the seed's one transaction.
func deferIndexes(tx *sql.Tx, keep map[string]bool, tables ...string) (func() error, error) {
	type index struct{ name, sql string }
	var list []index
	for _, table := range tables {
		// An index without SQL belongs to a constraint and stays.
		rows, err := tx.Query(`SELECT name,sql FROM sqlite_master WHERE type='index' AND tbl_name=? AND sql IS NOT NULL ORDER BY rowid`, table)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var i index
			if err := rows.Scan(&i.name, &i.sql); err != nil {
				rows.Close()
				return nil, err
			}
			if !keep[i.name] {
				list = append(list, i)
			}
		}
		if err := rows.Close(); err != nil {
			return nil, err
		}
	}
	for _, i := range list {
		if _, err := tx.Exec(`DROP INDEX "` + i.name + `"`); err != nil {
			return nil, err
		}
	}
	return func() error {
		for _, i := range list {
			if _, err := tx.Exec(i.sql); err != nil {
				return err
			}
		}
		return nil
	}, nil
}
