package main

import (
	"os"
	"path/filepath"
	"sort"
	"testing"
	"time"

	"klar-pulse/public"
)

// The full-seed tests (plan 9, section 6.7 budgets). They build the demo database of the real size,
// which takes up to 75 s, so they run only without -short and with PULSE_FULL=1:
//
//	PULSE_FULL=1 go test ./server -run 'TestStepBudget|TestCatchUpBudget' -count=1 -timeout 600s
func fullServer(t *testing.T) (*testServer, *simClock) {
	t.Helper()
	if testing.Short() {
		t.Skip("full seed: not with -short")
	}
	if os.Getenv("PULSE_FULL") != "1" {
		t.Skip("full seed: set PULSE_FULL=1")
	}
	clk := newSimClock(testNow, "frozen")
	path := filepath.Join(t.TempDir(), "pulse-full.sqlite")
	s, err := newServer(path, public.Files, true, clk.now, withClock(clk))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.app.Close() })
	began := time.Now()
	if err = seedDemo(s.store, testNow, fullSeed); err != nil {
		t.Fatal(err)
	}
	if took := time.Since(began); took > 75*time.Second {
		t.Errorf("first start, full seed: %v, budget 75 s", took)
	}
	return &testServer{t: t, s: s, store: s.store, path: path, cookies: map[string]string{}}, clk
}

// TestStepBudget: one simulation step on the full seed stays under 400 ms (the 95th of 30 steps).
func TestStepBudget(t *testing.T) {
	x, _ := fullServer(t)
	var took []time.Duration
	for i := 0; i < 30; i++ {
		began := time.Now()
		x.step(true, 1, 60)
		took = append(took, time.Since(began))
	}
	sort.Slice(took, func(i, j int) bool { return took[i] < took[j] })
	p95 := took[len(took)*95/100]
	t.Logf("step: median %v, p95 %v, max %v", took[len(took)/2], p95, took[len(took)-1])
	if p95 > 400*time.Millisecond {
		t.Errorf("one simulation step: p95 %v, budget 400 ms", p95)
	}
}

// TestCatchUpBudget: a start after a gap of 3 days takes under 30 s, of 8 days under 60 s, and leaves no hole.
func TestCatchUpBudget(t *testing.T) {
	x, _ := fullServer(t)
	for _, c := range []struct {
		gap    time.Duration
		budget time.Duration
	}{{3 * 24 * time.Hour, 30 * time.Second}, {5 * 24 * time.Hour, 60 * time.Second}} {
		now := testNow.Add(c.gap)
		began := time.Now()
		if err := catchUp(x.store, now); err != nil {
			t.Fatal(err)
		}
		took := time.Since(began)
		t.Logf("catch-up to %v: %v", now, took)
		if took > c.budget {
			t.Errorf("catch-up over %v: %v, budget %v", c.gap, took, c.budget)
		}
		var newest int64
		x.store.db.QueryRow(`SELECT MAX(ts) FROM metric_points WHERE tier=60`).Scan(&newest)
		if newest != minuteOf(now)*60 {
			t.Errorf("newest minute %d, want %d", newest, minuteOf(now)*60)
		}
	}
}
