package main

import (
	"maps"
	"slices"
	"time"
)

func init() {
	extraSeedAreas = append(extraSeedAreas, seedArea{name: "macros_nb", version: 1, run: seedMacrosNb})
}

// seedMacrosNb gives the six first macros a Norwegian body and adds six more macros that
// have both languages, so the twelve most used macros answer in the customer's language.
func seedMacrosNb(db DB, now time.Time, cfg seedSize) error {
	norwegian := map[string]string{
		"Acknowledge":             "Hei {{customer.name}},\n\nTakk for henvendelsen. Jeg tar saken og gir deg beskjed snart.\n\n{{agent.name}}",
		"Ask for details":         "Hei {{customer.name}},\n\nKan du sende oss **nøyaktig tidspunkt** og et skjermbilde av problemet?\n\n{{agent.name}}",
		"Refund issued":           "Hei {{customer.firstName}},\n\nRefusjonen er utbetalt. Den skal være på kontoen din innen 3-5 dager.\n\n{{agent.name}}",
		"Escalate to engineering": "Sak #{{ticket.id}} er eskalert til utviklingsteamet. Kunden venter.",
		"Duplicate":               "Hei {{customer.name}},\n\nDette er en duplikat av en tidligere henvendelse, så vi lukker den her.\n\n{{agent.name}}",
		"Password reset help":     "Hei {{customer.name}},\n\nBruk *Glemt passord* på innloggingssiden. E-posten kommer innen et minutt.\n\n{{agent.name}}",
	}
	for _, name := range slices.Sorted(maps.Keys(norwegian)) { // in order, so two seeds give the same rows
		body := norwegian[name]
		if _, err := db.Exec(`INSERT OR IGNORE INTO macro_bodies(macro_id,locale,body) SELECT id,'nb',? FROM macros WHERE name=?`, body, name); err != nil {
			return err
		}
	}
	type action struct{ kind, value string }
	for _, m := range []struct {
		name, desc, en, nb string
		actions            []action
	}{
		{"Request logs", "Ask for logs and timestamps", "Hi {{customer.firstName}},\n\nCould you send the log lines around the error, with the time they were written?\n\n{{agent.signature}}",
			"Hei {{customer.firstName}},\n\nKan du sende loggene rundt feilen, med tidspunktet de ble skrevet?\n\n{{agent.signature}}", []action{{"setStatus", "pending"}}},
		{"Known issue", "Point to the open incident", "Hi {{customer.firstName}},\n\nWe know about this and are working on it. We will write to you on #{{ticket.id}} when it is fixed.\n\n{{agent.name}}",
			"Hei {{customer.firstName}},\n\nVi kjenner til dette og jobber med saken. Vi skriver til deg på #{{ticket.id}} når det er rettet.\n\n{{agent.name}}", []action{{"setPriority", "high"}}},
		{"Invoice copy", "Send a copy of an invoice", "Hi {{customer.name}},\n\nA copy of the invoice for {{organisation.name}} is on its way by email.\n\n{{agent.name}}",
			"Hei {{customer.name}},\n\nEn kopi av fakturaen for {{organisation.name}} er på vei på e-post.\n\n{{agent.name}}", []action{{"setStatus", "solved"}}},
		{"Closing soon", "Last reminder before solving", "Hi {{customer.firstName}},\n\nWe have not heard from you about \"{{ticket.subject}}\". We will close it in three days unless you reply.\n\n{{agent.name}}",
			"Hei {{customer.firstName}},\n\nVi har ikke hørt fra deg om «{{ticket.subject}}». Vi lukker saken om tre dager hvis du ikke svarer.\n\n{{agent.name}}", []action{{"setStatus", "pending"}}},
		{"Take and acknowledge", "Take the ticket and confirm", "Hi {{customer.firstName}},\n\nI have taken your request and will come back shortly.\n\n{{agent.name}}",
			"Hei {{customer.firstName}},\n\nJeg har tatt saken din og kommer tilbake snart.\n\n{{agent.name}}", []action{{"assignTo", "me"}, {"setStatus", "open"}}},
		{"Security follow-up", "Ask for a call-back, tag as security", "Hi {{customer.name}},\n\nThanks for the report. Our security team will contact you today.\n\n{{agent.name}}",
			"Hei {{customer.name}},\n\nTakk for meldingen. Sikkerhetsteamet vårt kontakter deg i dag.\n\n{{agent.name}}", []action{{"addTag", "7"}, {"setPriority", "urgent"}}},
	} {
		res, err := db.Exec(`INSERT OR IGNORE INTO macros(name,description,body,internal,updated_at) VALUES(?,?,?,0,?)`, m.name, m.desc, m.en, stamp(now))
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		if n, _ := res.RowsAffected(); n == 0 {
			continue
		}
		for _, text := range [][2]string{{"en", m.en}, {"nb", m.nb}} {
			if _, err = db.Exec(`INSERT INTO macro_bodies(macro_id,locale,body) VALUES(?,?,?)`, id, text[0], text[1]); err != nil {
				return err
			}
		}
		for i, a := range m.actions {
			if _, err = db.Exec(`INSERT INTO macro_actions(macro_id,position,kind,value) VALUES(?,?,?,?)`, id, i, a.kind, a.value); err != nil {
				return err
			}
		}
	}
	return nil
}
