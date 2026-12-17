package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// seedClock is the fixed clock of the seed tests: the demo script's Wednesday.
func seedClock() func() time.Time {
	at := time.Date(2026, 12, 16, 10, 0, 0, 0, time.FixedZone("CET", 3600))
	return func() time.Time { return at }
}

// smallStore opens a demo database of the small size on the fixed clock.
func smallStore(t *testing.T, file string, noCompany bool) *store {
	t.Helper()
	s, err := openStore(file)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.db.Close() })
	s.seedSize, s.clock, s.noCompany = "small", seedClock(), noCompany
	if err = s.initialize("", true); err != nil {
		t.Fatal(err)
	}
	return s
}

func seedChecksum(t *testing.T, db *sql.DB) string {
	t.Helper()
	sum := sha256.New()
	for _, q := range []string{
		"SELECT calendar_id||'|'||id||'|'||start_utc FROM events ORDER BY calendar_id,id",
		"SELECT calendar_id||'|'||event_id||'|'||start_utc||'|'||end_utc FROM occurrences ORDER BY calendar_id,event_id,start_utc",
		"SELECT calendar_id||'|'||event_id||'|'||email||'|'||response FROM event_attendees ORDER BY calendar_id,event_id,email",
	} {
		rows, err := db.Query(q)
		if err != nil {
			t.Fatal(err)
		}
		for rows.Next() {
			var line string
			if err = rows.Scan(&line); err != nil {
				t.Fatal(err)
			}
			sum.Write([]byte(line + "\n"))
		}
		rows.Close()
	}
	return hex.EncodeToString(sum.Sum(nil))
}

func countOf(t *testing.T, db *sql.DB, query string, args ...any) int {
	t.Helper()
	var n int
	if err := db.QueryRow(query, args...).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

func TestSeedIsDeterministic(t *testing.T) {
	a := smallStore(t, filepath.Join(t.TempDir(), "a.sqlite"), false)
	b := smallStore(t, filepath.Join(t.TempDir(), "b.sqlite"), false)
	first, second := seedChecksum(t, a.db), seedChecksum(t, b.db)
	check(t, first == second, "two seeds on the same clock have the same checksum")
	check(t, countOf(t, a.db, "SELECT COUNT(*) FROM events") > 50, "the seed holds events")
}

func TestSeedTopsUpExistingDatabase(t *testing.T) {
	file := filepath.Join(t.TempDir(), "old.sqlite")
	old := smallStore(t, file, true)
	check(t, countOf(t, old.db, "SELECT COUNT(*) FROM sites") == 0, "the old seed has no sites")
	events := countOf(t, old.db, "SELECT COUNT(*) FROM events")
	ada := countOf(t, old.db, "SELECT COUNT(*) FROM events WHERE calendar_id='ada@example.com' AND summary IN ('Stand-up','Lunch with Cleo','Quarterly planning','Conference')")
	check(t, events > 0 && ada > 0, "the old seed has events")
	old.db.Close()
	topped := smallStore(t, file, false)
	check(t, countOf(t, topped.db, "SELECT COUNT(*) FROM sites") == 3, "sites arrive")
	check(t, countOf(t, topped.db, "SELECT COUNT(*) FROM resources") == 10, "rooms arrive")
	check(t, countOf(t, topped.db, "SELECT COUNT(*) FROM events WHERE calendar_id='ada@example.com' AND summary IN ('Stand-up','Lunch with Cleo','Quarterly planning','Conference')") == ada, "the old events stay")
	check(t, countOf(t, topped.db, "SELECT COUNT(*) FROM events") > events, "series arrive")
	again := seedChecksum(t, topped.db)
	topped.db.Close()
	reopened := smallStore(t, file, false)
	check(t, seedChecksum(t, reopened.db) == again, "a third start changes nothing")
}

func TestSmallSeedKeepsPersonasAndCompany(t *testing.T) {
	s := smallStore(t, filepath.Join(t.TempDir(), "small.sqlite"), false)
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM work_employees") == 60, "60 directory people")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM work_tasks") == 400, "400 tasks")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM work_employees WHERE has_calendar=1") == 24+6+1, "24 people, the six personas and Gro have a calendar")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM work_employees WHERE name='Maya Okafor' AND site_id='newyork' AND zone='America/New_York'") == 1, "Maya is in New York")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM work_employees WHERE name='Gro Aasen' AND email='employee5000@example.test' AND role='facilities'") == 1, "Gro Aasen")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM calendars WHERE kind='holiday'") == 4, "four holiday calendars")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM calendars WHERE kind='personal'") >= 31, "personal calendars by SQL")
	app := &application{store: s, demo: true, assets: t.TempDir(), now: s.clock}
	server := httptest.NewServer(app)
	t.Cleanup(server.Close)
	h := &testHost{t, server, app, ""}
	config, _ := h.call("GET", "/config.json", "", nil, 200)
	check(t, len(objects(config["demo"])) == 6, "six entries in demo")
	more := objects(config["demoMore"])
	check(t, len(more) == 1 && str(more[0]["email"]) == "employee5000@example.test", "Gro Aasen in demoMore")
	gro := h.login("employee5000@example.test")
	h.call("POST", "/auth/demo", "", object{"email": "employee0001@example.test"}, 404)
	session, _ := h.call("GET", "/api/session", gro, nil, 200)
	check(t, session["company"] == "Solvarden Group AS", "the session names the company")
	check(t, session["role"] == "facilities", "Gro is facilities")
	check(t, len(objects(session["sites"])) == 3, "the session carries the site zones")
	sites, _ := h.call("GET", "/api/sites", gro, nil, 200)
	check(t, number(sites["total"]) == 3, "GET api/sites")
	ada := h.login("ada@example.com")
	list, _ := h.call("GET", "/calendar/v3/users/me/calendarList", ada, nil, 200)
	for _, item := range objects(list["items"]) {
		check(t, str(item["id"])[:min(9, len(str(item["id"])))] != holidayCalendarPrefix, "legacy calendar list hides holiday calendars")
	}
	plain, _ := h.call("GET", "/api/occurrences?from=2027-01-01&to=2027-01-01", ada, nil, 200)
	with, _ := h.call("GET", "/api/occurrences?from=2027-01-01&to=2027-01-01&holidays=1", ada, nil, 200)
	check(t, len(objects(with["items"])) == len(objects(plain["items"]))+1, "holidays=1 adds New Year's Day")
	listed, _ := h.call("GET", "/api/occurrences?from=2027-01-01&to=2027-01-01&holidays=1&calendars=ada@example.com", ada, nil, 200)
	holiday := 0
	for _, item := range objects(listed["items"]) {
		if strings.HasPrefix(str(item["calendarId"]), holidayCalendarPrefix) {
			holiday++
		}
	}
	check(t, holiday == 1, "holidays=1 adds the holiday with an explicit list of calendars")
}

func TestSmallSeedBudget(t *testing.T) {
	s, err := openStore(filepath.Join(t.TempDir(), "budget.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.db.Close() })
	s.seedSize, s.clock = "small", seedClock()
	s.noCompany = true
	if err = s.initialize("", true); err != nil {
		t.Fatal(err)
	}
	s.noCompany = false
	start := time.Now()
	if err = s.initSeedHorizon(); err != nil {
		t.Fatal(err)
	}
	if err = s.seedCompany(); err != nil {
		t.Fatal(err)
	}
	if err = s.seedMeetings(); err != nil {
		t.Fatal(err)
	}
	took := time.Since(start)
	t.Logf("company and series of the small seed: %s", took)
	check(t, took < 1500*time.Millisecond, "the small company seed takes under 1.5 s")
	startMore := time.Now()
	if err = s.seedMore(); err != nil {
		t.Fatal(err)
	}
	more := time.Since(startMore)
	t.Logf("singles, edge cases and demo fixtures of the small seed: %s", more)
	check(t, took+more < 3*time.Second, "the whole small seed takes under 3 s (plan: 1.5 s on an idle machine)")
	n := countOf(t, s.db, "SELECT COUNT(*) FROM occurrences")
	t.Logf("occurrences: %d", n)
	check(t, n > 500 && n < 5000, "under 5 000 occurrences")
}

func TestSeedRoomsNeverOverlap(t *testing.T) {
	s := smallStore(t, filepath.Join(t.TempDir(), "rooms.sqlite"), false)
	booked := countOf(t, s.db, "SELECT COUNT(*) FROM event_attendees WHERE is_resource=1")
	check(t, booked > 0, "some series hold a room")
	// busyOf is the one definition of "busy" (plan section 3): no room is busy twice
	tx, err := s.db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback()
	rooms, err := loadRooms(tx, "", 0, nil)
	if err != nil {
		t.Fatal(err)
	}
	ids := []string{}
	for _, r := range rooms {
		ids = append(ids, r.ID)
	}
	blocks, err := busyOf(tx, ids, 0, 1<<40)
	if err != nil {
		t.Fatal(err)
	}
	clashes := 0
	end := map[string]int64{}
	for _, b := range blocks { // sorted by start
		if b.StartUTC < end[b.Principal] {
			clashes++
		}
		end[b.Principal] = max(end[b.Principal], b.EndUTC)
	}
	check(t, clashes == 0, fmt.Sprintf("%d room clashes", clashes))
}

func TestSmallSeedSeriesKeepWallClockAcrossClockChanges(t *testing.T) {
	s := smallStore(t, filepath.Join(t.TempDir(), "dst.sqlite"), false)
	var calendarID, eventID string
	if err := s.db.QueryRow("SELECT calendar_id,id FROM events WHERE summary LIKE '% stand-up' AND zone='Europe/Oslo' AND calendar_id LIKE 'employee%' ORDER BY calendar_id LIMIT 1").Scan(&calendarID, &eventID); err != nil {
		t.Fatal(err)
	}
	oslo := location("Europe/Oslo")
	rows, err := s.db.Query("SELECT start_utc FROM occurrences WHERE calendar_id=? AND event_id=?", calendarID, eventID)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	localOf := map[string]string{}
	for rows.Next() {
		var start int64
		if err = rows.Scan(&start); err != nil {
			t.Fatal(err)
		}
		local := time.Unix(start, 0).In(oslo)
		localOf[local.Format("2006-01-02")] = local.Format("15:04")
	}
	// 25 October 2026 and 28 March 2027 are the clock changes; 25-26 March 2027 are Maundy Thursday and Good Friday
	for _, date := range []string{"2026-10-23", "2026-10-26", "2027-03-24", "2027-03-30"} {
		check(t, localOf[date] == "09:00", date+" reads 09:00 local, got "+localOf[date])
	}
	check(t, localOf["2027-03-26"] == "" && localOf["2027-03-25"] == "", "no stand-up on the Easter holidays")
}

func TestSeedSizeFlagValues(t *testing.T) {
	for _, size := range []string{"small", "standard", "full"} {
		_, ok := seedSizes[size]
		check(t, ok, size)
	}
	check(t, seedSpecOf("").rooms == 20, "the default size is standard")
}
