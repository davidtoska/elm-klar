package main

import (
	"math/rand/v2"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// X2: the incidents of the 24 months before the newest ones.

func TestSeedHistoryCounts(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	old := stamp(testNow.Add(-31 * 24 * time.Hour))
	if n := x.scalar(`SELECT COUNT(*) FROM incidents WHERE number<1000`); n != int64(smallSeed.pastFaults) {
		t.Fatalf("older incidents %d, want %d", n, smallSeed.pastFaults)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM incidents WHERE number<1000 AND (opened_at>? OR opened_at<? OR status<>'resolved' OR resolved_at IS NULL)`, old, stamp(testNow.AddDate(-2, 0, 0))); n != 0 {
		t.Errorf("%d older incidents outside the span or open", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM incidents a JOIN incidents b ON b.number=a.number+1 WHERE b.number<=1000 AND b.opened_at<a.opened_at`); n != 0 {
		t.Errorf("%d times a higher number is an older incident", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM incidents i WHERE number<1000 AND (NOT EXISTS(SELECT 1 FROM pages p WHERE p.incident_id=i.id) OR NOT EXISTS(SELECT 1 FROM incident_events e WHERE e.incident_id=i.id AND e.kind='note') OR EXISTS(SELECT 1 FROM incident_alerts a WHERE a.incident_id=i.id))`); n != 0 {
		t.Errorf("%d older incidents without a page or a note, or with an alert event that is no longer kept", n)
	}
	if n := x.scalar(`SELECT next FROM sequences WHERE name='incident'`); n != 1012 {
		t.Errorf("the next number moved to %d", n)
	}
	if n := x.scalar(`SELECT COUNT(DISTINCT entity_id) FROM klar_audit WHERE action='incident.ack' AND CAST(entity_id AS INTEGER)<1000`); n != int64(smallSeed.pastFaults) {
		t.Errorf("%d older incidents have an acknowledge in the audit log", n)
	}
	r := asMap(t, x.get("viewer", "/api/reports/reliability?from=2024-12-13&to=2026-12-13"))
	if n := int(r["tiles"].(map[string]any)["incidents"].(float64)); n < 50 {
		t.Errorf("24 months of the reliability report hold %d incidents", n)
	}
}

func TestSeedTitlesVary(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	rows, err := x.store.db.Query(`SELECT title FROM incidents ORDER BY number`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	last := map[string]int{}
	for i := 0; rows.Next(); i++ {
		var title string
		if err = rows.Scan(&title); err != nil {
			t.Fatal(err)
		}
		if strings.Contains(title, "{") {
			t.Errorf("unfilled title %q", title)
		}
		if at, seen := last[title]; seen && i-at < 10 {
			t.Errorf("%q again after %d incidents", title, i-at)
		}
		last[title] = i
	}
}

// TestPastFirings: an old episode of the store gives the firing the model's middle minute says.
func TestPastFirings(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	start := testNow.Add(-200 * 24 * time.Hour)
	for _, q := range []string{
		`INSERT INTO fault_episodes(service_id,kind,cause,magnitude,started_at,planned_end,ended_at) SELECT id,'errors','deploy',20,?,?,? FROM services WHERE key='payments'`,
		`INSERT INTO fault_episodes(service_id,kind,cause,magnitude,started_at,planned_end,ended_at) SELECT id,'errors','deploy',0.01,?,?,? FROM services WHERE key='shipping'`,
	} {
		if _, err := x.store.db.Exec(q, stamp(start), stamp(start.Add(time.Hour)), stamp(start.Add(40*time.Minute))); err != nil {
			t.Fatal(err)
		}
	}
	tx, err := x.store.db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback()
	events, err := pastFirings(tx, testNow.AddDate(-2, 0, 0), testNow.Add(-31*24*time.Hour))
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, e := range events {
		if e.key == "shipping" {
			t.Errorf("an episode under every threshold fired %q", e.a.rule)
		}
		if e.key == "payments" && e.a.rule == "Payments error rate" {
			found = true
			if !e.a.at.Equal(start) || !e.a.recovered.Equal(start.Add(42*time.Minute)) {
				t.Errorf("fired %v, recovered %v", e.a.at, e.a.recovered)
			}
		}
	}
	if !found {
		t.Fatalf("no firing of Payments error rate in %d", len(events))
	}
	incs, err := groupPaging(tx, rand.New(rand.NewPCG(1, 1)), events)
	if err != nil || len(incs) != 1 {
		t.Fatalf("%d incidents of one episode (%v)", len(incs), err)
	}
}

// TestSeedHistoryFillsLater: a database from before the history area gets it at the next start.
func TestSeedHistoryFillsLater(t *testing.T) {
	t.Parallel()
	store, err := openStore(filepath.Join(t.TempDir(), "older.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer store.db.Close()
	areas := seedAreas
	defer func() { seedAreas = areas }()
	seedAreas = areas[:7]
	if err = seedDemo(store, testNow, smallSeed); err != nil {
		t.Fatal(err)
	}
	seedAreas = areas
	for range 2 { // the second start changes nothing
		if err = seedDemo(store, testNow.Add(72*time.Hour), smallSeed); err != nil {
			t.Fatal(err)
		}
		var n, status int
		store.db.QueryRow(`SELECT COUNT(*) FROM incidents`).Scan(&n)
		store.db.QueryRow(`SELECT COUNT(*) FROM status_page`).Scan(&status)
		if n != 12+smallSeed.pastFaults || status != 1 {
			t.Fatalf("incidents %d, status page %d", n, status)
		}
	}
}

func TestIncidentListUsesAnIndex(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	rows, err := x.store.db.Query(`EXPLAIN QUERY PLAN SELECT ` + incidentColumns + ` FROM ` + incidentFrom + ` ORDER BY i.opened_at DESC, i.id DESC LIMIT 25`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	for rows.Next() {
		var a, b, c int
		var detail string
		if err = rows.Scan(&a, &b, &c, &detail); err != nil {
			t.Fatal(err)
		}
		if (strings.HasPrefix(detail, "SCAN i") && !strings.Contains(detail, "USING INDEX incidents_opened")) || strings.Contains(detail, "TEMP B-TREE") {
			t.Errorf("the default list: %s", detail)
		}
	}
}

// TestFullSeedHistory (gated like the other full-seed tests): the size of the 24 months.
func TestFullSeedHistory(t *testing.T) {
	x, _ := fullServer(t)
	checkInvariants(t, x.store.db)
	past, all := x.scalar(`SELECT COUNT(*) FROM incidents WHERE number<1000`), x.scalar(`SELECT COUNT(*) FROM incidents`)
	t.Logf("incidents %d (older %d), events %d, pages %d, audit %d", all, past, x.count("incident_events"), x.count("pages"), x.count("klar_audit"))
	if all < 400 || past >= 1000 {
		t.Errorf("incidents %d, older %d: about 620 are planned", all, past)
	}
	if n := x.scalar(`SELECT COUNT(DISTINCT substr(opened_at,1,7)) FROM incidents`); n < 24 {
		t.Errorf("incidents in %d months, want 24", n)
	}
}
