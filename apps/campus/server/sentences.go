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
// A sentence is known by its action (or the kind of a notification or an event). {a} to {z} stand for
// a name, a date or what somebody typed and stay as they are; {A} to {Z} stand for a word or a count
// with its noun and are translated (sentenceWords). A sentence that is not here is shown as it was written: harness_test.go
// fails a test that leaves such a row in the audit trail.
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
		{"Bulk setGroup: {a}", "Klasse satt for flere: {a}"},
		{"Bulk setStatus: {a}", "Status satt for flere: {a}"},
	},
	"note.create":     {{"Note added ({A})", "Notat lagt til ({A})"}},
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

	"lesson.create": {{"Lesson {a} added: {r}", "Time {a} lagt til: {r}"}, {"Lesson {a} added", "Time {a} lagt til"}},
	"lesson.update": {
		{"Lesson {a} changed: {r}", "Time {a} endret: {r}"}, {"Lesson {a} changed", "Time {a} endret"},
		{"Cover assigned for {a} (simulation)", "Vikar satt opp for {a} (simulering)"},
	},
	"meeting.create": {{"Weekly meeting of {a} added from {b}: {C}: {r}", "Ukentlig time i {a} lagt til fra {b}: {C}: {r}"}, {"Weekly meeting of {a} added from {b}: {C}", "Ukentlig time i {a} lagt til fra {b}: {C}"}},
	"meeting.update": {{"Weekly meeting of {a} changed from {b}: {C} made, {d} removed, {e} kept{r}", "Ukentlig time i {a} endret fra {b}: {C} laget, {d} fjernet, {e} beholdt{r}"}},
	"meeting.end":    {{"Weekly meeting ended from {a}: {B} removed, {c} kept", "Ukentlig time avsluttet fra {a}: {B} fjernet, {c} beholdt"}},

	"register.save": {
		{"Register of lesson {a} saved by the simulation", "Fraværslisten for time {a} lagret av simuleringen"},
		{"Register of {a} saved: {b} present, {c} absent, {d} late, {e} excused", "Fraværslisten for {a} lagret: {b} til stede, {c} fraværende, {d} for sent, {e} dokumentert fravær"},
	},
	"register.remind":    {{"Reminded teachers about {A}", "Minnet lærere om {A}"}},
	"attendance.excuse":  {{"{A} excused in bulk: {r}", "{A} dokumentert samlet: {r}"}},
	"attendance.revert":  {{"Undid a bulk excuse of {A}: {b} set back", "Angret samlet dokumentasjon av {A}: {b} satt tilbake"}},
	"followup.contacted": {{"Absence follow-up of {a} marked contacted", "Fraværsoppfølging av {a}: foresatte kontaktet"}},
	"followup.resolved":  {{"Absence follow-up of {a} marked resolved", "Fraværsoppfølging av {a}: løst"}},
	"notice.create": {
		{"Guardian reported absence {a} to {b}: {C} changed", "Foresatt meldte fravær {a} til {b}: {C} endret"},
		{"Absence notice {a} to {b} recorded: {C} changed", "Fraværsmelding {a} til {b} registrert: {C} endret"},
	},
	"notice.update":  {{"Absence notice changed: {A} changed", "Fraværsmelding endret: {A} endret"}},
	"notice.delete":  {{"Absence notice deleted: {A} changed", "Fraværsmelding slettet: {A} endret"}},
	"absence.create": {{"{a} away {b} to {c}", "{a} borte {b} til {c}"}},
	"absence.update": {{"{a} away {b} to {c} changed", "{a} borte {b} til {c}, endret"}},
	"absence.delete": {{"{a}'s absence {b} to {c} deleted", "Fraværet til {a} fra {b} til {c} slettet"}},

	"gradebook.setup":    {{"Gradebook setup of {a}: {b} categories, {c} assessments", "Oppsett av karakterboken for {a}: {b} kategorier, {c} vurderinger"}},
	"gradebook.scores":   {{"Scores of {a}: {B} saved", "Poeng i {a}: {B} lagret"}},
	"gradebook.finals":   {{"Final grades of {a}: {B} saved", "Standpunkt i {a}: {B} lagret"}},
	"gradebook.submit":   {{"Grades of {a} submitted to the office", "Karakterene i {a} sendt til kontoret"}},
	"gradebook.approve":  {{"Grades of {a}: approve", "Karakterene i {a} godkjent"}},
	"gradebook.return":   {{"Grades of {a}: return", "Karakterene i {a} sendt tilbake"}},
	"reportcard.comment": {{"Changed the homeroom comment", "Endret kontaktlærerens kommentar"}},
	"reportcard.publish": {{"Published {A}", "Publiserte {A}"}},
	"reportcard.reissue": {{"Reissued a report card: {r}", "Utstedte et vitnemål på nytt: {r}"}},

	"calendar.create": {{"{a} added, {b} to {c}", "{a} lagt til, {b} til {c}"}},
	"calendar.update": {{"{a} changed, {b} to {c}", "{a} endret, {b} til {c}"}},
	"calendar.delete": {{"{a} removed, {b} to {c}", "{a} fjernet, {b} til {c}"}},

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
		{"Draft from the billing run of {a}: {b}", "Kladd fra faktureringen av {a}: {b}"},
		{"Draft invoice of {a}", "Kladd til faktura på {a}"},
		{"Credit note {a} of {b} on {c}: {r}", "Kreditnota {a} på {b} til {c}: {r}"},
	},
	"invoice.update":  {{"Draft invoice changed: {a}", "Kladd til faktura endret: {a}"}},
	"invoice.issue":   {{"{a} issued to {b}: {c}", "{a} utstedt til {b}: {c}"}},
	"invoice.void":    {{"{a} voided: {r}", "{a} annullert: {r}"}, {"{a} voided:", "{a} annullert"}},
	"invoice.remind":  {{"Reminder {a} of {b} sent to {c}", "Purring {a} på {b} sendt til {c}"}},
	"invoice.credit":  {{"Credit note {a} of {b} on {c}: {r}", "Kreditnota {a} på {b} til {c}: {r}"}},
	"payment.create":  {{"Payment of {a} on {b}", "Betaling på {a} for {b}"}},
	"payment.reverse": {{"Reversed the payment of {a} on {b}: {r}", "Tilbakeførte betalingen på {a} for {b}: {r}"}},
	"feeItem.update":  {{"{a}", "{a}"}},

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
	"registerMissing":      {{"Register missing: {a}", "Fraværsliste mangler: {a}"}, {"The register of {a} on {b} has not been taken.", "Fraværslisten for {a} den {b} er ikke ført."}},
	"coverAssigned":        {{"Cover: {a}", "Vikartime: {a}"}, {"You cover {a} on {b}.", "Du er vikar i {a} den {b}."}},
	"paymentReceived":      {{"Payment received: {a}", "Betaling mottatt: {a}"}, {"Payment of {a} on {b}", "Betaling på {a} for {b}"}},

	// the notes of the enrolment events; they are written in the language of who made the change
	"skipped":  {{"Skipped: clashes with {a}.", "Hoppet over: kolliderer med {a}."}},
	"promoted": {{"Promoted from the waiting list.", "Flyttet opp fra ventelisten."}},
	"moved":    {{"Moved to {a}.", "Flyttet til {a}."}, {"Moved from {a}.", "Flyttet fra {a}."}},
	"dropped": {
		{"Dropped by the simulation.", "Meldt av av simuleringen."},
		{"The section was closed.", "Gruppen ble avsluttet."}, {"The section was cancelled.", "Gruppen ble avlyst."},
	},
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
	sentencePart  = regexp.MustCompile(`\{([a-zA-Z])\}`)
	countedWord   = regexp.MustCompile(`^(-?\d+ )?(.*)$`)
	readySentence = map[string][]sentence{}
	wordsInto     [2]map[string]string // English and Norwegian: the word of the other language into this one
)

func init() {
	for action, list := range sentences {
		for _, texts := range list {
			ready := sentence{text: texts}
			for lang, text := range texts {
				pattern := regexp.QuoteMeta(sentencePart.ReplaceAllString(text, "\x00$1\x00"))
				pattern = regexp.MustCompile("\x00([a-zA-Z])\x00").ReplaceAllString(pattern, `(?P<$1>.*?)`)
				ready.read[lang] = regexp.MustCompile(`(?s)^` + pattern + `$`)
			}
			readySentence[action] = append(readySentence[action], ready)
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
	sqlite.MustRegisterDeterministicScalarFunction("norwegian", 2, func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
		action, _ := args[0].(string)
		text, _ := args[1].(string)
		return sayStored("nb", action, text), nil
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
		from := 1 - into
		found := s.read[from].FindStringSubmatch(text)
		if found == nil {
			if s.read[into].MatchString(text) {
				return text, true
			}
			continue
		}
		return sentencePart.ReplaceAllStringFunc(s.text[into], func(part string) string {
			name := part[1:2]
			value := found[s.read[from].SubexpIndex(name)]
			if name != strings.ToUpper(name) {
				return value
			}
			counted := countedWord.FindStringSubmatch(value)
			if word, known := wordsInto[into][counted[2]]; known {
				return counted[1] + word
			}
			return value
		}), true
	}
	return text, false
}

// stored is a stored sentence in the language of the request.
func (c *Ctx) stored(action, text string) string { return sayStored(c.Say("en", "nb"), action, text) }
