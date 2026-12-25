package main

import (
	"bytes"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
	"github.com/davidtoska/elm-klar/klar-go/klartest"
)

// seedToday is the day the test seed is dated by: 13 Dec 2026.
var seedToday = time.Date(2026, 12, 13, 9, 0, 0, 0, time.UTC)

// seedDay gives the date n days from seedToday as YYYY-MM-DD.
func seedDay(n int) string { return seedToday.AddDate(0, 0, n).Format("2006-01-02") }

// deadline is the wanted date of the Beacon request (thirteen working days after seedToday) plus n
// days: the old tests' 4, 5, 6 and 8 November are deadline(-2), (-1), (0) and (2).
func deadline(n int) string {
	return workday(seedToday, 13).AddDate(0, 0, n).Format("2006-01-02")
}

// The fixture is seeded once per test process into a template file. Every test gets its own
// copy in t.TempDir(), so a test never sees another test's writes and never pays for the seed.
var (
	templateOnce sync.Once
	templateDir  string
	templateFile string
	templateErr  error
)

func init() { klar.PasswordRounds = 1000 }

// hits notes the routes the tests of this run called; every test server is made by serve.
var hits klartest.Hits

func serve(app http.Handler) *httptest.Server { return httptest.NewServer(hits.Wrap(app)) }

func TestMain(m *testing.M) {
	code := m.Run()
	if full.store != nil {
		full.store.db.Close()
		os.RemoveAll(full.dir)
	}
	if templateDir != "" {
		os.RemoveAll(templateDir) // Windows may keep a file locked for a moment; never fail on cleanup.
	}
	os.Exit(code)
}

func template() (string, error) {
	templateOnce.Do(func() {
		templateDir, templateErr = os.MkdirTemp("", "harbor-template-")
		if templateErr != nil {
			return
		}
		templateFile = filepath.Join(templateDir, "template.sqlite")
		s, e := openStore(templateFile)
		if e != nil {
			templateErr = e
			return
		}
		// The seed is dated by the clock; tests use today = 2026-12-13 (a Sunday, so the first working day is the 14th).
		saved := clock
		clock = func() time.Time { return seedToday }
		e = s.seed()
		clock = saved
		if e != nil {
			s.db.Close()
			templateErr = e
			return
		}
		// One whole file: no -wal or -shm companion is left to copy.
		if _, e = s.db.Exec(`PRAGMA wal_checkpoint(TRUNCATE)`); e != nil {
			templateErr = e
		} else if _, e = s.db.Exec(`PRAGMA journal_mode=DELETE`); e != nil {
			templateErr = e
		}
		if e = s.db.Close(); e != nil && templateErr == nil {
			templateErr = e
		}
	})
	return templateFile, templateErr
}

// newStore copies the seeded template into the test's temporary directory and opens it.
func newStore(t *testing.T) (*Store, string) {
	t.Helper()
	source, e := template()
	if e != nil {
		t.Fatal(e)
	}
	body, e := os.ReadFile(source)
	if e != nil {
		t.Fatal(e)
	}
	path := filepath.Join(t.TempDir(), "test.sqlite")
	if e = os.WriteFile(path, body, 0600); e != nil {
		t.Fatal(e)
	}
	s, e := openStore(path)
	if e != nil {
		t.Fatal(e)
	}
	t.Cleanup(func() { s.db.Close() })
	return s, path
}

func testStore(t *testing.T) (*Store, string) {
	t.Helper()
	return newStore(t)
}

func TestHarnessCopiesTemplate(t *testing.T) {
	a, pathA := newStore(t)
	b, pathB := newStore(t)
	if pathA == pathB {
		t.Fatal("two stores share one file")
	}
	count := func(s *Store) int {
		var n int
		if e := s.db.QueryRow(`SELECT count(*) FROM records`).Scan(&n); e != nil {
			t.Fatal(e)
		}
		return n
	}
	before := count(a)
	if before == 0 || count(b) != before {
		t.Fatalf("copies are not seeded alike: %d and %d", before, count(b))
	}
	if _, e := a.db.Exec(`DELETE FROM drafts`); e != nil {
		t.Fatal(e)
	}
	if _, e := a.db.Exec(`UPDATE records SET title='changed' WHERE id='harbor-customer-beacon'`); e != nil {
		t.Fatal(e)
	}
	var title string
	if e := b.db.QueryRow(`SELECT title FROM records WHERE id='harbor-customer-beacon'`).Scan(&title); e != nil || title == "changed" {
		t.Fatalf("a write in one copy reached the other: %q %v", title, e)
	}
	c, _ := newStore(t)
	if e := c.db.QueryRow(`SELECT title FROM records WHERE id='harbor-customer-beacon'`).Scan(&title); e != nil || title == "changed" {
		t.Fatalf("a write reached the template: %q %v", title, e)
	}
}

func actor(id string) Actor {
	for _, a := range personas {
		if a.ID == id {
			a.Org = "harbor"
			if a.Scope != "" {
				a.Scope = "harbor-" + a.Scope
			}
			return a
		}
	}
	panic(id)
}

func record(t *testing.T, s *Store, id string) Record {
	t.Helper()
	r, e := getRecord(s.db, "harbor", id)
	if e != nil {
		t.Fatal(e)
	}
	return r
}

// commandSeen gets the time of every command sent with command() (TestCommandBudgetOnFullSeed).
var commandSeen func(kind, action string, took time.Duration)

func command(t *testing.T, s *Store, who string, r Record, action string, fields map[string]string) Record {
	t.Helper()
	began := time.Now()
	out, e := s.execute(actor(who), r.Kind, r.ID, Command{ID: newID("test"), Action: action, Revision: r.Revision, Fields: fields})
	if commandSeen != nil {
		commandSeen(r.Kind, action, time.Since(began))
	}
	if e != nil {
		t.Fatalf("%s %s %s: %v", who, action, r.Kind, e)
	}
	return record(t, s, out.Record)
}

func mustError(t *testing.T, e error, code string) {
	t.Helper()
	p, ok := e.(*Problem)
	if !ok || p.Code != code {
		t.Fatalf("want %s, got %#v", code, e)
	}
}

func fields(pairs ...string) map[string]string {
	out := map[string]string{}
	for i := 0; i < len(pairs); i += 2 {
		out[pairs[i]] = pairs[i+1]
	}
	return out
}

func approvedOrder(t *testing.T, s *Store) Record {
	t.Helper()
	customer := record(t, s, "harbor-customer-beacon")
	command(t, s, "morgan", customer, "edit-site", fields("site", "site-12", "contact", "Ada, facilities", "access", "Weekdays 09:00–16:00"))
	quote := command(t, s, "morgan", record(t, s, "harbor-request-beacon"), "quote", fields("discount", "500"))
	if num(quote.Data, "total") != 22800000 {
		t.Fatalf("incorrect total: %v", quote.Data["total"])
	}
	quote = command(t, s, "morgan", quote, "submit", nil)
	quote = command(t, s, "noor", quote, "approve", fields("reason", "Reviewed all twelve sites and exact price."))
	quote = command(t, s, "morgan", quote, "send", nil)
	return command(t, s, "riley", quote, "accept", fields("reason", "Accepted for all twelve locations."))
}

func placedPurchase(t *testing.T, s *Store, order Record) Record {
	t.Helper()
	p := command(t, s, "lin", order, "purchase", fields("supplier", "harbor-supplier-north", "quantity", "40", "cost", "140000", "due", deadline(-2)))
	p = command(t, s, "lin", p, "submit", nil)
	p = command(t, s, "taylor", p, "approve", fields("reason", "Reviewed forty units, price and deadline."))
	return command(t, s, "lin", p, "place", nil)
}

// signInBody is the sign-in of a seeded person: their address and demo password.
func signInBody(who, org string) Object {
	for _, a := range personas {
		if a.ID == who {
			return Object{"email": demoEmail(org, a), "password": demoPassword(org, a), "org": org}
		}
	}
	panic(who)
}

func clientFor(t *testing.T, url, who, org string) *http.Client {
	t.Helper()
	jar, _ := cookiejar.New(nil)
	client := &http.Client{Jar: jar}
	response := httpCall(t, client, "POST", url+"/api/v1/session", signInBody(who, org))
	if response.StatusCode != 200 {
		t.Fatal(response.StatusCode)
	}
	response.Body.Close()
	return client
}

func httpCall(t *testing.T, c *http.Client, method, url string, body any) *http.Response {
	t.Helper()
	var input io.Reader
	if body != nil {
		input = bytes.NewBufferString(encoded(body))
	}
	r, e := http.NewRequest(method, url, input)
	if e != nil {
		t.Fatal(e)
	}
	r.Header.Set("X-Harbor-Request", "1")
	r.Header.Set("Content-Type", "application/json")
	// A change needs an Idempotency-Key (klar-go); a command's is its id.
	if method != "GET" {
		r.Header.Set("Idempotency-Key", newID("test"))
	}
	if command, ok := body.(Command); ok {
		r.Header.Set("Idempotency-Key", command.ID)
	} else if object, ok := body.(Object); ok {
		if id, ok := object["id"].(string); ok {
			r.Header.Set("Idempotency-Key", id)
		}
	}
	response, e := c.Do(r)
	if e != nil {
		t.Fatal(e)
	}
	return response
}

func bodyText(t *testing.T, r *http.Response) string {
	t.Helper()
	defer r.Body.Close()
	body, e := io.ReadAll(r.Body)
	if e != nil {
		t.Fatal(e)
	}
	return string(body)
}

func mustURL(t *testing.T, raw string) *url.URL {
	t.Helper()
	u, e := url.Parse(raw)
	if e != nil {
		t.Fatal(e)
	}
	return u
}
