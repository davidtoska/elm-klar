package main

import (
	"fmt"
	"path/filepath"
	"testing"
	"time"
)

// S17 seed tests: the state of the seed at the test clock, the incidents derived from the paging
// episodes of the last 30 days (on a small database with the full seed's switch on), and a simulated
// person answering a page.

func TestSeedNowState(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	if n := x.scalar(`SELECT COUNT(*) FROM incidents WHERE status<>'resolved'`); n != 2 {
		t.Fatalf("open incidents %d, want 2", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM incidents WHERE status='acknowledged'`); n != 1 {
		t.Fatalf("acknowledged %d, want 1", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM incidents WHERE status='mitigated'`); n != 1 {
		t.Fatalf("mitigated %d, want 1", n)
	}
	firing := func() string {
		return fmt.Sprint(x.scalar(`SELECT COUNT(*) FROM alert_states WHERE state='firing'`), "/",
			x.scalar(`SELECT COALESCE(SUM(rule_id*1000+service_id),0) FROM alert_states WHERE state='firing'`))
	}
	before := firing()
	if n := x.scalar(`SELECT COUNT(*) FROM alert_states WHERE state='firing'`); n < 2 {
		t.Fatalf("firing states %d, want at least 2", n)
	}
	if err := evaluateAlerts(x.store.db, testNow); err != nil {
		t.Fatal(err)
	}
	if after := firing(); after != before {
		t.Fatalf("one evaluator pass at now changes the firing states: %s -> %s", before, after)
	}
	var m struct {
		Rows []struct {
			Key   string
			Cells []*float64
		}
	}
	w := x.get("viewer", "/api/metrics/matrix?hours=24")
	expect(t, w, 200)
	decodeBody(t, w, &m)
	rowsOver := 0
	for _, r := range m.Rows {
		for _, c := range r.Cells {
			if c != nil && *c > 1 {
				rowsOver++
				break
			}
		}
	}
	if rowsOver < 3 {
		t.Fatalf("%d matrix rows with a cell over 1 %%, want at least 3", rowsOver)
	}
}

func TestSeedPagingEpisodeIncidents(t *testing.T) {
	t.Parallel()
	path := filepath.Join(t.TempDir(), "history.sqlite")
	store, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	defer store.db.Close()
	size := smallSeed
	size.incidentHistory = true
	if err = seedDemo(store, testNow, size); err != nil {
		t.Fatal(err)
	}
	q := func(query string, args ...any) int {
		var n int
		if err := store.db.QueryRow(query, args...).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}
	checkInvariants(t, store.db)
	derived := q(`SELECT COUNT(*) FROM incidents WHERE number>=1012`)
	t.Logf("derived incidents on the small seed: %d", derived)
	if derived < 1 {
		t.Fatal("no incident derived from the paging episodes")
	}
	if n := q(`SELECT COUNT(*) FROM incidents WHERE number>=1012 AND (status<>'resolved' OR source<>'alert' OR opened_at<? OR resolved_at>?)`, stamp(testNow.Add(-30*24*time.Hour)), stamp(testNow)); n != 0 {
		t.Errorf("%d derived incidents are open, not from alerts or outside the window", n)
	}
	if n := q(`SELECT COUNT(*) FROM incidents WHERE acked_at<opened_at OR resolved_at<acked_at OR mitigated_at<acked_at OR mitigated_at>resolved_at`); n != 0 {
		t.Errorf("%d incidents with timestamps out of order", n)
	}
	if n := q(`SELECT COUNT(*) FROM incidents i WHERE number>=1012 AND (NOT EXISTS(SELECT 1 FROM pages p WHERE p.incident_id=i.id) OR NOT EXISTS(SELECT 1 FROM incident_events e WHERE e.incident_id=i.id AND e.kind='note') OR NOT EXISTS(SELECT 1 FROM incident_alerts a WHERE a.incident_id=i.id))`); n != 0 {
		t.Errorf("%d derived incidents without a page, a note or an alert", n)
	}
	if n := q(`SELECT COUNT(*) FROM alert_events e WHERE e.incident_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM incident_alerts a WHERE a.alert_event_id=e.id)`); n != 0 {
		t.Errorf("%d alert events point at an incident without a link row", n)
	}
	if next := q(`SELECT next FROM sequences WHERE name='incident'`); next != 1012+derived {
		t.Errorf("next incident number %d, want %d", next, 1012+derived)
	}
	if n := q(`SELECT COUNT(*)-COUNT(DISTINCT title) FROM (SELECT title FROM incidents ORDER BY number DESC LIMIT 20)`); n != 0 {
		t.Errorf("newest 20 titles repeat")
	}
}

func TestSimulatedPersonAcksTheirIncident(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	var person int64
	if err := x.store.db.QueryRow(`SELECT id FROM users WHERE password_hash='' AND active=1 AND name<>'' AND name<>'System' ORDER BY id LIMIT 1`).Scan(&person); err != nil {
		t.Fatal(err)
	}
	// the roll of a page is stable: take the first declared incident whose page this person answers
	var number int64
	for i := 0; i < 12 && number == 0; i++ {
		n := x.declare("lead", "search", "sev3")
		var pageID int64
		if _, err := x.store.db.Exec(`UPDATE pages SET user_id=? WHERE incident_id=(SELECT id FROM incidents WHERE number=?)`, person, n); err != nil {
			t.Fatal(err)
		}
		if err := x.store.db.QueryRow(`SELECT p.id FROM pages p JOIN incidents i ON i.id=p.incident_id WHERE i.number=?`, n).Scan(&pageID); err != nil {
			t.Fatal(err)
		}
		if roll(pageID, 1) < 85 {
			number = n
		}
	}
	if number == 0 {
		t.Fatal("no page that a simulated person answers in 12 tries")
	}
	if s := x.incident(number)["status"]; s != "triggered" {
		t.Fatalf("status before: %v", s)
	}
	if err := simulateResponders(x.store.db, testNow.Add(15*time.Minute)); err != nil {
		t.Fatal(err)
	}
	if s := x.incident(number)["status"]; s != "acknowledged" {
		t.Fatalf("a simulated person's incident was not acknowledged: %v", s)
	}
	if k := x.scalar(`SELECT COUNT(*) FROM incidents WHERE number=? AND acked_by=?`, number, person); k != 1 {
		t.Fatal("acknowledged by someone else")
	}
	if k := x.scalar(`SELECT COUNT(*) FROM incident_events e JOIN incidents i ON i.id=e.incident_id WHERE i.number=? AND e.kind='ack' AND e.data_json LIKE '%"simulated":true%'`, number); k != 1 {
		t.Fatal("no simulated ack event")
	}
	if k := x.scalar(`SELECT COUNT(*) FROM incidents WHERE number=? AND next_escalation_at IS NULL`, number); k != 1 {
		t.Fatal("escalation timer still set")
	}
}

func TestOverviewMeOnCallNow(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	// Aisha Rahman is primary on call for Payments on the seed day (plan 3.4)
	m := asMap(t, x.get("engineer", "/api/overview/me"))
	list, ok := m["onCallNow"].([]any)
	if !ok || len(list) < 1 {
		t.Fatalf("onCallNow: %v", m["onCallNow"])
	}
	if n := asMap(t, x.get("viewer", "/api/overview/me"))["onCallNow"].([]any); len(n) != 0 {
		t.Fatalf("a viewer on call: %v", n)
	}
}
