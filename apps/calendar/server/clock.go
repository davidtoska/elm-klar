package main

import (
	"fmt"
	"time"
)

// resolveClock turns the --clock flag into the server's clock. An empty value is the real
// clock; so is any value without --demo. Otherwise it is an RFC 3339 instant or a date (YYYY-MM-DD,
// read as 00:00 that day in Europe/Oslo). The clock starts at that instant and advances
// with real time from `started`.
func resolveClock(value string, demo bool, started time.Time) (func() time.Time, error) {
	if value == "" || !demo {
		return nil, nil // without --demo the flag changes nothing
	}
	start, err := time.Parse(time.RFC3339, value)
	if err != nil {
		oslo, zoneErr := time.LoadLocation("Europe/Oslo")
		if zoneErr != nil {
			return nil, zoneErr
		}
		start, err = time.ParseInLocation("2006-01-02", value, oslo)
		if err != nil {
			return nil, fmt.Errorf("--clock %q is neither an RFC 3339 instant nor a date YYYY-MM-DD", value)
		}
	}
	return func() time.Time { return start.Add(time.Since(started)) }, nil
}
