package main

import (
	"io"
	"strings"
	"testing"
	"time"

	clientpublic "klar-helpdesk/public"
)

// TestClockNeedsDemo runs the flag parser: --clock is refused without --demo and with a
// value that is not RFC 3339, and accepted with --demo.
func TestClockNeedsDemo(t *testing.T) {
	if _, err := parseFlags([]string{"--clock", "2026-12-09T10:30:00+01:00"}, io.Discard); err == nil || !strings.Contains(err.Error(), "--demo") {
		t.Fatalf("--clock without --demo: %v", err)
	}
	if _, err := parseFlags([]string{"--demo", "--clock", "yesterday"}, io.Discard); err == nil || !strings.Contains(err.Error(), "RFC 3339") {
		t.Fatalf("--clock with a bad value: %v", err)
	}
	cfg, err := parseFlags([]string{"--demo", "--clock", "2026-12-09T10:30:00+01:00"}, io.Discard)
	if err != nil {
		t.Fatal(err)
	}
	want := time.Date(2026, 12, 9, 9, 30, 0, 0, time.UTC)
	if !cfg.clock.Equal(want) {
		t.Fatalf("clock %v, want %v", cfg.clock, want)
	}
	if got := clockFrom(cfg.clock)(); got.Before(want) || got.Sub(want) > time.Minute {
		t.Fatalf("now() is %v, want within a minute of %v", got, want)
	}
	if _, err = parseFlags([]string{"--host", "0.0.0.0"}, io.Discard); err == nil {
		t.Fatal("a non-loopback host was accepted")
	}
	if _, err = parseFlags([]string{"--seed-size", "huge"}, io.Discard); err == nil {
		t.Fatal("an unknown seed size was accepted")
	}
}

// One binary holds the client: the page, its script and the print sheet are embedded.
func TestClientIsEmbedded(t *testing.T) {
	for _, name := range []string{"index.html", "boot.js", "print.css"} {
		if _, err := clientpublic.Files.Open(name); err != nil {
			t.Error(err)
		}
	}
}

func TestCsvCellGuardsFormulas(t *testing.T) {
	for in, want := range map[string]string{"=SUM(A1)": "'=SUM(A1)", "-1": "'-1", "@x": "'@x", "\tx": "'\tx", "plain": "plain", "": ""} {
		if got := csvCell(in); got != want {
			t.Fatalf("csvCell(%q) = %q, want %q", in, got, want)
		}
	}
}
