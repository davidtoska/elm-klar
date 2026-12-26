package main

import (
	"database/sql/driver"
	"regexp"
	"strings"

	"modernc.org/sqlite"
)

// The sentences the server stores: the audit trail, the bell and the notes of the enrolment events. A
// row is written once and read by people of both languages, so it is kept as it was written and said
// in the reader's language when it is read. That way the rows of an older database are right too.
//
// A sentence is known by its action (or the kind of a notification or an event). {a} to {z} stand for a
// name, a number or what somebody typed and stay as they are; {A} to {Z} stand for a word or a count with
// its noun and are translated (sentenceWords); {day a} and {sum a} stand for a day and an amount, which are
// stored as 2026-12-14 and 1000.00 NOK and written as the client writes them (dayText, sumText). A sentence
// that is not here is shown as it was written: harness_test.go fails a test that leaves such a row in the
// audit trail, or one where a day or an amount stays as it was stored.
var sentences = map[string][][2]string{
	"auth.login":  {{"{a} signed in", "{a} logget inn"}},
	"auth.logout": {{"{a} signed out", "{a} logget ut"}},
	"auth.switch": {{"{a} switched to {b}", "{a} byttet til {b}"}},
	"auth.failed": {{"Failed sign-in for {a}", "Mislykket innlogging for {a}"}},

	"preferences.update": {{"Preferences changed", "Innstillinger endret"}},
	"views.save":         {{"Saved views changed: {A}", "Lagrede visninger endret: {A}"}},
	"user.create":        {{"User created: {a} ({B})", "Bruker opprettet: {a} ({B})"}},
	"user.update":        {{"User changed: {a}", "Bruker endret: {a}"}},
	"school.update":      {{"School settings changed", "Skoleinnstillinger endret"}},

	"term.dates":  {{"Term dates changed: {a}", "Datoer for terminen endret: {a}"}},
	"term.status": {{"{a}: {B} to {C}", "{a}: {B} til {C}"}},
	"term.close":  {{"{a} closed: {b} enrolments completed, {c} report cards", "{a} avsluttet: {b} påmeldinger fullført, {c} vitnemål"}},

	"student.create": {
		{"Student added: {a}", "Elev lagt til: {a}"},
		{"Student admitted from application {a}: {b}", "Elev tatt opp fra søknad {a}: {b}"},
	},
	"student.update": {
		{"Student record updated", "Elevopplysninger oppdatert"},
		{"Student changed: {a}", "Elev endret: {a}"},
	},
	"student.withdraw": {{"Withdrawn: {a}", "Meldt ut: {a}"}},
	"student.bulk": {
		{"Group set for several: {a}", "Klasse satt for flere: {a}"},
		{"Status set for several: {a}", "Status satt for flere: {a}"},
	},
	"note.create": {{"Note added ({A})", "Notat lagt til ({A})"}},
	// the notes the app writes on a student by itself (category "contact")
	"note": {
		{"Guardian contacted about absence.", "Foresatte kontaktet om fravær."},
		{"Absence follow-up resolved: {r}", "Fraværsoppfølging løst: {r}"},
		{"Warning to guardians drafted (absence limit, {a}).", "Utkast til varsel til foresatte laget (fraværsgrensen, {a})."},
	},
	"guardian.create": {{"Guardian added: {a}", "Foresatt lagt til: {a}"}},
	"guardian.update": {{"Guardian changed: {a}", "Foresatt endret: {a}"}},
	"staff.create":    {{"Staff added: {a}", "Ansatt lagt til: {a}"}},
	"staff.update":    {{"Staff changed: {a}", "Ansatt endret: {a}"}},
	"course.create":   {{"Course added: {a}", "Fag lagt til: {a}"}},
	"course.update":   {{"Course changed: {a}", "Fag endret: {a}"}},
	"room.create":     {{"Room added: {a}", "Rom lagt til: {a}"}},
	"room.update":     {{"Room changed: {a}", "Rom endret: {a}"}},

	"section.update":    {{"Section changed: {a}", "Gruppe endret: {a}"}},
	"section.waitlist":  {{"Waiting list reordered: {a}", "Rekkefølgen på ventelisten endret: {a}"}},
	"section.roster":    {{"Roster changed: {a} ({b} added, {c} removed)", "Elevliste endret: {a} ({b} lagt til, {c} fjernet)"}},
	"enrolment.drop":    {{"Dropped from {a}", "Meldt av {a}"}},
	"enrolment.move":    {{"Moved from {a} to {b}", "Flyttet fra {a} til {b}"}},
	"enrolment.promote": {{"A place freed in {a} (simulation)", "En plass ble ledig i {a} (simulering)"}},

	"lesson.create": {{"Lesson {a} {day d} added: {r}", "Time {a} {day d} lagt til: {r}"}, {"Lesson {a} {day d} added", "Time {a} {day d} lagt til"}},
	"lesson.update": {
		{"Lesson {a} {day d} changed: {r}", "Time {a} {day d} endret: {r}"}, {"Lesson {a} {day d} changed", "Time {a} {day d} endret"},
		{"Cover assigned for {a} (simulation)", "Vikar satt opp for {a} (simulering)"},
	},
	"meeting.create": {{"Weekly meeting of {a} added from {day b}: {C}: {r}", "Ukentlig time i {a} lagt til fra {day b}: {C}: {r}"}, {"Weekly meeting of {a} added from {day b}: {C}", "Ukentlig time i {a} lagt til fra {day b}: {C}"}},
	"meeting.update": {{"Weekly meeting of {a} changed from {day b}: {C} made, {d} removed, {e} kept{r}", "Ukentlig time i {a} endret fra {day b}: {C} laget, {d} fjernet, {e} beholdt{r}"}},
	"meeting.end":    {{"Weekly meeting ended from {day a}: {B} removed, {c} kept", "Ukentlig time avsluttet fra {day a}: {B} fjernet, {c} beholdt"}},

	"register.save": {
		{"Register of lesson {a} saved by the simulation", "Fraværslisten for time {a} lagret av simuleringen"},
		{"Register of {a} {day g} saved: {b} present, {c} absent, {d} late, {e} excused", "Fraværslisten for {a} {day g} lagret: {b} til stede, {c} fraværende, {d} for sent, {e} dokumentert fravær"},
	},
	"register.remind":    {{"Reminded teachers about {A}", "Minnet lærere om {A}"}},
	"attendance.excuse":  {{"{A} excused in bulk: {r}", "{A} dokumentert samlet: {r}"}},
	"attendance.revert":  {{"Undid a bulk excuse of {A}: {b} set back", "Angret samlet dokumentasjon av {A}: {b} satt tilbake"}},
	"followup.contacted": {{"Absence follow-up of {a} marked contacted", "Fraværsoppfølging av {a}: foresatte kontaktet"}},
	"followup.resolved":  {{"Absence follow-up of {a} marked resolved", "Fraværsoppfølging av {a}: løst"}},
	"notice.create": {
		{"Guardian reported absence {day a} to {day b}: {C} changed", "Foresatt meldte fravær {day a} til {day b}: {C} endret"},
		{"Absence notice {day a} to {day b} recorded: {C} changed", "Fraværsmelding {day a} til {day b} registrert: {C} endret"},
	},
	"notice.update":  {{"Absence notice changed: {A} changed", "Fraværsmelding endret: {A} endret"}},
	"notice.delete":  {{"Absence notice deleted: {A} changed", "Fraværsmelding slettet: {A} endret"}},
	"absence.create": {{"{a} away {day b} to {day c}", "{a} borte {day b} til {day c}"}},
	"absence.update": {{"{a} away {day b} to {day c} changed", "{a} borte {day b} til {day c}, endret"}},
	"absence.delete": {{"{a}'s absence {day b} to {day c} deleted", "Fraværet til {a} fra {day b} til {day c} slettet"}},

	"gradebook.setup":    {{"Gradebook setup of {a}: {b} categories, {c} assessments", "Oppsett av karakterboken for {a}: {b} kategorier, {c} vurderinger"}},
	"gradebook.scores":   {{"Scores of {a}: {B} saved", "Poeng i {a}: {B} lagret"}},
	"gradebook.finals":   {{"Final grades of {a}: {B} saved", "Standpunkt i {a}: {B} lagret"}},
	"gradebook.submit":   {{"Grades of {a} submitted to the office", "Karakterene i {a} sendt til kontoret"}},
	"gradebook.approve":  {{"Grades of {a} approved", "Karakterene i {a} godkjent"}},
	"gradebook.return":   {{"Grades of {a} returned", "Karakterene i {a} sendt tilbake"}},
	"reportcard.comment": {{"Changed the homeroom comment", "Endret kontaktlærerens kommentar"}},
	"reportcard.publish": {{"Published {A}", "Publiserte {A}"}},
	"reportcard.reissue": {{"Reissued a report card: {r}", "Utstedte et vitnemål på nytt: {r}"}},

	"calendar.create": {{"{a} added, {day b} to {day c}", "{a} lagt til, {day b} til {day c}"}},
	"calendar.update": {{"{a} changed, {day b} to {day c}", "{a} endret, {day b} til {day c}"}},
	"calendar.delete": {{"{a} removed, {day b} to {day c}", "{a} fjernet, {day b} til {day c}"}},

	"message.create": {{"Message drafted: {a}", "Kladd til melding laget: {a}"}},
	"message.update": {{"Message draft changed: {a}", "Kladd til melding endret: {a}"}},
	"message.send":   {{"Message sent to {A}: {b}", "Melding sendt til {A}: {b}"}},

	"application.create":    {{"Application {a} added: {b}", "Søknad {a} lagt til: {b}"}},
	"application.import":    {{"Application {a} imported: {b}", "Søknad {a} importert: {b}"}},
	"application.update":    {{"Application {a} changed: {b}", "Søknad {a} endret: {b}"}},
	"application.reorder":   {{"Application {a} moved within its stage", "Søknad {a} flyttet innen sitt steg"}},
	"application.documents": {{"Documents of application {a} updated", "Dokumentene til søknad {a} oppdatert"}},
	"application.move":      {{"Application {a} ({b}): {C} to {D}", "Søknad {a} ({b}): {C} til {D}"}},
	"intake.update":         {{"Year {a}: {b} places, was {c}", "{a}. trinn: {b} plasser, var {c}"}},

	"billing.run": {{"Billing run of {a}: {b} created, {c} already invoiced", "Fakturering av {a}: {b} opprettet, {c} allerede fakturert"}},
	"invoice.create": {
		{"Draft from the billing run of {a}: {sum b}", "Kladd fra faktureringen av {a}: {sum b}"},
		{"Draft invoice of {sum a}", "Kladd til faktura på {sum a}"},
		{"Credit note {a} of {sum b} on {c}: {r}", "Kreditnota {a} på {sum b} til {c}: {r}"},
	},
	"invoice.update":  {{"Draft invoice changed: {sum a}", "Kladd til faktura endret: {sum a}"}},
	"invoice.issue":   {{"{a} issued to {b}: {sum c}", "{a} utstedt til {b}: {sum c}"}},
	"invoice.void":    {{"{a} voided: {r}", "{a} annullert: {r}"}, {"{a} voided:", "{a} annullert"}},
	"invoice.remind":  {{"Reminder {a} of {b} sent to {c}", "Purring {a} på {b} sendt til {c}"}},
	"invoice.credit":  {{"Credit note {a} of {sum b} on {c}: {r}", "Kreditnota {a} på {sum b} til {c}: {r}"}},
	"payment.create":  {{"Payment of {sum a} on {b}", "Betaling på {sum a} for {b}"}},
	"payment.reverse": {{"Reversed the payment of {sum a} on {b}: {r}", "Tilbakeførte betalingen på {sum a} for {b}: {r}"}},
	"feeItem.update":  {{"{a}: {sum b}", "{a}: {sum b}"}},

	"export.csv": {
		{"Exported the fee report as CSV", "Eksporterte betalingsrapporten som CSV"},
		{"Exported the grades report as CSV", "Eksporterte karakterrapporten som CSV"},
		{"Exported the attendance report as CSV", "Eksporterte fraværsrapporten som CSV"},
		{"Exported {A} as CSV", "Eksporterte {A} som CSV"},
	},

	// the bell: the title and the body of a kind
	"waitingListPromotion": {{"Promoted: {a}", "Fikk plass: {a}"}, {"{a} moved from the waiting list of {b}.", "{a} flyttet opp fra ventelisten i {b}."}},
	"gradesSubmitted":      {{"Grades submitted: {a}", "Karakterer levert: {a}"}, {"{a} is waiting for approval.", "{a} venter på godkjenning."}},
	"gradesReturned":       {{"Grades returned: {a}", "Karakterer sendt tilbake: {a}"}},
	"registerMissing":      {{"Register missing: {a}", "Fraværsliste mangler: {a}"}, {"The register of {a} on {day b} has not been taken.", "Fraværslisten for {a} den {day b} er ikke ført."}},
	"coverAssigned":        {{"Cover: {a}", "Vikartime: {a}"}, {"You cover {a} on {day b}.", "Du er vikar i {a} den {day b}."}},
	"paymentReceived":      {{"Payment received: {a}", "Betaling mottatt: {a}"}, {"Payment of {sum a} on {b}", "Betaling på {sum a} for {b}"}},

	// the notes of the enrolment events; they are written in the language of who made the change
	"skipped":  {{"Skipped: clashes with {a}.", "Hoppet over: kolliderer med {a}."}},
	"promoted": {{"Promoted from the waiting list.", "Flyttet opp fra ventelisten."}},
	"moved":    {{"Moved to {a}.", "Flyttet til {a}."}, {"Moved from {a}.", "Flyttet fra {a}."}},
	"dropped": {
		{"Dropped by the simulation.", "Meldt av av simuleringen."},
		{"The section was closed.", "Gruppen ble avsluttet."}, {"The section was cancelled.", "Gruppen ble avlyst."},
	},
}

// olderSentences are sentences as they were written before, with a code word in them, and what they say now.
var olderSentences = map[string][][3]string{
	"student.bulk": {
		{"Bulk setGroup: {a}", "Group set for several: {a}", "Klasse satt for flere: {a}"},
		{"Bulk setStatus: {a}", "Status set for several: {a}", "Status satt for flere: {a}"},
	},
	"gradebook.approve": {{"Grades of {a}: approve", "Grades of {a} approved", "Karakterene i {a} godkjent"}},
	"gradebook.return":  {{"Grades of {a}: return", "Grades of {a} returned", "Karakterene i {a} sendt tilbake"}},
}

// sentenceWords are the words of {A} to {Z}: alone, or after a number.
var sentenceWords = [][2]string{
	{"administrator", "administrator"}, {"registrar", "registrar"}, {"teacher", "lærer"}, {"bursar", "økonomiansvarlig"}, {"guardian", "foresatt"},
	{"planned", "planlagt"}, {"open", "åpen"}, {"grading", "vurdering"}, {"closed", "avsluttet"},
	{"academic", "faglig"}, {"pastoral", "omsorg"}, {"behaviour", "atferd"}, {"contact", "kontakt"},
	{"students", "elever"}, {"staff", "ansatte"}, {"courses", "fag"}, {"sections", "grupper"}, {"guardians", "foresatte"},
	{"lesson", "time"}, {"lessons", "timer"}, {"register", "fraværsliste"}, {"registers", "fraværslister"},
	{"mark", "føring"}, {"marks", "føringer"}, {"absence mark", "fraværsføring"}, {"absence marks", "fraværsføringer"},
	{"cell", "celle"}, {"cells", "celler"}, {"row", "rad"}, {"rows", "rader"}, {"report card", "vitnemål"}, {"report cards", "vitnemål"},
	{"student", "elev"}, {"invoice", "faktura"}, {"invoices", "fakturaer"},
	{"absence log row", "rad i fraværsloggen"}, {"absence log rows", "rader i fraværsloggen"},
}

// sentence is one row of the table, ready to be read in one language and written in the other.
type sentence struct {
	read [2]*regexp.Regexp
	text [2]string
}

var (
	sentencePart  = regexp.MustCompile(`\{(day |sum )?([a-zA-Z])\}`)
	partPattern   = map[string]string{"": `.*?`, "day ": `\d{4}-\d\d-\d\d`, "sum ": `-?\d+\.\d\d [A-Z]{3}`}
	countedWord   = regexp.MustCompile(`^(-?\d+ )?(.*)$`)
	readySentence = map[string][]sentence{}
	wordsInto     [2]map[string]string // English and Norwegian: the word of the other language into this one
)

// readerOf is the pattern that reads a sentence of the table, with a group per part.
func readerOf(text string) *regexp.Regexp {
	pattern, end := "", 0
	for _, at := range sentencePart.FindAllStringSubmatchIndex(text, -1) {
		kind := ""
		if at[2] >= 0 {
			kind = text[at[2]:at[3]]
		}
		pattern += regexp.QuoteMeta(text[end:at[0]]) + `(?P<` + text[at[4]:at[5]] + `>` + partPattern[kind] + `)`
		end = at[1]
	}
	return regexp.MustCompile(`(?s)^` + pattern + regexp.QuoteMeta(text[end:]) + `$`)
}

func init() {
	for action, list := range sentences {
		for _, texts := range list {
			ready := sentence{text: texts}
			for lang, text := range texts {
				ready.read[lang] = readerOf(text)
			}
			readySentence[action] = append(readySentence[action], ready)
		}
	}
	for action, list := range olderSentences {
		for _, texts := range list {
			old := readerOf(texts[0])
			readySentence[action] = append(readySentence[action], sentence{read: [2]*regexp.Regexp{old, old}, text: [2]string{texts[1], texts[2]}})
		}
	}
	words := append([][2]string{}, sentenceWords...)
	for _, stage := range stages {
		words = append(words, stageName(stage))
	}
	wordsInto = [2]map[string]string{{}, {}}
	for _, w := range words {
		for into := range wordsInto {
			if _, taken := wordsInto[into][w[1-into]]; !taken {
				wordsInto[into][w[1-into]] = w[into]
			}
		}
	}
	sqlite.MustRegisterDeterministicScalarFunction("say_stored", 3, func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
		lang, _ := args[0].(string)
		action, _ := args[1].(string)
		text, _ := args[2].(string)
		return sayStored(lang, action, text), nil
	})
}

// sayStored is a stored sentence in the language "en" or "nb", whichever of the two it was written in.
func sayStored(lang, action, text string) string {
	into := 0
	if lang == "nb" {
		into = 1
	}
	said, _ := translateStored(into, action, text)
	return said
}

// translateStored also says whether the sentence is in the table.
func translateStored(into int, action, text string) (string, bool) {
	for _, s := range readySentence[action] {
		// most sentences were written in the other language; a few are in the reader's own
		from := 1 - into
		found := s.read[from].FindStringSubmatch(text)
		if found == nil {
			from = into
			if found = s.read[from].FindStringSubmatch(text); found == nil {
				continue
			}
		}
		return sentencePart.ReplaceAllStringFunc(s.text[into], func(part string) string {
			kind, name := sentencePart.FindStringSubmatch(part)[1], part[len(part)-2:len(part)-1]
			value := found[s.read[from].SubexpIndex(name)]
			switch {
			case kind == "day ":
				return dayText(into, value)
			case kind == "sum ":
				return sumText(into, value)
			case from == into || name != strings.ToUpper(name):
				return value
			}
			counted := countedWord.FindStringSubmatch(value)
			return counted[1] + wordInto(into, counted[2])
		}), true
	}
	return text, false
}

// wordInto is a word of sentenceWords in a language (0 English, 1 Norwegian), or the word itself.
func wordInto(into int, word string) string {
	if said, known := wordsInto[into][word]; known {
		return said
	}
	return word
}

// dayText is a stored day as the client writes it: 14.12.2026 in Norwegian, 2026-12-14 in English.
func dayText(into int, iso string) string {
	if into == 1 && len(iso) == 10 {
		return iso[8:] + "." + iso[5:7] + "." + iso[:4]
	}
	return iso
}

// sumText is an amount as minor() writes it, with its currency ("-1000.00 NOK"), as the client writes it:
// −1 000,00 NOK in Norwegian and −NOK 1,000.00 in English, with spaces that do not break.
func sumText(into int, sum string) string {
	number, currency, _ := strings.Cut(sum, " ")
	whole, cents, _ := strings.Cut(number, ".")
	sign, group, point := "", ",", "."
	if strings.HasPrefix(whole, "-") {
		sign, whole = "−", whole[1:]
	}
	if into == 1 {
		group, point = "\u00a0", ","
	}
	for i := len(whole) - 3; i > 0; i -= 3 {
		whole = whole[:i] + group + whole[i:]
	}
	if into == 1 {
		return sign + whole + point + cents + "\u00a0" + currency
	}
	return sign + currency + "\u00a0" + whole + point + cents
}

// day is a stored day in the format of the request's language.
func (c *Ctx) day(iso string) string { return c.Say(iso, dayText(1, iso)) }

// stored is a stored sentence in the language of the request.
func (c *Ctx) stored(action, text string) string { return sayStored(c.Say("en", "nb"), action, text) }
