package main

import (
	"fmt"
	"path/filepath"
	"testing"
)

// With -short the same determinism check runs on the small seed; the size check and the
// full seed run without -short (the orchestrator's run).
func TestSeedIsDeterministicAndLarge(t *testing.T) {
	cfg, want := demoSeed, 10000
	if testing.Short() {
		cfg, want = smallSeed, smallSeed.Tickets
	}
	sum := func() (int, string) {
		s, err := openStore(filepath.Join(t.TempDir(), "seed.sqlite"))
		if err != nil {
			t.Fatal(err)
		}
		defer s.db.Close()
		if err = s.seed(testNow, cfg); err != nil {
			t.Fatal(err)
		}
		var tickets, messages int
		var digest string
		s.db.QueryRow(`SELECT COUNT(*) FROM tickets`).Scan(&tickets)
		s.db.QueryRow(`SELECT COUNT(*) FROM messages`).Scan(&messages)
		s.db.QueryRow(`SELECT group_concat(subject||status||created_at, '|') FROM (SELECT * FROM tickets ORDER BY id LIMIT 300)`).Scan(&digest)
		return tickets, fmt.Sprintf("%d %d %s", tickets, messages, digest)
	}
	n1, a := sum()
	_, b := sum()
	if n1 < want {
		t.Fatalf("only %d tickets", n1)
	}
	if a != b {
		t.Fatal("the seed differs between runs")
	}
}
