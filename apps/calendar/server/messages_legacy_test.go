package main

import (
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"testing"
)

// Every sentence of a legacy route has a Norwegian twin: the source is read, so a new one
// without a translation fails here and not on somebody's screen.
func TestLegacyMessagesAreTranslated(t *testing.T) {
	quoted := `("(?:[^"\\]|\\.)*")`
	calls := regexp.MustCompile(`(?:apiError\([^,]+, "[^"]*", |workError\(\d+, |errors\.New\()` + quoted + `([)+ ]*)`)
	files, err := filepath.Glob("*.go")
	if err != nil {
		t.Fatal(err)
	}
	seen := 0
	for _, file := range files {
		if strings.HasSuffix(file, "_test.go") || strings.Contains(file, "seed") {
			continue
		}
		source, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		for _, m := range calls.FindAllStringSubmatch(string(source), -1) {
			message, err := strconv.Unquote(m[1])
			// A sentence with a name inside is put together with +: the patterns take those.
			if err != nil || strings.Contains(m[2], "+") || strings.HasPrefix(message, "GOOGLE_TOKEN_KEY") || message == "nothing to do" {
				continue
			}
			seen++
			if legacyText("nb", message) == message {
				t.Errorf("%s: no Norwegian for %q", file, message)
			}
		}
	}
	check(t, seen > 60, "the source still has the messages this test reads")
	for en, nb := range map[string]string{
		"This step requires the admin role.":                                     "Dette trinnet krever rollen administrator.",
		"Missing start time.":                                                    "Starttid mangler.",
		"Invalid end date.":                                                      "Ugyldig slutt.",
		"The room is already booked on 2026-12-15.":                              "Rommet er allerede booket 2026-12-15.",
		"bob@example.com invited you to Ada's plans (writer).":                   "bob@example.com inviterte deg til Ada's plans (kan endre).",
		"Google returned HTTP 429. Retry or reconnect if authorization expired.": "Google svarte HTTP 429. Prøv igjen, eller koble til på nytt hvis tilgangen er utløpt.",
		"approve: Prepare the launch":                                            "godkjente: Prepare the launch",
		"Assigned Plan to move to cleo@example.com":                              "Tildelte Plan to move til cleo@example.com",
	} {
		if got := legacyText("nb", en); got != nb {
			t.Errorf("%q: %q", en, got)
		}
		if got := legacyText("en", en); got != en {
			t.Errorf("English changed: %q", got)
		}
	}
}

// The language is the browser's until the person chooses one; then the choice wins, in the
// legacy routes and in the new ones.
func TestNorwegianServerMessages(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "nb.sqlite"), "/calendar-app", true, "")
	cleo := h.login("cleo@example.com")
	message := func(method, path, cookie, language, body string) string {
		t.Helper()
		headers := map[string]string{"Content-Type": "application/json", "Accept-Language": language, "Idempotency-Key": newID()}
		_, answer, _ := h.send(method, path, cookie, headers, body)
		if inner, ok := answer["error"].(object); ok {
			return str(inner["message"])
		}
		return str(answer["message"])
	}
	expect := func(got, want string) {
		t.Helper()
		if got != want {
			t.Errorf("got %q, want %q", got, want)
		}
	}
	expect(message("GET", "/api/workplace", "", "nb-NO,nb;q=0.9", ""), "Logg inn først.")
	expect(message("POST", "/auth/login", "", "nb", `{"email":"ada@example.com","password":"wrong"}`), "E-postadressen eller passordet er feil.")
	expect(message("POST", "/api/workplace/tasks", cleo, "nb", `{"title":"x"}`), "Bare ledere og administratorer kan tildele arbeid.")
	expect(message("POST", "/api/workplace/tasks", cleo, "en-GB", `{"title":"x"}`), "Only managers and administrators can assign work.")
	expect(message("GET", "/calendar/v3/calendars/nobody", cleo, "nb", ""), "Finnes ikke.")
	expect(message("POST", "/api/connections/google/sync", cleo, "nb", `{}`), "Koble til en konto først.")

	// Not chosen: the server answers in the language the page is drawn in, whatever the browser's is.
	expect(message("GET", "/calendar/v3/calendars/nobody", cleo+"; northstar_language=nb", "en-GB", ""), "Finnes ikke.")
	expect(message("GET", "/api/occurrences?from=nonsense", cleo+"; northstar_language=nb", "en-GB", ""), "Noen felt må rettes.")
	expect(message("GET", "/calendar/v3/calendars/nobody", cleo+"; northstar_language=en", "nb", ""), "Not Found")
	expect(message("GET", "/calendar/v3/calendars/nobody", cleo+"; northstar_language=xx", "nn-NO", ""), "Finnes ikke.")

	status, _, _ := h.send("PUT", "/api/preferences", cleo, map[string]string{"Content-Type": "application/json", "Idempotency-Key": "choose-nb"}, `{"locale":"nb"}`)
	check(t, status == 200, "the choice is stored")
	expect(message("POST", "/api/workplace/tasks", cleo, "en-GB", `{"title":"x"}`), "Bare ledere og administratorer kan tildele arbeid.")
	expect(message("GET", "/api/occurrences?from=nonsense", cleo, "en-GB", ""), "Noen felt må rettes.")
	expect(message("GET", "/api/occurrences?from=nonsense", cleo+"; northstar_language=en", "en-GB", ""), "Noen felt må rettes.")
}
