package main

import "database/sql"

// nameOrganisers writes organizerName beside the organizer of each event a person may read: the
// name of the person, the name of the calendar when a shared calendar holds the event itself, or
// the address of somebody outside the company. A masked event has no organizer and gets no name.
func nameOrganisers(tx *sql.Tx, items []object, cals map[string]*calendar) error {
	names := map[string]string{}
	for _, item := range items {
		address := str(item["organizer"])
		if address == "" {
			continue
		}
		name, known := names[address]
		if !known {
			err := tx.QueryRow(`SELECT COALESCE((SELECT name FROM work_employees WHERE email=?),
(SELECT json_extract(record,'$.name') FROM users WHERE email=?),'')`, address, address).Scan(&name)
			if err != nil {
				return err
			}
			names[address] = name
		}
		if cal := cals[address]; name == "" && cal != nil && address == str(item["calendarId"]) {
			name = cal.Summary
		}
		item["organizerName"] = first(name, address)
	}
	return nil
}
