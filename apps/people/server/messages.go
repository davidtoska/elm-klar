package main

import (
	"errors"
	"net/http"
	"regexp"
	"strings"
)

func norwegian(r *http.Request) bool {
	if r == nil {
		return false
	}
	tag := strings.ToLower(strings.TrimSpace(r.Header.Get("Accept-Language")))
	for _, prefix := range []string{"nb", "no", "nn"} {
		if strings.HasPrefix(tag, prefix) {
			return true
		}
	}
	return false
}

// localized returns the problem with its texts in Norwegian when the request
// asks for it. The texts of the first three slices are kept in one table; new
// messages are written with q.say where they are made. Any other error is left to klar.
func localized(r *http.Request, err error) error {
	var e *apiErr
	if !errors.As(err, &e) || !norwegian(r) {
		return err
	}
	out := *e
	out.Message = nbText(e.Message)
	out.Fields = map[string]string{}
	for k, v := range e.Fields {
		out.Fields[k] = nbText(v)
	}
	return &out
}

type nbRule struct {
	re  *regexp.Regexp
	out string
}

var nbRules = []nbRule{
	{regexp.MustCompile(`^Another change is already scheduled from (.+)\. Cancel it first\.$`), "En annen endring er allerede planlagt fra $1. Avlys den først."},
	{regexp.MustCompile(`^The latest record starts on (.+); choose that day or a later one\.$`), "Den siste posten starter $1; velg den dagen eller en senere."},
	{regexp.MustCompile(`^A change cannot start before the hire date (.+)\.$`), "En endring kan ikke starte før ansettelsesdatoen $1."},
	{regexp.MustCompile(`^Salary must be between ([A-Z]{3} [\d,]+) and ([A-Z]{3} [\d,]+) for this band, or confirm that it is outside the band\.$`), "Lønnen må ligge mellom $1 og $2 for dette båndet, eller du må bekrefte at den er utenfor båndet."},
	{regexp.MustCompile(`^First name is required\.$`), "Fornavn må fylles ut."},
	{regexp.MustCompile(`^Last name is required\.$`), "Etternavn må fylles ut."},
	{regexp.MustCompile(`^First name can be at most (\d+) characters\.$`), "Fornavn kan være på høyst $1 tegn."},
	{regexp.MustCompile(`^Last name can be at most (\d+) characters\.$`), "Etternavn kan være på høyst $1 tegn."},
	{regexp.MustCompile(`^Preferred name can be at most (\d+) characters\.$`), "Foretrukket navn kan være på høyst $1 tegn."},
	{regexp.MustCompile(`^National id can be at most (\d+) characters\.$`), "Fødselsnummer kan være på høyst $1 tegn."},
	{regexp.MustCompile(`^Bank account can be at most (\d+) characters\.$`), "Bankkonto kan være på høyst $1 tegn."},
	{regexp.MustCompile(`^Address can be at most (\d+) characters\.$`), "Adressen kan være på høyst $1 tegn."},
	{regexp.MustCompile(`^Unknown status (.+)$`), "Ukjent status $1"},
	{regexp.MustCompile(`^Unknown kind (.+)$`), "Ukjent type $1"},
	{regexp.MustCompile(`^(.+) is required\.$`), "$1 må fylles ut."},
	{regexp.MustCompile(`^(.+) can be at most (\d+) characters\.$`), "$1 kan være på høyst $2 tegn."},
	{regexp.MustCompile(`^(.+) still has (\d+) employees\. Move them first\.$`), "$1 har fortsatt $2 ansatte. Flytt dem først."},
	{regexp.MustCompile(`^(.+) still has (\d+) sub-departments\.$`), "$1 har fortsatt $2 underavdelinger."},
	{regexp.MustCompile(`^This needs (\d+) days but only (\d+) annual leave days remain\.$`), "Dette trenger $1 dager, men bare $2 feriedager er igjen."},
	{regexp.MustCompile(`^This request was already (.+)\.$`), "Denne søknaden er allerede behandlet ($1)."},
	{regexp.MustCompile(`^The request body is not valid JSON for this operation: .*$`), "Innholdet i forespørselen er ikke gyldig JSON for denne operasjonen."},
}

var nbTable = map[string]string{
	"Check the highlighted fields.":                                                   "Kontroller feltene som er markert.",
	"You are not allowed to do this.":                                                 "Du har ikke lov til å gjøre dette.",
	"Something went wrong on the server.":                                             "Noe gikk galt på tjeneren.",
	"Sign in to continue.":                                                            "Logg inn for å fortsette.",
	"The request body is too large.":                                                  "Forespørselen er for stor.",
	"Send the body as application/json.":                                              "Send innholdet som application/json.",
	"Send an Idempotency-Key header with every write.":                                "Send en Idempotency-Key-header med hver endring.",
	"The Idempotency-Key must be 1 to 120 characters.":                                "Idempotency-Key må være 1 til 120 tegn.",
	"This Idempotency-Key was already used for another request.":                      "Denne Idempotency-Key er allerede brukt til en annen forespørsel.",
	"Name is required.":                                                               "Navn må fylles ut.",
	"Name can be at most 60 characters.":                                              "Navn kan være på høyst 60 tegn.",
	"A department with this name already exists.":                                     "Det finnes allerede en avdeling med dette navnet.",
	"This parent department does not exist.":                                          "Overordnet avdeling finnes ikke.",
	"A department cannot be placed below itself.":                                     "En avdeling kan ikke plasseres under seg selv.",
	"This employee does not exist.":                                                   "Denne ansatte finnes ikke.",
	"Cost center can be at most 20 characters.":                                       "Kostnadssted kan være på høyst 20 tegn.",
	"department must be a department id":                                              "department må være en avdelings-id",
	"manager must be an employee id":                                                  "manager må være en ansatt-id",
	"page must be 1 or more and pageSize between 1 and 200":                           "page må være minst 1 og pageSize mellom 1 og 200",
	"Email is required.":                                                              "E-post må fylles ut.",
	"Enter an email address like name@company.example.":                               "Skriv inn en e-postadresse som navn@firma.example.",
	"Another employee already uses this email address.":                               "En annen ansatt bruker allerede denne e-postadressen.",
	"Use digits, spaces, + ( ) and - (6 to 24 characters).":                           "Bruk sifre, mellomrom, + ( ) og - (6 til 24 tegn).",
	"Choose a department.":                                                            "Velg en avdeling.",
	"Nobody can be their own manager.":                                                "Ingen kan være sin egen leder.",
	"This manager does not exist.":                                                    "Denne lederen finnes ikke.",
	"This would make a reporting loop: the person already reports to this employee.":  "Dette ville gi en rapporteringssløyfe: personen rapporterer allerede til denne ansatte.",
	"Choose active, on leave or terminated.":                                          "Velg aktiv, i permisjon eller sluttet.",
	"Choose a location.":                                                              "Velg et sted.",
	"Choose an employment type.":                                                      "Velg en ansettelsestype.",
	"Enter the hire date as YYYY-MM-DD.":                                              "Skriv inn ansettelsesdatoen som ÅÅÅÅ-MM-DD.",
	"The hire date cannot be more than a year ahead.":                                 "Ansettelsesdatoen kan ikke ligge mer enn ett år frem.",
	"Enter the birth date as YYYY-MM-DD.":                                             "Skriv inn fødselsdatoen som ÅÅÅÅ-MM-DD.",
	"An employee must be at least 16 years old.":                                      "En ansatt må være minst 16 år.",
	"Address can be at most 200 characters.":                                          "Adressen kan være på høyst 200 tegn.",
	"Annual salary must be between 0 and 10,000,000.":                                 "Årslønn må være mellom 0 og 10 000 000.",
	"Choose a currency.":                                                              "Velg en valuta.",
	"Bonus must be between 0 and 100 percent.":                                        "Bonus må være mellom 0 og 100 prosent.",
	"Name the emergency contact.":                                                     "Oppgi navnet på nærmeste pårørende.",
	"Give the emergency contact a phone number.":                                      "Oppgi telefonnummer til nærmeste pårørende.",
	"Relation can be at most 40 characters.":                                          "Relasjon kan være på høyst 40 tegn.",
	"Someone else changed this employee. Review the current values and save again.":   "Noen andre har endret denne ansatte. Se gjennom gjeldende verdier og lagre på nytt.",
	"Only HR can change this.":                                                        "Bare HR kan endre dette.",
	"scope must be mine, team or all":                                                 "scope må være mine, team eller all",
	"This employee cannot take leave.":                                                "Denne ansatte kan ikke ta permisjon.",
	"Choose a kind of leave.":                                                         "Velg type permisjon.",
	"Enter the first day as YYYY-MM-DD.":                                              "Skriv inn første dag som ÅÅÅÅ-MM-DD.",
	"Enter the last day as YYYY-MM-DD.":                                               "Skriv inn siste dag som ÅÅÅÅ-MM-DD.",
	"The last day cannot be before the first day.":                                    "Siste dag kan ikke være før første dag.",
	"A request can cover at most 120 days.":                                           "En søknad kan dekke høyst 120 dager.",
	"Leave cannot start more than 30 days in the past.":                               "Permisjon kan ikke starte mer enn 30 dager tilbake i tid.",
	"The period has no working days.":                                                 "Perioden har ingen arbeidsdager.",
	"The reason can be at most 500 characters.":                                       "Begrunnelsen kan være på høyst 500 tegn.",
	"Give a reason for unpaid leave.":                                                 "Oppgi en begrunnelse for ulønnet permisjon.",
	"These dates overlap another leave request.":                                      "Disse datoene overlapper en annen permisjonssøknad.",
	"Split annual leave that crosses the new year into two requests.":                 "Del ferie som går over nyttår i to søknader.",
	"Choose approve or reject.":                                                       "Velg godkjenn eller avslå.",
	"Explain why the request is rejected.":                                            "Forklar hvorfor søknaden avslås.",
	"The comment can be at most 500 characters.":                                      "Kommentaren kan være på høyst 500 tegn.",
	"Only pending requests and approved leave that has not ended can be cancelled.":   "Bare ventende søknader og godkjent permisjon som ikke er over kan avlyses.",
	"month must be YYYY-MM":                                                           "month må være ÅÅÅÅ-MM",
	"The rating is 1 to 5.":                                                           "Vurderingen er fra 1 til 5.",
	"The summary can be at most 2000 characters.":                                     "Oppsummeringen kan være på høyst 2000 tegn.",
	"Choose the employee to review.":                                                  "Velg den ansatte som skal vurderes.",
	"You cannot review yourself.":                                                     "Du kan ikke vurdere deg selv.",
	"You can review your direct reports.":                                             "Du kan vurdere dine egne medarbeidere.",
	"Use a period like 2026-H2.":                                                      "Bruk en periode som 2026-H2.",
	"This employee already has a review for this period.":                             "Denne ansatte har allerede en vurdering for denne perioden.",
	"A submitted review cannot be changed.":                                           "En innsendt vurdering kan ikke endres.",
	"This review is already submitted.":                                               "Denne vurderingen er allerede sendt inn.",
	"Give a rating from 1 to 5 before submitting.":                                    "Gi en vurdering fra 1 til 5 før du sender inn.",
	"The employee has no open job record.":                                            "Den ansatte har ingen gjeldende stillingspost.",
	"The employee has no open pay record.":                                            "Den ansatte har ingen gjeldende lønnspost.",
	"A change on the day the current record starts is a correction.":                  "En endring samme dag som gjeldende post starter, er en korreksjon.",
	"Job title is required and can be at most 80 characters.":                         "Stilling må fylles ut og kan være på høyst 80 tegn.",
	"Job family can be at most 40 characters.":                                        "Stillingsfamilie kan være på høyst 40 tegn.",
	"Level is 1 to 7.":                                                                "Nivå er fra 1 til 7.",
	"The manager must be active on the day the change starts.":                        "Lederen må være aktiv den dagen endringen starter.",
	"Employment share is 1 to 100 percent.":                                           "Stillingsprosenten er fra 1 til 100.",
	"Work days are ISO weekdays in order, like 12345.":                                "Arbeidsdager er ISO-ukedager i rekkefølge, som 12345.",
	"Annual salary must be 0 or more.":                                                "Årslønn må være 0 eller mer.",
	"A decrease needs a note.":                                                        "En nedgang trenger et notat.",
	"Choose merit, promotion, market or correction.":                                  "Velg lønnsregulering, opprykk, markedsjustering eller korreksjon.",
	"A terminated employee cannot be changed.":                                        "En ansatt som har sluttet, kan ikke endres.",
	"Enter the day as YYYY-MM-DD.":                                                    "Skriv inn dagen som ÅÅÅÅ-MM-DD.",
	"Nothing to change.":                                                              "Det er ingenting å endre.",
	"Nothing to change: the values are the ones in force.":                            "Det er ingenting å endre: dette er verdiene som gjelder nå.",
	"Choose promotion, transfer, reorganisation, contract or correction.":             "Velg opprykk, overføring, omorganisering, kontraktsendring eller korreksjon.",
	"Only a change that has not started can be cancelled.":                            "Bare en endring som ikke har startet, kan avlyses.",
	"Undo the termination instead.":                                                   "Angre avslutningen i stedet.",
	"An HR partner is required.":                                                      "En HR-partner må velges.",
	"Coverage must be between 0 and 100 percent.":                                     "Bemanningen må være mellom 0 og 100 prosent.",
	"Someone else changed this department. Review the current values and save again.": "Noen andre har endret denne avdelingen. Se gjennom gjeldende verdier og lagre på nytt.",
	"Choose f, m, x or leave it empty.":                                               "Velg f, m, x eller la feltet stå tomt.",
	"This field is changed with a record, not with a save of the personal details.":   "Dette feltet endres med en ny post, ikke ved å lagre personopplysningene.",
	"You are not allowed to change these fields.":                                     "Du har ikke lov til å endre disse feltene.",
	"Name can be at most 80 characters.":                                              "Navn kan være på høyst 80 tegn.",
	"This employee has already left or has a last day.":                               "Denne ansatte har allerede sluttet eller har en siste arbeidsdag.",
	"The last day cannot be more than 30 days ago.":                                   "Siste arbeidsdag kan ikke være mer enn 30 dager tilbake i tid.",
	"The last day cannot be before the hire date.":                                    "Siste arbeidsdag kan ikke være før ansettelsesdatoen.",
	"Choose resignation, dismissal, retirement, contract end or other.":               "Velg egen oppsigelse, oppsagt av arbeidsgiver, pensjon, kontraktens slutt eller annet.",
	"Name a successor: the person has direct reports.":                                "Velg en etterfølger: personen har egne medarbeidere.",
	"Choose another employee as successor.":                                           "Velg en annen ansatt som etterfølger.",
	"The successor must be active after the last day and not below this person.":      "Etterfølgeren må være aktiv etter siste arbeidsdag og kan ikke rapportere til denne personen.",
	"This employee is not on the way out.":                                            "Denne ansatte er ikke på vei ut.",
	"version must be a number":                                                        "version må være et tall",
	"Write at least 20 characters before submitting.":                                 "Skriv minst 20 tegn før du sender inn.",
}

var nbNouns = map[string]string{
	"The department": "Avdelingen", "The employee": "Den ansatte", "The leave request": "Permisjonssøknaden", "The review": "Vurderingen",
	"The task": "Oppgaven", "The document": "Dokumentet", "The goal": "Målet", "The record": "Posten", "The endpoint": "Endepunktet", "The demo user": "Demobrukeren",
	"The user": "Brukeren", "The deputy": "Stedfortrederen", "The home block": "Oversiktsdelen", "The policy": "Regelen", "The day off": "Fridagen", "The pay round": "Lønnsoppgjøret",
	"The sheet": "Lønnsarket", "The line": "Linjen", "The notification": "Varselet", "The proposal": "Forslaget", "The review cycle": "Vurderingssyklusen", "The review form": "Skjemaet",
	"The review result": "Resultatet", "The checklist": "Sjekklisten", "The follow-up": "Oppfølgingen", "The template": "Malen",
}

// amountsNB writes the amounts of an English text ("NOK 596,700") as Norwegian does.
func amountsNB(text string) string {
	return enAmount.ReplaceAllStringFunc(text, func(found string) string {
		return strings.ReplaceAll(found[4:], ",", "\u00a0") + "\u00a0" + found[:3]
	})
}

var enAmount = regexp.MustCompile(`\b(?:NOK|SEK|DKK|GBP) \d{1,3}(?:,\d{3})*\b`)

func nbText(en string) string {
	if noun, ok := strings.CutSuffix(en, " was not found."); ok {
		if nb, found := nbNouns[noun]; found {
			return nb + " ble ikke funnet."
		}
		return noun + " ble ikke funnet."
	}
	if nb, ok := nbTable[en]; ok {
		return nb
	}
	for _, rule := range nbRules {
		if rule.re.MatchString(en) {
			return amountsNB(rule.re.ReplaceAllString(en, rule.out))
		}
	}
	return en
}
