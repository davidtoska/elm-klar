package main

import (
	"net/http"
	"strings"
)

// say picks the English or the Norwegian text by the request's Accept-Language
// (COMMON 1.13). Codes are never translated here; the client does that.
func (c *Ctx) say(en, nb string) string {
	if c.r != nil && wantsNorwegian(c.r.Header.Get("Accept-Language")) {
		return nb
	}
	return en
}

func wantsNorwegian(header string) bool {
	for _, part := range strings.Split(header, ",") {
		tag := strings.ToLower(strings.TrimSpace(strings.SplitN(part, ";", 2)[0]))
		if tag == "" {
			continue
		}
		return tag == "nb" || tag == "no" || tag == "nn" || strings.HasPrefix(tag, "nb-") || strings.HasPrefix(tag, "no-")
	}
	return false
}

// langWriter remembers the request's language for writeProblem, which has no request.
type langWriter struct {
	http.ResponseWriter
	nb bool
}

func (l *langWriter) Unwrap() http.ResponseWriter { return l.ResponseWriter }

// nbMessages holds the Norwegian text of the messages made before a Ctx exists (gate,
// wrapper) and of the field messages of the journal, accounts and customers forms, keyed
// by the English text. New messages are written with c.say where they are made.
var nbMessages = map[string]string{
	"Sign in to continue.":                                               "Logg inn for å fortsette.",
	"Your session has ended. Sign in again.":                             "Økten din er avsluttet. Logg inn på nytt.",
	"Your role may not do this.":                                         "Rollen din har ikke lov til dette.",
	"Not found.":                                                         "Finnes ikke.",
	"Some fields need attention.":                                        "Noen felt må rettes.",
	"Send an Idempotency-Key header with every change.":                  "Send en Idempotency-Key-header med hver endring.",
	"The Idempotency-Key is too long.":                                   "Idempotency-Key er for lang.",
	"This Idempotency-Key was already used for a different request.":     "Denne Idempotency-Key er brukt til en annen forespørsel.",
	"Send the request as application/json.":                              "Send forespørselen som application/json.",
	"The request body is not valid JSON for this request.":               "Forespørselen er ikke gyldig JSON for denne handlingen.",
	"Enter a date as YYYY-MM-DD.":                                        "Skriv datoen som ÅÅÅÅ-MM-DD.",
	"No accounting period covers this date.":                             "Ingen regnskapsperiode dekker denne datoen.",
	"The period of this date is closed.":                                 "Perioden for denne datoen er lukket.",
	"The period of this date is waiting for close approval.":             "Perioden for denne datoen venter på godkjenning av lukking.",
	"Describe the entry.":                                                "Beskriv bilaget.",
	"Use at most 200 characters.":                                        "Bruk høyst 200 tegn.",
	"Choose a supported currency.":                                       "Velg en støttet valuta.",
	"Enter a positive exchange rate to NOK.":                             "Skriv inn en positiv kurs mot NOK.",
	"An entry needs at least two lines.":                                 "Et bilag trenger minst to linjer.",
	"An entry may have at most 100 lines.":                               "Et bilag kan ha høyst 100 linjer.",
	"Choose an account.":                                                 "Velg en konto.",
	"This is a header account; choose an account that can be posted to.": "Dette er en overskriftskonto. Velg en konto det kan bokføres på.",
	"This account is inactive.":                                          "Denne kontoen er inaktiv.",
	"Amounts cannot be negative.":                                        "Beløp kan ikke være negative.",
	"The amount is too large.":                                           "Beløpet er for stort.",
	"Use either debit or credit on one line, not both.":                  "Bruk enten debet eller kredit på en linje, ikke begge.",
	"Enter a debit or a credit amount.":                                  "Skriv inn et debet- eller kreditbeløp.",
	"Give a reason for the reversal.":                                    "Oppgi en grunn for reverseringen.",
	"Use 4 to 6 digits.":                                                 "Bruk 4 til 6 siffer.",
	"Another account already uses this code.":                            "En annen konto bruker allerede denne koden.",
	"Enter a name.":                                                      "Skriv inn et navn.",
	"Use at most 80 characters.":                                         "Bruk høyst 80 tegn.",
	"Choose asset, liability, equity, revenue or expense.":               "Velg eiendel, gjeld, egenkapital, inntekt eller kostnad.",
	"The parent account does not exist.":                                 "Overordnet konto finnes ikke.",
	"A parent must be a header account that cannot be posted to.":        "En overordnet konto må være en overskriftskonto uten bokføring.",
	"An account cannot sit below itself.":                                "En konto kan ikke ligge under seg selv.",
	"An account with children is a header and cannot be posted to.":      "En konto med underkontoer er en overskrift og kan ikke bokføres på.",
	"This account has postings and must stay postable.":                  "Kontoen har posteringer og må kunne bokføres på.",
	"Enter the customer name.":                                           "Skriv inn kundens navn.",
	"Use at most 100 characters.":                                        "Bruk høyst 100 tegn.",
	"Enter a valid email address.":                                       "Skriv inn en gyldig e-postadresse.",
	"Use a two-letter country code such as NO.":                          "Bruk en landskode på to bokstaver, for eksempel NO.",
	"Use 0 to 180 days.":                                                 "Bruk 0 til 180 dager.",
	"A Norwegian VAT number is nine digits, optionally followed by MVA.": "Et norsk MVA-nummer er ni siffer, eventuelt etterfulgt av MVA.",
}

// localize rewrites a Problem's texts to Norwegian where the table knows them.
func localize(p *Problem) {
	if t, ok := nbMessages[p.Message]; ok {
		p.Message = t
	}
	for k, v := range p.Fields {
		if t, ok := nbMessages[v]; ok {
			p.Fields[k] = t
		}
	}
}
