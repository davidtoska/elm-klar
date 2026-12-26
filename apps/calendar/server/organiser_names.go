package main

import "database/sql"

// named gives an event of the older routes the names of its guests: a guest invited in the full
// editor is stored by address alone, and the reader should not have to know who that is.
func named(tx *sql.Tx, ev object) (object, error) {
	for _, p := range objects(ev["attendees"]) {
		if str(p["displayName"]) != "" {
			continue
		}
		var name string
		if err := tx.QueryRow(nameOfAddress, str(p["email"]), str(p["email"])).Scan(&name); err != nil {
			return nil, err
		}
		if name != "" {
			p["displayName"] = name
		}
	}
	return ev, nil
}

// guestName is the name of a guest for the editor: the one of the invitation, else that of the person.
func guestName(tx *sql.Tx, guest object) (name string) {
	if name = str(guest["displayName"]); name == "" {
		_ = tx.QueryRow(nameOfAddress, str(guest["email"]), str(guest["email"])).Scan(&name) // unknown: the address stands
	}
	return name
}

const nameOfAddress = `SELECT COALESCE((SELECT name FROM work_employees WHERE email=?),
(SELECT json_extract(record,'$.name') FROM users WHERE email=?),'')`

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
			err := tx.QueryRow(nameOfAddress, address, address).Scan(&name)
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
