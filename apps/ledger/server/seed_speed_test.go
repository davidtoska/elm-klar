package main

import (
	"context"
	"encoding/json"
	"testing"
)

// The seed remembers settings only until one of them is written, and its numbers and balances are in
// the tables after saveFacts. A transaction of a request or the ticker remembers nothing.
func TestSeedFactsFollowTheTables(t *testing.T) {
	h := newHarness(t, 25)
	ctx := context.Background()
	conn, err := h.store.db.Conn(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	if _, err := conn.ExecContext(ctx, `BEGIN IMMEDIATE`); err != nil {
		t.Fatal(err)
	}
	defer conn.ExecContext(ctx, `ROLLBACK`)
	s := newSeedTx(conn)
	defer s.close()
	if factsOf(newStmtTx(conn)) != nil {
		t.Fatal("an ordinary transaction has facts")
	}

	const day = "2026-12-10"
	period, status, err := periodFor(s, day)
	if err != nil || status != "open" {
		t.Fatalf("period %d is %q (%v)", period, status, err)
	}
	if _, err := s.Exec(`UPDATE periods SET status='closed' WHERE id=?`, period); err != nil {
		t.Fatal(err)
	}
	if _, status, _ = periodFor(s, day); status != "closed" {
		t.Fatalf("the period is %q after it was closed", status)
	}

	before, err := lastNumber(s, "journal")
	if err != nil || before == 0 {
		t.Fatalf("last journal number %d (%v)", before, err)
	}
	if _, err := nextNumber(s, "journal", "JE", 6); err != nil {
		t.Fatal(err)
	}
	if err := s.saveFacts(); err != nil {
		t.Fatal(err)
	}
	var stored int
	if err := s.QueryRow(`SELECT value FROM counters WHERE name='journal'`).Scan(&stored); err != nil || stored != before+1 {
		t.Fatalf("stored %d after %d (%v)", stored, before, err)
	}
}

// The totals the seed stores at each close, which it reads in one go, are those a close reads.
func TestSeedStoresTheTotalsOfEachClose(t *testing.T) {
	h := newHarness(t, 25)
	rows, err := h.store.db.Query(`SELECT end_date,close_snapshot FROM periods WHERE status='closed' ORDER BY label`)
	if err != nil {
		t.Fatal(err)
	}
	stored := map[string]string{}
	for rows.Next() {
		var end, raw string
		if err := rows.Scan(&end, &raw); err != nil {
			t.Fatal(err)
		}
		stored[end] = raw
	}
	rows.Close()
	if len(stored) != 22 {
		t.Fatalf("%d closed periods, want 22", len(stored))
	}
	for end, raw := range stored {
		want, err := totalsThrough(h.store.db, end)
		if err != nil {
			t.Fatal(err)
		}
		if b, _ := json.Marshal(want); string(b) != raw {
			t.Errorf("%s holds %s, want %s", end, raw, b)
		}
	}
}
