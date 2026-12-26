package main

import (
	"context"
	"net/http"
	"regexp"
)

// The routes that existed before the catalog in messages.go answer with English sentences
// written where the error arises, and some of those sentences are stored (the last failure of a
// Google mirror, a sharing notice, the trail of the workplace). They keep their English text;
// legacyText gives the Norwegian one on the way out (N20).

type languageKey struct{}

// withLanguage notes the language of the request once: the language the signed-in person chose in
// Northstar, otherwise that of langOf. It runs before any transaction, because the store has one
// connection.
func (a *application) withLanguage(r *http.Request) *http.Request {
	lang := langOf(r)
	if cookie, err := r.Cookie(sessionCookie); err == nil {
		var chosen string
		err = a.store.db.QueryRow(`SELECT COALESCE(json_extract(u.preferences,'$.locale'),'') FROM sessions s JOIN user_settings u ON u.email=s.email WHERE s.token=? AND s.created_utc>?`, sessionKey(cookie.Value), a.sessionSince()).Scan(&chosen)
		if err == nil && (chosen == "nb" || chosen == "en") {
			lang = chosen
		}
	}
	return r.WithContext(context.WithValue(r.Context(), languageKey{}, lang))
}

// langIn is the language withLanguage noted, English without it.
func langIn(ctx context.Context) string {
	if lang, ok := ctx.Value(languageKey{}).(string); ok {
		return lang
	}
	return "en"
}

// legacyText is message in the language lang. A sentence nobody has translated stays English:
// TestLegacyMessagesAreTranslated reads the source and fails for one.
func legacyText(lang, message string) string {
	if lang != "nb" {
		return message
	}
	if text, ok := legacyNorwegian[message]; ok {
		return text
	}
	for _, p := range legacyPatterns {
		if p.match.MatchString(message) {
			return p.match.ReplaceAllString(message, p.nb)
		}
	}
	return message
}

var legacyPatterns = []struct {
	match *regexp.Regexp
	nb    string
}{
	{regexp.MustCompile(`(?s)^The room is already booked on (.*)\.$`), "Rommet er allerede booket $1."},
	{regexp.MustCompile(`^Missing (start) time\.$`), "Starttid mangler."},
	{regexp.MustCompile(`^Missing (end) time\.$`), "Sluttid mangler."},
	{regexp.MustCompile(`^Invalid start (date|time)\.$`), "Ugyldig start."},
	{regexp.MustCompile(`^Invalid end (date|time)\.$`), "Ugyldig slutt."},
	{regexp.MustCompile(`^This step requires the manager role\.$`), "Dette trinnet krever rollen leder."},
	{regexp.MustCompile(`^This step requires the admin role\.$`), "Dette trinnet krever rollen administrator."},
	{regexp.MustCompile(`^Google returned HTTP (\d+)\. Retry or reconnect if authorization expired\.$`), "Google svarte HTTP $1. Prøv igjen, eller koble til på nytt hvis tilgangen er utløpt."},
	{regexp.MustCompile(`(?s)^(\S+) invited you to (.*) \(owner\)\.$`), "$1 inviterte deg til $2 (eier)."},
	{regexp.MustCompile(`(?s)^(\S+) invited you to (.*) \(writer\)\.$`), "$1 inviterte deg til $2 (kan endre)."},
	{regexp.MustCompile(`(?s)^(\S+) invited you to (.*) \(reader\)\.$`), "$1 inviterte deg til $2 (kan lese)."},
	{regexp.MustCompile(`(?s)^(\S+) invited you to (.*) \(freeBusyReader\)\.$`), "$1 inviterte deg til $2 (ser ledig og opptatt)."},
	{regexp.MustCompile(`^(\S+) accepted your calendar invitation\.$`), "$1 godtok kalenderinvitasjonen din."},
	{regexp.MustCompile(`^(\S+) declined your calendar invitation\.$`), "$1 avslo kalenderinvitasjonen din."},
	{regexp.MustCompile(`^(\S+) cancelled your calendar invitation\.$`), "$1 trakk tilbake kalenderinvitasjonen."},
	{regexp.MustCompile(`^Changed (\S+) to admin / (.*)$`), "Endret $1 til administrator / $2"},
	{regexp.MustCompile(`^Changed (\S+) to manager / (.*)$`), "Endret $1 til leder / $2"},
	{regexp.MustCompile(`^Changed (\S+) to employee / (.*)$`), "Endret $1 til ansatt / $2"},
	{regexp.MustCompile(`^Changed (\S+) to auditor / (.*)$`), "Endret $1 til revisor / $2"},
	{regexp.MustCompile(`(?s)^Assigned (.*) to (\S+)$`), "Tildelte $1 til $2"},
	{regexp.MustCompile(`^Initialized (\d+) employees and (\d+) work items$`), "Opprettet $1 ansatte og $2 oppgaver"},
	{regexp.MustCompile(`(?s)^start: (.*)$`), "startet: $1"},
	{regexp.MustCompile(`(?s)^submit: (.*)$`), "ba om godkjenning: $1"},
	{regexp.MustCompile(`(?s)^approve: (.*)$`), "godkjente: $1"},
	{regexp.MustCompile(`(?s)^reject: (.*)$`), "avviste: $1"},
	{regexp.MustCompile(`(?s)^reopen: (.*)$`), "åpnet igjen: $1"},
	{regexp.MustCompile(`(?s)^comment: (.*)$`), "kommenterte: $1"},
	{regexp.MustCompile(`(?s)^check: (.*)$`), "krysset av på: $1"},
	{regexp.MustCompile(`(?s)^schedule: (.*)$`), "la fristen i kalenderen: $1"},
	{regexp.MustCompile(`(?s)^reassign: (.*)$`), "ga oppgaven videre: $1"},
}

var legacyNorwegian = map[string]string{
	"Internal error": "Noe gikk galt på serveren.",
	"Not Found":      "Finnes ikke.",
	"Not found.":     "Finnes ikke.",
	"Forbidden":      "Du har ikke tilgang til dette.",
	"Your role may read calendars, but not change them.":      "Rollen din kan lese kalendere, men ikke endre dem.",
	"Your role may read calendars, but not import into them.": "Rollen din kan lese kalendere, men ikke importere til dem.",
	"Parse Error":               "Forespørselen kunne ikke leses.",
	"Invalid path.":             "Ugyldig adresse.",
	"Sign in first.":            "Logg inn først.",
	"Deleted calendar":          "Slettet kalender",
	"The request is too large.": "Forespørselen er for stor.",
	"The email address or the password is wrong.":                                 "E-postadressen eller passordet er feil.",
	"Directory-only demo employees cannot register. Use a demo sign-in identity.": "Demoansatte som bare står i katalogen, kan ikke registrere seg. Bruk en av demobrukerne.",
	"Write your name.":                                                          "Skriv navnet ditt.",
	"Write a valid email address.":                                              "Skriv en gyldig e-postadresse.",
	"The password needs at least 8 characters.":                                 "Passordet må ha minst 8 tegn.",
	"Someone is already registered with that email address.":                    "Noen er allerede registrert med den e-postadressen.",
	"The primary calendar cannot be removed from the list.":                     "Hovedkalenderen kan ikke fjernes fra listen.",
	"The primary calendar cannot be deleted.":                                   "Hovedkalenderen kan ikke slettes.",
	"Missing title.":                                                            "Tittel mangler.",
	"Calendar already exists.":                                                  "Kalenderen finnes allerede.",
	"Invalid role.":                                                             "Ugyldig rolle.",
	"Only the scopes user and default are supported.":                           "Bare omfangene user og default støttes.",
	"Invalid email address.":                                                    "Ugyldig e-postadresse.",
	"You cannot lower your own access.":                                         "Du kan ikke senke din egen tilgang.",
	"You cannot remove your own access.":                                        "Du kan ikke fjerne din egen tilgang.",
	"Missing iCalUID.":                                                          "iCalUID mangler.",
	"Google mirrors are read only. Make changes in Google Calendar.":            "Google-speil kan bare leses. Gjør endringer i Google Kalender.",
	"Only the organizer can change this event.":                                 "Bare arrangøren kan endre denne hendelsen.",
	"Invalid response.":                                                         "Ugyldig svar.",
	"The start and end times must both be dates or both be date-times.":         "Start og slutt må begge være datoer eller begge være tidspunkter.",
	"The specified time range is empty.":                                        "Tidsrommet er tomt.",
	"Choose another registered user and a supported access role.":               "Velg en annen registrert bruker og en gyldig tilgang.",
	"Cancel the pending invitation before changing its proposed role.":          "Trekk tilbake invitasjonen som venter, før du endrer tilgangen.",
	"Share not found.":                                                          "Delingen finnes ikke.",
	"Only the sender can cancel.":                                               "Bare avsenderen kan trekke tilbake.",
	"Only the recipient can answer.":                                            "Bare mottakeren kan svare.",
	"Unknown answer.":                                                           "Ukjent svar.",
	"This invitation has already been answered.":                                "Invitasjonen er allerede besvart.",
	"The calendar or its sharing permission no longer exists.":                  "Kalenderen eller retten til å dele den finnes ikke lenger.",
	"Configure the Google OAuth client, redirect URI and encryption key first.": "Sett opp Google OAuth-klient, adresse for videresending og krypteringsnøkkel først.",
	"Real Google access requires a configured private server.":                  "Ekte Google-tilgang krever en privat server som er satt opp for det.",
	"Expired or invalid OAuth state. Start the connection again.":               "OAuth-tilstanden er utløpt eller ugyldig. Start tilkoblingen på nytt.",
	"Google did not return offline access. Reconnect with consent.":             "Google ga ikke tilgang uten nett. Koble til på nytt og gi samtykke.",
	"The simulator is only available in demo mode.":                             "Simulatoren finnes bare i demomodus.",
	"This Idempotency-Key was already used for another request.":                "Denne Idempotency-Key er brukt til en annen forespørsel.",
	"Connect an account first.":                                                 "Koble til en konto først.",
	"More than 10,000 calendars; narrow the account scope.":                     "Mer enn 10 000 kalendere; begrens hva kontoen omfatter.",
	"Choose a calendar.":                                                        "Velg en kalender.",
	"This account already has 25 synchronized calendars.":                       "Kontoen har allerede 25 synkroniserte kalendere.",
	"Only the demo provider can be changed.":                                    "Bare demoleverandøren kan endres.",
	"Unknown simulation.":                                                       "Ukjent simulering.",
	"Google token service unavailable":                                          "Google-tjenesten for tilgang svarer ikke",
	"Google returned no access token":                                           "Google ga ingen tilgang",
	"Google Calendar could not be reached":                                      "Fikk ikke kontakt med Google Kalender",
	"Simulated Google outage":                                                   "Simulert brudd hos Google",
	"Cannot decrypt Google credentials":                                         "Google-tilgangen kan ikke dekrypteres",
	"Connection changed during token refresh; retry":                            "Tilkoblingen ble endret underveis; prøv igjen",
	"Connection changed; retry":                                                 "Tilkoblingen ble endret; prøv igjen",
	"Local synchronization failed; previous data retained":                      "Synkroniseringen feilet her; de forrige dataene er beholdt",
	"Calendar exceeds the 50,000-record safety limit; previous data retained":   "Kalenderen har mer enn 50 000 poster; de forrige dataene er beholdt",
	"Google returned no final sync token":                                       "Google avsluttet ikke synkroniseringen",
	"Google pagination exceeded the safety limit":                               "Google sendte flere sider enn grensen tillater",
	"Google event has no id; batch rolled back":                                 "En hendelse fra Google mangler id; ingenting ble endret",
	"Invalid page.":                                                             "Ugyldig side.",
	"Only administrators can change organization roles.":                        "Bare administratorer kan endre roller i organisasjonen.",
	"Ask another administrator to change your role.":                            "Be en annen administrator om å endre rollen din.",
	"Unknown organization role.":                                                "Ukjent rolle i organisasjonen.",
	"Department is required (up to 100 characters).":                            "Avdeling må fylles ut (høyst 100 tegn).",
	"Employee not found.":                                                       "Den ansatte finnes ikke.",
	"Employee changed. Refresh before saving.":                                  "Den ansatte er endret. Oppdater før du lagrer.",
	"Only managers and administrators can assign work.":                         "Bare ledere og administratorer kan tildele arbeid.",
	"Provide a title (up to 160 characters) and an employee who can do work.":   "Skriv en tittel (høyst 160 tegn) og velg en ansatt som kan utføre arbeid.",
	"Due date must be a valid YYYY-MM-DD date.":                                 "Fristen må være en gyldig dato (ÅÅÅÅ-MM-DD).",
	"Choose normal, high or urgent priority.":                                   "Velg prioritet normal, høy eller haster.",
	"Add between 1 and 50 checklist items.":                                     "Legg til fra 1 til 50 punkter i sjekklisten.",
	"Project is required.":                                                      "Prosjekt må fylles ut.",
	"Workplace route not found.":                                                "Finnes ikke i bedriftsområdet.",
	"Task not found.":                                                           "Oppgaven finnes ikke.",
	"This task changed in another session. Refresh before trying again.":        "Oppgaven ble endret et annet sted. Oppdater før du prøver igjen.",
	"Only the assignee or a manager can update this work.":                      "Bare den som har oppgaven, eller en leder kan oppdatere den.",
	"Only rejected work can be reopened.":                                       "Bare avvist arbeid kan åpnes igjen.",
	"Work cannot change during review or after completion.":                     "Arbeidet kan ikke endres under godkjenning eller når det er ferdig.",
	"Unknown checklist item.":                                                   "Ukjent punkt i sjekklisten.",
	"Checklist state must be true or false.":                                    "Et punkt i sjekklisten må være sant eller usant.",
	"Complete the checklist before requesting approval.":                        "Fullfør sjekklisten før du ber om godkjenning.",
	"This task is not awaiting approval.":                                       "Oppgaven venter ikke på godkjenning.",
	"You cannot approve your own work.":                                         "Du kan ikke godkjenne ditt eget arbeid.",
	"Give a reason for rejection.":                                              "Skriv hvorfor du avviser.",
	"Each approval step requires a different person.":                           "Hvert trinn i godkjenningen krever en ny person.",
	"Auditors have read-only access.":                                           "Revisorer har bare lesetilgang.",
	"Comment must contain 1 to 4000 characters.":                                "Kommentaren må ha fra 1 til 4000 tegn.",
	"Only managers can schedule work.":                                          "Bare ledere kan legge arbeid i kalenderen.",
	"This task already has a calendar event.":                                   "Oppgaven har allerede en hendelse i kalenderen.",
	"Calendar not found.":                                                       "Kalenderen finnes ikke.",
	"Task has an invalid due date.":                                             "Oppgaven har en ugyldig frist.",
	"Only managers can reassign work.":                                          "Bare ledere kan gi arbeid videre.",
	"Reopen work before reassigning it.":                                        "Åpne arbeidet igjen før du gir det videre.",
	"Choose an employee who can do work.":                                       "Velg en ansatt som kan utføre arbeid.",
	"Unknown task action.":                                                      "Ukjent handling for oppgaven.",
	"The linked calendar was removed.":                                          "Kalenderen oppgaven er knyttet til, er fjernet.",
	"The linked event was removed.":                                             "Hendelsen oppgaven er knyttet til, er fjernet.",
}
