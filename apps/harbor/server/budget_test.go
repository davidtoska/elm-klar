package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"
)

// The budgets of COMMON 2.6 and of plans/apps/harbor.md section 6, inside the server and at the
// full seed. They are for an idle machine and skipped by -short. scripts/perf.mjs measures the
// same over HTTP and the drawn pages in the browser.

// The lists: what the server is asked for, by a role that sees most, and a text to search for.
var budgetLists = []struct{ path, who, search string }{
	{"requests", "morgan", "beacon"}, {"quotations", "noor", "beacon"}, {"orders", "morgan", "beacon"}, {"order-changes", "morgan", "beacon"},
	{"customers", "morgan", "beacon"}, {"products", "morgan", "dock"}, {"suppliers", "lin", "nord"},
	{"purchases", "lin", "dock"}, {"rfqs", "lin", "dock"}, {"offers", "lin", "dock"}, {"receipts", "sam", "dock"},
	{"stock-levels", "sam", "dock"}, {"batches", "sam", "dock"}, {"movements", "sam", "dock"}, {"transfers", "sam", "dock"}, {"counts", "sam", "bergen"},
	{"projects", "alex", "beacon"}, {"work-items", "alex", "beacon"}, {"bookings", "alex", "beacon"}, {"shipments", "sam", "beacon"},
	{"returns", "taylor", "beacon"}, {"incidents", "taylor", "beacon"},
	{"invoices", "priya", "beacon"}, {"credits", "priya", "beacon"}, {"payments", "priya", "beacon"},
	{"documents", "morgan", "beacon"}, {"price-lists", "noor", "standard"}, {"price-changes", "noor", "2026"},
	{"memberships", "drew", "a"}, {"policies", "ellis", "a"}, {"audit", "ellis", "beacon"},
	{"replenishment", "lin", ""}, {"receiving", "sam", ""}, {"work", "alex", ""},
}

// full is the full seed, written once for the tests of this file and removed by TestMain. The
// command test changes it, so it comes last.
var full struct {
	dir   string
	store *Store
}

func fullSeedServer(t *testing.T) (*Store, *httptest.Server) {
	t.Helper()
	if testing.Short() {
		t.Skip("the full seed runs on an idle machine, not in a lane")
	}
	saved := clock
	clock = func() time.Time { return seedToday }
	t.Cleanup(func() { clock = saved })
	if full.store == nil {
		dir, e := os.MkdirTemp("", "harbor-full-")
		if e != nil {
			t.Fatal(e)
		}
		s, e := openStore(filepath.Join(dir, "full.sqlite"))
		if e != nil {
			t.Fatal(e)
		}
		full.dir, full.store = dir, s
		if e = seedDemo(s, seedToday, fullSeed); e != nil {
			t.Fatal(e)
		}
	}
	server := httptest.NewServer(newServer(full.store, "../public", true))
	t.Cleanup(server.Close)
	return full.store, server
}

// TestListBudgets allows each list 500 ms for its first page, its last page and a search (wide:
// other programs may be working). The best of three counts.
func TestListBudgets(t *testing.T) {
	_, server := fullSeedServer(t)
	clients := map[string]*http.Client{}
	for _, list := range budgetLists {
		if clients[list.who] == nil {
			clients[list.who] = clientFor(t, server.URL, list.who, "harbor")
		}
		base := server.URL + "/api/v1/scope/harbor/" + list.who + "/" + list.path
		get := func(name, query string) string {
			best, text := time.Hour, ""
			for range 3 {
				began := time.Now()
				response := httpCall(t, clients[list.who], "GET", base+query, nil)
				text = bodyText(t, response)
				if response.StatusCode != 200 {
					t.Errorf("%s %s as %s: %d %.200s", list.path, name, list.who, response.StatusCode, text)
					return ""
				}
				best = min(best, time.Since(began))
			}
			t.Logf("%4d ms  %s, %s", best.Milliseconds(), list.path, name)
			if best > 500*time.Millisecond {
				t.Errorf("%s, %s took %s (budget 500 ms)", list.path, name, best)
			}
			return text
		}
		var answer struct{ Total int }
		if json.Unmarshal([]byte(get("page 1", "")), &answer) != nil || list.search == "" {
			continue
		}
		last := fmt.Sprintf("?page=%d", max(1, (answer.Total+49)/50))
		if list.path == "movements" { // a scrolling list
			last = fmt.Sprintf("?offset=%d&limit=200", max(0, answer.Total-200))
		}
		get(fmt.Sprintf("last page of %d rows", answer.Total), last)
		get("search "+list.search, "?q="+list.search)
	}
}

// TestDefaultListsUseIndexes explains the first page of every list in its default order, as the
// route runs it: no table of more than 5 000 rows is read from end to end.
func TestDefaultListsUseIndexes(t *testing.T) {
	s, server := fullSeedServer(t)
	scanned := regexp.MustCompile(`^SCAN (\w+)`)
	for _, list := range budgetLists {
		var seen []List
		listSeen = func(l *List) { seen = append(seen, *l) }
		response := httpCall(t, clientFor(t, server.URL, list.who, "harbor"), "GET", server.URL+"/api/v1/scope/harbor/"+list.who+"/"+list.path, nil)
		listSeen = nil
		response.Body.Close()
		if len(seen) == 0 {
			t.Logf("%s: not a paged list; TestListBudgets holds it", list.path)
		}
		for _, l := range seen {
			order, e := l.orderBy(url.Values{})
			if e != nil {
				t.Fatal(e)
			}
			query := "SELECT " + l.Columns + " FROM " + l.From + " WHERE " + strings.Join(l.where, " AND ") + " ORDER BY " + order + " LIMIT 50"
			plan := explained(t, s, query, append(append([]any{}, l.FromArgs...), l.args...))
			t.Logf("%s: %s", list.path, strings.Join(plan, " | "))
			for _, line := range plan {
				hit := scanned.FindStringSubmatch(line)
				if hit == nil || strings.Contains(line, "USING") || strings.Contains(line, "VIRTUAL TABLE") {
					continue
				}
				table := hit[1]
				if named := regexp.MustCompile(`(\w+) (?:AS )?` + table + `\b`).FindStringSubmatch(query); named != nil && !strings.EqualFold(named[1], "from") && !strings.EqualFold(named[1], "join") {
					table = named[1]
				}
				var rows int
				if e := s.db.QueryRow("SELECT count(*) FROM " + table).Scan(&rows); e != nil {
					t.Errorf("%s: which table is %s? %v", list.path, hit[1], e)
				} else if rows > 5000 {
					t.Errorf("%s reads all %d rows of %s: %s", list.path, rows, table, strings.Join(plan, " | "))
				}
			}
		}
	}
}

func explained(t *testing.T, s *Store, query string, args []any) []string {
	t.Helper()
	rows, e := s.db.Query("EXPLAIN QUERY PLAN "+query, args...)
	if e != nil {
		t.Fatalf("%v: %s", e, query)
	}
	defer rows.Close()
	plan := []string{}
	for rows.Next() {
		var id, parent, unused int
		var detail string
		if e = rows.Scan(&id, &parent, &unused, &detail); e != nil {
			t.Fatal(e)
		}
		plan = append(plan, detail)
	}
	if e = rows.Err(); e != nil {
		t.Fatal(e)
	}
	return plan
}

// TestCommandBudgetOnFullSeed runs journey J01, then a quotation of 250 lines through to the
// reserved order: no command takes more than 400 ms, the availability of 250 lines 150 ms.
func TestCommandBudgetOnFullSeed(t *testing.T) {
	s, _ := fullSeedServer(t)
	commandSeen = func(kind, action string, took time.Duration) {
		t.Logf("%4d ms  %s %s", took.Milliseconds(), kind, action)
		if took > 400*time.Millisecond {
			t.Errorf("%s %s took %s (budget 400 ms)", kind, action, took)
		}
	}
	t.Cleanup(func() { commandSeen = nil })
	commercialThroughSettlement(t, s)

	rows, e := s.db.Query(`SELECT id FROM records WHERE org='harbor' AND kind='products' AND status='active' ORDER BY json_extract(data,'$.price'), id LIMIT 250`)
	if e != nil {
		t.Fatal(e)
	}
	lines := []Object{}
	for rows.Next() {
		var id string
		if e = rows.Scan(&id); e != nil {
			t.Fatal(e)
		}
		lines = append(lines, Object{"product": id, "site": fmt.Sprintf("site-%02d", len(lines)%12+1), "quantity": 1})
	}
	rows.Close()
	if len(lines) != 250 {
		t.Fatalf("%d active products, the test needs 250", len(lines))
	}
	began := time.Now()
	made, e := s.execute(actor("morgan"), "quotations", "new", Command{ID: newID("test"), Action: "create", Fields: fields("customer", "harbor-customer-beacon", "title", "Two hundred and fifty lines")})
	if e != nil {
		t.Fatal(e)
	}
	commandSeen("quotations", "create", time.Since(began))
	quote := command(t, s, "morgan", record(t, s, made.Record), "set-lines", fields("lines", encoded(lines)))
	// The seeded limits stop at smaller totals; here only the time counts.
	if _, e = s.db.Exec("UPDATE memberships SET approval_limit=NULL WHERE org='harbor'"); e != nil {
		t.Fatal(e)
	}
	quote = command(t, s, "morgan", quote, "submit", nil)
	for _, who := range []string{"noor", "taylor", "priya"} { // the steps the total and the margin ask for
		if quote.Status != "approved" {
			quote = command(t, s, who, quote, "approve", fields("reason", "Two hundred and fifty lines at list price."))
		}
	}
	quote = command(t, s, "morgan", quote, "send", nil)
	order := command(t, s, "riley", quote, "accept", fields("reason", "Accepted for all twelve locations."))
	demand := []demandLine{}
	for _, l := range objects(order.Data, "lines") {
		demand = append(demand, demandLine{ID: str(l, "id"), Product: str(l, "product"), Warehouse: "harbor-warehouse-0", Due: deadline(0), Quantity: num(l, "quantity"), Own: true})
	}
	if len(demand) != 250 {
		t.Fatalf("the order has %d lines: %s", len(demand), order.Status)
	}
	began = time.Now()
	if _, e = availabilityOf(s.db, "harbor", order.ID, demand, clock()); e != nil {
		t.Fatal(e)
	}
	took := time.Since(began)
	t.Logf("%4d ms  availability of 250 lines", took.Milliseconds())
	if took > 150*time.Millisecond {
		t.Errorf("availability of 250 lines took %s (budget 150 ms)", took)
	}
}
