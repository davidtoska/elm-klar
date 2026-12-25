package main

// The directory row of somebody who has an account here (f3-1, f3-4). It is written with the
// session, so the first answer after a registration already knows the role; the workplace asks
// again for accounts whose session is older than this.

import "database/sql"

// ensureEmployee gives an account its row: the lowest role, or administrator in a directory that
// is still empty, where the first account is meant. An account has a calendar and a clock, so a
// row that is there already says so too; everything else in it is left alone.
func ensureEmployee(tx *sql.Tx, u *user) error {
	var people int
	if err := tx.QueryRow("SELECT COUNT(*) FROM work_employees").Scan(&people); err != nil {
		return err
	}
	const columns = "INSERT OR IGNORE INTO work_employees(email,name,role,department,zone,has_calendar) "
	if people == 0 {
		if _, err := tx.Exec(columns + `SELECT email,json_extract(record,'$.name'),'admin','Operations',COALESCE(json_extract(record,'$.timeZone'),''),1
FROM users ORDER BY rowid LIMIT 1`); err != nil {
			return err
		}
		// Somebody who registers is saved after the session: with nobody before them, they are the first.
		if err := tx.QueryRow("SELECT COUNT(*) FROM work_employees").Scan(&people); err != nil {
			return err
		}
	}
	role := "employee"
	if people == 0 {
		role = "admin"
	}
	if _, err := tx.Exec(columns+"VALUES(?,?,?,'Operations',?,1)", u.Email, u.Name, role, u.TimeZone); err != nil {
		return err
	}
	_, err := tx.Exec("UPDATE work_employees SET has_calendar=1,zone=CASE zone WHEN '' THEN ? ELSE zone END WHERE email=? AND (has_calendar=0 OR zone='')", u.TimeZone, u.Email)
	return err
}
