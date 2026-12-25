package main

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

// serverSource is the text of every file of the server that is not a test or the tables of
// Norwegian texts themselves.
func serverSource(t *testing.T) map[string]string {
	t.Helper()
	files, err := filepath.Glob("*.go")
	if err != nil {
		t.Fatal(err)
	}
	out := map[string]string{}
	for _, f := range files {
		if strings.HasSuffix(f, "_test.go") || f == "messages.go" || f == "audit_nb.go" {
			continue
		}
		raw, err := os.ReadFile(f)
		if err != nil {
			t.Fatal(err)
		}
		out[f] = string(raw)
	}
	return out
}

// A message is written with q.say (both languages) or as an English literal that the table
// or a rule of messages.go translates. A literal without one would reach a Norwegian reader.
func TestEveryMessageHasNorwegian(t *testing.T) {
	literals := []*regexp.Regexp{
		regexp.MustCompile(`httpErr\(\d+, "\w+", "((?:[^"\\]|\\.)*)"\)`),
		regexp.MustCompile(`codedErr\("\w+", "\w+", "((?:[^"\\]|\\.)*)"\)`),
		regexp.MustCompile(`(?:f|errs|denied|fields)\[[^\]]*\] = "((?:[^"\\]|\\.)*)"\n`),
	}
	nouns := regexp.MustCompile(`notFound\("([^"]*)"\)`)
	seen := 0
	for file, text := range serverSource(t) {
		for _, re := range literals {
			for _, m := range re.FindAllStringSubmatch(text, -1) {
				seen++
				if nbText(m[1]) == m[1] {
					t.Errorf("%s: no Norwegian for %q", file, m[1])
				}
			}
		}
		for _, m := range nouns.FindAllStringSubmatch(text, -1) {
			seen++
			if _, ok := nbNouns[m[1]]; !ok {
				t.Errorf("%s: no Norwegian for the noun %q", file, m[1])
			}
		}
	}
	if seen < 80 {
		t.Fatalf("only %d messages found: the patterns no longer match the source", seen)
	}
}

// The sentences of the audit trail as the server writes them, and as a Norwegian reads them.
func TestTrailInNorwegian(t *testing.T) {
	for en, want := range map[string]string{
		"Kari Moen signed in": "Kari Moen logget inn",
		"Requested 5 days of vacation leave for Ola Berg from 2026-07-06":  "Søkte om 5 dager ferie for Ola Berg fra 06.07.2026",
		"Approved the vacation leave of Ola Berg from 2026-07-06":          "Godkjente ferie for Ola Berg fra 06.07.2026",
		"Approved step 1 (Manager) of the parental leave of Ola Berg":      "Godkjente trinn 1 (Leder) av foreldrepermisjon for Ola Berg",
		"Rejected the care leave of Ola Berg: Too late: ask again":         "Avslo omsorgspermisjon for Ola Berg: Too late: ask again",
		"Changed Ola Berg: address, contacts.1.phone, phone":               "Endret Ola Berg: adresse, nærmeste pårørende, telefon",
		"job and pay change for Ola Berg from 2026-07-01":                  "Endret stilling og lønn for Ola Berg fra 01.07.2026",
		"Changed the department of 12 people from 2026-07-01 Merger":       "Endret avdeling for 12 personer fra 01.07.2026 Merger",
		"Changed the account of Ola Berg: role Manager to HR, deactivated": "Endret kontoen til Ola Berg: rolle fra Leder til HR, deaktivert",
		"Adjusted the vacation balance of 4 people by 1 days: Moving":      "Justerte saldoen for ferie for 4 personer med 1 dag: Moving",
		"Pay record from 2025-03-25 (merit), cancelled":                    "Lønnspost fra 25.03.2025 (lønnsregulering), avlyst",
		"Cancelled the vacation leave of Ola Berg; 2.5 days came back":     "Avlyste ferie for Ola Berg; 2,5 dager ble ført tilbake",
		"Skipped the task \"Order laptop and accounts\"":                   "Hoppet over oppgaven «Order laptop and accounts»",
		"Requested 1.5 days of care leave for Maja Lunde from 2027-01-07":  "Søkte om 1,5 dager omsorgspermisjon for Maja Lunde fra 07.01.2027",
		"Adjusted the vacation balance of Ola Berg by -0.5 days: See v1.5": "Justerte saldoen for ferie for Ola Berg med -0,5 dager: See v1.5",
		"Answered \"Ended\" at Probation":                                  "Svarte «Avsluttet» på Prøvetid",
		"A sentence nobody has written a rule for":                         "A sentence nobody has written a rule for",
	} {
		if got := trailNB(en); got != want {
			t.Errorf("%q\n got %q\nwant %q", en, got, want)
		}
	}
	// One of something is singular, in both languages; a person's own words are left alone.
	for stored, want := range map[string][2]string{
		"Registered 1 days of sick leave for Ola Berg from 2026-12-12":             {"Registered 1 day of sick leave for Ola Berg from 2026-12-12", "Registrerte 1 dag sykefravær for Ola Berg fra 12.12.2026"},
		"Registered 11 days of sick leave for Ola Berg from 2026-12-12":            {"Registered 11 days of sick leave for Ola Berg from 2026-12-12", "Registrerte 11 dager sykefravær for Ola Berg fra 12.12.2026"},
		"Registered 0.5 days of sick leave for Ola Berg from 2026-12-12":           {"Registered 0.5 days of sick leave for Ola Berg from 2026-12-12", "Registrerte 0,5 dager sykefravær for Ola Berg fra 12.12.2026"},
		"Ended the sick leave of Ola Berg on 2026-12-12; 1 days came back":         {"Ended the sick leave of Ola Berg on 2026-12-12; 1 day came back", "Avsluttet sykefravær for Ola Berg den 12.12.2026; 1 dag ble ført tilbake"},
		"Adjusted the vacation balance of 1 people by -1 days: by 1 days: ok":      {"Adjusted the vacation balance of 1 person by -1 day: by 1 days: ok", "Justerte saldoen for ferie for 1 person med -1 dag: by 1 days: ok"},
		"Added Closed (2026-12-24) as a day off in NO; 1 requests got 1 days back": {"Added Closed (2026-12-24) as a day off in NO; 1 request got 1 day back", "La til Closed (24.12.2026) som fridag i NO; 1 søknad fikk 1 dag tilbake"},
		"Changed 1 role permissions":                                               {"Changed 1 role permission", "Endret 1 rolletillatelse"},
		"Exported 1 people as CSV":                                                 {"Exported 1 person as CSV", "Eksporterte 1 person som CSV"},
	} {
		if en, nb := trailEN(stored), trailNB(stored); en != want[0] || nb != want[1] {
			t.Errorf("%q\n got %q and %q\nwant %q and %q", stored, en, nb, want[0], want[1])
		}
	}
	// Every sentence in the source has a rule: its verbs of fmt are filled with a word, a
	// number or a day, whichever a rule takes.
	call := regexp.MustCompile(`(?:audit|auditChanges|Audit)\((?:db, )?[^,\n]+, "\w+", [^,\n]+, (?:fmt\.Sprintf\()?"((?:[^"\\]|\\.)*)"`)
	seen := 0
	for file, text := range serverSource(t) {
		for _, m := range call.FindAllStringSubmatch(text, -1) {
			seen++
			found := false
			for _, fill := range []string{"vacation", "contract", "Requested", "Completed", "job", "manager", "follow-up plan", "4", "2026-07-01"} {
				sentence := strings.ReplaceAll(m[1], `\"`, `"`)
				sentence = strings.ReplaceAll(sentence, "from %s", "from 2026-07-01")
				sentence = strings.ReplaceAll(sentence, "%d", "4")
				sentence = strings.ReplaceAll(sentence, "%s", fill)
				sentence = strings.ReplaceAll(sentence, "%%", "%")
				ends := []string{""}
				if strings.HasSuffix(sentence, " ") { // the source goes on with a name
					ends = []string{"NO", "self review of Ola", "Ola as HR", "Ola: activated"}
				}
				for _, end := range ends {
					found = found || trailNB(sentence+end) != sentence+end
				}
			}
			if !found {
				t.Errorf("%s: no Norwegian for %q", file, m[1])
			}
		}
	}
	if seen < 50 {
		t.Fatalf("only %d sentences found: the pattern no longer matches the source", seen)
	}
}

// Who reads decides the language; what is stored does not change.
func TestTrailFollowsTheReader(t *testing.T) {
	s, r := setup(t)
	if got := r.hr.write("PUT", "/api/employees/30", map[string]any{"phone": "+47 400 30 030", "version": r.hr.get("/api/employees/30").body["version"]}); got.status != 200 {
		t.Fatalf("edit: %d %s", got.status, got.raw)
	}
	nb := map[string]string{"Accept-Language": "nb"}
	stored := lookupName(s.db, `SELECT summary FROM klar_audit WHERE entity='employee' AND entity_id=? ORDER BY id DESC`, 30)
	if !strings.HasPrefix(stored, "Changed ") {
		t.Fatalf("stored: %q", stored)
	}
	first := func(got reply) string {
		items := got.body["items"].([]any)
		return items[0].(map[string]any)["summary"].(string)
	}
	for _, path := range []string{"/api/audit?entity=employee&entityId=30", "/api/employees/30/trail", "/api/me/home/activity"} {
		if en := first(r.hr.get(path)); en != stored {
			t.Errorf("%s in English: %q", path, en)
		}
		if no := first(r.hr.sendWith("GET", path, nil, "", nb)); no != trailNB(stored) || no == stored {
			t.Errorf("%s in Norwegian: %q", path, no)
		}
	}
}

// The audit log shows its codes in words (src/Copy/Audit.elm): every code the server writes
// is in the client's table.
func TestAuditCodesHaveWords(t *testing.T) {
	raw, err := os.ReadFile("../src/Copy/Audit.elm")
	if err != nil {
		t.Fatal(err)
	}
	words := string(raw)
	call := regexp.MustCompile(`(?:audit|auditChanges|Audit)\((?:db, )?"([\w.]+)", "(\w+)"`)
	seen := 0
	for file, text := range serverSource(t) {
		for _, m := range call.FindAllStringSubmatch(text, -1) {
			seen++
			for _, code := range m[1:] {
				if !strings.Contains(words, `( "`+code+`", {`) {
					t.Errorf("%s: the client has no words for the audit code %q", file, code)
				}
			}
		}
	}
	if seen < 50 {
		t.Fatalf("only %d calls found: the pattern no longer matches the source", seen)
	}
}
