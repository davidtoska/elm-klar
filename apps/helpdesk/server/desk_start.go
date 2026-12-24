package main

import (
	"bufio"
	"errors"
	"fmt"
	"io"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// A desk that is not the demo (plan slice X4). `helpdesk --create-admin <email>` makes its
// first administrator and what the screens need before a ticket can be written: a queue, the
// calendars and SLA plans, and a few contact reasons. Everything after that is done in the
// application. It is a command and not a page: whoever can run it already owns the database.

// realDeskArea marks a database that --create-admin started, so --demo never writes the
// synthetic company into it.
const realDeskArea = "real-desk"

var starterTopics = []struct {
	name, nameNb string
	reasons      [][3]string // English, Norwegian, the words the assistant looks for
}{
	{"Using the product", "Bruk av produktet", [][3]string{{"How do I do this?", "Hvordan gjør jeg dette?", "how do i,how can i,hvordan"}, {"Something does not work", "Noe virker ikke", "does not work,not working,error,crash,virker ikke,fungerer ikke,feilmelding"}, {"A wish or an idea", "Et ønske eller en idé", "feature request,suggestion,ønske,forslag"}}},
	{"Account and access", "Konto og tilgang", [][3]string{{"Cannot sign in", "Får ikke logget inn", "sign in,log in,login,password,logge inn,logget inn,passord"}, {"Change of details", "Endring av opplysninger", "new address,change of address,new email,ny adresse,ny e-post"}}},
	{"Invoice and payment", "Faktura og betaling", [][3]string{{"Question about an invoice", "Spørsmål om en faktura", "invoice,receipt,faktura,kvittering"}, {"Cancel or change plan", "Si opp eller bytte avtale", "cancel,upgrade,downgrade,si opp,oppsigelse,oppgradere"}}},
	{"Other", "Annet", [][3]string{{"Something else", "Noe annet", ""}}},
}

func hasArea(db DB, name string) bool {
	return exists(db, `SELECT COUNT(*) FROM seed_areas WHERE name=?`, name)
}

// createAdmin makes the first administrator of a desk without demo data.
func createAdmin(store *Store, now time.Time, email, name, password string) error {
	email, name = strings.ToLower(strings.TrimSpace(email)), strings.TrimSpace(name)
	if !validEmail(email) {
		return fmt.Errorf("--create-admin %q is not an email address.", email)
	}
	if name == "" {
		name = email[:strings.Index(email, "@")]
	}
	if length(name) < 2 || length(name) > 80 {
		return errors.New("--admin-name must be 2 to 80 characters.")
	}
	if len(password) < minPassword {
		return fmt.Errorf("The password must have at least %d characters.", minPassword)
	}
	tx, err := store.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if hasArea(tx, "core") {
		return errors.New("This database holds the demo company. Give another file with --db.")
	}
	if exists(tx, `SELECT COUNT(*) FROM users WHERE role_name='admin' AND active=1`) {
		return errors.New("This desk already has an administrator. Sign in and add people under Users.")
	}
	if exists(tx, `SELECT COUNT(*) FROM users WHERE email=?`, email) {
		return errors.New("A user with this email already exists.")
	}
	if !hasArea(tx, realDeskArea) {
		if err = startDesk(tx, now); err != nil {
			return err
		}
	}
	res, err := tx.Exec(`INSERT INTO users(email,name,role,role_name,password_hash,created_at) VALUES(?,?,'agent','admin',?,?)`, email, name, klar.HashPassword(password), stamp(now))
	if err != nil {
		return err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return err
	}
	if _, err = tx.Exec(`INSERT INTO queue_members(queue_id,user_id) SELECT id,? FROM queues`, id); err != nil {
		return err
	}
	if _, err = tx.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary) VALUES(?,?,?,'user.create','user',?,?)`, stamp(now), id, name, id, email+" admin, from the command line"); err != nil {
		return err
	}
	return tx.Commit()
}

// startDesk writes what a ticket cannot do without. All of it can be changed in the
// application.
func startDesk(db DB, now time.Time) error {
	if _, err := db.Exec(`INSERT INTO queues(name,description) VALUES('Support','Every new request')`); err != nil {
		return err
	}
	if err := seedSla(db, now); err != nil {
		return err
	}
	for i, area := range starterTopics {
		res, err := db.Exec(`INSERT INTO topics(parent_id,name,name_nb,queue_id,position) VALUES(NULL,?,?,NULL,?)`, area.name, area.nameNb, i+1)
		if err != nil {
			return err
		}
		parent, err := res.LastInsertId()
		if err != nil {
			return err
		}
		for j, reason := range area.reasons {
			if _, err = db.Exec(`INSERT INTO topics(parent_id,name,name_nb,queue_id,position,words) VALUES(?,?,?,NULL,?,?)`, parent, reason[0], reason[1], j+1, strings.ReplaceAll(reason[2], ",", "\n")); err != nil {
				return err
			}
		}
	}
	_, err := db.Exec(`INSERT INTO seed_areas(name,version,at) VALUES(?,1,?)`, realDeskArea, stamp(now))
	return err
}

// runCreateAdmin is the command: it asks for the password on standard input, so it does not
// end up in the shell's history or in the list of processes.
func runCreateAdmin(store *Store, now time.Time, cfg config, in io.Reader, out io.Writer) error {
	fmt.Fprintf(out, "Password for %s (at least %d characters, shown while you type): ", cfg.createAdmin, minPassword)
	line, err := bufio.NewReader(in).ReadString('\n')
	if err != nil && !errors.Is(err, io.EOF) {
		return err
	}
	fmt.Fprintln(out)
	if err = createAdmin(store, now, cfg.createAdmin, cfg.adminName, strings.TrimRight(line, "\r\n")); err != nil {
		return err
	}
	fmt.Fprintf(out, "%s is the administrator. Start the server without --create-admin and sign in.\n", cfg.createAdmin)
	return nil
}

// demoRefusal says why --demo may not use this database, or "".
func demoRefusal(store *Store) string {
	if hasArea(store.db, realDeskArea) {
		return "This database is a desk without demo data. Start without --demo, or give another file with --db."
	}
	return ""
}
