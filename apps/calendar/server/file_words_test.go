package main

import (
	"os"
	"regexp"
	"strings"
	"testing"
)

// textsOf reads `"code" -> t l "English" "Norwegian"` in one function of a client module.
func textsOf(t *testing.T, module, function string) wordList {
	t.Helper()
	raw, err := os.ReadFile("../src/Copy/" + module + ".elm")
	if err != nil {
		t.Fatal(err)
	}
	_, body, found := strings.Cut(strings.ReplaceAll(string(raw), "\r\n", "\n"), "\n"+function+" l key =\n")
	if !found {
		t.Fatalf("no %s in %s", function, module)
	}
	body, _, _ = strings.Cut(body, "\n\n\n")
	out := wordList{}
	for _, m := range regexp.MustCompile(`"([^"]+)" ->\s+t l "([^"]+)" "([^"]+)"`).FindAllStringSubmatch(body, -1) {
		out[m[1]] = [2]string{m[2], m[3]}
	}
	return out
}

func TestFilesSayTheWordsOfThePage(t *testing.T) {
	for _, one := range []struct {
		module, function string
		words            wordList
		other            string // the code the page has under `_`
	}{{"Rooms", "feature", featureWords, ""}, {"RoomRecords", "policy", policyWords, "open"}, {"Admin", "entity", entityWords, ""}, {"Admin", "action", actionWords, "work."}} {
		page := textsOf(t, one.module, one.function)
		check(t, len(page) > 1, one.function+" is read")
		for code, texts := range page {
			check(t, one.words[code] == texts, one.function+" "+code+" in the file is that of the page")
		}
		for code := range one.words {
			_, known := page[code]
			check(t, known || code == one.other, one.function+" "+code+" is on the page")
		}
	}
	raw, err := os.ReadFile("../src/Copy/Events.elm")
	if err != nil {
		t.Fatal(err)
	}
	for code, texts := range replyWords {
		check(t, strings.Contains(string(raw), `value = "`+code+`", label = t l "`+texts[0]+`" "`+texts[1]+`"`), "the reply "+code)
	}

	p := roomOffice(t)
	p.write("PATCH", "/api/rooms/"+roomA, p.eve, object{"features": []string{"video", "accessible"}, "version": 1}, 200)
	file := func(path, language string) string {
		_, body, _ := p.h.send("GET", path, p.rita, map[string]string{"Accept-Language": language}, "")
		return str(body["csv"])
	}
	en, nb := file("/api/rooms/export.csv", "en"), file("/api/rooms/export.csv", "nb")
	check(t, strings.Contains(en, `Who may book`) && strings.Contains(en, `"Video, Step-free",Everybody,`) && strings.Contains(en, "Needs approval") && strings.Contains(en, "Some departments"), "the rooms in English: "+en)
	check(t, strings.Contains(nb, `Hvem kan booke`) && strings.Contains(nb, `"Video, Trinnfri",Alle,`) && strings.Contains(nb, "Krever godkjenning") && strings.Contains(nb, "Noen avdelinger"), "the rooms in Norwegian: "+nb)
	log := file("/api/audit/export.csv", "nb")
	check(t, strings.Contains(log, ",Endret et rom,Rom,") && !strings.Contains(log, "room.update"), "the audit log: "+log)
	p.write("POST", "/api/events", p.olga, meeting("Asked", object{"guests": []object{{"email": "rita@example.org"}}}), 201)
	events := file("/api/events/export.csv?"+eventsWeek, "nb")
	check(t, strings.Contains(events, ",Ikke besvart,Nei") && !strings.Contains(events, "needsAction"), "the events: "+events)
}
