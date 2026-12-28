package main

import (
	"database/sql/driver"
	"regexp"
	"strings"

	"modernc.org/sqlite"
)

// The audit trail is stored in English, one sentence per write, so that the record reads the
// same whoever asks. trailText is that sentence for the person who reads it: in Norwegian it
// is written again from the rules below, with the codes in it as words and the days as
// 10.06.2026. A sentence without a rule is shown as it is stored.
func (q *req) trailText(summary string) string {
	if !norwegian(q) {
		return trailEN(summary)
	}
	return trailNB(summary)
}

// trailOnes finds the noun after a count of one. The handlers write "1 days" and "1 people",
// so that every sentence of a kind has the same words in the database; trailEN corrects it.
// Each pattern holds on to the words of the sentence, so a person's own note is left alone.
var trailOnes = func(patterns ...string) []*regexp.Regexp {
	out := make([]*regexp.Regexp, len(patterns))
	for i, p := range patterns {
		out[i] = regexp.MustCompile(p)
	}
	return out
}(
	`^(?:Requested|Registered) 1 (days) of `,
	`^(?:Cancelled|Ended) the .*; 1 (days) came back$`,
	`^Adjusted the \w+ balance of 1 (people) by `,
	`^Adjusted the \w+ balance of .+? by -?1 (days): `,
	`^Added .+ as a day off in \w+; 1 (requests) got `,
	`^Added .+ as a day off in \w+; \d+ requests? got 1 (days) back$`,
	`^Changed the (?:manager|department) of 1 (people) from `,
	`^Changed 1 (role permissions|lines|salary bands)(?: |$)`,
	`^(?:Calibrated|Applied) 1 (ratings|raises) `,
	`^Exported (?:pay of |the leave balances of )?1 (audit rows|people|leave requests) as CSV$`,
)

// foldText is a text as a search compares it: LIKE folds only the letters of ASCII, and an
// Å at the start of a sentence is typed as an å.
func foldText(text string) string { return strings.ToLower(text) }

func init() {
	// The search of the audit log reads the sentence that stands on the page, not the stored one.
	text := func(read func(string) string) func(*sqlite.FunctionContext, []driver.Value) (driver.Value, error) {
		return func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
			s, _ := args[0].(string)
			return foldText(read(s)), nil
		}
	}
	sqlite.MustRegisterDeterministicScalarFunction("people_fold", 1, text(func(s string) string { return s }))
	sqlite.MustRegisterDeterministicScalarFunction("people_trail_en", 1, text(trailEN))
	sqlite.MustRegisterDeterministicScalarFunction("people_trail_nb", 1, text(trailNB))
}

func trailEN(summary string) string {
	for _, one := range trailOnes {
		if at := one.FindStringSubmatchIndex(summary); at != nil {
			noun := summary[at[2]:at[3]]
			if noun == "people" {
				noun = "person"
			} else {
				noun = strings.TrimSuffix(noun, "s")
			}
			summary = summary[:at[2]] + noun + summary[at[3]:]
		}
	}
	return summary
}

type trailRule struct {
	re  *regexp.Regexp
	out string
}

// In an answer, $1 is the text of the group, {1} the same text looked up in trailWords and
// #1(dag|dager) the count in the group with the word that fits it.
var trailRules = trailPatterns([][2]string{
	{`^Seeded (\d+) employees$`, "La inn $1 ansatte"},
	{`^(.+) signed in$`, "$1 logget inn"},
	{`^(.+) signed out$`, "$1 logget ut"},
	{`^(.+) switched to (.+)$`, "$1 byttet til $2"},
	{`^(?:Changed preferences|Preferences changed)$`, "Endret innstillinger"},
	{`^Saved views changed: (\w+)$`, "Endret lagrede visninger: {1}"},
	{`^Changed (\d+) role permissions$`, "Endret #1(rolletillatelse|rolletillatelser)"},
	{`^Created the account of (.+) as (.+)$`, "Opprettet kontoen til $1 som {2}"},
	{`^(.+) chose a new password$`, "$1 valgte et nytt passord"},
	{`^Made a one-time password for (.+)$`, "Laget et engangspassord til $1"},
	{`^Changed the account of (.+): (.+)$`, "Endret kontoen til $1: {2}"},

	{`^Hired (.+) in (.+) from (\S+)$`, "Ansatte $1 i $2 fra $3"},
	{`^(job and pay|job|pay) change for (.+) from (\S+)$`, "Endret {1} for $2 fra $3"},
	{`^Approved change for (.+) from (\S+)$`, "Godkjent endring for $1 fra $2"},
	{`^Cancelled the (\w+) change from (\S+) for (.+)$`, "Avlyste endringen av {1} fra $2 for $3"},
	{`^Changed the (manager|department) of (\d+) people from (\S+?)( .*)?$`, "Endret {1} for #2(person|personer) fra $3$4"},
	{`^Last day of (.+) is (\S+) \((.+)\)$`, "Siste arbeidsdag for $1 er $2 ({3})"},
	{`^Undid the last day of (.+)$`, "Angret siste arbeidsdag for $1"},
	{`^Job record from (\S+) \((\w+)\)(, cancelled)?$`, "Stillingspost fra $1 ({2}){3}"},
	{`^Pay record from (\S+) \((\w+)\)(, cancelled)?$`, "Lønnspost fra $1 ({2}){3}"},
	{`^Proposed a change for (.+) from (\S+)$`, "Foreslo en endring for $1 fra $2"},
	{`^Sent a new bank account of (.+) to Payroll$`, "Sendte ny bankkonto for $1 til lønn"},
	{`^Withdrew a proposal for (.+)$`, "Trakk et forslag for $1"},
	{`^(Approved|Rejected) the proposed change for (.+)$`, "{1} den foreslåtte endringen for $2"},
	{`^(Approved|Rejected) the new bank account of (.+)$`, "{1} den nye bankkontoen til $2"},

	{`^Created department (.+)$`, "Opprettet avdelingen $1"},
	{`^Changed department (.+)$`, "Endret avdelingen $1"},
	{`^Moved department (.+)$`, "Flyttet avdelingen $1"},
	{`^Closed department (.+)$`, "La ned avdelingen $1"},

	{`^(Requested|Registered) (\S+) days of (\w+) leave for (.+) from (\S+)$`, "{1} #2(dag|dager) {3} for $4 fra $5"},
	{`^Changed the leave of (.+) to (\S+) to (\S+)$`, "Endret fraværet til $1 til $2–$3"},
	{`^Approved the (\w+) leave of (.+) from (\S+)$`, "Godkjente {1} for $2 fra $3"},
	{`^Approved step (\d+) \((.+)\) of the (\w+) leave of (.+)$`, "Godkjente trinn $1 ({2}) av {3} for $4"},
	{`^Rejected the (\w+) leave of (.+?): (.*)$`, "Avslo {1} for $2: $3"},
	{`^Took back the decision on the (\w+) leave of (.+)$`, "Trakk tilbake avgjørelsen om {1} for $2"},
	{`^Commented on the (\w+) leave of (.+)$`, "Kommenterte {1} for $2"},
	{`^Cancelled the pending (\w+) leave of (.+)$`, "Avlyste den ventende søknaden om {1} for $2"},
	{`^Cancelled the (\w+) leave of (.+); (\S+) days came back$`, "Avlyste {1} for $2; #3(dag|dager) ble ført tilbake"},
	{`^Ended the (\w+) leave of (.+) on (\S+); (\S+) days came back$`, "Avsluttet {1} for $2 den $3; #4(dag|dager) ble ført tilbake"},
	{`^(.+) is back at work; the last day of absence was (\S+)$`, "$1 er tilbake på jobb; siste fraværsdag var $2"},
	{`^Marked the (follow-up plan|dialogue meeting) for (.+) as done$`, "Merket {1} for $2 som gjort"},
	{`^Reopened the (follow-up plan|dialogue meeting) for (.+)$`, "Åpnet {1} for $2 igjen"},
	{`^Received a medical certificate$`, "Mottok en sykmelding"},
	{`^Adjusted the (\w+) balance of (\d+) people by (\S+) days: (.*)$`, "Justerte saldoen for {1} for #2(person|personer) med #3(dag|dager): $4"},
	{`^Adjusted the (\w+) balance of (.+) by (\S+) days: (.*)$`, "Justerte saldoen for {1} for $2 med #3(dag|dager): $4"},
	{`^Changed the (\w+) policy of (\w+)$`, "Endret regelen for {1} i $2"},
	{`^Added (.+) \((\S+)\) as a day off in (\w+); (\d+) requests got (\S+) days back$`, "La til $1 ($2) som fridag i $3; #4(søknad|søknader) fikk #5(dag|dager) tilbake"},
	{`^Removed the day off (\S+) in (\w+)$`, "Fjernet fridagen $1 i $2"},
	{`^(.+) named (.+) as deputy from (\S+) to (\S+)$`, "$1 utnevnte $2 som stedfortreder fra $3 til $4"},
	{`^(.+) ended the deputy (.+)$`, "$1 avsluttet stedfortrederen $2"},

	{`^(Completed|Skipped|Accepted) the task "(.+)"$`, "{1} oppgaven «$2»"},
	{`^Answered "(.+)" at (.+)$`, "Svarte «{1}» på {2}"},
	{`^Added a document \((\w+)\) for (.+)$`, "La til et dokument ({1}) for $2"},
	{`^Deleted a document \((\w+)\) of (.+)$`, "Slettet et dokument ({1}) for $2"},

	{`^Created the review cycle (.+)$`, "Opprettet vurderingssyklusen $1"},
	{`^Edited the review cycle (.+)$`, "Endret vurderingssyklusen $1"},
	{`^Moved the review cycle (.+) to (\w+)$`, "Flyttet vurderingssyklusen $1 til {2}"},
	{`^Calibrated (\d+) ratings in (.+)$`, "Kalibrerte #1(vurdering|vurderinger) i $2"},
	{`^Saved the draft self review of (.+)$`, "Lagret utkastet til egenvurdering for $1"},
	{`^Saved the draft manager review of (.+)$`, "Lagret utkastet til ledervurderingen av $1"},
	{`^Submitted the self review of (.+)$`, "Sendte inn egenvurderingen for $1"},
	{`^Submitted the manager review of (.+)$`, "Sendte inn ledervurderingen av $1"},
	{`^Acknowledged the review result$`, "Bekreftet resultatet av vurderingen"},
	{`^Added a goal for (.+)$`, "La til et mål for $1"},
	{`^Edited a goal of (.+)$`, "Endret et mål for $1"},
	{`^Updated a goal of (.+) to (\d+) %$`, "Oppdaterte et mål for $1 til $2 %"},

	{`^Opened the pay round (.+)$`, "Åpnet lønnsoppgjøret $1"},
	{`^Changed (\d+) lines of the pay round (.+)$`, "Endret #1(linje|linjer) i lønnsoppgjøret $2"},
	{`^(Submitted|Approved|Rejected) the pay round (.+)$`, "{1} lønnsoppgjøret $2"},
	{`^Decided a step of the pay round (.+)$`, "Avgjorde et trinn i lønnsoppgjøret $1"},
	{`^Applied (\d+) raises of the pay round (.+)$`, "Iverksatte #1(lønnsøkning|lønnsøkninger) i lønnsoppgjøret $2"},
	{`^Changed (\d+) salary bands in (\w+)$`, "Endret $1 lønnsbånd i $2"},

	{`^Viewed the (\w+) report$`, "Så på rapporten om {1}"},
	{`^Exported (\d+) audit rows as CSV$`, "Eksporterte #1(loggrad|loggrader) som CSV"},
	{`^Exported (\d+) people as CSV$`, "Eksporterte #1(person|personer) som CSV"},
	{`^Exported (\d+) leave requests as CSV$`, "Eksporterte #1(fraværssøknad|fraværssøknader) som CSV"},
	{`^Exported pay of (\d+) people as CSV$`, "Eksporterte lønnen til #1(person|personer) som CSV"},
	{`^Exported the leave balances of (\d+) people as CSV$`, "Eksporterte fraværssaldoen til #1(person|personer) som CSV"},
	{`^Exported the equality statement for (\d+) as CSV$`, "Eksporterte likestillingsredegjørelsen for $1 som CSV"},

	// The person's own fields: last, because the other sentences are more exact.
	{`^Changed (.+?): ([A-Za-z0-9., ]+)$`, "Endret $1: {2}"},
})

func trailPatterns(list [][2]string) []trailRule {
	out := make([]trailRule, len(list))
	for i, p := range list {
		out[i] = trailRule{regexp.MustCompile(p[0]), p[1]}
	}
	return out
}

var (
	trailSlot = regexp.MustCompile(`\{(\d)\}|\$(\d)|#(\d)\(([^|)]+)\|([^)]+)\)`)
	trailDay  = regexp.MustCompile(`\b(\d{4})-(\d{2})-(\d{2})\b`)
)

func trailNB(summary string) string {
	for _, rule := range trailRules {
		m := rule.re.FindStringSubmatch(summary)
		if m == nil {
			continue
		}
		text := trailSlot.ReplaceAllStringFunc(rule.out, func(slot string) string {
			text := m[slot[1]-'0']
			switch slot[0] {
			case '{':
				return trailWord(text)
			case '#':
				words := trailSlot.FindStringSubmatch(slot)
				text = strings.Replace(text, ".", ",", 1) // half a day
				if text == "1" || text == "-1" {
					return text + " " + words[4]
				}
				return text + " " + words[5]
			}
			return text
		})
		return trailDay.ReplaceAllString(text, "$3.$2.$1")
	}
	return summary
}

// trailWord is a code, or a list of codes separated by commas, in words.
func trailWord(code string) string {
	if word, ok := trailWords[code]; ok {
		return word
	}
	for _, label := range roleLabels {
		if label[0] == code {
			return label[1]
		}
	}
	if parts := strings.Split(code, ", "); len(parts) > 1 {
		for i := range parts {
			parts[i] = trailWord(parts[i])
		}
		return strings.Join(parts, ", ")
	}
	if from, to, ok := strings.Cut(strings.TrimPrefix(code, "role "), " to "); ok && strings.HasPrefix(code, "role ") {
		return "rolle fra " + trailWord(from) + " til " + trailWord(to)
	}
	if strings.HasPrefix(code, "contacts.") {
		return "nærmeste pårørende"
	}
	return code
}

var trailWords = map[string]string{
	"": "", ", cancelled": ", avlyst",
	"vacation": "ferie", "sick": "sykefravær", "care": "omsorgspermisjon", "parental": "foreldrepermisjon", "unpaid": "ulønnet permisjon",
	"Requested": "Søkte om", "Registered": "Registrerte", "Approved": "Godkjente", "Rejected": "Avslo", "Submitted": "Sendte inn",
	"Confirmed": "Bekreftet", "Extended": "Forlenget", "Ended": "Avsluttet", "Probation": "Prøvetid",
	"Completed": "Fullførte", "Skipped": "Hoppet over", "Accepted": "Godtok",
	"job": "stilling", "pay": "lønn", "job and pay": "stilling og lønn", "manager": "leder", "department": "avdeling",
	"hire": "ansettelse", "promotion": "opprykk", "transfer": "overføring", "reorganisation": "omorganisering", "contract": "kontrakt",
	"correction": "korreksjon", "termination": "avslutning", "merit": "lønnsregulering", "market": "markedsjustering",
	"resignation": "egen oppsigelse", "dismissal": "oppsagt", "retirement": "pensjon", "contract_end": "kontrakten er slutt", "contractEnd": "kontrakten er slutt", "other": "annet",
	"follow-up plan": "oppfølgingsplanen", "dialogue meeting": "dialogmøtet",
	"certificate": "attest", "identity": "legitimasjon", "medical": "sykmelding", "policy": "retningslinje",
	"self": "egenvurdering", "draft": "utkast", "calibration": "kalibrering", "sharing": "deling", "shared": "delt", "closed": "avsluttet",
	"Manager": "Leder", "HR partner": "HR-partner", "HR": "HR",
	"workforce": "bemanning", "absence": "fravær", "equality": "likestilling",
	"directory": "ansatte", "leave": "fravær",
	"activated": "aktivert", "deactivated": "deaktivert",
	"firstName": "fornavn", "lastName": "etternavn", "preferredName": "foretrukket navn", "phone": "telefon", "privatePhone": "privat telefon",
	"email": "e-post", "address": "adresse", "birthDate": "fødselsdato",
	"nationalId": "fødselsnummer", "bankAccount": "bankkonto", "gender": "kjønn",
	"first name": "fornavn", "last name": "etternavn", "preferred name": "foretrukket navn", "private phone": "privat telefon", "birth date": "fødselsdato",
	"national ID": "fødselsnummer", "bank account": "bankkonto", "emergency contacts": "nærmeste pårørende",
	"emergencyName": "nærmeste pårørende, navn", "emergencyPhone": "nærmeste pårørende, telefon", "emergencyRelation": "nærmeste pårørende, relasjon",
}
