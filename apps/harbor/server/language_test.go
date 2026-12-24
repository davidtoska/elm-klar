package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

func TestSayKeepsBothLanguages(t *testing.T) {
	joined := "SKU-1 " + sayf("%s, %d left", "%s, %d igjen", say("held", "sperret"), 3) + " " + say("now", "nå")
	if got := inLanguage(joined, "en"); got != "SKU-1 held, 3 left now" {
		t.Errorf("English %q", got)
	}
	if got := inLanguage(joined, "nb"); got != "SKU-1 sperret, 3 igjen nå" {
		t.Errorf("Norwegian %q", got)
	}
	// A text cut in the middle loses its mark and keeps its letters.
	if got := inLanguage("a "+sayOpen+"cut", "nb"); got != "a cut" {
		t.Errorf("cut text %q", got)
	}
	if got := inLanguage(humanAmount(22800050, "NOK"), "nb"); got != "228\u00a0000,50\u00a0kr" {
		t.Errorf("amount %q", got)
	}
}

// One refused request per area, in both languages: the Norwegian message is there, is another one
// than the English, and no answer carries the marks of language.go.
func TestNorwegianMessages(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	ask := func(client *http.Client, language, method, path string, body any) (int, Problem) {
		t.Helper()
		request, e := http.NewRequest(method, server.URL+path, strings.NewReader(encoded(body)))
		if e != nil {
			t.Fatal(e)
		}
		request.Header.Set("X-Harbor-Request", "1")
		request.Header.Set("Content-Type", "application/json")
		request.Header.Set("Accept-Language", language)
		if command, ok := body.(Command); ok {
			request.Header.Set("Idempotency-Key", command.ID)
		} else {
			request.Header.Set("Idempotency-Key", newID("test"))
		}
		response, e := client.Do(request)
		if e != nil {
			t.Fatal(e)
		}
		text := bodyText(t, response)
		for _, mark := range []string{`\u001d`, `\u001e`, `\u001f`} {
			if strings.Contains(text, mark) {
				t.Errorf("%s %s answers with a language mark: %s", method, path, text)
			}
		}
		var p Problem
		if e := json.Unmarshal([]byte(text), &p); e != nil {
			t.Fatalf("%s %s: %v", method, path, e)
		}
		return response.StatusCode, p
	}
	do := func(kind, id, action string, pairs ...string) func() (string, string, any) {
		return func() (string, string, any) {
			path := "/" + kind
			if id != "" {
				path += "/" + id + "/commands"
			}
			revision := 0
			if id != "" {
				revision = record(t, s, id).Revision
			}
			return "POST", path, Command{ID: newID("test"), Action: action, Revision: revision, Fields: fields(pairs...)}
		}
	}
	get := func(path string) func() (string, string, any) {
		return func() (string, string, any) { return "GET", path, nil }
	}
	for _, c := range []struct {
		area, who, want string
		status          int
		call            func() (string, string, any)
	}{
		{"customers", "morgan", "Kundenavn", 422, do("customers", "", "create", "title", "", "orgNumber", "x")},
		{"requests", "morgan", "Feltet må fylles ut.", 422, do("requests", "harbor-request-beacon", "quote", "discount", "")},
		{"action", "morgan", "Ukjent handling for denne posten.", 422, do("requests", "harbor-request-beacon", "approve")},
		{"permission", "ellis", "", 403, do("orders", "", "create")},
		{"orders", "morgan", "", 422, do("orders", "", "create", "customer", "nobody", "due", "2020-01-01", "lines", "[]")},
		{"stock", "ingrid", "Lagrene dine omfatter ikke ", 403, func() (string, string, any) {
			b := batchIn(t, s, "harbor-warehouse-0", false)
			return "POST", "/stock/" + b.ID + "/commands", Command{ID: newID("test"), Action: "adjust", Revision: b.Revision, Fields: fields("difference", "1", "reason", "x")}
		}},
		{"products", "lin", "", 422, do("products", "", "create", "title", "Lamp", "sku", "-", "category", "none", "price", "1")},
		{"suppliers", "lin", "", 422, do("suppliers", "", "create", "title", "", "currency", "NOK", "leadDays", "x", "minOrder", "1")},
		{"counts", "sam", "", 422, do("counts", "", "create", "warehouse", "")},
		{"people", "drew", "", 422, do("memberships", "", "invite", "name", "", "email", "x", "password", "short", "role", "sales")},
		{"policies", "drew", "", 422, do("policies", "", "create", "title", "", "target", "none", "role", "sales", "quorum", "any", "rule", "{}")},
		{"lists", "morgan", "Noen felt må rettes.", 422, get("/orders?sort=nothing")},
		{"reports", "priya", "Rapporten finnes ikke.", 404, get("/reports/nothing")},
		{"dashboard", "morgan", "Ruten på oversikten finnes ikke.", 404, get("/dashboard/nothing")},
		{"finance", "sam", "", 403, get("/reports/receivables")},
		{"schedule", "alex", "", 422, get("/schedule?from=2026-12-01&to=2027-12-01")},
		{"portal", "morgan", "Portalen er for kunder og leverandører.", 403, get("/portal")},
		{"a record", "morgan", "", 404, get("/orders/nothing")},
	} {
		client := clientFor(t, server.URL, c.who, "harbor")
		answer := map[string]Problem{}
		for _, language := range []string{"en", "nb"} {
			method, path, body := c.call()
			status, p := ask(client, language, method, "/api/v1/scope/harbor/"+c.who+path, body)
			if status != c.status || p.Message == "" {
				t.Errorf("%s in %s: %d %+v, want %d", c.area, language, status, p, c.status)
			}
			answer[language] = p
		}
		if answer["en"].Message == answer["nb"].Message {
			t.Errorf("%s: the message is %q in both languages", c.area, answer["en"].Message)
		}
		for k, v := range answer["nb"].Fields {
			if v == answer["en"].Fields[k] {
				t.Errorf("%s: the problem of %s is %q in both languages", c.area, k, v)
			}
		}
		if c.want != "" && !strings.HasPrefix(answer["nb"].Message, c.want) && c.area != "customers" {
			t.Errorf("%s: %q, want %q", c.area, answer["nb"].Message, c.want)
		}
	}
	// Sign-in has no person yet: the browser's language decides.
	if _, p := ask(http.DefaultClient, "nb-NO", "POST", "/api/v1/session", Object{"email": "a@b.example", "password": "wrong", "org": "harbor"}); p.Message != "E-postadressen eller passordet er ikke riktig." {
		t.Errorf("sign-in: %q", p.Message)
	}
	// The language chosen in the app wins over the browser's.
	client := clientFor(t, server.URL, "morgan", "harbor")
	httpCall(t, client, "PUT", server.URL+"/api/v1/scope/harbor/morgan/preferences", Object{"locale": "nb"}).Body.Close()
	if _, p := ask(client, "en-GB", "GET", "/api/v1/scope/harbor/morgan/orders?sort=nothing", nil); p.Fields["sort"] != "Ukjent sorteringsnøkkel." {
		t.Errorf("a chosen language: %q", p.Fields)
	}
}

// A refusal, a field problem and an acknowledgement are written with say or sayf. The source is
// read, so a new message in one language fails here.
func TestEveryMessageIsInBothLanguages(t *testing.T) {
	files, _ := filepath.Glob("*.go")
	plain := regexp.MustCompile(`(?:fail\(\d+, "[^"]*", |invalid\([^,()]+, |bookingConflict\("[^"]*", |Message: |problems\[[^=]*\] = |\["reason"\] = |Reason = )(?:fmt\.Sprintf\()?"[^"]+"`)
	said := 0
	for _, name := range files {
		if strings.HasSuffix(name, "_test.go") {
			continue
		}
		body, e := os.ReadFile(name)
		if e != nil {
			t.Fatal(e)
		}
		for i, line := range strings.Split(string(body), "\n") {
			said += strings.Count(line, "say(") + strings.Count(line, "sayf(")
			if found := plain.FindString(line); found != "" {
				t.Errorf("%s:%d: a message in one language: %s", name, i+1, found)
			}
		}
	}
	if said < 500 {
		t.Fatalf("only %d texts in both languages were found", said)
	}
}

// No list, record or page a role can read carries a language mark, and the words of the generic
// record page are Norwegian for a Norwegian reader.
func TestAnswersCarryNoLanguageMarks(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	for _, who := range []string{"sam", "taylor"} {
		client := clientFor(t, server.URL, who, "harbor")
		base := server.URL + "/api/v1/scope/harbor/" + who
		httpCall(t, client, "PUT", base+"/preferences", Object{"locale": "nb"}).Body.Close()
		paths := []string{"/movements", "/movements/export.csv", "/work", "/dashboard", "/my-notifications"}
		for _, kind := range resourceKinds {
			paths = append(paths, "/"+kind)
			var id string
			if s.db.QueryRow(`SELECT id FROM records WHERE org='harbor' AND kind=? ORDER BY id LIMIT 1`, kind).Scan(&id) == nil {
				paths = append(paths, "/"+kind+"/"+id)
			}
		}
		for _, path := range paths {
			text := bodyText(t, httpCall(t, client, "GET", base+path, nil))
			if strings.Contains(text, `\u001e`) || strings.Contains(text, sayOpen) || strings.Contains(text, `\u001d`) {
				t.Errorf("%s as %s carries a language mark", path, who)
			}
			for _, english := range []string{`"label":"Last saved"`, `"label":"Reason and evidence"`, "This field is required."} {
				if strings.Contains(text, english) {
					t.Errorf("%s as %s is English: %s", path, who, english)
				}
			}
		}
	}
}
