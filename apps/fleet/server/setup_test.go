package main

import (
	"encoding/csv"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestClockFlagPinsClock(t *testing.T) {
	t.Parallel()
	real := func() time.Time { return time.Date(2026, 12, 14, 22, 5, 0, 0, time.UTC) }
	// Without --demo the clock is the real one, and --clock is refused.
	if _, err := startClock(false, "2026-12-01T09:00:00+01:00", real); err == nil || !strings.Contains(err.Error(), "--demo") {
		t.Fatalf("--clock without --demo: %v", err)
	}
	if now, err := startClock(false, "", real); err != nil || !now().Equal(real()) {
		t.Fatalf("real clock: %v", err)
	}
	// A bad value is refused.
	for _, bad := range []string{"tomorrow", "2026-12-01", "2026-12-01 09:00"} {
		if _, err := startClock(true, bad, real); err == nil {
			t.Fatalf("%q accepted", bad)
		}
	}
	// The given instant, plus the time since the start.
	now, err := startClock(true, "2026-12-01T09:00:00+01:00", real)
	if err != nil {
		t.Fatal(err)
	}
	want := time.Date(2026, 12, 1, 8, 0, 0, 0, time.UTC)
	if d := now().Sub(want); d < 0 || d > time.Minute {
		t.Fatalf("clock %v, want within a minute of %v", now(), want)
	}
	time.Sleep(20 * time.Millisecond)
	if now().Sub(want) < 20*time.Millisecond {
		t.Fatal("the clock does not run")
	}
}

func TestDemoClockStartsAt1030Oslo(t *testing.T) {
	t.Parallel()
	for _, real := range []time.Time{
		time.Date(2026, 12, 14, 22, 5, 0, 0, time.UTC), // 23:05 in Oslo
		time.Date(2026, 12, 14, 3, 0, 0, 0, time.UTC),
		time.Date(2026, 7, 2, 9, 0, 0, 0, time.UTC), // summer time
	} {
		now, err := startClock(true, "", func() time.Time { return real })
		if err != nil {
			t.Fatal(err)
		}
		local := now().In(osloZone())
		day := real.In(osloZone())
		if local.Year() != day.Year() || local.YearDay() != day.YearDay() || local.Hour() != 10 || local.Minute() < 30 || local.Minute() > 31 {
			t.Fatalf("real %v gave %v", real, local)
		}
	}
}

func TestFlagsAreChecked(t *testing.T) {
	t.Parallel()
	ok := func(args ...string) error { _, err := parseOptions(args, io.Discard); return err }
	if err := ok("--demo", "--clock", "2026-12-14T10:30:00+01:00", "--port", "0", "--seed-size", "small", "--simulate", "--simulate-interval", "300ms"); err != nil {
		t.Fatal(err)
	}
	for name, args := range map[string][]string{
		"clock without demo": {"--clock", "2026-12-14T10:30:00+01:00"},
		"bad clock":          {"--demo", "--clock", "soon"},
		"non-loopback":       {"--host", "0.0.0.0"},
		"bad size":           {"--seed-size", "huge"},
		"bad interval":       {"--simulate-interval", "0s"},
	} {
		if err := ok(args...); err == nil {
			t.Fatalf("%s was accepted", name)
		}
	}
}

func TestCSVWriterGuardsAndMarks(t *testing.T) {
	t.Parallel()
	app := newEmptyServer(t)
	out := app.srv.csvStart("orders", "nb", []string{"Nummer", "Referanse"})
	out.row("NF-100002", "=SUM(A1:A9)")
	out.row("NF-100001", "Åse's Blomster, \"Hage\"")
	out.row("NF-1", "+1", "-2", "@x", "\tt")
	file := out.finish()
	body := string(file.Body)
	if !strings.HasPrefix(body, "\xEF\xBB\xBF") {
		t.Fatal("no byte order mark")
	}
	if file.Type != "text/csv; charset=utf-8" {
		t.Fatalf("content type %q", file.Type)
	}
	if !strings.HasPrefix(file.Name, "fleet-orders-2026-12-13") {
		t.Fatalf("file name %q", file.Name)
	}
	reader := csv.NewReader(strings.NewReader(strings.TrimPrefix(body, "\xEF\xBB\xBF")))
	reader.FieldsPerRecord = -1
	rows, err := reader.ReadAll()
	if err != nil {
		t.Fatal(err)
	}
	if len(rows) < 3 || rows[1][1] != "'=SUM(A1:A9)" || rows[2][1] != "Åse's Blomster, \"Hage\"" {
		t.Fatalf("rows %q", rows)
	}
	if rows[3][1] != "'+1" || rows[3][2] != "'-2" || rows[3][3] != "'@x" || rows[3][4] != "'\tt" {
		t.Fatalf("guard %q", rows[3])
	}
	// The file is cut at the maximum, and says so.
	out = app.srv.csvStart("orders", "nb", []string{"A"})
	for i := 0; i < maxCSVRows+5; i++ {
		if !out.row("x") {
			break
		}
	}
	cut := string(out.finish().Body)
	if lines := strings.Count(cut, "\n"); lines != maxCSVRows+2 || !strings.Contains(cut, "Avkortet etter 100000 rader.") {
		t.Fatalf("%d lines", lines)
	}
}

// The language a person saved wins over the browser's, in messages and in files.
func TestSavedLanguageWins(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	expect(t, c.write("PUT", "/api/preferences", map[string]string{"locale": "nb", "mode": "light", "density": "normal"}), 200)
	r := c.send("GET", "/api/orders/999999", nil, "", "Accept-Language", "en-US")
	if r.status != 404 || !strings.Contains(string(r.raw), "Fant ikke") || r.header.Get("Content-Language") != "nb" {
		t.Errorf("message: %d %s (%s)", r.status, r.raw, r.header.Get("Content-Language"))
	}
	if file := c.send("GET", "/api/orders/export.csv", nil, "", "Accept-Language", "en-US"); !strings.Contains(string(file.raw), "Leveringsdato") {
		t.Errorf("file: %.80s", file.raw)
	}
	other := app.manager().send("GET", "/api/orders/999999", nil, "", "Accept-Language", "nb-NO")
	if !strings.Contains(string(other.raw), "Fant ikke") {
		t.Errorf("without a saved language the browser's holds: %s", other.raw)
	}
}

// Without --public the program serves the files built into it, so one file is a deploy.
func TestEmbeddedFilesAreServed(t *testing.T) {
	t.Parallel()
	srv, err := openServer(filepath.Join(t.TempDir(), "fleet.sqlite"), "", testClock, false)
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(srv.app)
	defer func() { ts.Close(); srv.app.Close() }()
	for path, want := range map[string]string{"/": "<!doctype html", "/orders/12": "<!doctype html", "/boot.js": "Elm", "/print.css": "@"} {
		r, err := http.Get(ts.URL + path)
		if err != nil {
			t.Fatal(err)
		}
		raw, _ := io.ReadAll(r.Body)
		r.Body.Close()
		if r.StatusCode != 200 || !strings.Contains(strings.ToLower(string(raw)), strings.ToLower(want)) {
			t.Errorf("%s: %d %.80s", path, r.StatusCode, raw)
		}
	}
}
