package main

import (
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

// say picks the English or the Norwegian text by the request's Accept-Language.
// Both strings sit side by side where the message is made, so neither is forgotten.
// Codes (status, role, kind, audit action) are never translated here.
func (q *req) say(en, nb string) string {
	if norwegian(q.r) {
		return nb
	}
	return en
}

// localized returns the problem with its texts in Norwegian when the request
// asks for it. The texts of the first three slices are kept in one table; new
// messages are written with q.say where they are made.
func localized(r *http.Request, e *apiErr) *apiErr {
	if !norwegian(r) {
		return e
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
	"Check the highlighted fields.":                                                  "Kontroller feltene som er markert.",
	"You are not allowed to do this.":                                                "Du har ikke lov til å gjøre dette.",
	"Something went wrong on the server.":                                            "Noe gikk galt på tjeneren.",
	"Sign in to continue.":                                                           "Logg inn for å fortsette.",
	"The request body is too large.":                                                 "Forespørselen er for stor.",
	"Send the body as application/json.":                                             "Send innholdet som application/json.",
	"Send an Idempotency-Key header with every write.":                               "Send en Idempotency-Key-header med hver endring.",
	"The Idempotency-Key must be 1 to 120 characters.":                               "Idempotency-Key må være 1 til 120 tegn.",
	"This Idempotency-Key was already used for another request.":                     "Denne Idempotency-Key er allerede brukt til en annen forespørsel.",
	"Name is required.":                                                              "Navn må fylles ut.",
	"Name can be at most 60 characters.":                                             "Navn kan være på høyst 60 tegn.",
	"A department with this name already exists.":                                    "Det finnes allerede en avdeling med dette navnet.",
	"This parent department does not exist.":                                         "Overordnet avdeling finnes ikke.",
	"A department cannot be placed below itself.":                                    "En avdeling kan ikke plasseres under seg selv.",
	"This employee does not exist.":                                                  "Denne ansatte finnes ikke.",
	"Cost center can be at most 20 characters.":                                      "Kostnadssted kan være på høyst 20 tegn.",
	"department must be a department id":                                             "department må være en avdelings-id",
	"manager must be an employee id":                                                 "manager må være en ansatt-id",
	"page must be 1 or more and pageSize between 1 and 200":                          "page må være minst 1 og pageSize mellom 1 og 200",
	"Email is required.":                                                             "E-post må fylles ut.",
	"Enter an email address like name@company.example.":                              "Skriv inn en e-postadresse som navn@firma.example.",
	"Another employee already uses this email address.":                              "En annen ansatt bruker allerede denne e-postadressen.",
	"Use digits, spaces, + ( ) and - (6 to 24 characters).":                          "Bruk sifre, mellomrom, + ( ) og - (6 til 24 tegn).",
	"Choose a department.":                                                           "Velg en avdeling.",
	"Nobody can be their own manager.":                                               "Ingen kan være sin egen leder.",
	"This manager does not exist.":                                                   "Denne lederen finnes ikke.",
	"This would make a reporting loop: the person already reports to this employee.": "Dette ville gi en rapporteringssløyfe: personen rapporterer allerede til denne ansatte.",
	"Choose active, on leave or terminated.":                                         "Velg aktiv, i permisjon eller sluttet.",
	"Choose a location.":                                                             "Velg et sted.",
	"Choose an employment type.":                                                     "Velg en ansettelsestype.",
	"Enter the hire date as YYYY-MM-DD.":                                             "Skriv inn ansettelsesdatoen som ÅÅÅÅ-MM-DD.",
	"The hire date cannot be more than a year ahead.":                                "Ansettelsesdatoen kan ikke ligge mer enn ett år frem.",
	"Enter the birth date as YYYY-MM-DD.":                                            "Skriv inn fødselsdatoen som ÅÅÅÅ-MM-DD.",
	"An employee must be at least 16 years old.":                                     "En ansatt må være minst 16 år.",
	"Address can be at most 200 characters.":                                         "Adressen kan være på høyst 200 tegn.",
	"Annual salary must be between 0 and 10,000,000.":                                "Årslønn må være mellom 0 og 10 000 000.",
	"Choose a currency.":                                                             "Velg en valuta.",
	"Bonus must be between 0 and 100 percent.":                                       "Bonus må være mellom 0 og 100 prosent.",
	"Name the emergency contact.":                                                    "Oppgi navnet på nærmeste pårørende.",
	"Give the emergency contact a phone number.":                                     "Oppgi telefonnummer til nærmeste pårørende.",
	"Relation can be at most 40 characters.":                                         "Relasjon kan være på høyst 40 tegn.",
	"Someone else changed this employee. Review the current values and save again.":  "Noen andre har endret denne ansatte. Se gjennom gjeldende verdier og lagre på nytt.",
	"Only HR can change this.":                                                       "Bare HR kan endre dette.",
	"scope must be mine, team or all":                                                "scope må være mine, team eller all",
	"This employee cannot take leave.":                                               "Denne ansatte kan ikke ta permisjon.",
	"Choose a kind of leave.":                                                        "Velg type permisjon.",
	"Enter the first day as YYYY-MM-DD.":                                             "Skriv inn første dag som ÅÅÅÅ-MM-DD.",
	"Enter the last day as YYYY-MM-DD.":                                              "Skriv inn siste dag som ÅÅÅÅ-MM-DD.",
	"The last day cannot be before the first day.":                                   "Siste dag kan ikke være før første dag.",
	"A request can cover at most 120 days.":                                          "En søknad kan dekke høyst 120 dager.",
	"Leave cannot start more than 30 days in the past.":                              "Permisjon kan ikke starte mer enn 30 dager tilbake i tid.",
	"The period has no working days.":                                                "Perioden har ingen arbeidsdager.",
	"The reason can be at most 500 characters.":                                      "Begrunnelsen kan være på høyst 500 tegn.",
	"Give a reason for unpaid leave.":                                                "Oppgi en begrunnelse for ulønnet permisjon.",
	"These dates overlap another leave request.":                                     "Disse datoene overlapper en annen permisjonssøknad.",
	"Split annual leave that crosses the new year into two requests.":                "Del ferie som går over nyttår i to søknader.",
	"Choose approve or reject.":                                                      "Velg godkjenn eller avslå.",
	"Explain why the request is rejected.":                                           "Forklar hvorfor søknaden avslås.",
	"The comment can be at most 500 characters.":                                     "Kommentaren kan være på høyst 500 tegn.",
	"Only pending requests and approved leave that has not ended can be cancelled.":  "Bare ventende søknader og godkjent permisjon som ikke er over kan avlyses.",
	"month must be YYYY-MM":                                                          "month må være ÅÅÅÅ-MM",
	"The rating is 1 to 5.":                                                          "Vurderingen er fra 1 til 5.",
	"The summary can be at most 2000 characters.":                                    "Oppsummeringen kan være på høyst 2000 tegn.",
	"Choose the employee to review.":                                                 "Velg den ansatte som skal vurderes.",
	"You cannot review yourself.":                                                    "Du kan ikke vurdere deg selv.",
	"You can review your direct reports.":                                            "Du kan vurdere dine egne medarbeidere.",
	"Use a period like 2026-H2.":                                                     "Bruk en periode som 2026-H2.",
	"This employee already has a review for this period.":                            "Denne ansatte har allerede en vurdering for denne perioden.",
	"A submitted review cannot be changed.":                                          "En innsendt vurdering kan ikke endres.",
	"This review is already submitted.":                                              "Denne vurderingen er allerede sendt inn.",
	"Give a rating from 1 to 5 before submitting.":                                   "Gi en vurdering fra 1 til 5 før du sender inn.",
	"Write at least 20 characters before submitting.":                                "Skriv minst 20 tegn før du sender inn.",
}

var nbNouns = map[string]string{
	"The department": "Avdelingen", "The employee": "Den ansatte", "The leave request": "Permisjonssøknaden", "The review": "Vurderingen",
	"The task": "Oppgaven", "The record": "Posten", "The endpoint": "Endepunktet", "The demo user": "Demobrukeren",
}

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
			return rule.re.ReplaceAllString(en, rule.out)
		}
	}
	return en
}
