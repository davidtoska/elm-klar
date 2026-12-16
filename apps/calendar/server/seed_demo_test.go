package main

import (
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func storeAt(t *testing.T, at time.Time) (*store, *testHost) {
	t.Helper()
	s, err := openStore(filepath.Join(t.TempDir(), "demo.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.db.Close() })
	s.seedSize, s.clock = "small", func() time.Time { return at }
	if err = s.initialize("", true); err != nil {
		t.Fatal(err)
	}
	app := &application{store: s, demo: true, assets: t.TempDir(), now: s.clock}
	server := httptest.NewServer(app)
	t.Cleanup(server.Close)
	return s, &testHost{t, server, app, ""}
}

func tagCount(t *testing.T, s *store, tag string) int {
	t.Helper()
	return countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE json_extract(record,'$.extendedProperties.private.seedTag')=?", tag)
}

func TestSeedEdgeCasesExist(t *testing.T) {
	s := smallStore(t, filepath.Join(t.TempDir(), "edge.sqlite"), false)
	for _, name := range []string{"longTitle", "blaamann", "apostrophe", "formula", "bare", "offsite", "midnight", "allHands", "byweekno", "deactivated"} {
		check(t, tagCount(t, s, "edge:"+name) == 1, "edge case "+name)
	}
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE length(summary)=120") >= 1, "a 120-character title")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE summary LIKE '=%'") >= 1, "a title starting with =")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE summary=\"O'Brien's onboarding\"") == 1, "O'Brien's onboarding")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM resources WHERE name='Blåmann'") >= 1, "room Blåmann exists")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM event_attendees a JOIN resources r ON r.id=a.email WHERE r.name='Blåmann'") >= 1, "Blåmann is booked")
	check(t, countOf(t, s.db, "SELECT attendee_count FROM events WHERE json_extract(record,'$.extendedProperties.private.seedTag')='edge:allHands'") >= 240, "240 attendees")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE json_extract(record,'$.extendedProperties.private.seedTag')='edge:bare' AND summary='' AND location=''") == 1, "every optional field empty")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM work_employees e JOIN events v ON v.organizer=e.email WHERE e.active=0 AND v.start_utc>?", seedClock()().Unix()) >= 1, "a deactivated organiser with a future meeting")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE json_extract(record,'$.extendedProperties.private.seedTag')='edge:offsite' AND all_day=1 AND end_utc-start_utc=3*86400") == 1, "three-day all-day event")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE json_extract(record,'$.extendedProperties.private.seedTag')='edge:midnight' AND end_utc-start_utc=3600") == 1, "23:30-00:30")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE summary='Month-end close' AND rrule LIKE '%BYMONTHDAY=31%'") == 1, "monthly on the 31st")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE summary='Leap-day review'") == 1, "29 February")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE rrule LIKE '%BYWEEKNO%'") == 1, "BYWEEKNO series")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE series_id<>'' AND status='cancelled'") >= 3, "cancelled occurrences")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE series_id<>'' AND status='confirmed'") >= 3, "moved occurrences")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE event_type='outOfOffice'") >= 20, "out-of-office days")
	check(t, countOf(t, s.db, "SELECT COUNT(*) FROM audit_log") >= 200, "audit rows")
	singles := countOf(t, s.db, "SELECT COUNT(*) FROM events WHERE rrule='' AND series_id='' AND event_type='default' AND all_day=0")
	check(t, singles >= 100, fmt.Sprintf("single meetings: %d", singles))
	n := countOf(t, s.db, "SELECT COUNT(*) FROM occurrences")
	check(t, n < 5000+3000, fmt.Sprintf("occurrences %d", n))
}

func TestSeedReplySharesAndLunch(t *testing.T) {
	s := smallStore(t, filepath.Join(t.TempDir(), "shares.sqlite"), false)
	now := seedClock()().Unix()
	total := countOf(t, s.db, `SELECT COUNT(*) FROM event_attendees a JOIN occurrences o ON o.calendar_id=a.calendar_id AND o.event_id=a.event_id JOIN events e ON e.calendar_id=a.calendar_id AND e.id=a.event_id
WHERE a.is_organizer=0 AND a.is_resource=0 AND e.rrule='' AND e.series_id='' AND e.event_type='default' AND e.record NOT LIKE '%seedTag%' AND o.start_utc>?`, now)
	open := countOf(t, s.db, `SELECT COUNT(*) FROM event_attendees a JOIN occurrences o ON o.calendar_id=a.calendar_id AND o.event_id=a.event_id JOIN events e ON e.calendar_id=a.calendar_id AND e.id=a.event_id
WHERE a.is_organizer=0 AND a.is_resource=0 AND a.response='needsAction' AND e.rrule='' AND e.series_id='' AND e.event_type='default' AND e.record NOT LIKE '%seedTag%' AND o.start_utc>?`, now)
	check(t, total > 100, "future single meetings have guests")
	share := float64(open) / float64(total)
	check(t, share > 0.05 && share < 0.35, fmt.Sprintf("unanswered share %.2f", share))
}

func weekOf(t *testing.T, h *testHost, who string) string {
	t.Helper()
	cookie := h.login(who)
	session, _ := h.call("GET", "/api/session", cookie, nil, 200)
	return str(session["demoWeek"])
}

func TestDemoScriptFixtures(t *testing.T) {
	oslo := location("Europe/Oslo")
	for _, at := range []time.Time{
		time.Date(2026, 12, 16, 10, 0, 0, 0, oslo),
		time.Date(2026, 12, 20, 10, 0, 0, 0, oslo),
		time.Date(2026, 12, 23, 10, 0, 0, 0, oslo),
	} {
		name := at.Format("2006-01-02 Mon")
		s, h := storeAt(t, at)
		week := weekOf(t, h, "cleo@example.com")
		monday, err := time.ParseInLocation("2006-01-02", week, oslo)
		check(t, err == nil && monday.Weekday() == time.Monday, name+": demoWeek is a Monday: "+week)
		if at.Day() == 16 {
			check(t, week == "2026-12-14", name+": demo week is this week, got "+week)
		} else {
			check(t, week == "2027-01-04", name+": demo week skips the Christmas weeks, got "+week)
		}
		from := monday.Unix()
		to := monday.AddDate(0, 0, 5).Unix()
		for _, email := range append(append([]string{}, personaEmails...), employeeEmail(1)) {
			n := countOf(t, s.db, `SELECT COUNT(*) FROM occurrences o JOIN event_attendees a ON a.calendar_id=o.calendar_id AND a.event_id=o.event_id WHERE a.email=? AND o.busy=1 AND o.start_utc>=? AND o.start_utc<?`, email, from, to)
			check(t, n >= 18 && n <= 25, fmt.Sprintf("%s: %s has %d events in the demo week", name, email, n))
			check(t, countOf(t, s.db, `SELECT COUNT(*) FROM occurrences x JOIN event_attendees xa ON xa.calendar_id=x.calendar_id AND xa.event_id=x.event_id AND xa.email=?
JOIN occurrences y ON y.start_utc<x.end_utc AND x.start_utc<y.end_utc AND (y.calendar_id<>x.calendar_id OR y.event_id<>x.event_id)
JOIN event_attendees ya ON ya.calendar_id=y.calendar_id AND ya.event_id=y.event_id AND ya.email=?
WHERE x.busy=1 AND y.busy=1 AND x.all_day=0 AND y.all_day=0 AND xa.response<>'declined' AND ya.response<>'declined' AND x.start_utc>=? AND x.start_utc<? AND x.start_utc<y.start_utc`, email, email, from, to) >= 2, name+": two double bookings for "+email)
			check(t, countOf(t, s.db, `SELECT COUNT(*) FROM event_attendees a JOIN occurrences o ON o.calendar_id=a.calendar_id AND o.event_id=a.event_id JOIN events e ON e.calendar_id=a.calendar_id AND e.id=a.event_id
WHERE a.email=? AND a.response='needsAction' AND a.is_organizer=0 AND o.start_utc>=? AND e.summary NOT LIKE 'Board workshop%'`, email, seedAtUnix(at)) >= 3, name+": three unanswered invitations for "+email)
			check(t, countOf(t, s.db, `SELECT COUNT(*) FROM events e JOIN event_attendees a ON a.calendar_id=e.calendar_id AND a.event_id=e.id WHERE e.series_id<>'' AND e.status='confirmed' AND a.email=? AND e.start_utc>=? AND e.start_utc<?`, email, from, to) >= 1, name+": a moved occurrence for "+email)
			check(t, tagCount(t, s, "demo:ooo:"+email) == 1, name+": a colleague out of office for "+email)
		}
		// Bob's stand-up
		check(t, countOf(t, s.db, `SELECT COUNT(*) FROM events e JOIN event_attendees a ON a.calendar_id=e.calendar_id AND a.event_id=e.id
WHERE e.calendar_id='bob@example.com' AND e.summary='Operations stand-up' AND a.is_organizer=0 AND a.is_resource=0 AND e.rrule LIKE '%MO,TU,WE,TH,FR%'`) == 9, name+": Bob's stand-up has 9 guests")
		// Cleo: one unanswered invitation starts today (when today is a working day)
		if at.Weekday() != time.Sunday {
			day := time.Date(at.Year(), at.Month(), at.Day(), 0, 0, 0, 0, oslo).Unix()
			check(t, countOf(t, s.db, `SELECT COUNT(*) FROM event_attendees a JOIN occurrences o ON o.calendar_id=a.calendar_id AND o.event_id=a.event_id
WHERE a.email='cleo@example.com' AND a.response='needsAction' AND a.is_organizer=0 AND o.start_utc>=? AND o.start_utc<? AND o.start_utc>?`, day, day+86400, at.Unix()) == 1, name+": Cleo has one invitation starting today")
		}
		// Galdhøpiggen on the Wednesday of the demo week
		wed := monday.AddDate(0, 0, 2)
		at10 := time.Date(wed.Year(), wed.Month(), wed.Day(), 10, 0, 0, 0, oslo).Unix()
		at15 := time.Date(wed.Year(), wed.Month(), wed.Day(), 15, 0, 0, 0, oslo).Unix()
		room := roomID("oslo", 1)
		check(t, countOf(t, s.db, "SELECT COUNT(*) FROM resources WHERE id=? AND name='Galdhøpiggen' AND capacity=8 AND features LIKE '%video%'", room) == 1, name+": Galdhøpiggen, 8 seats, video")
		busyIn := func(from, to int64) int {
			return countOf(t, s.db, `SELECT COUNT(*) FROM event_attendees a JOIN occurrences o ON o.calendar_id=a.calendar_id AND o.event_id=a.event_id
WHERE a.email=? AND a.response='accepted' AND o.busy=1 AND o.start_utc<? AND o.end_utc>?`, room, to, from)
		}
		check(t, busyIn(at10, at10+3600) >= 1, name+": Galdhøpiggen booked Wednesday 10:00-11:00")
		check(t, busyIn(at15, at15+45*60) == 0, name+": Galdhøpiggen free Wednesday 15:00-15:45")
		// room requests
		pending := `FROM event_attendees a JOIN resources r ON r.id=a.email AND r.policy='approval' JOIN events e ON e.calendar_id=a.calendar_id AND e.id=a.event_id WHERE a.is_resource=1 AND a.response=`
		check(t, countOf(t, s.db, "SELECT COUNT(*) "+pending+"'needsAction'") == 12, name+": 12 pending room requests")
		check(t, countOf(t, s.db, "SELECT COUNT(*) "+pending+"'declined'") == 6, name+": 6 declined room requests")
		old := at.AddDate(0, 0, -4).UTC().Format("2006-01-02T15:04:05.000Z")
		check(t, countOf(t, s.db, "SELECT COUNT(*) "+pending+"'needsAction' AND json_extract(e.record,'$.created')<?", old) == 3, name+": 3 requests older than two working days")
		check(t, countOf(t, s.db, `SELECT COUNT(*) FROM event_attendees a JOIN occurrences o ON o.calendar_id=a.calendar_id AND o.event_id=a.event_id
JOIN event_attendees b ON b.email=a.email AND b.response='needsAction' AND (b.calendar_id<>a.calendar_id OR b.event_id<>a.event_id)
JOIN occurrences p ON p.calendar_id=b.calendar_id AND p.event_id=b.event_id
WHERE a.is_resource=1 AND a.response='needsAction' AND o.start_utc<p.end_utc AND p.start_utc<o.end_utc AND o.start_utc<p.start_utc`) >= 1, name+": two pending requests overlap on a room")
		// Maya in New York
		check(t, countOf(t, s.db, "SELECT COUNT(*) FROM work_employees WHERE email=? AND zone='America/New_York' AND working_hours LIKE '%[540,1020]%'", employeeEmail(1)) == 1, name+": Maya works 09:00-17:00 in New York")
	}
}

func seedAtUnix(at time.Time) int64 { return at.Unix() }

// TestSeedFullOnce measures the full seed once into a temp database: run by hand with
// KLAR_SEED_FULL=1; it is skipped otherwise.
func TestSeedFullOnce(t *testing.T) {
	if os.Getenv("KLAR_SEED_FULL") == "" {
		t.Skip("set KLAR_SEED_FULL=1 to measure the full seed")
	}
	file := filepath.Join(t.TempDir(), "full.sqlite")
	s, err := openStore(file)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	s.seedSize, s.clock = "full", seedClock()
	start := time.Now()
	if err = s.initialize("", true); err != nil {
		t.Fatal(err)
	}
	took := time.Since(start)
	s.db.Exec("PRAGMA wal_checkpoint(TRUNCATE)")
	var size int64
	for _, suffix := range []string{"", "-wal"} {
		if info, err := os.Stat(file + suffix); err == nil {
			size += info.Size()
		}
	}
	t.Logf("full seed: %s, %d occurrences, %d events, %d attendee rows, %d audit rows, %.1f MB", took,
		countOf(t, s.db, "SELECT COUNT(*) FROM occurrences"), countOf(t, s.db, "SELECT COUNT(*) FROM events"),
		countOf(t, s.db, "SELECT COUNT(*) FROM event_attendees"), countOf(t, s.db, "SELECT COUNT(*) FROM audit_log"), float64(size)/1e6)
	t.Logf("parts: %v", s.seedLog)
	// the largest tables and indexes, when the driver has dbstat
	if rows, err := s.db.Query("SELECT name, SUM(pgsize), SUM(unused) FROM dbstat GROUP BY name ORDER BY 2 DESC LIMIT 14"); err == nil {
		for rows.Next() {
			var name string
			var bytes, unused int64
			if rows.Scan(&name, &bytes, &unused) == nil {
				t.Logf("  %-34s %6.1f MB, pages %2.0f%% full", name, float64(bytes)/1e6, 100*float64(bytes-unused)/float64(bytes))
			}
		}
		rows.Close()
	}
}
