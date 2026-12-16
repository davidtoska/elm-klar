package main

import (
	"fmt"
	"time"
	_ "time/tzdata"
)

// schoolZone is the one zone of the school (3.3).
var schoolZone = mustZone("Europe/Oslo")

func mustZone(name string) *time.Location {
	loc, err := time.LoadLocation(name)
	if err != nil {
		panic(err)
	}
	return loc
}

// newClock returns the server clock. Without a value it is the real clock. With a value
// (RFC 3339, only with --demo) it answers that instant plus the time since it was made.
func newClock(value string, demo bool) (func() time.Time, error) {
	if value == "" {
		return time.Now, nil
	}
	if !demo {
		return nil, fmt.Errorf("--clock is honoured only with --demo")
	}
	start, err := time.Parse(time.RFC3339, value)
	if err != nil {
		return nil, fmt.Errorf("--clock %q is not an RFC 3339 time such as 2026-12-14T10:20:00+01:00", value)
	}
	began := time.Now()
	return func() time.Time { return start.Add(time.Since(began)) }, nil
}

// stoppedClock freezes a clock at the instant it shows now, so a browser case that reads the time
// cannot be moved by how long the run has lasted.
func stoppedClock(now func() time.Time) func() time.Time {
	at := now()
	return func() time.Time { return at }
}

// schoolDate is the calendar date in school time (YYYY-MM-DD).
func schoolDate(t time.Time) string { return t.In(schoolZone).Format("2006-01-02") }

// schoolToday is the school date at 00:00 UTC, for date arithmetic.
func schoolToday(t time.Time) time.Time {
	d, _ := time.Parse("2006-01-02", schoolDate(t))
	return d
}

func formatMoment(t time.Time) string { return t.UTC().Format(time.RFC3339) }

// millis turns a stored RFC 3339 text into Unix milliseconds: the one writer of moments.
func millis(stored string) int64 {
	t, err := time.Parse(time.RFC3339, stored)
	if err != nil {
		return 0
	}
	return t.UnixMilli()
}

type zoneEra struct {
	StartMs       int64 `json:"startMs"`
	OffsetMinutes int   `json:"offsetMinutes"`
}

type zoneInfo struct {
	Name string    `json:"name"`
	Eras []zoneEra `json:"eras"`
}

// zoneEras lists the offset changes from two years before to two years after now.
func zoneEras(now time.Time) zoneInfo {
	from := now.AddDate(-2, 0, 0).Truncate(time.Hour)
	to := now.AddDate(2, 0, 0)
	_, off := from.In(schoolZone).Zone()
	eras := []zoneEra{{StartMs: from.UnixMilli(), OffsetMinutes: off / 60}}
	for t := from.Add(time.Hour); t.Before(to); t = t.Add(time.Hour) {
		_, o := t.In(schoolZone).Zone()
		if o != off {
			off = o
			eras = append(eras, zoneEra{StartMs: t.UnixMilli(), OffsetMinutes: o / 60})
		}
	}
	return zoneInfo{Name: schoolZone.String(), Eras: eras}
}
