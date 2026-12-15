package main

import (
	"math"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func seededStore(t *testing.T, cfg seedSize) *Store {
	t.Helper()
	s, err := openStore(filepath.Join(t.TempDir(), "seed.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.db.Close() })
	if err = seedDemo(s, testNow, cfg); err != nil {
		t.Fatal(err)
	}
	return s
}

func shares(t *testing.T, s *Store, column string) map[string]float64 {
	t.Helper()
	rows, err := s.db.Query(`SELECT ` + column + `, COUNT(*) FROM tickets GROUP BY 1`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	out := map[string]float64{}
	for rows.Next() {
		var k string
		var n float64
		if err = rows.Scan(&k, &n); err != nil {
			t.Fatal(err)
		}
		out[k] = n
	}
	return out
}

func TestMidSeedShape(t *testing.T) {
	started := time.Now()
	s := seededStore(t, midSeed)
	if took := time.Since(started); took > 5*time.Second {
		t.Errorf("the mid seed took %s, want under 5 s", took)
	}
	var total float64
	s.db.QueryRow(`SELECT COUNT(*) FROM tickets`).Scan(&total)
	if total != float64(midSeed.Tickets) {
		t.Fatalf("%v tickets, want %d", total, midSeed.Tickets)
	}
	check := func(column string, want map[string]float64) {
		got := shares(t, s, column)
		for k, w := range want {
			if p := got[k] / total * 100; math.Abs(p-w) > 3 {
				t.Errorf("%s %q is %.1f %%, want %.0f %% within 3 points", column, k, p, w)
			}
		}
	}
	check("channel", map[string]float64{"email": 55, "web": 20, "chat": 15, "phone": 10})
	check("priority", map[string]float64{"low": 15, "normal": 60, "high": 20, "urgent": 5})
	check("type", map[string]float64{"question": 62, "incident": 28, "task": 8, "problem": 2})
	// Status: about 5 % of the tickets are active at the seed instant, the rest is solved or closed.
	var active float64
	s.db.QueryRow(`SELECT COUNT(*) FROM tickets WHERE status IN ('new','open','pending')`).Scan(&active)
	if p := active / total * 100; p < 2 || p > 8 {
		t.Errorf("%.1f %% of the tickets are active, want about 5", p)
	}
	// The weekday-by-hour peak is on Monday between 09 and 11.
	var wd, hour int
	if err := s.db.QueryRow(`SELECT created_weekday, created_hour FROM tickets GROUP BY 1,2 ORDER BY COUNT(*) DESC LIMIT 1`).Scan(&wd, &hour); err != nil {
		t.Fatal(err)
	}
	if wd != 1 || hour < 9 || hour > 11 {
		t.Errorf("peak is weekday %d hour %d, want Monday 09-11", wd, hour)
	}
	var breached int
	s.db.QueryRow(`SELECT COUNT(*) FROM tickets WHERE assignee_id IS NULL AND status IN ('new','open') AND next_due_at < ?`, testNow.Format(timeLayout)).Scan(&breached)
	if breached < 15 || breached > 60 {
		t.Errorf("%d breached unassigned tickets, want 15 to 60", breached)
	}
	var ada, jonas int
	s.db.QueryRow(`SELECT COUNT(*) FROM tickets WHERE assignee_id=1 AND status IN ('new','open','pending')`).Scan(&ada)
	s.db.QueryRow(`SELECT COUNT(*) FROM tickets WHERE assignee_id=4 AND status IN ('new','open','pending')`).Scan(&jonas)
	if ada != 18 || jonas != 14 {
		t.Errorf("Ada has %d active tickets and Jonas %d, want 18 and 14", ada, jonas)
	}
	var restricted int
	s.db.QueryRow(`SELECT COUNT(*) FROM tickets WHERE queue_id=6`).Scan(&restricted)
	if restricted == 0 {
		t.Error("the restricted Security queue has no ticket")
	}
}

// visibleTickets is the number of tickets outside the restricted queue, which the agents see.
func (e *env) visibleTickets() int {
	var n int
	if err := e.store.db.QueryRow(`SELECT COUNT(*) FROM tickets WHERE queue_id NOT IN (SELECT id FROM queues WHERE restricted=1)`).Scan(&n); err != nil {
		e.t.Fatal(err)
	}
	return n
}

func TestTopicsEndpoint(t *testing.T) {
	c := newEnv(t).agent()
	var out struct {
		Items []topicRow `json:"items"`
	}
	if c.get("/api/topics", &out) != 200 || len(out.Items) != 30 {
		t.Fatalf("topics: %d items", len(out.Items))
	}
	if out.Items[0].ParentID != nil || out.Items[1].ParentID == nil || *out.Items[1].ParentID != out.Items[0].ID {
		t.Errorf("want an area followed by its reasons, got %+v", out.Items[:2])
	}
}

// TestFullSeedNumbers is the orchestrator's run (skipped with -short): 30 000 tickets, 100 000
// messages, and the seed time and size for the README.
func TestFullSeedNumbers(t *testing.T) {
	if testing.Short() {
		t.Skip("the full seed runs without -short")
	}
	path := filepath.Join(t.TempDir(), "full.sqlite")
	s, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	started := time.Now()
	if err = seedDemo(s, testNow, fullSeed); err != nil {
		t.Fatal(err)
	}
	took := time.Since(started)
	var tickets, messages int
	s.db.QueryRow(`SELECT COUNT(*) FROM tickets`).Scan(&tickets)
	s.db.QueryRow(`SELECT COUNT(*) FROM messages`).Scan(&messages)
	s.db.Exec(`PRAGMA wal_checkpoint(TRUNCATE)`)
	s.db.Close()
	info, _ := os.Stat(path)
	t.Logf("full seed: %d tickets, %d messages, %s, %.1f MB", tickets, messages, took.Round(time.Millisecond), float64(info.Size())/1e6)
	if tickets != 30000 || messages < 100000 {
		t.Errorf("%d tickets and %d messages, want 30000 and 100000 or more", tickets, messages)
	}
}

func TestSeedEdgeCases(t *testing.T) {
	s := seededStore(t, smallSeed)
	one := func(q string) int {
		var n int
		if err := s.db.QueryRow(q).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}
	if one(`SELECT COUNT(*) FROM customers WHERE LENGTH(name)=120`) != 1 {
		t.Error("no customer with a 120-character name")
	}
	if one(`SELECT MAX(c) FROM (SELECT COUNT(*) c FROM messages GROUP BY ticket_id)`) != 210 {
		t.Error("no ticket with 210 messages")
	}
	if one(`SELECT COUNT(*) FROM tickets WHERE assignee_id IS NULL AND topic_id IS NULL AND csat IS NULL AND first_responded_at IS NULL AND resolved_at IS NULL AND csat_comment='' AND id NOT IN (SELECT ticket_id FROM ticket_tags)`) < 1 {
		t.Error("no ticket with every optional field empty")
	}
	if one(`SELECT COUNT(*) FROM organisations WHERE mrr_minor=0`) < 1 {
		t.Error("no organisation with MRR 0")
	}
	if one(`SELECT COUNT(*) FROM tickets WHERE subject LIKE '=SUM(%'`) != 1 {
		t.Error("no ticket whose subject starts with =SUM(")
	}
	if one(`SELECT COUNT(*) FROM users WHERE name='Vidar Wold' AND active=0`) != 1 || one(`SELECT COUNT(*) FROM tickets WHERE assignee_id=5`) == 0 {
		t.Error("the deactivated Vidar Wold has no history")
	}
	if one(`SELECT COUNT(*) FROM tickets WHERE queue_id=6 AND assignee_id IN (1,4)`) != 0 {
		t.Error("Ada or Jonas hold a restricted ticket")
	}
	if one(`SELECT COUNT(*) FROM topics`) != 30 {
		t.Error("want 6 areas and 24 contact reasons")
	}
	for _, table := range []string{"tickets", "messages", "customers", "organisations", "ticket_tags"} {
		if n := one(`SELECT COUNT(*) FROM ` + table); n > 600 {
			t.Errorf("small seed has %d rows in %s, want at most 600", n, table)
		}
	}
}

func TestSeedAreasAreAdditive(t *testing.T) {
	s := seededStore(t, smallSeed)
	ran := 0
	extraSeedAreas = append(extraSeedAreas, seedArea{name: "probe", version: 1, run: func(db DB, now time.Time, cfg seedSize) error {
		ran++
		_, err := db.Exec(`INSERT INTO tags(name,color) VALUES('probe-area','neutral')`)
		return err
	}})
	t.Cleanup(func() { extraSeedAreas = extraSeedAreas[:len(extraSeedAreas)-1] })
	var before int
	s.db.QueryRow(`SELECT COUNT(*) FROM tickets`).Scan(&before)
	for i := 0; i < 2; i++ {
		if err := seedDemo(s, testNow, smallSeed); err != nil {
			t.Fatal(err)
		}
	}
	var after, tags int
	s.db.QueryRow(`SELECT COUNT(*) FROM tickets`).Scan(&after)
	s.db.QueryRow(`SELECT COUNT(*) FROM tags WHERE name='probe-area'`).Scan(&tags)
	if ran != 1 || tags != 1 || before != after {
		t.Errorf("area ran %d times, %d tags, tickets %d to %d: want once, one tag, no change to existing rows", ran, tags, before, after)
	}
}
