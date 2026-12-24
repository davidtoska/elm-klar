// Package klartest holds the two tests every application on klar wants and would otherwise
// write by hand: that a test calls every route ([Hits]), and that no list reads a large
// table from end to end ([Scans]). Use it only in _test files.
package klartest

import (
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"regexp"
	"slices"
	"strings"
	"sync"

	klar "github.com/davidtoska/elm-klar/klar-go"
	"github.com/davidtoska/elm-klar/klar-go/internal/probe"
)

// Hits notes which routes the tests have called. Keep one for the whole test run and wrap
// the application with it where the tests make their server. The zero value is ready, and
// it may be used from several goroutines.
//
// A route counts when its handler answered without an error, so a walk that checks that
// every route refuses a stranger with a 401 does not count as a test of them all.
//
//	var hits klartest.Hits
//
//	func newServer(t *testing.T) *httptest.Server {
//		app := open(t) // klar.Open and the application's routes
//		return httptest.NewServer(hits.Wrap(app))
//	}
//
//	func TestMain(m *testing.M) {
//		code := m.Run()
//		if code == 0 && flag.Lookup("test.run").Value.String() == "" { // the whole suite ran
//			for _, route := range hits.Missed(routes()) { // App.Routes() of the application
//				fmt.Println("no test calls", route)
//				code = 1
//			}
//		}
//		os.Exit(code)
//	}
type Hits struct {
	mu  sync.Mutex
	hit map[string]bool
}

// Wrap is the handler (an App, or one of the application's own around it) with every call
// noted.
func (h *Hits) Wrap(app http.Handler) http.Handler {
	p := &probe.Probe{Route: func(pattern string) {
		h.mu.Lock()
		defer h.mu.Unlock()
		if h.hit == nil {
			h.hit = map[string]bool{}
		}
		h.hit[pattern] = true
	}}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		app.ServeHTTP(w, probe.With(r, p))
	})
}

// Missed lists the routes no call has reached, as "GET /api/orders/{id}", in the order of
// routes (App.Routes, which holds the package's own too, such as GET /api/health). Ask it
// after all other tests.
func (h *Hits) Missed(routes []klar.Route) []string {
	h.mu.Lock()
	defer h.mu.Unlock()
	var out []string
	for _, r := range routes {
		if name := r.Method + " " + r.Pattern; !h.hit[name] {
			out = append(out, name)
		}
	}
	return out
}

// Scans runs one request against the application and names the tables its lists (Ctx.Page
// and Ctx.All) read from end to end without an index, by EXPLAIN QUERY PLAN of the count
// and of the page: a list that takes milliseconds on a test's few rows and a second on a
// customer's hundred thousand. The names are sorted; nil when there are none. A scan along
// an index is not named: a page in the index's order stops after its rows. Queries the
// handler runs itself are not looked at.
//
// Small tables are read whole for good reasons, so a test looks for its large ones. The
// plan does not depend on how many rows the test has (it may have none, and the page may be
// past the end), unless the application runs ANALYZE.
// A request that is refused, or that runs no list, is an error, so a wrong path cannot pass.
//
//	for _, path := range []string{"/api/orders", "/api/orders?sort=customer", "/api/log"} {
//		r := httptest.NewRequest("GET", path, nil)
//		r.AddCookie(session) // of a user who may read them
//		scans, err := klartest.Scans(app, r)
//		if err != nil {
//			t.Fatal(err)
//		}
//		for _, table := range scans {
//			if table == "orders" || table == "log" {
//				t.Errorf("%s reads all of %s", path, table)
//			}
//		}
//	}
func Scans(app http.Handler, r *http.Request) ([]string, error) {
	lists := 0
	found := map[string]bool{}
	w := httptest.NewRecorder()
	app.ServeHTTP(w, probe.With(r, &probe.Probe{List: func(run probe.Query, query string, args []any) error {
		lists++
		return explain(run, query, args, found)
	}}))
	if w.Code >= 400 {
		return nil, fmt.Errorf("klartest: %s %s answered %d %s", r.Method, r.URL, w.Code, strings.TrimSpace(w.Body.String()))
	}
	if lists == 0 {
		return nil, errors.New("klartest: " + r.Method + " " + r.URL.String() + " ran no klar.List")
	}
	var out []string
	for name := range found {
		out = append(out, name)
	}
	slices.Sort(out)
	return out, nil
}

// whole matches a plan line that reads a table from end to end: "SCAN o", or an index
// SQLite builds for this one query, "SEARCH c USING AUTOMATIC COVERING INDEX (id=?)". The
// name may hold any letter and, when the SQL quotes it, a space. A scan along an index,
// "SCAN o USING INDEX i", matches too, but its "name" is then that of no table.
var whole = regexp.MustCompile(`^(?:SCAN (.+?)(?: LEFT-JOIN)?$|SEARCH (.+?) USING AUTOMATIC )`)

// nameChar is a character of an unquoted SQLite name: \w, $ and all outside ASCII.
const nameChar = `[\w$\x{80}-\x{10FFFF}]`

func explain(run probe.Query, query string, args []any, found map[string]bool) error {
	plan, err := texts(run, "EXPLAIN QUERY PLAN "+query, args, 4)
	if err != nil {
		return err
	}
	var names []string
	for _, line := range plan {
		if m := whole.FindStringSubmatch(line); m != nil {
			names = append(names, m[1]+m[2])
		}
	}
	if names == nil {
		return nil
	}
	all, err := texts(run, "SELECT name FROM sqlite_master WHERE type='table'", nil, 1)
	if err != nil {
		return err
	}
	tables := map[string]string{} // by lower-case name
	for _, t := range all {
		tables[strings.ToLower(t)] = t
	}
	for _, name := range names {
		for _, t := range tablesNamed(query, name, tables) {
			found[t] = true
		}
	}
	return nil
}

// tablesNamed are the tables behind the name a plan line shows, which is the alias when the
// query gives one. A name that is no table (a subquery, whose own tables have lines of
// their own) gives none.
func tablesNamed(query, name string, tables map[string]string) []string {
	var out []string
	aliased := regexp.MustCompile(`(?i)(?:"([^"]+)"|\x60([^\x60]+)\x60|\[([^\]]+)\]|(` + nameChar + `+))\s+(?:AS\s+)?["\x60\[]?` +
		regexp.QuoteMeta(name) + `(?:$|[^\w$\x{80}-\x{10FFFF}])`)
	for _, m := range aliased.FindAllStringSubmatch(query, -1) {
		if t := tables[strings.ToLower(m[1]+m[2]+m[3]+m[4])]; t != "" {
			out = append(out, t)
		}
	}
	if t := tables[strings.ToLower(name)]; t != "" && out == nil {
		out = append(out, t)
	}
	return out
}

// texts is the last of a query's columns, as text.
func texts(run probe.Query, query string, args []any, columns int) ([]string, error) {
	rows, err := run(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var last string
		into := make([]any, columns)
		for i := range into {
			into[i] = new(any)
		}
		into[columns-1] = &last
		if err := rows.Scan(into...); err != nil {
			return nil, err
		}
		out = append(out, last)
	}
	return out, rows.Err()
}
