package main

import (
	"fmt"
	"time"
)

// parseClock reads --clock (COMMON 1.2). It is honoured only with --demo; a plain
// YYYY-MM-DD means 00:00 that day in Europe/Oslo.
func parseClock(value string, demo bool) (time.Time, error) {
	if value == "" {
		return time.Time{}, nil
	}
	if !demo {
		return time.Time{}, fmt.Errorf("--clock is for demos and tests and needs --demo")
	}
	t, err := time.Parse(time.RFC3339, value)
	if err != nil {
		loc, lerr := time.LoadLocation("Europe/Oslo")
		if lerr != nil {
			loc = time.UTC
		}
		d, derr := time.ParseInLocation("2006-01-02", value, loc)
		if derr != nil {
			return time.Time{}, fmt.Errorf("--clock %q is not an RFC 3339 time: %v", value, err)
		}
		t = d
	}
	return t, nil
}

// clockFrom answers the given instant plus the time since the process started.
func clockFrom(start time.Time) func() time.Time {
	began := time.Now()
	return func() time.Time { return start.Add(time.Since(began)).UTC() }
}

// osloDay is the calendar date of t at the company, as a UTC midnight for seedDemo.
func osloDay(t time.Time) time.Time {
	if loc, err := time.LoadLocation("Europe/Oslo"); err == nil {
		t = t.In(loc)
	}
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
}
