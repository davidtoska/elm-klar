package main

import (
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"testing"
	"time"
)

// The budgets of the plan's section 6 at the full seed (N22). The limits here are wide, because
// other work may run on the machine; scripts/perf.mjs measures the real ones on an idle one.

const wide = 500 * time.Millisecond

// perfHost seeds the full company once per test binary.
var perf struct {
	dir string
	h   *testHost
}

func perfHost(t *testing.T) *testHost {
	t.Helper()
	if testing.Short() {
		t.Skip("the full seed takes its time")
	}
	if perf.dir == "" {
		dir, err := os.MkdirTemp("", "calendar-full-seed")
		if err != nil {
			t.Fatal(err)
		}
		perf.dir = dir
	}
	file := filepath.Join(perf.dir, "full.sqlite")
	if kept := os.Getenv("CALENDAR_PERF_DB"); kept != "" {
		file = kept // seeded once and used again, while a query is being made faster
	}
	began := time.Now()
	h := hostSized(t, file, "", true, "", "full")
	t.Logf("open: %v, %d occurrences", time.Since(began).Round(time.Millisecond), h.count("SELECT COUNT(*) FROM occurrences"))
	return h
}

// within runs a request three times and holds the best of them to the limit.
func (h *testHost) within(limit time.Duration, label, path, cookie string) {
	h.t.Helper()
	times := make([]time.Duration, 3)
	for i := range times {
		began := time.Now()
		h.call("GET", path, cookie, nil, 200)
		times[i] = time.Since(began)
	}
	sort.Slice(times, func(i, j int) bool { return times[i] < times[j] })
	h.t.Logf("%-34s %v", label, times[0].Round(time.Millisecond))
	if times[0] > limit {
		h.t.Errorf("%s took %v, the limit is %v", label, times[0], limit)
	}
}

// Every list with its default sort, the last page and a search.
var perfLists = map[string]string{
	"events":        "/api/events",
	"people":        "/api/people",
	"rooms":         "/api/rooms",
	"audit":         "/api/audit",
	"notifications": "/api/notifications",
	"invitations":   "/api/invitations",
	"room requests": "/api/room-requests",
}

func TestListBudgets(t *testing.T) {
	h := perfHost(t)
	ada := h.login("ada@example.com")
	for name, path := range perfLists {
		first, _ := h.call("GET", path, ada, nil, 200)
		h.within(wide, name, path, ada)
		h.within(wide, name+", last page", fmt.Sprintf("%s?page=%d", path, max(1, (number(first["total"])+24)/25)), ada)
		h.within(wide, name+", q=plan", path+"?q=plan", ada)
	}
	h.within(wide, "work tasks", "/api/workplace", ada)
	h.within(wide, "work tasks, q=plan", "/api/workplace?q=plan", ada)
}

func TestOccurrenceRangeBudget(t *testing.T) {
	h := perfHost(t)
	ada := h.login("ada@example.com")
	calendars, _ := h.call("GET", "/calendar/v3/users/me/calendarList", ada, nil, 200)
	ids := []string{}
	for _, c := range objects(calendars["items"]) {
		ids = append(ids, str(c["id"]))
	}
	list := "&zone=Europe/Oslo&calendars=" + url.QueryEscape(strings.Join(ids, ","))
	h.within(wide, fmt.Sprintf("a week of %d calendars", len(ids)), "/api/occurrences?from=2026-12-14&to=2026-12-21"+list, ada)
	h.within(wide, "a month of them", "/api/occurrences?from=2026-11-30&to=2027-01-11"+list, ada)
	h.within(wide, "the Google-shaped range", "/calendar/v3/calendars/ada%40example.com/events?timeMin=2026-12-14T00:00:00Z&timeMax=2026-12-21T00:00:00Z&singleEvents=true", ada)
	h.within(wide, "free/busy of 8 for 14 days", "/api/freebusy?zone=Europe/Oslo&from=2026-12-14T00:00&to=2026-12-28T00:00&people=ada@example.com,bob@example.com,cleo@example.com,dana@example.com,evan@example.com,frida@example.com,employee0007@example.test,employee0008@example.test", ada)
	h.within(2*wide, "suggestions", "/api/suggestions?zone=Europe/Oslo&minutes=60&from=2026-12-14T00:00&to=2026-12-18T00:00&people=bob@example.com,cleo@example.com,dana@example.com", ada)
	h.within(wide, "the search page", "/api/search?q=plan", ada)
	h.within(2*wide, "meeting report, 366 days", "/api/reports/meetings?from=2025-12-15&to=2026-12-14", ada)
	h.within(2*wide, "room report, 12 weeks", "/api/reports/rooms?from=2026-09-21&to=2026-12-14", ada)
}

func TestLegacyWriteBudget(t *testing.T) {
	h := perfHost(t)
	bob := h.login("bob@example.com")
	timed := func(label string, write func(i int)) {
		best := time.Hour
		for i := 0; i < 3; i++ {
			began := time.Now()
			write(i)
			best = min(best, time.Since(began))
		}
		t.Logf("%-34s %v", label, best.Round(time.Millisecond))
		if best > wide {
			t.Errorf("%s took %v, the limit is %v", label, best, wide)
		}
	}
	timed("a Google-shaped write", func(int) { h.call("POST", primaryEvents(), bob, eventBody("Perf"), 200) })
	timed("a weekday series", func(i int) {
		body := eventBody("Perf series")
		body["start"] = object{"dateTime": "2026-12-14T09:00:00+01:00", "timeZone": "Europe/Oslo"}
		body["end"] = object{"dateTime": "2026-12-14T09:15:00+01:00", "timeZone": "Europe/Oslo"}
		body["recurrence"] = []string{"RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"}
		h.call("POST", primaryEvents(), bob, body, 200)
	})
}

var scanned = regexp.MustCompile(`^SCAN (\w+)`)

// Every page of a list in its default order finds its rows through an index, or reads a table that
// is small at the full size.
func TestDefaultListsUseIndexes(t *testing.T) {
	h := perfHost(t)
	ada := h.login("ada@example.com")
	type asked struct {
		text string
		args []any
	}
	for name, path := range perfLists {
		var queries []asked
		listQuery = func(text string, args []any) { queries = append(queries, asked{text, args}) }
		h.call("GET", path, ada, nil, 200)
		listQuery = nil
		if len(queries) == 0 {
			t.Logf("%s: not a plain list; TestListBudgets holds it", name)
			continue
		}
		for _, q := range queries {
			plan := queryPlan(t, h.app.store.db, q.text, q.args)
			t.Logf("%s: %s", name, strings.Join(plan, " | "))
			for _, line := range plan {
				hit := scanned.FindStringSubmatch(line)
				if hit == nil || strings.Contains(line, "USING") || strings.Contains(line, "VIRTUAL TABLE") {
					continue
				}
				table := ""
				for _, name := range regexp.MustCompile(`(\w+) (?:AS )?`+hit[1]+`\b`).FindAllStringSubmatch(q.text, -1) {
					if h.count("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?", name[1]) == 1 {
						table = name[1]
					}
				}
				if h.count("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?", hit[1]) == 1 {
					table = hit[1]
				}
				if table == "" {
					t.Errorf("%s: which table is %s?", name, hit[1])
					continue
				}
				if n := h.count("SELECT COUNT(*) FROM " + table); n > 1000 {
					t.Errorf("%s reads all %d rows of %s: %s", name, n, table, strings.Join(plan, " | "))
				}
			}
		}
	}
}

// The seeded folder is removed when the last of these tests is done (Go runs a file in order).
func TestPerfCleanup(t *testing.T) {
	if perf.dir != "" {
		os.RemoveAll(perf.dir)
	}
}
