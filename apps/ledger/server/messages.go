package main

import "regexp"

// Say (klar's, through c.say) picks the English or the Norwegian text by the request's
// Accept-Language (COMMON 1.13); codes are never translated here, the client does that.

// nbMessages holds the Norwegian text of the messages made without a language at hand
// (fail, fieldErrors.add) and of the field messages of the journal, accounts and customers
// forms, keyed by the English text; Server.handle applies it. New messages are written
// with c.say where they are made.
var nbMessages = map[string]string{
	"That user does not exist.":                                               "Brukeren finnes ikke.",
	"Enter an email address.":                                                 "Skriv inn en e-postadresse.",
	"Another user has this email address.":                                    "En annen bruker har denne e-postadressen.",
	"Choose one of the roles.":                                                "Velg en av rollene.",
	"Use at least 10 characters.":                                             "Bruk minst 10 tegn.",
	"You cannot take user management from your own account.":                  "Du kan ikke ta brukeradministrasjon fra din egen konto.",
	"The last administrator keeps the role.":                                  "Siste administrator beholder rollen.",
	"You cannot deactivate your own account.":                                 "Du kan ikke deaktivere din egen konto.",
	"The last active administrator cannot be deactivated.":                    "Siste aktive administrator kan ikke deaktiveres.",
	"That is not your current password.":                                      "Dette er ikke ditt nåværende passord.",
	"The administrator keeps every permission.":                               "Administratoren beholder alle tillatelser.",
	"Send every permission.":                                                  "Send alle tillatelser.",
	"Sign in to continue.":                                                    "Logg inn for å fortsette.",
	"Your session has ended. Sign in again.":                                  "Økten din er avsluttet. Logg inn på nytt.",
	"Your role may not do this.":                                              "Rollen din har ikke lov til dette.",
	"Not found.":                                                              "Finnes ikke.",
	"Some fields need attention.":                                             "Noen felt må rettes.",
	"Send an Idempotency-Key header with every change.":                       "Send en Idempotency-Key-header med hver endring.",
	"The Idempotency-Key is too long.":                                        "Idempotency-Key er for lang.",
	"This Idempotency-Key was already used for a different request.":          "Denne Idempotency-Key er brukt til en annen forespørsel.",
	"Send the request as application/json.":                                   "Send forespørselen som application/json.",
	"The request body is not valid JSON for this request.":                    "Forespørselen er ikke gyldig JSON for denne handlingen.",
	"Enter a date as YYYY-MM-DD.":                                             "Skriv datoen som ÅÅÅÅ-MM-DD.",
	"No accounting period covers this date.":                                  "Ingen regnskapsperiode dekker denne datoen.",
	"The period of this date is closed.":                                      "Perioden for denne datoen er lukket.",
	"The period of this date is waiting for close approval.":                  "Perioden for denne datoen venter på godkjenning av lukking.",
	"There is no such VAT term.":                                              "Denne mva-terminen finnes ikke.",
	"This term is already filed.":                                             "Denne terminen er allerede sendt inn.",
	"Describe the entry.":                                                     "Beskriv bilaget.",
	"Use at most 200 characters.":                                             "Bruk høyst 200 tegn.",
	"Receivables and payables are posted by invoices and bills, not by hand.": "Kundefordringer og leverandørgjeld bokføres av fakturaer og leverandørfakturaer, ikke for hånd.",
	"This VAT code does not fit this kind of account.":                        "Denne mva-koden passer ikke til denne typen konto.",
	"An entry is reversed by someone other than its author, unless the user is an administrator.": "Et bilag reverseres av en annen enn den som opprettet det, med mindre brukeren er administrator.",
	"The reversal cannot be dated before the entry.":                                              "Reverseringen kan ikke datoeres før bilaget.",
	"Choose a supported currency.":                                                                "Velg en støttet valuta.",
	"Enter a positive exchange rate to NOK.":                                                      "Skriv inn en positiv kurs mot NOK.",
	"An entry needs at least two lines.":                                                          "Et bilag trenger minst to linjer.",
	"An entry may have at most 100 lines.":                                                        "Et bilag kan ha høyst 100 linjer.",
	"Choose an account.":                                                                          "Velg en konto.",
	"This is a header account; choose an account that can be posted to.":                          "Dette er en overskriftskonto. Velg en konto det kan bokføres på.",
	"This account is inactive.":                                                                   "Denne kontoen er inaktiv.",
	"Amounts cannot be negative.":                                                                 "Beløp kan ikke være negative.",
	"The amount is too large.":                                                                    "Beløpet er for stort.",
	"Use either debit or credit on one line, not both.":                                           "Bruk enten debet eller kredit på en linje, ikke begge.",
	"Enter a debit or a credit amount.":                                                           "Skriv inn et debet- eller kreditbeløp.",
	"Give a reason for the reversal.":                                                             "Oppgi en grunn for reverseringen.",
	"Use 4 to 6 digits.":                                                                          "Bruk 4 til 6 siffer.",
	"Another account already uses this code.":                                                     "En annen konto bruker allerede denne koden.",
	"The code of a system account cannot change.":                                                 "Koden til en systemkonto kan ikke endres.",
	"The kind of a system account cannot change.":                                                 "Typen til en systemkonto kan ikke endres.",
	"A system account cannot be moved.":                                                           "En systemkonto kan ikke flyttes.",
	"Choose a VAT code from the list.":                                                            "Velg en mva-kode fra listen.",
	"Enter a name.":                                                                               "Skriv inn et navn.",
	"Use at most 80 characters.":                                                                  "Bruk høyst 80 tegn.",
	"Choose asset, liability, equity, revenue or expense.":                                        "Velg eiendel, gjeld, egenkapital, inntekt eller kostnad.",
	"The parent account does not exist.":                                                          "Overordnet konto finnes ikke.",
	"A parent must be a header account that cannot be posted to.":                                 "En overordnet konto må være en overskriftskonto uten bokføring.",
	"An account cannot sit below itself.":                                                         "En konto kan ikke ligge under seg selv.",
	"An account with children is a header and cannot be posted to.":                               "En konto med underkontoer er en overskrift og kan ikke bokføres på.",
	"This account has postings and must stay postable.":                                           "Kontoen har posteringer og må kunne bokføres på.",
	"This account is used by the system and cannot be deactivated or made a header.":              "Kontoen brukes av systemet og kan ikke deaktiveres eller bli en overkonto.",
	"Enter the customer name.":                                                                    "Skriv inn kundens navn.",
	"Use at most 100 characters.":                                                                 "Bruk høyst 100 tegn.",
	"Enter a valid email address.":                                                                "Skriv inn en gyldig e-postadresse.",
	"Use a two-letter country code such as NO.":                                                   "Bruk en landskode på to bokstaver, for eksempel NO.",
	"Use 0 to 180 days.":                                                                          "Bruk 0 til 180 dager.",
	"Use 0 to 120 days.":                                                                          "Bruk 0 til 120 dager.",
	"Use at most 120 characters.":                                                                 "Bruk høyst 120 tegn.",
	"Use two-letter country codes such as NO.":                                                    "Bruk landskoder på to bokstaver, for eksempel NO.",
	"Choose nb or en.":                                                                            "Velg nb eller en.",
	"The credit limit cannot be negative.":                                                        "Kredittgrensen kan ikke være negativ.",
	"This is not a valid organisation number.":                                                    "Dette er ikke et gyldig organisasjonsnummer.",
	"Another customer already uses this organisation number.":                                     "En annen kunde bruker allerede dette organisasjonsnummeret.",
	"A Norwegian VAT number is nine digits, optionally followed by MVA.":                          "Et norsk MVA-nummer er ni siffer, eventuelt etterfulgt av MVA.",
	"That account does not exist.":                                                                "Kontoen finnes ikke.",
	"Someone else changed this account. Review their version before saving.":                      "Noen andre har endret kontoen. Se gjennom deres versjon før du lagrer.",
	"Unknown value.":                                                                              "Ukjent verdi.",
	"Enter the supplier name.":                                                                    "Skriv inn leverandørens navn.",
	"This is not a valid bank account number (eleven digits with a correct check digit).":         "Dette er ikke et gyldig kontonummer (elleve siffer med riktig kontrollsiffer).",
	"An IBAN has 15 to 34 characters.":                                                            "Et IBAN har 15 til 34 tegn.",
	"Choose an active expense or asset account that can be posted to.":                            "Velg en aktiv kostnads- eller eiendelskonto det kan posteres på.",
	"Another supplier already uses this organisation number.":                                     "En annen leverandør bruker allerede dette organisasjonsnummeret.",
	"Someone else changed this supplier. Review their version before saving.":                     "Noen andre har endret leverandøren. Se gjennom deres versjon før du lagrer.",
	"That supplier does not exist.":                                                               "Leverandøren finnes ikke.",
	"There is no budget page for that year.":                                                      "Det finnes ingen budsjettside for det året.",
	"Someone else saved this budget. Review their version before saving.":                         "Noen andre har lagret dette budsjettet. Se gjennom deres versjon før du lagrer.",
	"Enter your email address.":                                                                   "Skriv inn e-postadressen din.",
	"Enter your password.":                                                                        "Skriv inn passordet ditt.",
	"Too many attempts. Wait a minute and try again.":                                             "For mange forsøk. Vent et minutt og prøv igjen.",
	"The email or password is not correct.":                                                       "E-postadressen eller passordet er feil.",
	"That is not a demo user.":                                                                    "Det er ikke en demobruker.",
	"That bank transaction does not exist.":                                                       "Banktransaksjonen finnes ikke.",
	"That notification does not exist.":                                                           "Varselet finnes ikke.",
	"since is an audit id.":                                                                       "since er en revisjons-id.",
	"That import does not exist.":                                                                 "Importen finnes ikke.",
	"This import is not waiting to be imported.":                                                  "Denne importen venter ikke på å bli importert.",
	"This bank transaction is already matched.":                                                   "Denne banktransaksjonen er allerede avstemt.",
	"Choose an invoice to match.":                                                                 "Velg en faktura å avstemme mot.",
	"That invoice does not exist.":                                                                "Fakturaen finnes ikke.",
	"Only incoming money can be matched to an invoice.":                                           "Bare innbetalinger kan avstemmes mot en faktura.",
	"That customer does not exist.":                                                               "Kunden finnes ikke.",
	"Someone else changed this customer. Review their version before saving.":                     "Noen andre har endret kunden. Se gjennom deres versjon før du lagrer.",
	"The request body is too large or unreadable.":                                                "Forespørselen er for stor eller kan ikke leses.",
	"The request comes from another origin.":                                                      "Forespørselen kommer fra et annet opphav.",
	"Could not encode the response.":                                                              "Kunne ikke lage svaret.",
	"The upload is not valid multipart data.":                                                     "Opplastingen er ikke gyldige multipart-data.",
	"Choose a customer.":                                                                          "Velg en kunde.",
	"This customer is inactive.":                                                                  "Denne kunden er inaktiv.",
	"The due date cannot be before the issue date.":                                               "Forfallsdatoen kan ikke være før fakturadatoen.",
	"Use at most 500 characters.":                                                                 "Bruk høyst 500 tegn.",
	"Add at least one line.":                                                                      "Legg til minst én linje.",
	"An invoice may have at most 100 lines.":                                                      "En faktura kan ha høyst 100 linjer.",
	"Only a draft invoice can be edited.":                                                         "Bare et fakturautkast kan endres.",
	"Someone else changed this draft. Review their version before saving.":                        "Noen andre har endret utkastet. Se gjennom deres versjon før du lagrer.",
	"Only a draft invoice can be deleted. Issued invoices are credited instead.":                  "Bare et fakturautkast kan slettes. Utstedte fakturaer krediteres i stedet.",
	"This invoice is already issued.":                                                             "Denne fakturaen er allerede utstedt.",
	"Add at least one line before issuing.":                                                       "Legg til minst én linje før du utsteder.",
	"An invoice to issue must have a positive total.":                                             "En faktura som utstedes, må ha en positiv sum.",
	"Only an issued invoice without payments can be credited in full.":                            "Bare en utstedt faktura uten innbetalinger kan krediteres i sin helhet.",
	"Give a reason for the credit note.":                                                          "Oppgi en grunn for kreditnotaen.",
	"That journal entry does not exist.":                                                          "Bilaget finnes ikke.",
	"Only a posted entry that is not itself a reversal can be reversed.":                          "Bare et bokført bilag som ikke selv er en reversering, kan reverseres.",
	"This entry came from an invoice or payment. Use a credit note instead.":                      "Dette bilaget kommer fra en faktura eller innbetaling. Bruk en kreditnota i stedet.",
	"Only an issued, unpaid invoice can take a payment.":                                          "Bare en utstedt, ubetalt faktura kan motta en innbetaling.",
	"Enter an amount above zero.":                                                                 "Skriv inn et beløp over null.",
	"That period does not exist.":                                                                 "Perioden finnes ikke.",
	"Only an open period can be sent for close approval.":                                         "Bare en åpen periode kan sendes til godkjenning av lukking.",
	"The checklist has a failing item. Open the period to see which one.":                         "Sjekklisten har et punkt som ikke er oppfylt. Åpne perioden for å se hvilket.",
	"A later period is closed. Reopen that one first, then this one.":                             "En senere periode er lukket. Gjenåpne den først, og deretter denne.",
	"No controller or admin other than you can approve this close. Ask an administrator to activate one.": "Ingen andre kontrollere eller administratorer kan godkjenne lukkingen. Be en administrator aktivere en.",
	"You do not hold a seat in this approval.":                                                            "Du har ingen plass i denne godkjenningen.",
	"Only a closed period can be reopened.":                                                               "Bare en lukket periode kan gjenåpnes.",
	"Close the earlier periods first.":                                                                    "Lukk de tidligere periodene først.",
	"Issue or delete the draft invoices dated in this period first.":                                      "Utsted eller slett fakturautkastene datert i denne perioden først.",
	"This period has no close request to approve.":                                                        "Perioden har ingen lukkeforespørsel å godkjenne.",
	"A close must be approved by someone other than the person who requested it.":                         "En lukking må godkjennes av en annen enn den som ba om den.",
	"This period has no close request to reject.":                                                         "Perioden har ingen lukkeforespørsel å avvise.",
	"No such API route.":                                                                "Denne API-ruten finnes ikke.",
	"Send the request as multipart/form-data.":                                          "Send forespørselen som multipart/form-data.",
	"Describe the line.":                                                                "Beskriv linjen.",
	"Use a whole quantity from 1 to 1000000.":                                           "Bruk et helt antall fra 1 til 1000000.",
	"Enter a price that is not negative.":                                               "Skriv inn en pris som ikke er negativ.",
	"Use 0, 12, 15 or 25 percent.":                                                      "Bruk 0, 12, 15 eller 25 prosent.",
	"Choose an active product.":                                                         "Velg et aktivt produkt.",
	"Use a discount from 0 to 100 percent.":                                             "Bruk en rabatt fra 0 til 100 prosent.",
	"Choose an active revenue account.":                                                 "Velg en aktiv inntektskonto.",
	"Use an output VAT code or one without tax.":                                        "Bruk en utgående mva-kode eller en uten avgift.",
	"A sales user edits only their own drafts.":                                         "En selger kan bare endre sine egne utkast.",
	"A sales user deletes only their own drafts.":                                       "En selger kan bare slette sine egne utkast.",
	"The payment cannot be dated before the invoice.":                                   "Innbetalingen kan ikke dateres før fakturaen.",
	"Choose an active bank account (19xx).":                                             "Velg en aktiv bankkonto (19xx).",
	"You may not reconcile bank lines.":                                                 "Du har ikke lov til å avstemme banklinjer.",
	"This line is ignored. Restore it first.":                                           "Denne linjen er ignorert. Gjenopprett den først.",
	"Someone else changed this line. Review it before saving.":                          "Noen andre har endret denne linjen. Se over den før du lagrer.",
	"That batch has nothing left to undo.":                                              "Denne gruppen har ingenting igjen å angre.",
	"This line is not open.":                                                            "Denne linjen er ikke åpen.",
	"This line is not matched.":                                                         "Denne linjen er ikke avstemt.",
	"The invoice has been credited, so its payment cannot be undone.":                   "Fakturaen er kreditert, så innbetalingen kan ikke angres.",
	"Choose what the line settles.":                                                     "Velg hva linjen gjør opp.",
	"That entry is not on this bank account, is already linked, or has another amount.": "Bilaget ligger ikke på denne bankkontoen, er allerede koblet, eller har et annet beløp.",
	"Unknown kind of part.":                                                             "Ukjent type del.",
	"Only incoming money settles an invoice.":                                           "Bare innbetalinger gjør opp en faktura.",
	"Choose a bank account.":                                                            "Velg en bankkonto.",
}

// nbPatterns are the messages with a value in them: the English pattern and the
// Norwegian replacement ($1, $2 are the values).
var nbPatterns = []struct {
	en *regexp.Regexp
	nb string
}{
	{regexp.MustCompile(`^Use at most (\d+) characters\.$`), "Bruk høyst $1 tegn."},
	{regexp.MustCompile(`^The period (\S+) is closed\.$`), "Perioden $1 er lukket."},
	{regexp.MustCompile(`^The period (\S+) is waiting for close approval\.$`), "Perioden $1 venter på godkjenning av lukking."},
	{regexp.MustCompile(`^The kind must match the parent account \((\w+)\)\.$`), "Typen må være den samme som for overordnet konto ($1)."},
	{regexp.MustCompile(`^The invoice currency \((\w+)\) differs from the bank transaction \((\w+)\)\.$`), "Fakturavalutaen ($1) er en annen enn banktransaksjonens ($2)."},
	{regexp.MustCompile(`^The payment exceeds the outstanding (.+)\.$`), "Innbetalingen er større enn utestående $1."},
	{regexp.MustCompile(`^The chart of accounts lacks account (\w+)\.$`), "Kontoplanen mangler konto $1."},
}

// norwegian is the Norwegian text of an English message, or the message itself.
func norwegian(en string) string {
	if t, ok := nbMessages[en]; ok {
		return t
	}
	for _, p := range nbPatterns {
		if p.en.MatchString(en) {
			return p.en.ReplaceAllString(en, p.nb)
		}
	}
	return en
}

// localize rewrites a Problem's texts to Norwegian where the table or a pattern knows them.
func localize(p *Problem) {
	p.Message = norwegian(p.Message)
	for k, v := range p.Fields {
		p.Fields[k] = norwegian(v)
	}
}
